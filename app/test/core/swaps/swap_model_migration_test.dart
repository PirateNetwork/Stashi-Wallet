import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

SwapPlan _plan({SwapSide side = SwapSide.buyArrr, bool maker = false}) =>
    SwapPlan(
      side: side,
      pair: SwapPair.arrrVarrr,
      referencePriceLtcPerArrr: Decimal.parse('0.01'),
      marketArrrAmount: maker ? Decimal.zero : Decimal.fromInt(100),
      marketLtcAmount: maker ? Decimal.zero : Decimal.one,
      remainderArrrAmount: maker ? Decimal.fromInt(100) : Decimal.zero,
      remainderLtcAmount: maker && side == SwapSide.buyArrr
          ? Decimal.one
          : Decimal.zero,
      limitPriceLtcPerArrr: maker ? Decimal.parse('0.01') : null,
      slippageCap: Decimal.parse('0.03'),
      realizedSlippage: Decimal.zero,
      fills: const [],
      appFeeArrrAmount: Decimal.zero,
    );

SwapFeeAssessment _terms({
  SwapSide side = SwapSide.buyArrr,
  bool maker = false,
}) {
  final asset = side == SwapSide.buyArrr ? SwapAsset.varrr : SwapAsset.arrr;
  return const SwapFeePolicy().assessExecuted(
    payAsset: asset,
    executedPayAmount: side == SwapSide.buyArrr
        ? Decimal.one
        : Decimal.fromInt(100),
    protocolFee: SwapFeeAmount(
      asset: asset,
      amount: maker
          ? Decimal.zero
          : side == SwapSide.buyArrr
          ? Decimal.parse('0.001287')
          : Decimal.parse('0.12870012'),
      kind: SwapFeeKind.protocol,
    ),
    networkFees: const [],
    pair: SwapPair.arrrVarrr,
    isMaker: maker,
  );
}

void main() {
  test(
    'old persisted plans stay identifiable and retain historical values',
    () {
      final historical = _plan().toJson()
        ..remove('accountingVersion')
        ..remove('feeAssessment')
        ..remove('pair');
      historical['appFeeArrrAmount'] = '0.37';
      final restored = SwapPlan.fromJson(historical);
      expect(restored.accountingVersion, 1);
      expect(restored.hasCurrentFeeAssessment, isFalse);
      expect(restored.expectedReceiveAmount, Decimal.parse('99.5'));
      expect(restored.appFeeArrrAmount, Decimal.parse('0.37'));
      expect(restored.toJson()['accountingVersion'], 1);
    },
  );

  test('new market plans require actual fee terms before they can execute', () {
    final plan = _plan();
    expect(plan.hasCurrentFeeAssessment, isFalse);
    final assessed = plan.withFeeAssessment(_terms());
    expect(assessed.hasCurrentFeeAssessment, isTrue);
    expect(assessed.requestedPayAmount, Decimal.parse('1.005'));
    expect(assessed.expectedReceiveAmount, Decimal.fromInt(100));
    expect(assessed.effectiveMarketPriceRelPerArrr, Decimal.parse('0.01005'));
    expect(
      () => plan.withFeeAssessment(_terms(side: SwapSide.sellArrr)),
      throwsArgumentError,
    );
  });

  test(
    'maker funding is counted once and sell receive estimate is nonzero',
    () {
      final buy = _plan(maker: true).withFeeAssessment(_terms(maker: true));
      expect(buy.requestedPayAmount, Decimal.one);
      expect(buy.expectedReceiveAmount, Decimal.fromInt(100));
      final sell = _plan(
        side: SwapSide.sellArrr,
        maker: true,
      ).withFeeAssessment(_terms(side: SwapSide.sellArrr, maker: true));
      expect(sell.requestedPayAmount, Decimal.fromInt(100));
      expect(sell.expectedReceiveAmount, Decimal.one);
      expect(sell.hasAppFee, isFalse);
    },
  );

  test('accepted quote and recovery checkpoints survive secure-store JSON', () {
    final now = DateTime.utc(2026, 10, 26, 14);
    final plan = _plan().withFeeAssessment(_terms());
    final quote = SwapQuote(
      id: 'accepted-quote',
      walletId: 'wallet-a',
      side: SwapSide.buyArrr,
      pair: SwapPair.arrrVarrr,
      baseAsset: SwapAsset.arrr,
      relAsset: SwapAsset.varrr,
      requestedLtcAmount: Decimal.one,
      plan: plan,
      fees: SwapFeeBreakdown.fromAssessment(
        plan.feeAssessment!,
        pair: plan.pair,
      ),
      createdAt: now,
    );
    final intent = SwapIntent(
      id: 'intent-a',
      walletId: 'wallet-a',
      side: SwapSide.buyArrr,
      pair: SwapPair.arrrVarrr,
      status: SwapIntentStatus.settling,
      createdAt: now,
      updatedAt: now,
      plan: plan,
      acceptedQuote: quote,
      journal: const {
        'funding': {'txHash': 'fixture-hash', 'broadcast': true},
      },
      childSwapUuids: const ['child-a', 'child-b'],
      actualPayAmount: Decimal.parse('0.4'),
      actualReceiveAmount: Decimal.fromInt(40),
    );
    final restored = SwapIntent.fromJson(
      jsonDecode(jsonEncode(intent.toJson())) as Map<String, dynamic>,
    );
    expect(restored.toJson(), intent.toJson());
    expect(
      restored.acceptedQuote!.isExpired(now.add(const Duration(seconds: 59))),
      isFalse,
    );
    expect(
      restored.acceptedQuote!.isExpired(now.add(const Duration(seconds: 60))),
      isTrue,
    );
    expect(restored.acceptedQuote!.minimumReceiveAmount, Decimal.fromInt(100));
    expect(
      restored.copyWith(status: SwapIntentStatus.refundPending).journal,
      intent.journal,
    );
  });

  test(
    'old intents remain version one instead of adopting new execution terms',
    () {
      final now = DateTime.utc(2026, 10, 26);
      final old = SwapIntent(
        id: 'old',
        walletId: 'wallet-a',
        side: SwapSide.buyArrr,
        status: SwapIntentStatus.prepared,
        createdAt: now,
        updatedAt: now,
        plan: _plan(),
      ).toJson()..remove('executionVersion');
      expect(SwapIntent.fromJson(old).executionVersion, 1);
    },
  );

  test('fee totals require an asset and never add ARRR to vARRR', () {
    final terms = _terms();
    final fees = SwapFeeBreakdown.fromAssessment(
      terms,
      pair: SwapPair.arrrVarrr,
    );
    expect(fees.totalFor(SwapAsset.varrr), Decimal.parse('0.005'));
    expect(fees.totalFor(SwapAsset.arrr), Decimal.zero);
    expect(() => SwapFeeBreakdown().totalFor(SwapAsset.arrr), throwsStateError);
  });
}
