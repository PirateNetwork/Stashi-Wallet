import 'package:decimal/decimal.dart';

import '../i18n/arb_text_localizer.dart';
import 'swap_models.dart';

class SwapQuoteUnavailableException implements Exception {
  const SwapQuoteUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SwapQuoteEngine {
  const SwapQuoteEngine();

  static final Decimal defaultSlippageCap = Decimal.parse('0.03');

  SwapPlan planBuyArrrWithLtc({
    required Decimal ltcAmount,
    required List<SwapOrderbookLevel> asks,
    Decimal? slippageCap,
  }) {
    return planBuyArrr(
      relAmount: ltcAmount,
      asks: asks,
      pair: SwapPair.arrrLtc,
      slippageCap: slippageCap,
    );
  }

  SwapPlan planBuyArrr({
    required Decimal relAmount,
    required List<SwapOrderbookLevel> asks,
    required SwapPair pair,
    Decimal? slippageCap,
  }) {
    final effectiveSlippageCap = slippageCap ?? defaultSlippageCap;

    _validateQuoteInput(relAmount, effectiveSlippageCap);

    if (relAmount.compareTo(Decimal.zero) <= 0) {
      throw SwapQuoteUnavailableException(
        '{ticker} amount must be positive.'.trArgs({'ticker': pair.relTicker}),
      );
    }

    final sortedAsks =
        asks
            .where(
              (level) =>
                  level.priceLtcPerArrr.compareTo(Decimal.zero) > 0 &&
                  level.arrrAmount.compareTo(Decimal.zero) > 0,
            )
            .toList()
          ..sort((a, b) => a.priceLtcPerArrr.compareTo(b.priceLtcPerArrr));

    if (sortedAsks.isEmpty) {
      throw SwapQuoteUnavailableException(
        '{pair} orderbook is empty.'.trArgs({'pair': pair.displayName}),
      );
    }

    final referencePrice = sortedAsks.first.priceLtcPerArrr;
    final maxMarketPrice =
        referencePrice * (Decimal.one + effectiveSlippageCap);
    var remainingLtc = relAmount;
    var marketLtc = Decimal.zero;
    var marketArrr = Decimal.zero;
    final fills = <SwapMarketFill>[];

    for (final ask in sortedAsks) {
      if (ask.priceLtcPerArrr.compareTo(maxMarketPrice) > 0) break;
      if (remainingLtc.compareTo(Decimal.zero) <= 0) break;

      final levelCost = ask.ltcAmount.ceil(scale: 8);
      final budget = _minDecimal(remainingLtc, levelCost);
      final takeArrr = budget == levelCost
          ? ask.arrrAmount.floor(scale: 8)
          : _divide(budget, ask.priceLtcPerArrr, scale: 16).floor(scale: 8);
      final takeLtc = (takeArrr * ask.priceLtcPerArrr).ceil(scale: 8);
      if (takeArrr <= Decimal.zero || takeLtc > remainingLtc) continue;

      fills.add(
        SwapMarketFill(
          priceLtcPerArrr: ask.priceLtcPerArrr,
          arrrAmount: takeArrr,
          ltcAmount: takeLtc,
          orderId: ask.orderId,
        ),
      );
      remainingLtc -= takeLtc;
      marketLtc += takeLtc;
      marketArrr += takeArrr;
    }

    final averagePrice = marketArrr.compareTo(Decimal.zero) > 0
        ? _divide(marketLtc, marketArrr, scale: 12)
        : referencePrice;
    final realizedSlippage = referencePrice.compareTo(Decimal.zero) > 0
        ? _divide(averagePrice - referencePrice, referencePrice, scale: 8)
        : Decimal.zero;

    return SwapPlan(
      side: SwapSide.buyArrr,
      referencePriceLtcPerArrr: referencePrice,
      marketArrrAmount: marketArrr,
      marketLtcAmount: marketLtc,
      remainderLtcAmount: remainingLtc,
      remainderArrrAmount: Decimal.zero,
      slippageCap: effectiveSlippageCap,
      realizedSlippage: realizedSlippage,
      fills: fills,
      appFeeArrrAmount: Decimal.zero,
      pair: pair,
    );
  }

  SwapPlan planSellArrrForLtc({
    required Decimal arrrAmount,
    required List<SwapOrderbookLevel> bids,
    Decimal? slippageCap,
  }) {
    return planSellArrr(
      arrrAmount: arrrAmount,
      bids: bids,
      pair: SwapPair.arrrLtc,
      slippageCap: slippageCap,
    );
  }

  SwapPlan planSellArrr({
    required Decimal arrrAmount,
    required List<SwapOrderbookLevel> bids,
    required SwapPair pair,
    Decimal? slippageCap,
  }) {
    final effectiveSlippageCap = slippageCap ?? defaultSlippageCap;

    _validateQuoteInput(arrrAmount, effectiveSlippageCap);

    if (arrrAmount.compareTo(Decimal.zero) <= 0) {
      throw SwapQuoteUnavailableException('ARRR amount must be positive.'.tr);
    }

    final sortedBids =
        bids
            .where(
              (level) =>
                  level.priceLtcPerArrr.compareTo(Decimal.zero) > 0 &&
                  level.arrrAmount.compareTo(Decimal.zero) > 0,
            )
            .toList()
          ..sort((a, b) => b.priceLtcPerArrr.compareTo(a.priceLtcPerArrr));

    if (sortedBids.isEmpty) {
      throw SwapQuoteUnavailableException(
        '{pair} orderbook is empty.'.trArgs({'pair': pair.displayName}),
      );
    }

    final referencePrice = sortedBids.first.priceLtcPerArrr;
    final minMarketPrice =
        referencePrice * (Decimal.one - effectiveSlippageCap);
    var remainingArrr = arrrAmount;
    var marketLtc = Decimal.zero;
    var marketArrr = Decimal.zero;
    final fills = <SwapMarketFill>[];

    for (final bid in sortedBids) {
      if (bid.priceLtcPerArrr.compareTo(minMarketPrice) < 0) break;
      if (remainingArrr.compareTo(Decimal.zero) <= 0) break;

      final takeArrr = _minDecimal(
        remainingArrr,
        bid.arrrAmount,
      ).floor(scale: 8);
      final takeLtc = (takeArrr * bid.priceLtcPerArrr).floor(scale: 8);
      if (takeArrr <= Decimal.zero || takeLtc <= Decimal.zero) continue;
      fills.add(
        SwapMarketFill(
          priceLtcPerArrr: bid.priceLtcPerArrr,
          arrrAmount: takeArrr,
          ltcAmount: takeLtc,
          orderId: bid.orderId,
        ),
      );
      remainingArrr -= takeArrr;
      marketArrr += takeArrr;
      marketLtc += takeLtc;
    }

    final averagePrice = marketArrr.compareTo(Decimal.zero) > 0
        ? _divide(marketLtc, marketArrr, scale: 12)
        : referencePrice;
    final realizedSlippage = referencePrice.compareTo(Decimal.zero) > 0
        ? _divide(referencePrice - averagePrice, referencePrice, scale: 8)
        : Decimal.zero;

    return SwapPlan(
      side: SwapSide.sellArrr,
      referencePriceLtcPerArrr: referencePrice,
      marketArrrAmount: marketArrr,
      marketLtcAmount: marketLtc,
      remainderLtcAmount: Decimal.zero,
      remainderArrrAmount: remainingArrr.floor(scale: 8),
      slippageCap: effectiveSlippageCap,
      realizedSlippage: realizedSlippage,
      fills: fills,
      appFeeArrrAmount: Decimal.zero,
      pair: pair,
    );
  }

  Decimal _minDecimal(Decimal a, Decimal b) => a.compareTo(b) <= 0 ? a : b;

  Decimal _divide(Decimal a, Decimal b, {required int scale}) {
    return (a / b).toDecimal(scaleOnInfinitePrecision: scale);
  }

  void _validateQuoteInput(Decimal amount, Decimal slippageCap) {
    if (amount != amount.truncate(scale: 8)) {
      throw const SwapQuoteUnavailableException(
        'Trade amounts support up to eight decimal places.',
      );
    }
    if (slippageCap < Decimal.zero || slippageCap > Decimal.one) {
      throw const SwapQuoteUnavailableException('Invalid price tolerance.');
    }
  }
}
