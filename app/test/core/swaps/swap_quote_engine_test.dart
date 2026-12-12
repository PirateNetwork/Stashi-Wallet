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
    }) => SwapOrderbookLevel(
      priceLtcPerArrr: Decimal.parse(price),
      arrrAmount: Decimal.fromInt(10),
      orderId: '00000000-0000-0000-0000-00000000000$id',
      raw: {'is_mine': mine, 'base_min_volume': min},
    );

    test('buy rounds the next eligible offer up to a selectable limit', () {
      final asks = [
        offer(1, '1'),
        offer(2, '1.01'),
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
      expect(engine.nextOfferLimitPercent(plan, asks), Decimal.parse('1.7'));
      expect(plan.slippageCap, Decimal.parse('0.01'));
      expect(plan.hasLimitRemainder, isTrue);
    });

    test('sell distinguishes worse bids from an exhausted book', () {
      final bids = [offer(1, '1'), offer(2, '0.7499')];
      final plan = engine.planSellArrrForLtc(
        arrrAmount: Decimal.fromInt(20),
        bids: bids,
        slippageCap: Decimal.parse('0.01'),
      );
      expect(engine.nextOfferLimitPercent(plan, bids), isNull);
      expect(
        engine.nextOfferLimitPercent(plan, [...bids, offer(3, '0.75')]),
        Decimal.fromInt(25),
      );
      expect(
        engine.nextOfferLimitPercent(plan, [...bids, offer(3, '0.975')]),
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
