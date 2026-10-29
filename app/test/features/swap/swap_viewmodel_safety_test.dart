import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';
import 'package:pirate_wallet/core/swaps/swap_providers.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:test/test.dart';

void main() {
  test(
    'depth selection keeps exact positive prices without changing the trade',
    () async {
      final engine = _DepthOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setAdvancedOverride(value: true);
      await _until(() => harness.state.orderbookUpdatedAt != null);
      harness.vm.updatePayAmount('0.25');
      final side = harness.state.side;
      for (final price in ['0.000000001', '0.002500001']) {
        harness.vm.selectAdvancedOrderbookDepth(
          side: SwapSide.sellArrr,
          priceRelPerArrr: Decimal.parse(price),
          payAmount: Decimal.fromInt(1000),
        );
        expect(harness.state.limitPriceText, price);
        expect(harness.state.payAmountText, '0.25');
        expect(harness.state.side, side);
      }
      expect(engine.acceptedReceivingAddress, isNull);
      expect(engine.executeCalls, 0);
    },
  );

  test('late funding response from another wallet cannot populate current balances', () async {
    final engine = _ControlledOrchestrator()
      ..blockedBalance = Completer<Decimal>();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await _until(() => engine.balanceCalls.contains('wallet-a/ARRR'));
    harness.wallet.walletId = 'wallet-b';
    await _until(() => harness.state.fundingLtcBalance == Decimal.fromInt(2));
    engine.blockedBalance!.complete(Decimal.fromInt(77));
    await Future<void>.delayed(Duration.zero);
    expect(harness.state.fundingArrrBalance, Decimal.fromInt(2));
    expect(harness.state.fundingLtcBalance, Decimal.fromInt(2));
    expect(harness.state.fundingVarrrBalance, Decimal.fromInt(2));
  });

  test(
    'older quote cannot replace a later amount after its request completes',
    () async {
      final engine = _ControlledOrchestrator()..deferQuotes = true;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.updatePayAmount('1');
      await _until(() => engine.quotes.length == 1);
      harness.vm.updatePayAmount('2');
      await _until(() => engine.quotes.length == 2);
      engine.quotes[1].complete(_quote(Decimal.fromInt(2), id: 'newer'));
      await _until(() => harness.state.quote?.id == 'newer');
      engine.quotes[0].complete(_quote(Decimal.one, id: 'older'));
      await Future<void>.delayed(Duration.zero);
      expect(harness.state.quote?.id, 'newer');
      expect(harness.state.payAmountText, '2');
    },
  );

  test('confirmed deposit opens a funded review and preserves its shown receiving address', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    final intent = _intent();
    engine.saved = intent;
    harness.vm.resumeIntent(intent);
    await _until(
      () =>
          harness.state.step == SwapUiStep.review &&
          harness.state.arrReceivingAddress != null,
    );
    expect(engine.refreshCalls, 1);
    expect(engine.executeCalls, 0);
    expect(harness.state.activeIntent?.id, intent.id);
    final shownAddress = harness.state.arrReceivingAddress;
    expect(shownAddress, 'reviewed-receiving-address');
    await harness.vm.confirmSwap();
    expect(engine.acceptedReceivingAddress, shownAddress);
    expect(engine.executeCalls, 1);
  });

  test('cancellation failure keeps the durable intent instead of returning to compose', () async {
    final engine = _ControlledOrchestrator()
      ..cancelResult = Completer<SwapIntent>();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    final intent = _intent(status: SwapIntentStatus.prepared);
    engine.saved = intent;
    harness.vm.resumeIntent(intent);
    await _until(() => harness.state.activeIntent?.id == intent.id);
    final cancellation = harness.vm.cancelSwap();
    expect(harness.state.activeIntent?.id, intent.id);
    engine.cancelResult!.completeError(
      StateError('Matching already started. Check recovery.'),
    );
    await cancellation;
    expect(harness.state.activeIntent?.id, intent.id);
    expect(harness.state.step, SwapUiStep.error);
    expect(harness.state.executionError, isNotEmpty);
  });

  test('Max treats funded swap balance as an all-in budget including service and miner fees', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setFundingSource(SwapFundingSource.swapBalance);
    await harness.vm.usePayBalancePortion(100);
    final quote = harness.state.quote!;
    expect(quote.plan.marketPayAmount, lessThan(Decimal.one));
    expect(
      await engine.fundingRequirement(quote),
      lessThanOrEqualTo(Decimal.one),
    );
    expect(
      Decimal.one - await engine.fundingRequirement(quote),
      lessThan(Decimal.parse('0.00000002')),
    );
    expect(quote.plan.feeAssessment!.appFee.amount, greaterThan(Decimal.zero));
    expect(
      quote.plan.feeAssessment!.networkFeeFor(SwapAsset.ltc),
      Decimal.parse('0.00003'),
    );
    expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
  });
}

