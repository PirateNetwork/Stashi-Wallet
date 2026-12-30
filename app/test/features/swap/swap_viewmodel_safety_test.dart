import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' show Balance;
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_order_progress.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';
import 'package:pirate_wallet/core/swaps/swap_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_quote_engine.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:test/test.dart';

void main() {
  test(
    'review refresh requires confirmation of the quote shown on screen',
    () async {
      final engine = _ControlledOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.updatePayAmount('0.5');
      await _until(() => harness.state.quote != null);
      await harness.vm.goToReview();
      final shown = harness.state.quote!;
      final address = harness.state.arrReceivingAddress;

      engine.reviewRefresh = Completer<SwapQuote>();
      final first = harness.vm.refreshReviewQuote(shown);
      expect(harness.state.isQuoting, isTrue);
      await harness.vm.confirmReviewedQuote(shown);
      expect(engine.acceptCalls, 0);
      engine.reviewRefresh!.completeError(
        StateError('Fee preview unavailable'),
      );
      await first;
      expect(
        harness.state.reviewRefreshError,
        contains('Fee preview unavailable'),
      );
      await harness.vm.confirmReviewedQuote(shown);
      expect(engine.acceptCalls, 0);

      engine.reviewRefresh = Completer<SwapQuote>();
      final retry = harness.vm.refreshReviewQuote(shown);
      final updated = _quote(
        shown.plan.marketPayAmount,
        id: 'updated-review',
        arrrAmount: Decimal.fromInt(49),
      );
      engine.reviewRefresh!.complete(updated);
      await retry;
      expect(engine.reviewRefreshAddress, address);
      expect(harness.state.arrReceivingAddress, address);
      expect(harness.state.quoteExpiresAt, updated.expiresAt);
      expect(harness.state.reviewRefreshError, isNull);
      expect(harness.state.updatedReviewFields, {
        SwapReviewField.receive,
        SwapReviewField.rate,
        SwapReviewField.minimum,
      });
      await harness.vm.confirmReviewedQuote(shown);
      expect(engine.acceptCalls, 0);
      await harness.vm.confirmReviewedQuote(updated);
      expect(engine.acceptCalls, 1);
    },
  );

  test(
    'a changing market cannot silently lower the requested credit',
    () async {
      final engine = _ControlledOrchestrator()
        ..asks = [
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.01'),
            arrrAmount: Decimal.fromInt(100),
          ),
        ]
        ..deferQuotes = true;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.updateReceiveAmount('10');
      for (var i = 0; i < 4; i++) {
        await _until(() => engine.quotes.length > i);
        engine.quotes[i].complete(
          _quote(Decimal.parse('0.1'), arrrAmount: Decimal.fromInt(9)),
        );
      }
      await _until(() => harness.state.quoteError != null);
      expect(harness.state.receiveAmountText, '10');
      expect(harness.state.payAmountText, isEmpty);
      expect(harness.state.quote, isNull);
    },
  );

  test('a partial refresh cannot replace the reviewed payment', () async {
    final engine = _ControlledOrchestrator()
      ..balanceOverride = Decimal.fromInt(20);
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.updatePayAmount('10');
    await _until(() => harness.state.quote != null);
    await harness.vm.goToReview();
    final shown = harness.state.quote!;
    engine.reviewRefresh = Completer<SwapQuote>();
    final refresh = harness.vm.refreshReviewQuote(shown);
    engine.reviewRefresh!.complete(
      _quote(
        Decimal.parse('9.5'),
        remainderLtc: Decimal.parse('0.5'),
        fullAmountLimitPercent: Decimal.fromInt(2),
      ),
    );
    await refresh;
    expect(harness.state.reviewRefreshError, contains('2.0%'));
    await harness.vm.confirmReviewedQuote(shown);
    expect(engine.acceptCalls, 0);
    harness.vm.backToCompose();
    expect(harness.state.quote, isNull);
    expect(harness.state.payAmountText, '10');
    await _until(() => harness.state.quote != null);
    expect(harness.state.quote!.plan.marketPayAmount, Decimal.fromInt(10));
  });

  test('going back retires a pending review refresh', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.updatePayAmount('0.5');
    await _until(() => harness.state.quote != null);
    await harness.vm.goToReview();
    final shown = harness.state.quote!;
    engine.reviewRefresh = Completer<SwapQuote>();
    final requesting = harness.vm.refreshReviewQuote(shown);
    harness.vm.backToCompose();
    expect(engine.isReviewRefreshCurrent!(), isFalse);
    engine.reviewRefresh!.complete(_quote(Decimal.one, id: 'late'));
    await requesting;
    expect(harness.state.step, SwapUiStep.compose);
    expect(harness.state.quote, same(shown));
    expect(harness.state.isQuoting, isFalse);
  });

  test('first refresh shows warm data while requesting live values', () async {
    final funding = Completer<Decimal>();
    final engine = _DepthOrchestrator()..blockedBalance = funding;
    final warmup = _Warmup();
    final timestamp = DateTime.now().toUtc();
    warmup.balanceSnapshot = Decimal.fromInt(12);
    warmup.bookSnapshot = (
      book: KdfOrderbook(
        asks: [],
        bids: [
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.002'),
            arrrAmount: Decimal.one,
          ),
        ],
      ),
      updatedAt: timestamp,
    );
    final harness = _Harness(engine, warmup: warmup);
    addTearDown(harness.dispose);

    await _until(() => engine.balanceCalls.contains('wallet-a/ARRR'));
    expect(harness.state.fundingArrrBalance, Decimal.fromInt(12));
    final bookRefresh = harness.vm.refreshOrderbook();
    expect(harness.state.orderbookUpdatedAt, timestamp);
    expect(harness.state.orderbookBids, hasLength(1));

    funding.complete(Decimal.fromInt(10));
    await bookRefresh;
    await harness.ready();
    expect(harness.state.fundingArrrBalance, Decimal.fromInt(10));
    expect(harness.state.orderbookBids, hasLength(2));
  });

  test('public market refresh does not wait for coin activation', () async {
    final warmup = _Warmup(rejectPairActivation: true);
    final harness = _Harness(_DepthOrchestrator(), warmup: warmup);
    addTearDown(harness.dispose);
    await harness.ready();
    await harness.vm.refreshOrderbook();
    expect(harness.state.orderbookError, isNull);
    expect(harness.state.orderbookBids, hasLength(2));
    expect(harness.state.orderbookUpdatedAt, isNotNull);
    expect(warmup.requestedPairs, everyElement(isNull));
  });

  test(
    'failed refresh retains its snapshot but cannot prefill an order',
    () async {
      final engine = _DepthOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      await harness.vm.refreshOrderbook();
      final snapshotTime = harness.state.orderbookUpdatedAt;
      engine.marketUnavailable = true;
      await harness.vm.refreshOrderbook();
      expect(harness.state.orderbookUpdatedAt, snapshotTime);
      expect(harness.state.orderbookBids, hasLength(2));
      expect(harness.state.orderbookError, isNotNull);
      harness.vm.selectOrderbookLevel((
        priceRelPerArrr: Decimal.parse('0.002500001'),
        cumulativeArrr: Decimal.one,
        cumulativeRel: Decimal.parse('0.002500001'),
      ));
      expect(harness.state.limitPriceText, isEmpty);
      engine.marketUnavailable = false;
      await harness.vm.refreshOrderbook();
      expect(harness.state.orderbookError, isNull);
      harness.vm.selectOrderbookLevel((
        priceRelPerArrr: Decimal.parse('0.002500001'),
        cumulativeArrr: Decimal.one,
        cumulativeRel: Decimal.parse('0.002500001'),
      ));
      expect(harness.state.limitPriceText, '0.002500001');
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'row selection fills cumulative depth in the current pay currency',
    () async {
      final engine = _DepthOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setTradeMode(true);
      await _until(() => harness.state.orderbookUpdatedAt != null);
      harness.vm.updatePayAmount('0.25');
      final side = harness.state.side;
      final level = (
        priceRelPerArrr: Decimal.parse('0.0041381'),
        cumulativeArrr: Decimal.parse('263.13473498'),
        cumulativeRel: Decimal.parse('1.1174008912553588590603'),
      );
      harness.vm.selectOrderbookLevel(level);
      expect(harness.state.limitPriceText, '0.0041381');
      expect(harness.state.payAmountText, '1.11740089');
      expect(harness.state.amountInputMode, SwapAmountInputMode.pay);
      expect(harness.state.side, side);
      harness.vm.setSide(SwapSide.sellArrr);
      harness.vm.selectOrderbookLevel(level);
      expect(harness.state.payAmountText, '263.13473498');
      expect(harness.state.side, SwapSide.sellArrr);
      expect(engine.acceptedReceivingAddress, isNull);
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'switching sides clears an unfinished quote and accepts a new one',
    () async {
      final engine = _ControlledOrchestrator()..deferQuotes = true;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setSide(SwapSide.sellArrr);
      harness.vm.updatePayAmount('138.51034469');
      await _until(() => engine.quotes.length == 1);
      expect(harness.state.isQuoting, isTrue);
      harness.vm.setSide(SwapSide.buyArrr);
      expect(harness.state.isQuoting, isFalse);
      expect(harness.state.payAmountText, isEmpty);
      expect(engine.quoteMayContinue.single!(), isFalse);
      engine.quotes.first.complete(
        _quote(Decimal.one, side: SwapSide.sellArrr),
      );
      harness.vm.updatePayAmount('0.5');
      await _until(() => engine.quotes.length == 2);
      engine.quotes.last.complete(
        _quote(Decimal.parse('0.5'), id: 'fresh-buy'),
      );
      await _until(() => harness.state.quote?.id == 'fresh-buy');
      expect(harness.state.isQuoting, isFalse);
      expect(harness.state.quote!.plan.feeAssessment, isNotNull);
    },
  );

  test('quote timeout allows retry while excluding the late result', () async {
    final engine = _ControlledOrchestrator()..deferQuotes = true;
    final harness = _Harness(
      engine,
      quoteTimeout: const Duration(milliseconds: 120),
    );
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.updatePayAmount('0.5');
    await _until(() => engine.quotes.isNotEmpty);
    await _until(() => harness.state.quoteError != null);
    expect(harness.state.isQuoting, isFalse);
    expect(harness.state.quote, isNull);
    expect(harness.state.quoteError, 'Quote timed out. Try again.');
    expect(engine.quoteMayContinue.single!(), isFalse);
    final retry = harness.vm.retryQuote();
    await _until(() => engine.quotes.length == 2);
    engine.quotes.last.complete(_quote(Decimal.parse('0.5'), id: 'retry'));
    await retry;
    engine.quotes.first.complete(_quote(Decimal.one, id: 'timed-out'));
    await Future<void>.delayed(Duration.zero);
    expect(harness.state.quote?.id, 'retry');
    expect(harness.state.quoteError, isNull);
    expect(harness.state.isQuoting, isFalse);
  });

  test(
    'returning users start with their available pay-asset swap balance',
    () async {
      final engine = _ControlledOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
      expect(engine.acceptCalls, 0);
      expect(engine.executeCalls, 0);

      harness.vm.setSide(SwapSide.sellArrr);
      expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
      harness.vm.setPair(SwapPair.arrrVarrr);
      harness.vm.setSide(SwapSide.buyArrr);
      expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'an explicit Another wallet choice survives late balance discovery',
    () async {
      final engine = _ControlledOrchestrator()
        ..blockedBalance = Completer<Decimal>();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await _until(() => engine.balanceCalls.contains('wallet-a/ARRR'));
      // Choosing the initial default is still an explicit user decision.
      harness.vm.setFundingSource(SwapFundingSource.externalDeposit);
      engine.blockedBalance!.complete(Decimal.one);
      await harness.ready();
      expect(harness.state.fundingLtcBalance, Decimal.one);
      expect(harness.state.fundingSource, SwapFundingSource.externalDeposit);
      await harness.vm.refreshFundingBalances();
      expect(harness.state.fundingSource, SwapFundingSource.externalDeposit);
    },
  );

  test(
    'a late balance refresh cannot replace the source of a reviewed quote',
    () async {
      final engine = _ControlledOrchestrator()..balanceOverride = Decimal.zero;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
      harness.vm.setFundingSource(SwapFundingSource.externalDeposit);
      harness.vm.updatePayAmount('0.5');
      await _until(() => harness.state.quote != null);
      await harness.vm.goToReview();
      expect(harness.state.step, SwapUiStep.review);
      final reviewedId = harness.state.quote!.id;
      engine.balanceOverride = Decimal.one;
      engine.blockedBalance = Completer<Decimal>();
      final refresh = harness.vm.refreshFundingBalances();
      await _until(() => harness.state.isLoadingFundingBalance);
      engine.blockedBalance!.complete(Decimal.one);
      await refresh;
      expect(harness.state.fundingLtcBalance, Decimal.one);
      expect(harness.state.fundingSource, SwapFundingSource.externalDeposit);
      expect(harness.state.step, SwapUiStep.review);
      expect(harness.state.quote!.id, reviewedId);
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'the displayed single market order reloads new fill observations',
    () async {
      final engine = _ControlledOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      final intent = _intent(status: SwapIntentStatus.settling)
          .copyWith(marketSwapUuid: 'market-order');
      engine.saved = intent;
      harness.vm.resumeIntent(intent);
      await _until(() => harness.state.activeIntent?.id == intent.id);
      expect(intent.plan.executionLegs, isEmpty);

      final now = intent.updatedAt.add(const Duration(seconds: 1));
      const progress = SwapFillProgress(SwapFillStage.preparing);
      engine.saved = intent.copyWith(
        updatedAt: now,
        journal: {
          SwapOrderProgress.standaloneFillKey: {
            'progress': progress.toJournal(),
            'progressHistory': [
              SwapFillUpdate(progress.stage, now).toJournal(),
            ],
          },
        },
      );
      await harness.vm.refreshActiveOrder();
      expect(
        SwapOrderProgress.fromIntent(harness.state.activeIntent!)
            .fills
            .single
            .stage,
        SwapFillStage.preparing,
      );
    },
  );

  test(
    'checking recovery shows progress and reopens the same order once',
    () async {
      final engine = _RecoveryOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      final intent = _intent(status: SwapIntentStatus.recoveryRequired)
          .copyWith(marketSwapUuid: 'saved-order');
      engine.saved = intent;
      harness.vm.resumeIntent(intent);
      await _until(() => engine.reconciliations.length == 1);
      await Future<void>.delayed(Duration.zero);
      expect(harness.state.step, SwapUiStep.error);

      final result = engine.recoveryResult = Completer<SwapIntent>();
      harness.vm.retryAfterError();
      harness.vm.retryAfterError();
      expect(harness.state.isCheckingRecovery, isTrue);
      expect(engine.reconciliations, [intent.id, intent.id]);

      result.complete(intent);
      await _until(() => !harness.state.isCheckingRecovery);
      expect(harness.state.step, SwapUiStep.error);
      expect(
        harness.state.progressMessage,
        contains('Recovery check complete. The status is unchanged.'),
      );

      final nextResult = engine.recoveryResult = Completer<SwapIntent>();
      harness.vm.retryAfterError();
      engine.saved = intent.copyWith(status: SwapIntentStatus.completed);
      nextResult.complete(engine.saved!);
      await _until(() => harness.state.step == SwapUiStep.complete);
      expect(harness.state.isCheckingRecovery, isFalse);
      expect(harness.state.activeIntent?.id, intent.id);
      expect(engine.executeCalls, 0);
    },
  );

  test('a displayed order refreshes its explanation even when the status stays the same', () async {
    final engine = _RecoveryOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    final intent = _intent(status: SwapIntentStatus.recoveryRequired).copyWith(
      marketSwapUuid: 'saved-order',
      lastError: 'Checking the existing order.',
    );
    engine.saved = intent;
    harness.vm.resumeIntent(intent);
    await _until(() => engine.reconciliations.length == 1);
    await Future<void>.delayed(Duration.zero);
    expect(harness.state.progressMessage, intent.lastError);

    engine.saved = intent.copyWith(
      updatedAt: intent.updatedAt.add(const Duration(seconds: 1)),
      lastError: 'The receiving transaction is awaiting confirmation.',
    );
    await harness.vm.refreshActiveOrder();
    expect(harness.state.step, SwapUiStep.error);
    expect(harness.state.progressMessage, engine.saved!.lastError);
  });

  test('late funding response from another wallet cannot populate current balances', () async {
    final engine = _ControlledOrchestrator()
      ..blockedBalance = Completer<Decimal>();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await _until(() => engine.balanceCalls.contains('wallet-a/ARRR'));
    harness.wallet.walletId = 'wallet-b';
    await harness.ready();
    engine.blockedBalance!.complete(Decimal.fromInt(77));
    await Future<void>.delayed(Duration.zero);
    expect(harness.state.fundingArrrBalance, Decimal.fromInt(2));
    expect(harness.state.fundingLtcBalance, Decimal.fromInt(2));
    expect(harness.state.fundingVarrrBalance, Decimal.fromInt(2));
  });

  test(
    'settlement refreshes both trading coins while another coin is pending',
    () async {
      final engine = _ControlledOrchestrator()
        ..balanceOverride = Decimal.parse('351.2516');
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      expect(harness.state.fundingArrrBalance, Decimal.parse('351.2516'));

      engine.saved = _intent(status: SwapIntentStatus.settling);
      await harness.vm.refreshOrders();
      expect(harness.state.step, SwapUiStep.compose);
      final otherCoin = Completer<Decimal>();
      engine.blockedVarrrBalance = otherCoin;
      engine.balanceCalls.clear();
      final fullRefresh = harness.vm.refreshFundingBalances();
      await _until(() => engine.balanceCalls.length == 3);

      engine.balanceOverride = Decimal.parse('100.125');
      await harness.vm.refreshActiveOrder();
      await _until(
        () => harness.state.fundingLtcBalance == Decimal.parse('100.125'),
      );
      expect(harness.state.fundingArrrBalance, Decimal.parse('100.125'));
      expect(harness.state.isLoadingFundingBalance, isTrue);
      expect(
        engine.balanceCalls.where((call) => call == 'wallet-a/vARRR'),
        hasLength(1),
      );

      otherCoin.completeError(StateError('vARRR is unavailable'));
      await fullRefresh;
      expect(harness.state.fundingVarrrBalance, isNull);
      expect(harness.state.unavailableFundingAssets, {SwapAsset.varrr});
      expect(harness.state.fundingArrrBalance, Decimal.parse('100.125'));

      final retryBalance = Completer<Decimal>();
      engine.blockedVarrrBalance = retryBalance;
      final retry = harness.vm.refreshFundingBalances(clearMessages: false);
      expect(harness.state.isLoadingFundingBalance, isTrue);
      expect(harness.state.fundingVarrrBalance, isNull);
      expect(harness.state.unavailableFundingAssets, isEmpty);
      retryBalance.complete(Decimal.parse('100.125'));
      await retry;
      expect(harness.state.unavailableFundingAssets, isEmpty);
      expect(harness.state.fundingVarrrBalance, Decimal.parse('100.125'));
    },
  );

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

  test('external funding only prepares a request even when balance and fee quote are ready', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setFundingSource(SwapFundingSource.externalDeposit);
    harness.vm.updatePayAmount('0.5');
    await _until(() => harness.state.quote != null);
    expect(harness.state.quote!.plan.hasCurrentFeeAssessment, isTrue);
    await harness.vm.prepareExternalFunding();
    await _until(() => harness.state.step == SwapUiStep.review);
    expect(engine.acceptCalls, 1);
    expect(engine.acceptedSource, SwapFundingSource.externalDeposit.name);
    expect(engine.acceptedReceivingAddress, 'current-wallet-receiving-address');
    expect(engine.refreshCalls, 1);
    expect(engine.executeCalls, 0);
    expect(harness.state.activeIntent, isNotNull);
    // Confirmed funds produce a new review, not permission to execute.
    await harness.vm.confirmSwap();
    expect(engine.executeCalls, 1);
  });

  test('external funding waits for the original wallet address and remains single flight', () async {
    final engine = _ControlledOrchestrator()..depositBalance = Decimal.zero;
    final address = Completer<String?>();
    final harness = _Harness(engine, receivingAddress: address.future);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setFundingSource(SwapFundingSource.externalDeposit);
    harness.vm.updatePayAmount('0.5');
    await _until(() => harness.state.quote != null);
    final first = harness.vm.prepareExternalFunding();
    await harness.vm.prepareExternalFunding();
    expect(engine.acceptCalls, 0);
    address.complete('bound-address');
    await first;
    expect(engine.acceptCalls, 1);
    expect(engine.acceptedReceivingAddress, 'bound-address');
    expect(harness.state.step, SwapUiStep.deposit);
    expect(engine.executeCalls, 0);
  });

  test('a wallet switch while resolving funding address cannot prepare the previous wallet', () async {
    final engine = _ControlledOrchestrator();
    final address = Completer<String?>();
    final harness = _Harness(engine, receivingAddress: address.future);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setFundingSource(SwapFundingSource.externalDeposit);
    harness.vm.updatePayAmount('0.5');
    await _until(() => harness.state.quote != null);
    final funding = harness.vm.prepareExternalFunding();
    harness.wallet.walletId = 'wallet-b';
    address.complete('previous-wallet-address');
    await funding;
    expect(engine.acceptCalls, 0);
    expect(engine.executeCalls, 0);
    expect(harness.state.activeIntent, isNull);
  });

  test('viewing a prepared order only edits it on explicit resume', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    final intent = _intent(status: SwapIntentStatus.prepared);
    engine.saved = intent;
    harness.vm.resumeIntent(intent);
    expect(harness.state.step, SwapUiStep.executing);
    expect(harness.state.isExecuting, isFalse);
    expect(harness.state.progress, isNull);
    harness.vm.editPreparedIntent();
    expect(harness.state.step, SwapUiStep.compose);
    expect(harness.state.activeIntent?.id, intent.id);
    expect(harness.state.quote, isNull);
    final uncertain = intent.copyWith(journal: {'orderDispatch': 'pending'});
    engine.saved = uncertain;
    harness.vm.resumeIntent(uncertain);
    harness.vm.editPreparedIntent();
    expect(harness.state.step, SwapUiStep.executing);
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

  test('cancelling unfilled work keeps started settlement visible and single flight', () async {
    final engine = _ControlledOrchestrator()
      ..cancelResult = Completer<SwapIntent>();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    final intent = _intent().copyWith(
      status: SwapIntentStatus.limitOrderPlaced,
    );
    harness.vm.resumeIntent(intent);
    final cancellation = harness.vm.cancelUnfilledOrders();
    expect(harness.state.isCancelling, isTrue);
    await harness.vm.cancelUnfilledOrders();
    engine.cancelResult!.complete(
      intent.copyWith(
        status: SwapIntentStatus.settling,
        journal: {'executionCancelled': true},
      ),
    );
    await cancellation;
    expect(harness.state.activeIntent?.id, intent.id);
    expect(harness.state.step, SwapUiStep.executing);
    expect(harness.state.isCancelling, isFalse);
    expect(engine.executeCalls, 0);
  });

  test(
    'back during matching leaves the saved order running and reopenable',
    () async {
      final engine = _ControlledOrchestrator()
        ..executionBarrier = Completer<void>();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.updatePayAmount('0.5');
      await _until(() => harness.state.quote != null);
      await harness.vm.goToReview();
      expect(harness.state.step, SwapUiStep.review);
      final execution = harness.vm.confirmSwap();
      await _until(() => engine.executeCalls == 1);
      expect(harness.state.step, SwapUiStep.executing);
      expect(harness.state.isExecuting, isTrue);

      harness.vm.backToCompose();
      expect(harness.state.step, SwapUiStep.compose);
      expect(harness.state.activeIntent, isNull);
      engine.executionOutcome = SwapIntentStatus.limitOrderPlaced;
      engine.executionBarrier!.complete();
      await execution;
      await harness.vm.refreshOrders();
      expect(harness.state.step, SwapUiStep.compose);
      expect(harness.state.isExecuting, isFalse);
      final open = harness.state.incompleteIntents.single;
      expect(open.status, SwapIntentStatus.limitOrderPlaced);
      expect(harness.state.history.single.status, open.status);

      harness.vm.resumeIntent(open);
      expect(harness.state.step, SwapUiStep.executing);
      expect(harness.state.activeIntent, open);
      expect(harness.state.progressMessage, contains('No fills recorded yet'));

      engine.saved = open.copyWith(
        status: SwapIntentStatus.completed,
        updatedAt: open.updatedAt.add(const Duration(seconds: 1)),
        actualPayAmount: Decimal.parse('0.5'),
        actualReceiveAmount: Decimal.parse('10'),
      );
      await harness.vm.refreshOrders();
      expect(harness.state.step, SwapUiStep.complete);
      expect(
        harness.state.activeIntent?.actualReceiveAmount,
        Decimal.fromInt(10),
      );
      expect(harness.state.history.single.status, SwapIntentStatus.completed);
      expect(harness.state.incompleteIntents, isEmpty);
      expect(engine.executeCalls, 1);
    },
  );

  test('empty balances still default to the swap balance without starting a transfer', () async {
    final engine = _ControlledOrchestrator()..balanceOverride = Decimal.zero;
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
    harness.vm.setSide(SwapSide.sellArrr);
    expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
    expect(engine.acceptCalls, 0);
    expect(engine.executeCalls, 0);
  });

  test(
    'a fresh book seeds limit price once and manual edits survive updates',
    () async {
      final engine = _DepthOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setTradeMode(true);
      await _until(() => harness.state.orderbookUpdatedAt != null);
      harness.vm.setAdvancedOrderType(SwapAdvancedOrderType.limit);
      expect(harness.state.limitPriceText, '0.0025');
      harness.vm.updateLimitPrice('0.0043');
      await harness.vm.refreshOrderbook();
      expect(harness.state.limitPriceText, '0.0043');
      harness.vm.updateLimitPrice('');
      await harness.vm.usePayBalancePortion(25);
      expect(harness.state.limitPriceText, isEmpty);
      expect(harness.state.limitPriceError, 'Enter a limit price first.');
      expect(harness.state.quoteError, isNull);
      expect(engine.limitPrices, isEmpty);
    },
  );

  test('limit balance portions include taker costs and keep principal separate from fees', () async {
    final engine = _DepthOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setTradeMode(true);
    await _until(() => harness.state.orderbookUpdatedAt != null);
    harness.vm.setAdvancedOrderType(SwapAdvancedOrderType.limit);
    await harness.vm.usePayBalancePortion(25);
    final quote = harness.state.quote!;
    expect(harness.state.quoteError, isNull);
    expect(engine.limitPrices, everyElement(Decimal.parse('0.0025')));
    expect(quote.plan.feeAssessment!.isMaker, isFalse);
    expect(
      quote.plan.requestedPayAmount,
      lessThanOrEqualTo(Decimal.parse('0.25')),
    );
    expect(
      Decimal.parse(harness.state.payAmountText),
      quote.plan.feeAssessment!.executedPayAmount,
    );
  });

  test('default receiving address never overwrites a custom address after async loading', () async {
    final engine = _ControlledOrchestrator()
      ..blockedAddress = Completer<String>();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setSide(SwapSide.sellArrr);
    harness.vm.setUseSwapReceivingAddress(useDefault: false);
    harness.vm.updateLtcPayoutAddress('custom-address');
    engine.blockedAddress!.complete('LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3');
    await Future<void>.delayed(Duration.zero);
    expect(harness.state.ltcPayoutAddress, 'custom-address');
    expect(harness.state.useSwapReceivingAddress, isFalse);
    harness.vm.setUseSwapReceivingAddress(useDefault: true);
    await _until(() => harness.state.ltcPayoutAddress.isNotEmpty);
    expect(harness.state.useSwapReceivingAddress, isTrue);
    expect(
      harness.state.ltcPayoutAddress,
      'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3',
    );
    harness.vm.setPair(SwapPair.arrrVarrr);
    expect(harness.state.useSwapReceivingAddress, isTrue);
    expect(harness.state.ltcPayoutAddress, isEmpty);
  });

  test('changing delivery keeps presentation but blocks confirmation until fresh fees arrive', () async {
    final engine = _ControlledOrchestrator();
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setSide(SwapSide.sellArrr);
    harness.vm.updatePayAmount('0.5');
    await _until(() => harness.state.quote != null && !harness.state.isQuoting);
    final previous = harness.state.quote;
    engine.deferQuotes = true;
    harness.vm.setUseSwapReceivingAddress(useDefault: false);
    expect(harness.state.quote, same(previous));
    expect(harness.state.isQuoting, isTrue);
    expect(harness.state.payAmountText, '0.5');
    await harness.vm.confirmSwap();
    expect(engine.acceptCalls, 0);
    await _until(() => engine.quotes.isNotEmpty);
    expect(harness.state.quote, same(previous));
    engine.quotes.single.complete(
      _quote(
        Decimal.parse('0.5'),
        side: SwapSide.sellArrr,
        id: 'delivery-refresh',
      ),
    );
    await _until(() => !harness.state.isQuoting);
    expect(harness.state.quote!.id, 'delivery-refresh');
  });

  for (final trade in [false, true]) {
    test(
      '${trade ? 'Trade' : 'Swap'} Max supersedes an unaffordable sell quote',
      () async {
        final engine = _ControlledOrchestrator()
          ..balanceOverride = Decimal.one
          ..deferQuotes = true;
        final harness = _Harness(engine);
        addTearDown(harness.dispose);
        await harness.ready();
        harness.vm.setTradeMode(trade);
        harness.vm.setSide(SwapSide.sellArrr);
        harness.vm.updatePayAmount('1');

        expect(harness.state.payAmountText, '1');
        expect(harness.state.swapBalanceShortfall, SwapBalanceShortfall.fees);
        expect(harness.state.isMaxApplied, isFalse);
        await _until(() => engine.quotes.isNotEmpty);
        engine.deferQuotes = false;
        await harness.vm.usePayBalancePortion(100);
        engine.quotes.single.complete(
          _quote(Decimal.one, side: SwapSide.sellArrr),
        );
        await Future<void>.delayed(Duration.zero);

        expect(harness.state.step, SwapUiStep.compose);
        expect(harness.state.swapBalanceShortfall, isNull);
        expect(harness.state.isMaxApplied, isTrue);
        expect(
          Decimal.parse(harness.state.payAmountText),
          lessThan(Decimal.one),
        );
        expect(
          await engine.fundingRequirement(harness.state.quote!),
          lessThanOrEqualTo(Decimal.one),
        );
        expect(engine.executeCalls, 0);

        engine.balanceOverride = Decimal.fromInt(2);
        await harness.vm.refreshFundingBalances();
        expect(harness.state.isMaxApplied, isFalse);
        harness.vm.updatePayAmount('3');
        expect(harness.state.swapBalanceShortfall, SwapBalanceShortfall.amount);
      },
    );
  }

  test(
    'Trade keeps the typed amount when the balance changes during Max',
    () async {
      final engine = _ControlledOrchestrator()
        ..balanceOverride = Decimal.one
        ..deferQuotes = true;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setTradeMode(true);
      harness.vm.setSide(SwapSide.sellArrr);
      harness.vm.updatePayAmount('1');

      final applyingMax = harness.vm.usePayBalancePortion(100);
      await _until(() => engine.quotes.isNotEmpty);
      engine.balanceOverride = Decimal.parse('0.9');
      await harness.vm.refreshFundingBalances();
      engine.deferQuotes = false;
      engine.quotes.single.complete(
        _quote(Decimal.one, side: SwapSide.sellArrr),
      );
      await applyingMax;

      expect(harness.state.payAmountText, '1');
      expect(harness.state.quote, isNull);
      expect(harness.state.isMaxApplied, isFalse);
      expect(harness.state.quoteError, contains('Swap conditions changed'));
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'only a market pay amount with an available swap balance suggests Max',
    () {
      final quote = _quote(Decimal.parse('0.999'), side: SwapSide.sellArrr);
      final state = SwapViewModelState(
        side: SwapSide.sellArrr,
        payAmountText: '0.999',
        fundingArrrBalance: Decimal.one,
        quote: quote,
      );
      expect(state.swapBalanceShortfall, SwapBalanceShortfall.fees);
      expect(state.copyWith(clearQuote: true).swapBalanceShortfall, isNull);
      expect(
        state
            .copyWith(amountInputMode: SwapAmountInputMode.receive)
            .swapBalanceShortfall,
        isNull,
      );
      expect(
        state
            .copyWith(fundingSource: SwapFundingSource.wallet)
            .swapBalanceShortfall,
        isNull,
      );
      expect(
        state
            .copyWith(
              isAdvanced: true,
              advancedOrderType: SwapAdvancedOrderType.limit,
            )
            .swapBalanceShortfall,
        isNull,
      );
      expect(
        state
            .copyWith(unavailableFundingAssets: {SwapAsset.arrr})
            .swapBalanceShortfall,
        isNull,
      );
    },
  );

  for (final (capacity, secondMaker, expected, needsConsent) in [
    ('5.44556', '1', '5.44556', false),
    ('5.44556', '0.022', '5.44556', false),
    ('5.44555', '1', '5.44555107', false),
    ('5.44557097', null, '5.44557097', false),
    ('5.44557096', null, '5.44557096', false),
    ('5.44557095', null, '5.44557095', true),
  ]) {
    test(
      'Max with $capacity LTC of depth and second maker $secondMaker',
      () async {
        final balance = Decimal.parse('5.47282882');
        final engine = _MakerFees()
          ..balanceOverride = balance
          ..asks = [
            for (final (i, size) in [capacity, ?secondMaker].indexed)
              SwapOrderbookLevel(
                priceLtcPerArrr: Decimal.parse('0.01'),
                arrrAmount: Decimal.parse(size).shift(2),
                orderId: '00000000-0000-4000-8000-00000000000$i',
                raw: {'base_min_volume': '1'},
              ),
          ];
        final harness = _Harness(engine);
        addTearDown(harness.dispose);
        await harness.ready();
        harness.vm.setFundingSource(SwapFundingSource.swapBalance);
        await harness.vm.usePayBalancePortion(100);
        final state = harness.state;
        expect(state.quoteError, isNull);
        if (needsConsent) {
          expect(state.quote, isNull);
          expect(state.capNotice!.payAmount, Decimal.parse(expected));
        } else {
          expect(state.capNotice, isNull);
          final quote = state.quote!;
          expect(quote.plan.marketPayAmount, Decimal.parse(expected));
          expect(
            await engine.fundingRequirement(quote),
            lessThanOrEqualTo(balance),
          );
          expect(quote.plan.hasCurrentFeeAssessment, isTrue);
        }
      },
    );
  }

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

  test(
    'quick amounts reuse fee-checked results until the balance changes',
    () async {
      final engine = _QuickAmountOrchestrator();
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();

      await harness.vm.usePayBalancePortion(25);
      final quarter = harness.state.quote!;
      await _until(() => engine.amounts.contains(Decimal.one));
      // Max joins the warmup already in progress for the same budget.
      await harness.vm.usePayBalancePortion(100);
      final maximum = harness.state.quote!;
      expect(
        engine.amounts.where((amount) => amount == Decimal.one),
        hasLength(1),
      );
      final calls = engine.amounts.length;
      final reselectQuarter = harness.vm.usePayBalancePortion(25);
      expect(harness.state.quote, same(quarter));
      await reselectQuarter;
      final reselectMaximum = harness.vm.usePayBalancePortion(100);
      expect(harness.state.quote, same(maximum));
      await reselectMaximum;
      expect(engine.amounts.length, calls);

      engine.balanceOverride = Decimal.fromInt(2);
      await harness.vm.refreshFundingBalances();
      await harness.vm.usePayBalancePortion(25);
      expect(harness.state.quote!.plan.requestedPayAmount, _fillsBudget('0.5'));
      expect(harness.state.quote, isNot(same(quarter)));
    },
  );

  test(
    'a quick amount previews immediately and only the latest tap can publish',
    () async {
      final engine = _QuickAmountOrchestrator()..deferQuotes = true;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();

      final first = harness.vm.usePayBalancePortion(25);
      await _until(
        () => harness.state.pendingQuickAmount?.grossReceive != null,
      );
      expect(harness.state.pendingQuickAmount?.budget, Decimal.parse('0.25'));
      final next = harness.vm.usePayBalancePortion(50);
      expect(harness.state.pendingQuickAmount?.budget, Decimal.parse('0.5'));
      expect(
        harness.state.pendingQuickAmount?.grossReceive,
        Decimal.fromInt(50),
      );
      expect(harness.state.quote, isNull);
      await harness.vm.goToReview();
      expect(harness.state.step, SwapUiStep.compose);

      expect(engine.quoteMayContinue.first!(), isFalse);
      final latest = harness.vm.usePayBalancePortion(25);
      expect(harness.state.pendingQuickAmount?.percent, 25);
      engine.deferQuotes = false;

      // KDF was already stopping the first 25% request when the user came
      // back to 25%. The latest tap should obtain a fresh exact quote.
      engine.quotes[0].complete(_quote(Decimal.parse('0.25')));
      await first;
      await latest;
      final selectedQuote = harness.state.quote!;
      engine.quotes[1].complete(_quote(Decimal.parse('0.5')));
      await next;
      expect(harness.state.pendingQuickAmount, isNull);
      expect(harness.state.quote, same(selectedQuote));
      expect(selectedQuote.plan.requestedPayAmount, _fillsBudget('0.25'));
    },
  );

  test('price protection leaves a typed amount intact until a new quote is requested', () async {
    final engine = _ControlledOrchestrator()
      ..balanceOverride = Decimal.fromInt(200)
      ..sellMarketCapacity = Decimal.fromInt(60);
    final harness = _Harness(engine);
    addTearDown(harness.dispose);
    await harness.ready();
    harness.vm.setSide(SwapSide.sellArrr);
    harness.vm.updatePayAmount('100');
    await _until(() => harness.state.capNotice != null);
    expect(harness.state.payAmountText, '100');
    expect(harness.state.slippagePercent, 1);
    expect(harness.state.capNotice!.balancePercent, isNull);
    expect(harness.state.capNotice!.payAmount, Decimal.fromInt(60));
    expect(harness.state.quote, isNull);
    engine.sellMarketCapacity = Decimal.fromInt(100);
    harness.vm.updateSlippage(2);
    expect(harness.state.capNotice, isNull);
    await _until(() => harness.state.quote != null);
    expect(harness.state.payAmountText, '100');
    expect(harness.state.slippagePercent, 2);
    expect(harness.state.receiveAmountText, isNotEmpty);

    // A tighter limit invalidates the previous receive estimate.
    engine.sellMarketCapacity = Decimal.fromInt(60);
    harness.vm.updateSlippage(1);
    await _until(() => harness.state.capNotice != null);
    expect(harness.state.payAmountText, '100');
    expect(harness.state.receiveAmountText, isEmpty);
    expect(engine.executeCalls, 0);
  });

  test(
    'changing the limit recalculates a capped balance shortcut including fees',
    () async {
      final engine = _ControlledOrchestrator()
        ..balanceOverride = Decimal.fromInt(200)
        ..sellMarketCapacity = Decimal.fromInt(60);
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setSide(SwapSide.sellArrr);
      await harness.vm.usePayBalancePortion(50);
      expect(harness.state.payAmountText, '100');
      expect(harness.state.quote, isNull);
      expect(harness.state.capNotice!.payAmount, Decimal.fromInt(60));
      engine.sellMarketCapacity = Decimal.fromInt(120);
      harness.vm.updateSlippage(2.4);
      await _until(() => harness.state.quote != null);
      expect(harness.state.capNotice, isNull);
      final quote = harness.state.quote!;
      expect(quote.plan.marketPayAmount, greaterThan(Decimal.fromInt(60)));
      expect(
        await engine.fundingRequirement(quote),
        lessThanOrEqualTo(Decimal.fromInt(100)),
      );
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'market sell Max requires consent to use less than the requested budget',
    () async {
      final marketCapacity = Decimal.parse('275.62');
      final engine = _ControlledOrchestrator()
        ..balanceOverride = Decimal.parse('351.2516')
        ..sellMarketCapacity = marketCapacity;
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setSide(SwapSide.sellArrr);

      await harness.vm.usePayBalancePortion(100);

      expect(harness.state.quoteError, isNull);
      expect(harness.state.capNotice!.balancePercent, 100);
      expect(harness.state.capNotice!.payAmount, marketCapacity);
      expect(harness.state.payAmountText, '351.2516');
      expect(harness.state.receiveAmountText, isEmpty);
      expect(harness.state.quote, isNull);
      await harness.vm.goToReview();
      expect(harness.state.step, SwapUiStep.compose);
      harness.vm.updatePayAmount('275.62');
      await _until(() => harness.state.quote != null);
      expect(harness.state.capNotice, isNull);
      final quote = harness.state.quote!;
      expect(quote.plan.hasLimitRemainder, isFalse);
      expect(
        await engine.fundingRequirement(quote),
        lessThan(engine.balanceOverride!),
      );
      await harness.vm.goToReview();
      expect(harness.state.step, SwapUiStep.review);
      expect(engine.executeCalls, 0);
    },
  );

  test(
    'Max reserves fees without prompting for unnecessary slippage',
    () async {
      final engine = _ControlledOrchestrator()
        ..balanceOverride = Decimal.fromInt(100)
        ..sellMarketCapacity = Decimal.parse('99.99');
      final harness = _Harness(engine);
      addTearDown(harness.dispose);
      await harness.ready();
      harness.vm.setSide(SwapSide.sellArrr);
      await harness.vm.usePayBalancePortion(100);
      expect(harness.state.capNotice, isNull);
      expect(
        harness.state.quote!.plan.marketPayAmount,
        lessThan(engine.sellMarketCapacity!),
      );
      expect(
        await engine.fundingRequirement(harness.state.quote!),
        lessThanOrEqualTo(Decimal.fromInt(100)),
      );
    },
  );

  test('Max does not add two views of the same Sapling balance', () async {
    final engine = _ControlledOrchestrator()
      ..balanceOverride = Decimal.fromInt(78);
    final harness = _Harness(engine, nativeSpendable: BigInt.from(7800000000));
    addTearDown(harness.dispose);
    await harness.ready();
    final nativeBalance = harness.container.listen(
      balanceStreamProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(nativeBalance.close);
    await _until(() => nativeBalance.read().hasValue);
    harness.vm.setSide(SwapSide.sellArrr);
    expect(harness.state.fundingSource, SwapFundingSource.swapBalance);
    await harness.vm.usePayBalancePortion(100);
    expect(harness.state.quoteError, isNull);
    final swapMaximum = await engine.fundingRequirement(harness.state.quote!);

    harness.vm.setFundingSource(SwapFundingSource.wallet);
    await harness.vm.usePayBalancePortion(100);
    expect(harness.state.quoteError, isNull);
    final walletMaximum = await engine.fundingRequirement(harness.state.quote!);
    expect(walletMaximum, swapMaximum);
    expect(walletMaximum, lessThanOrEqualTo(Decimal.fromInt(78)));
    expect(engine.executeCalls, 0);
  });
}

SwapQuote _quote(
  Decimal principal, {
  List<SwapMarketFill> fills = const [],
  String id = 'quote',
  SwapSide side = SwapSide.buyArrr,
  Decimal? remainderArrr,
  Decimal? remainderLtc,
  Decimal? fullAmountLimitPercent,
  Decimal? arrrAmount,
}) {
  final buy = side == SwapSide.buyArrr;
  final pay = buy ? SwapAsset.ltc : SwapAsset.arrr;
  final fees = const SwapFeePolicy().assessExecuted(
    payAsset: pay,
    executedPayAmount: principal,
    protocolFee: SwapFeeAmount(
      asset: pay,
      amount: (principal * Decimal.parse('0.0013')).floor(scale: 8),
      kind: SwapFeeKind.protocol,
    ),
    networkFees: [
      SwapFeeAmount(
        asset: pay,
        amount: Decimal.parse(fills.length > 1 ? '0.00005' : '0.00003'),
      ),
    ],
  );
  return SwapQuote(
    id: id,
    walletId: 'wallet-a',
    fullAmountLimitPercent: fullAmountLimitPercent,
    side: side,
    baseAsset: SwapAsset.arrr,
    relAsset: SwapAsset.ltc,
    requestedLtcAmount: buy ? principal : principal * Decimal.parse('0.01'),
    fees: SwapFeeBreakdown(assessment: fees),
    createdAt: DateTime.now().toUtc(),
    plan: SwapPlan(
      side: side,
      referencePriceLtcPerArrr: Decimal.parse('0.01'),
      marketArrrAmount:
          arrrAmount ?? (buy ? principal * Decimal.fromInt(100) : principal),
      marketLtcAmount: buy ? principal : principal * Decimal.parse('0.01'),
      remainderLtcAmount: remainderLtc ?? Decimal.zero,
      remainderArrrAmount: remainderArrr ?? Decimal.zero,
      slippageCap: Decimal.parse('0.05'),
      realizedSlippage: Decimal.zero,
      fills: fills,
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
  _Harness(
    this.engine, {
    Future<String?>? receivingAddress,
    KdfSwapWarmupService? warmup,
    BigInt? nativeSpendable,
    Duration? quoteTimeout,
  }) {
    container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(_Wallet.new),
        currentAddressProvider.overrideWith(
          (ref) async => receivingAddress == null
              ? 'current-wallet-receiving-address'
              : await receivingAddress,
        ),
        if (nativeSpendable != null)
          balanceStreamProvider.overrideWith(
            (ref) => Stream.value(
              Balance(
                total: nativeSpendable,
                spendable: nativeSpendable,
                pending: BigInt.zero,
              ),
            ),
          ),
        kdfSwapWarmupServiceProvider.overrideWith((ref) => warmup ?? _Warmup()),
        swapOrchestratorProvider.overrideWith((ref) => engine),
        if (quoteTimeout != null)
          swapViewModelProvider.overrideWith(
            () => SwapViewModel(quoteTimeout: quoteTimeout),
          ),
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
  Future<void> ready() => _until(
    () => state.fundingLtcBalance != null && !state.isLoadingFundingBalance,
  );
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

class _Warmup extends KdfSwapWarmupService {
  _Warmup({this.rejectPairActivation = false}) : super(engine: KdfSwapEngine());
  final bool rejectPairActivation;
  final requestedPairs = <SwapPair?>[];
  Decimal? balanceSnapshot;
  ({KdfOrderbook book, DateTime updatedAt})? bookSnapshot;

  @override
  Decimal? recentBalance(String walletId, SwapAsset asset) =>
      asset == SwapAsset.arrr ? balanceSnapshot : null;

  @override
  ({KdfOrderbook book, DateTime updatedAt})? recentOrderbook(
    String walletId,
    SwapPair pair,
  ) => bookSnapshot;

  @override
  Future<void> warm(String walletId, {SwapPair? pair}) async {
    requestedPairs.add(pair);
    if (rejectPairActivation && pair != null) {
      throw const KdfSwapEngineException('ARRR swap activation failed.');
    }
  }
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
  Completer<Decimal>? blockedVarrrBalance;
  Decimal? balanceOverride;
  Decimal? sellMarketCapacity;
  List<SwapOrderbookLevel> asks = [];
  bool deferQuotes = false;
  final quotes = <Completer<SwapQuote>>[];
  final quoteMayContinue = <bool Function()?>[];
  Completer<SwapIntent>? cancelResult;
  Completer<void>? executionBarrier;
  SwapIntentStatus executionOutcome = SwapIntentStatus.completed;
  SwapIntent? saved;
  int executeCalls = 0;
  int refreshCalls = 0;
  Completer<SwapQuote>? reviewRefresh;
  String? reviewRefreshAddress;
  bool Function()? isReviewRefreshCurrent;
  String? acceptedReceivingAddress;
  String? acceptedSource;
  int acceptCalls = 0;
  Decimal depositBalance = Decimal.one;
  Completer<String>? blockedAddress;
  final limitPrices = <Decimal>[];
  @override
  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) async =>
      (asks: asks, bids: <SwapOrderbookLevel>[]);

  @override
  Future<String> getFundingDepositAddress(
    String walletId, {
    required SwapAsset asset,
  }) async =>
      blockedAddress?.future ??
      Future.value(
        asset == SwapAsset.ltc
            ? 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3'
            : 'RVtR8n9EkXYV6bvXMjY3ArfyiTVEhnhysD',
      );
  @override
  Future<SwapQuote> quoteLimit({
    required String walletId,
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
    bool keepRelInSwapBalance = false,
    bool Function()? shouldContinue,
  }) async {
    limitPrices.add(price);
    return _quote(amount, side: side);
  }

  @override
  Future<List<SwapIntent>> resumeIncomplete(String walletId) async => [];
  @override
  Future<List<SwapIntent>> loadHistory(String walletId) async {
    final intent = saved;
    return intent == null || intent.walletId != walletId ? [] : [intent];
  }

  @override
  Future<({Decimal available, Decimal held})> fundingBalanceSnapshot(
    String walletId, {
    required SwapAsset asset,
  }) async => (
    available: await currentFundingBalance(walletId, asset: asset),
    held: Decimal.zero,
  );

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
    if (asset == SwapAsset.varrr && blockedVarrrBalance != null) {
      return blockedVarrrBalance!.future;
    }
    return balanceOverride ?? Decimal.fromInt(walletId == 'wallet-b' ? 2 : 1);
  }

  @override
  Future<Decimal> currentRelDepositBalance(
    String walletId, {
    SwapPair pair = SwapPair.arrrLtc,
  }) async => depositBalance;
  @override
  Future<SwapQuote> quoteBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool Function()? shouldContinue,
  }) async {
    if (deferQuotes) {
      quoteMayContinue.add(shouldContinue);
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
  Future<SwapQuote> quoteSell({
    required String walletId,
    required Decimal arrrAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool keepRelInSwapBalance = false,
    bool Function()? shouldContinue,
  }) async {
    if (deferQuotes) {
      quoteMayContinue.add(shouldContinue);
      final pending = Completer<SwapQuote>();
      quotes.add(pending);
      return pending.future;
    }
    final capacity = sellMarketCapacity;
    return capacity != null && arrrAmount > capacity
        ? _quote(
            capacity,
            side: SwapSide.sellArrr,
            remainderArrr: arrrAmount - capacity,
          )
        : _quote(arrrAmount, side: SwapSide.sellArrr);
  }

  @override
  Future<({Decimal fundingAmount, Decimal networkFee})> previewNativeFunding(
    SwapQuote quote,
  ) async => (fundingAmount: Decimal.zero, networkFee: Decimal.zero);
  @override
  Future<SwapQuote> refreshIntentQuote(SwapIntent intent) async {
    refreshCalls += 1;
    return _quote(intent.plan.marketPayAmount, id: 'funded-review');
  }

  @override
  Future<SwapQuote> refreshReviewQuote(
    SwapQuote quote, {
    String? arrrPayoutAddress,
    required bool Function() shouldContinue,
  }) {
    reviewRefreshAddress = arrrPayoutAddress;
    isReviewRefreshCurrent = shouldContinue;
    return reviewRefresh!.future;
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
    acceptCalls++;
    acceptedSource = source;
    acceptedReceivingAddress = receivingAddress;
    return saved = (existing ?? _intent()).copyWith(
      plan: quote.plan,
      acceptedQuote: quote,
      arrReceivingAddress: receivingAddress,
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
    await executionBarrier?.future;
    saved = intent.copyWith(status: executionOutcome);
  }

  @override
  Future<SwapIntent> reload(SwapIntent intent) async => saved ?? intent;
  @override
  Future<SwapIntent> cancelIntent(SwapIntent intent) =>
      cancelResult?.future ??
      Future.value(intent.copyWith(status: SwapIntentStatus.cancelled));
}

class _RecoveryOrchestrator extends _ControlledOrchestrator {
  final reconciliations = <String>[];
  Completer<SwapIntent>? recoveryResult;

  @override
  Future<SwapIntent> reconcile(
    SwapIntent supplied, {
    SwapProgressCallback? onProgress,
    bool checkRecovery = false,
  }) {
    reconciliations.add(supplied.id);
    return recoveryResult?.future ?? Future.value(supplied);
  }
}

class _MakerFees extends _ControlledOrchestrator {
  @override
  Future<SwapQuote> quoteBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool Function()? shouldContinue,
  }) async {
    final plan = const SwapQuoteEngine().planBuyArrrWithLtc(
      ltcAmount: ltcAmount,
      asks: asks,
      slippageCap: slippageCap,
    );
    return _quote(
      plan.marketPayAmount,
      fills: plan.fills,
      remainderLtc: plan.remainderLtcAmount,
    );
  }
}

class _DepthOrchestrator extends _ControlledOrchestrator {
  bool marketUnavailable = false;
  @override
  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) async {
    if (marketUnavailable) {
      throw const KdfSwapEngineException('Could not refresh the order book.');
    }
    return (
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
}

class _QuickAmountOrchestrator extends _ControlledOrchestrator {
  final amounts = <Decimal>[];

  @override
  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) async => (
    asks: [
      SwapOrderbookLevel(
        priceLtcPerArrr: Decimal.parse('0.01'),
        arrrAmount: Decimal.fromInt(500),
      ),
    ],
    bids: <SwapOrderbookLevel>[],
  );

  @override
  Future<SwapQuote> quoteBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool Function()? shouldContinue,
  }) {
    amounts.add(ltcAmount);
    return super.quoteBuy(
      walletId: walletId,
      ltcAmount: ltcAmount,
      slippageCap: slippageCap,
      pair: pair,
      shouldContinue: shouldContinue,
    );
  }
}

Matcher _fillsBudget(String expected) => allOf(
  lessThanOrEqualTo(Decimal.parse(expected)),
  greaterThan(Decimal.parse(expected) - Decimal.parse('0.00000002')),
);

Future<void> _until(bool Function() ready) async {
  final timeout = DateTime.now().add(const Duration(seconds: 5));
  while (!ready()) {
    if (DateTime.now().isAfter(timeout)) {
      throw TestFailure('Timed out waiting for controlled swap state.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
