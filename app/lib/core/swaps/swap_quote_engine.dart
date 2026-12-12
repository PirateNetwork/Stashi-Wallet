import 'package:decimal/decimal.dart';

import '../i18n/arb_text_localizer.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_trade_numbers.dart';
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

  /// The first selectable limit that reaches another compatible offer.
  /// This uses the same snapshot, minimums and exact matching volumes as the
  /// order planner. It does not imply that the whole order would fill.
  Decimal? nextOfferLimitPercent(
    SwapPlan plan,
    List<SwapOrderbookLevel> offers,
  ) {
    final maximum = Decimal.fromInt(maxSwapSlippagePercent).shift(-2);
    if (!plan.hasLimitRemainder ||
        plan.slippageCap >= maximum ||
        plan.fills.length >= maxSwapTakerLegs) {
      return null;
    }
    final buy = plan.side == SwapSide.buyArrr;
    final reference = plan.referencePriceRelPerArrr;
    final SwapPlan wider;
    try {
      wider = planLimit(
        side: plan.side,
        pair: plan.pair,
        amount: plan.plannedPayAmount,
        price:
            reference * (buy ? Decimal.one + maximum : Decimal.one - maximum),
        offers: offers,
      );
    } on SwapQuoteUnavailableException {
      // An unplannable larger order says nothing about the protected quote.
      return null;
    }
    if (wider.marketPayAmount <= plan.marketPayAmount) return null;
    final bound = plan.executionPriceLimit.toRational();
    for (final leg in wider.executionLegs) {
      final amounts = leg.matchAmounts;
      if (amounts == null) continue;
      final price = amounts.rel / amounts.arrr;
      if (buy ? price > bound : price < bound) {
        // The editor accepts tenths of a percent. Rounding down could leave
        // this very offer outside the displayed limit.
        final distance =
            (price - reference.toRational()).abs() / reference.toRational();
        final tenths = (distance * Decimal.fromInt(1000).toRational()).ceil();
        return Decimal.fromBigInt(tenths).shift(-1);
      }
    }
    return null;
  }

  SwapPlan withMarketExecutionLegs(
    SwapPlan indicative,
    List<SwapOrderbookLevel> offers,
  ) {
    if (indicative.fills.length < 2) return indicative;
    final bound =
        indicative.referencePriceRelPerArrr *
        (indicative.side == SwapSide.buyArrr
            ? Decimal.one + indicative.slippageCap
            : Decimal.one - indicative.slippageCap);
    final targeted = planLimit(
      side: indicative.side,
      pair: indicative.pair,
      amount: indicative.plannedPayAmount,
      price: bound,
      offers: offers,
      keepRelInSwapBalance: indicative.keepRelInSwapBalance,
    );
    if (!targeted.hasMarketFill ||
        targeted.fills.length < indicative.fills.length ||
        targeted.marketArrrAmount < indicative.marketArrrAmount) {
      throw const SwapQuoteUnavailableException(
        'Some offers cannot fill this amount. Reduce the amount or place a limit order.',
      );
    }
    return SwapPlan(
      side: indicative.side,
      pair: indicative.pair,
      referencePriceLtcPerArrr: indicative.referencePriceLtcPerArrr,
      marketArrrAmount: targeted.marketArrrAmount,
      marketLtcAmount: targeted.marketRelAmount,
      remainderLtcAmount: targeted.remainderRelAmount,
      remainderArrrAmount: targeted.remainderArrrAmount,
      slippageCap: indicative.slippageCap,
      realizedSlippage: indicative.realizedSlippage,
      fills: targeted.fills,
      appFeeArrrAmount: Decimal.zero,
      executionLegs: targeted.executionLegs
          .where((leg) => !leg.isMaker)
          .toList(growable: false),
      keepRelInSwapBalance: indicative.keepRelInSwapBalance,
    );
  }

  /// Plan one targeted taker request per compatible offer and one maker
  /// remainder. KDF cannot combine several makers in a single taker swap.
  SwapPlan planLimit({
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
    required List<SwapOrderbookLevel> offers,
    bool keepRelInSwapBalance = false,
  }) {
    _validateQuoteInput(amount, Decimal.zero);
    if (amount <= Decimal.zero || price <= Decimal.zero) {
      throw const SwapQuoteUnavailableException(
        'Enter a positive order amount and price.',
      );
    }
    final buy = side == SwapSide.buyArrr;
    final priceLimit = price.toRational();
    final sorted = offers.toList()
      ..sort((a, b) {
        final priceOrder = buy
            ? a.priceRelPerArrr.compareTo(b.priceRelPerArrr)
            : b.priceRelPerArrr.compareTo(a.priceRelPerArrr);
        return priceOrder != 0
            ? priceOrder
            : (a.orderId ?? '').compareTo(b.orderId ?? '');
      });
    var remaining = amount;
    var marketArrr = Decimal.zero;
    var marketRel = Decimal.zero;
    final legs = <SwapExecutionLeg>[];
    final fills = <SwapMarketFill>[];
    final seen = <String>{};
    for (final offer in sorted) {
      if (remaining <= Decimal.zero) break;
      final entry = offer.raw['entry'] is Map
          ? Map<String, dynamic>.from(offer.raw['entry'] as Map)
          : offer.raw;
      final uuid = offer.orderId;
      if (entry['is_mine'] == true ||
          uuid == null ||
          !RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(uuid) ||
          !seen.add(uuid) ||
          offer.priceRelPerArrr <= Decimal.zero ||
          offer.arrrAmount <= Decimal.zero) {
        continue;
      }
      final min = kdfOrderbookNumber(offer, 'base_min_volume');
      // Unknown minimum is not evidence that an advertised partial amount can
      // be matched. Keep that volume in the maker remainder instead.
      if (min == null || min < Decimal.zero.toRational()) continue;
      final exactPrice =
          kdfOrderbookNumber(offer, 'price') ??
          offer.priceRelPerArrr.toRational();
      final maximum =
          kdfOrderbookNumber(offer, 'base_max_volume') ??
          offer.arrrAmount.toRational();
      if (exactPrice <= Decimal.zero.toRational() ||
          maximum <= Decimal.zero.toRational() ||
          (buy ? exactPrice > priceLimit : exactPrice < priceLimit)) {
        continue;
      }
      // Taking a complete inverse bid must preserve its exact maker volume.
      // Rounding to eight places before matching can put it below a min=max
      // advertisement even though the native builder spends the floored atoms.
      final fullPay = kdfAtomicAmount(buy ? maximum * exactPrice : maximum);
      final matchingArrr = fullPay <= remaining
          ? maximum
          : kdfAtomicAmount(
              buy
                  ? remaining.toRational() / exactPrice
                  : remaining.toRational(),
            ).toRational();
      if (matchingArrr <= Decimal.zero.toRational()) continue;
      final matching = SwapMatchAmounts(
        arrr: matchingArrr,
        rel: matchingArrr * exactPrice,
      );
      final arrr = kdfAtomicAmount(matching.arrr);
      final rel = kdfAtomicAmount(matching.rel);
      if (matching.arrr < min ||
          matching.arrr > maximum ||
          arrr <= Decimal.zero ||
          rel <= Decimal.zero ||
          (buy ? rel > remaining : arrr > remaining)) {
        continue;
      }
      if (legs.length >= maxSwapTakerLegs) {
        throw const SwapQuoteUnavailableException(
          'This order spans too many offers. Reduce the amount and try again.',
        );
      }
      final leg = SwapExecutionLeg(
        arrrAmount: arrr,
        relAmount: rel,
        priceRelPerArrr: exactPrice.toDecimal(scaleOnInfinitePrecision: 16),
        orderId: uuid,
        matchAmounts: matching,
      );
      legs.add(leg);
      fills.add(
        SwapMarketFill(
          priceLtcPerArrr: leg.priceRelPerArrr,
          arrrAmount: arrr,
          ltcAmount: rel,
          orderId: uuid,
        ),
      );
      remaining -= buy ? rel : arrr;
      marketArrr += arrr;
      marketRel += rel;
    }
    final remainderArrr = buy
        ? _divide(remaining, price, scale: 16).floor(scale: 8)
        : remaining;
    // Reserve one maker operation even when all visible volume can be taken.
    // Its maximum is the original budget; execution subtracts only confirmed
    // successful taker principal before posting the actual unsold remainder.
    final maximumMakerArrr = buy
        ? _divide(amount, price, scale: 16).floor(scale: 8)
        : amount;
    if (maximumMakerArrr > Decimal.zero) {
      legs.add(
        SwapExecutionLeg(
          arrrAmount: maximumMakerArrr,
          relAmount: buy ? amount : (amount * price).floor(scale: 8),
          priceRelPerArrr: price,
          isMaker: true,
        ),
      );
    }
    if (legs.isEmpty) {
      throw const SwapQuoteUnavailableException(
        'Order amount is too small at this price.',
      );
    }
    return SwapPlan(
      side: side,
      pair: pair,
      referencePriceLtcPerArrr: price,
      marketArrrAmount: marketArrr,
      marketLtcAmount: marketRel,
      remainderLtcAmount: buy ? remaining : Decimal.zero,
      remainderArrrAmount: remainderArrr,
      limitPriceLtcPerArrr: price,
      slippageCap: Decimal.zero,
      realizedSlippage: Decimal.zero,
      fills: fills,
      appFeeArrrAmount: Decimal.zero,
      executionLegs: marketArrr > Decimal.zero
          ? List.unmodifiable(legs)
          : const [],
      keepRelInSwapBalance: keepRelInSwapBalance,
    );
  }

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
    bool keepRelInSwapBalance = false,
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
      keepRelInSwapBalance: keepRelInSwapBalance,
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