SwapQuote _quote(Decimal principal, {String id = 'quote'}) {
  final fees = const SwapFeePolicy().assessExecuted(
    payAsset: SwapAsset.ltc,
    executedPayAmount: principal,
    protocolFee: SwapFeeAmount(
      asset: SwapAsset.ltc,
      amount: (principal * Decimal.parse('0.0013')).floor(scale: 8),
      kind: SwapFeeKind.protocol,
    ),
    networkFees: [
      SwapFeeAmount(asset: SwapAsset.ltc, amount: Decimal.parse('0.00003')),
    ],
  );
  return SwapQuote(
    id: id,
    walletId: 'wallet-a',
    side: SwapSide.buyArrr,
    baseAsset: SwapAsset.arrr,
    relAsset: SwapAsset.ltc,
    requestedLtcAmount: principal,
    fees: SwapFeeBreakdown(assessment: fees),
    createdAt: DateTime.now().toUtc(),
    plan: SwapPlan(
      side: SwapSide.buyArrr,
      referencePriceLtcPerArrr: Decimal.parse('0.01'),
      marketArrrAmount: principal * Decimal.fromInt(100),
      marketLtcAmount: principal,
      remainderLtcAmount: Decimal.zero,
      remainderArrrAmount: Decimal.zero,
      slippageCap: Decimal.parse('0.05'),
      realizedSlippage: Decimal.zero,
      fills: const [],
      appFeeArrrAmount: Decimal.zero,
      feeAssessment: fees,
    ),
  );
}

SwapIntent _intent({
  SwapIntentStatus status = SwapIntentStatus.waitingForDeposit,
}) {
  final quote = _quote(Decimal.parse('0.5'));
  return SwapIntent(
    id: 'intent',
    walletId: 'wallet-a',
    side: SwapSide.buyArrr,
    status: status,
    createdAt: DateTime.now().toUtc(),
    updatedAt: DateTime.now().toUtc(),
    plan: quote.plan,
    acceptedQuote: quote,
    ltcDepositAddress: 'swap-deposit-address',
    arrReceivingAddress: 'reviewed-receiving-address',
  );
}

class _Harness {
  _Harness(this.engine) {
    container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(_Wallet.new),
        swapInterfacePreferenceProvider.overrideWith(_Interface.new),
        kdfSwapWarmupServiceProvider.overrideWith((ref) => _Warmup()),
        swapOrchestratorProvider.overrideWith((ref) => engine),
      ],
    );
    subscription = container.listen(
      swapViewModelProvider,
      (_, _) {},
      fireImmediately: true,
    );
  }
  final _ControlledOrchestrator engine;
  late final ProviderContainer container;
  late final ProviderSubscription<SwapViewModelState> subscription;
  _Wallet get wallet =>
      container.read(activeWalletProvider.notifier) as _Wallet;
  SwapViewModel get vm => container.read(swapViewModelProvider.notifier);
  SwapViewModelState get state => container.read(swapViewModelProvider);
  Future<void> ready() => _until(() => state.fundingLtcBalance != null);
  void dispose() {
    subscription.close();
    container.dispose();
  }
}

