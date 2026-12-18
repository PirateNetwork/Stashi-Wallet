import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_quote_engine.dart';
import 'package:test/test.dart';

void main() {
  const engine = SwapQuoteEngine();
  SwapOrderbookLevel level(String price, String amount) => SwapOrderbookLevel(
    priceLtcPerArrr: Decimal.parse(price),
    arrrAmount: Decimal.parse(amount),
  );

  group('additional depth beyond the selected price limit', () {
    SwapOrderbookLevel offer(
      int id,
      String price, {
      bool mine = false,
      String min = '1',
      String size = '10',
    }) => SwapOrderbookLevel(
      priceLtcPerArrr: Decimal.parse(price),
      arrrAmount: Decimal.parse(size),
      orderId: '00000000-0000-0000-0000-00000000000$id',
      raw: {'is_mine': mine, 'base_min_volume': min},
    );

    test(
      'the last required offer sets the limit, even for a small second fill',
      () {
        final bids = [
          offer(1, '1'),
          offer(2, '0.98', size: '1'),
          offer(3, '0.96399'),
        ];
        SwapPlan sell(int amount) => engine.planSellArrrForLtc(
          arrrAmount: Decimal.fromInt(amount),
          bids: bids,
          slippageCap: Decimal.parse('0.01'),
        );
        expect(
          engine.fullAmountLimitPercent(sell(20), bids),
          Decimal.parse('3.7'),
        );
        expect(engine.fullAmountLimitPercent(sell(22), bids), isNull);
      },
    );

    test('a wider limit must cover the entire buy budget', () {
      final asks = [offer(1, '1'), offer(2, '1.02'), offer(3, '1.04101')];
      final plan = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.fromInt(25),
        asks: asks,
        slippageCap: Decimal.parse('0.01'),
      );
      expect(engine.fullAmountLimitPercent(plan, asks), Decimal.parse('4.2'));
    });

    test('buy rounds the full amount limit up to a selectable limit', () {
      final asks = [
        offer(1, '1', min: '10'),
        offer(2, '1.01', min: '10'),
        offer(3, '1.013', mine: true),
        offer(4, '1.014', min: '10'),
        offer(5, '1.01600001'),
      ];
      final plan = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.fromInt(25),
        asks: asks,
        slippageCap: Decimal.parse('0.01'),
      );
      expect(plan.marketPayAmount, Decimal.parse('20.1'));
      expect(engine.fullAmountLimitPercent(plan, asks), Decimal.parse('1.7'));
      expect(plan.slippageCap, Decimal.parse('0.01'));
      expect(plan.hasLimitRemainder, isTrue);
    });

    test('a small best ask does not block an otherwise fillable buy', () {
      final asks = [
        offer(1, '0.0041475323', min: '0.15', size: '0.248807375'),
        offer(2, '0.00415838', size: '400'),
      ];
      final request = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('1.5'),
        asks: asks,
      );
      final plan = engine.withMarketExecutionLegs(request, asks);
      expect(plan.executionLegs.single.orderId, asks.last.orderId);
      expect(plan.marketPayAmount, Decimal.parse('1.5'));
      expect(plan.referencePriceRelPerArrr, asks.first.priceRelPerArrr);
    });

    test('one eligible offer can replace two subminimum fills', () {
      final asks = [
        offer(1, '1', min: '0', size: '0.022'),
        offer(2, '1.01', min: '0'),
      ];
      final request = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('0.03'),
        asks: asks,
      );
      final plan = engine.withMarketExecutionLegs(request, asks);
      expect(plan.executionLegs.single.orderId, asks.last.orderId);
      expect(plan.marketPayAmount, Decimal.parse('0.03'));
    });

    test('a small best ask cannot widen the price limit', () {
      final asks = [
        offer(1, '1', min: '0', size: '0.001'),
        offer(2, '1.04', min: '0'),
      ];
      final request = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.one,
        asks: asks,
      );
      expect(
        () => engine.withMarketExecutionLegs(request, asks),
        throwsA(
          isA<SwapQuoteUnavailableException>().having(
            (e) => e.message,
            'price limit',
            contains('4.0%'),
          ),
        ),
      );
    });

    test('multiple small offers cannot pool their fee budgets', () {
      final asks = [
        offer(1, '1', min: '0', size: '0.015'),
        offer(2, '1', min: '0', size: '0.015'),
      ];
      SwapPlan plan(SwapPair pair) => engine.withMarketExecutionLegs(
        engine.planBuyArrr(
          relAmount: Decimal.parse('0.03'),
          asks: asks,
          pair: pair,
        ),
        asks,
      );
      expect(
        () => plan(SwapPair.arrrLtc),
        throwsA(isA<SwapQuoteUnavailableException>()),
      );
      expect(plan(SwapPair.arrrVarrr).executionLegs, hasLength(2));
    });

    test('a buy reserves both fees for the final fill', () {
      final asks = [offer(1, '1', min: '0'), offer(2, '1', min: '0')];
      final request = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('10.001'),
        asks: asks,
      );
      final plan = engine.withMarketExecutionLegs(request, asks);
      expect(plan.executionLegs.last.relAmount, Decimal.parse('0.02184'));
      expect(plan.marketPayAmount, Decimal.parse('10.001'));
    });

    test('a buy reserves the last maker minimum in quote-coin atoms', () {
      final asks = [offer(1, '0.025'), offer(2, '0.0256')];
      SwapPlan buy(String cap) => engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('0.25256'),
        asks: asks,
        slippageCap: Decimal.parse(cap),
      );
      expect(
        engine.fullAmountLimitPercent(buy('0.01'), asks),
        Decimal.parse('2.4'),
      );
      final plan = engine.withMarketExecutionLegs(buy('0.024'), asks);
      expect(plan.hasLimitRemainder, isFalse);
      expect(plan.executionLegs.last.arrrAmount, Decimal.one);
      expect(plan.executionLegs.first.relAmount, Decimal.parse('0.22696'));
      expect(plan.marketPayAmount, Decimal.parse('0.25256'));
    });

    test('two earlier fills can share the cost of a final minimum', () {
      final bids = [
        offer(1, '1', min: '9'),
        offer(2, '1', min: '9'),
        offer(3, '0.98', min: '3'),
      ];
      final request = engine.planSellArrrForLtc(
        arrrAmount: Decimal.fromInt(21),
        bids: bids,
      );
      final plan = engine.withMarketExecutionLegs(request, bids);
      expect(
        plan.executionLegs.map((leg) => leg.arrrAmount),
        [9, 9, 3].map(Decimal.fromInt),
      );
      expect(plan.hasLimitRemainder, isFalse);
    });

    test('sell distinguishes worse bids from an exhausted book', () {
      final bids = [offer(1, '1'), offer(2, '0.7499')];
      final plan = engine.planSellArrrForLtc(
        arrrAmount: Decimal.fromInt(20),
        bids: bids,
        slippageCap: Decimal.parse('0.01'),
      );
      expect(engine.fullAmountLimitPercent(plan, bids), isNull);
      expect(
        engine.fullAmountLimitPercent(plan, [...bids, offer(3, '0.75')]),
        Decimal.fromInt(25),
      );
      expect(
        engine.fullAmountLimitPercent(plan, [...bids, offer(3, '0.975')]),
        Decimal.parse('2.5'),
      );
    });
  });

  test('buy depth keeps principal and receive amount separate from fees', () {
    final plan = engine.planBuyArrrWithLtc(
      ltcAmount: Decimal.one,
      asks: [level('0.01', '50'), level('0.02', '50')],
      slippageCap: Decimal.one,
    );
    expect(plan.marketArrrAmount, Decimal.fromInt(75));
    expect(plan.marketLtcAmount, Decimal.one);
    expect(plan.expectedReceiveAmount, Decimal.fromInt(75));
    expect(plan.appFeeArrrAmount, Decimal.zero);
    expect(plan.limitPriceLtcPerArrr, isNull);
    expect(plan.feeAssessment, isNull);
    expect(plan.hasCurrentFeeAssessment, isFalse);
    expect(plan.fills, hasLength(2));
  });

  test('unfilled buy quantity is explicit and is not charged a fee', () {
    final plan = engine.planBuyArrrWithLtc(
      ltcAmount: Decimal.fromInt(2),
      asks: [level('0.01', '50')],
    );
    expect(plan.marketArrrAmount, Decimal.fromInt(50));
    expect(plan.marketLtcAmount, Decimal.parse('0.5'));
    expect(plan.remainderLtcAmount, Decimal.parse('1.5'));
    expect(plan.expectedReceiveAmount, Decimal.fromInt(50));
    expect(plan.appFeeArrrAmount, Decimal.zero);
  });

  test('buy quote rejects empty orderbooks', () {
    expect(
      () => engine.planBuyArrrWithLtc(ltcAmount: Decimal.one, asks: const []),
      throwsA(isA<SwapQuoteUnavailableException>()),
    );
  });

  test('buy quote respects the worst-price cap', () {
    final plan = engine.planBuyArrrWithLtc(
      ltcAmount: Decimal.one,
      asks: [level('0.01', '10'), level('0.012', '10')],
      slippageCap: Decimal.parse('0.05'),
    );
    expect(plan.fills, hasLength(1));
    expect(plan.marketArrrAmount, Decimal.fromInt(10));
    expect(plan.marketLtcAmount, Decimal.parse('0.1'));
    expect(plan.remainderLtcAmount, Decimal.parse('0.9'));
  });

  test('sell depth uses traded principal without a guessed ARRR reserve', () {
    final plan = engine.planSellArrrForLtc(
      arrrAmount: Decimal.fromInt(60),
      bids: [level('0.02', '50'), level('0.019', '50')],
      slippageCap: Decimal.one,
    );
    expect(plan.marketArrrAmount, Decimal.fromInt(60));
    expect(plan.marketLtcAmount, Decimal.parse('1.19'));
    expect(plan.requestedPayAmount, Decimal.fromInt(60));
    expect(plan.expectedReceiveAmount, Decimal.parse('1.19'));
    expect(plan.appFeeArrrAmount, Decimal.zero);
    expect(plan.fills, hasLength(2));
  });

  test('partial sell does not assess fees on unfilled volume', () {
    final plan = engine.planSellArrrForLtc(
      arrrAmount: Decimal.fromInt(75),
      bids: [level('0.02', '50')],
    );
    expect(plan.marketArrrAmount, Decimal.fromInt(50));
    expect(plan.marketLtcAmount, Decimal.one);
    expect(plan.remainderArrrAmount, Decimal.fromInt(25));
    expect(plan.appFeeArrrAmount, Decimal.zero);
    expect(plan.limitPriceLtcPerArrr, isNull);
  });

  test(
    'a market amount too small to fill never becomes an implicit limit order',
    () {
      final plan = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('0.00000001'),
        asks: [level('1000', '1')],
      );
      expect(plan.hasMarketFill, isFalse);
      expect(plan.remainderLtcAmount, Decimal.parse('0.00000001'));
      expect(plan.limitPriceLtcPerArrr, isNull);
      expect(plan.expectedReceiveAmount, Decimal.zero);
    },
  );

  test('vARRR buy fee terms charge vARRR and preserve all purchased ARRR', () {
    final plan = engine.planBuyArrr(
      relAmount: Decimal.one,
      asks: [level('0.01', '100')],
      pair: SwapPair.arrrVarrr,
    );
    final terms = const SwapFeePolicy().assessExecuted(
      payAsset: SwapAsset.varrr,
      executedPayAmount: Decimal.one,
      protocolFee: SwapFeeAmount(
        asset: SwapAsset.varrr,
        amount: Decimal.parse('0.001287'),
        kind: SwapFeeKind.protocol,
      ),
      networkFees: const [],
      pair: SwapPair.arrrVarrr,
    );
    final assessed = plan.withFeeAssessment(terms);
    expect(assessed.expectedReceiveAmount, Decimal.fromInt(100));
    expect(assessed.requestedPayAmount, Decimal.parse('1.005'));
    expect(assessed.appFeeArrrAmount, Decimal.zero);
    expect(assessed.totalTakerFeeArrrAmount, Decimal.zero);
    expect(assessed.feeAssessment!.appFee.asset, SwapAsset.varrr);
  });

  test(
    'small buy never spends more than its principal budget after rounding',
    () {
      final plan = engine.planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('0.00000011'),
        asks: [level('0.123456789', '100')],
      );
      expect(plan.marketLtcAmount <= Decimal.parse('0.00000011'), isTrue);
      expect(plan.marketArrrAmount.scale <= 8, isTrue);
      expect(plan.marketLtcAmount.scale <= 8, isTrue);
      expect(
        plan.marketLtcAmount + plan.remainderLtcAmount,
        Decimal.parse('0.00000011'),
      );
    },
  );
}