class _Wallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => 'wallet-a';
  WalletId? get walletId => state;
  set walletId(String id) => state = id;
}

class _Interface extends SwapInterfacePreferenceNotifier {
  @override
  SwapInterfacePreference build() => SwapInterfacePreference.simple;
}

class _Warmup extends KdfSwapWarmupService {
  _Warmup() : super(engine: KdfSwapEngine());
  @override
  Future<void> warm(String walletId, {SwapPair? pair}) async {}
}

class _ControlledOrchestrator extends SwapOrchestrator {
  _ControlledOrchestrator()
    : super(
        service: AtomicSwapService(
          engine: KdfSwapEngine(),
          intentStore: InMemorySwapIntentStore(),
        ),
      );
  final balanceCalls = <String>[];
  Completer<Decimal>? blockedBalance;
  bool deferQuotes = false;
  final quotes = <Completer<SwapQuote>>[];
  Completer<SwapIntent>? cancelResult;
  SwapIntent? saved;
  int executeCalls = 0;
  int refreshCalls = 0;
  String? acceptedReceivingAddress;
  @override
  Future<List<SwapIntent>> resumeIncomplete(String walletId) async => [];
  @override
  Future<List<SwapIntent>> loadHistory(String walletId) async => [];
  @override
  Future<Decimal> currentFundingBalance(
    String walletId, {
    required SwapAsset asset,
  }) async {
    balanceCalls.add('$walletId/${asset.ticker}');
    if (walletId == 'wallet-a' &&
        asset == SwapAsset.arrr &&
        blockedBalance != null) {
      return blockedBalance!.future;
    }
    return Decimal.fromInt(walletId == 'wallet-b' ? 2 : 1);
  }

  @override
  Future<Decimal> currentRelDepositBalance(
    String walletId, {
    SwapPair pair = SwapPair.arrrLtc,
  }) async => Decimal.one;
  @override
  Future<SwapQuote> quoteBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
  }) async {
    if (deferQuotes) {
      final pending = Completer<SwapQuote>();
      quotes.add(pending);
      return pending.future;
    }
    return _quote(ltcAmount);
  }

  @override
  Future<Decimal> fundingRequirement(SwapQuote quote) async =>
      quote.plan.requestedPayAmount;
  @override
  Future<SwapQuote> refreshIntentQuote(SwapIntent intent) async {
    refreshCalls += 1;
    return _quote(intent.plan.marketPayAmount, id: 'funded-review');
  }

  @override
  Future<SwapIntent> acceptQuote({
    required SwapQuote quote,
    String? destination,
    String? receivingAddress,
    required String source,
    SwapIntent? existing,
    Decimal? fundingFeeLimit,
  }) async {
    acceptedReceivingAddress = receivingAddress;
    return saved = (existing ?? _intent()).copyWith(
      plan: quote.plan,
      acceptedQuote: quote,
    );
  }

  @override
  Future<void> executeBuyFlow({
    required SwapIntent intent,
    required Decimal requiredLtc,
    SwapProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    executeCalls += 1;
    saved = intent.copyWith(status: SwapIntentStatus.completed);
  }

  @override
  Future<SwapIntent> reload(SwapIntent intent) async => saved ?? intent;
  @override
  Future<SwapIntent> cancelIntent(SwapIntent intent) =>
      cancelResult?.future ??
      Future.value(intent.copyWith(status: SwapIntentStatus.cancelled));
}

class _DepthOrchestrator extends _ControlledOrchestrator {
  @override
  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) async => (
    asks: const <SwapOrderbookLevel>[],
    bids: [
      for (final price in ['0.000000001', '0.002500001'])
        SwapOrderbookLevel(
          priceLtcPerArrr: Decimal.parse(price),
          arrrAmount: Decimal.one,
        ),
    ],
  );
}

Future<void> _until(bool Function() ready) async {
  final timeout = DateTime.now().add(const Duration(seconds: 5));
  while (!ready()) {
    if (DateTime.now().isAfter(timeout)) {
      throw TestFailure('Timed out waiting for controlled swap state.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
