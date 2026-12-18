import 'package:decimal/decimal.dart';
import 'package:rational/rational.dart';

import '../i18n/arb_text_localizer.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_trade_numbers.dart';
import 'swap_fee_policy.dart';
import 'swap_models.dart';

class SwapQuoteUnavailableException implements Exception {
  const SwapQuoteUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef _Match = ({String uuid, Rational minimum, SwapMatchAmounts amounts});

class SwapQuoteEngine {
  const SwapQuoteEngine();

  static final Decimal defaultSlippageCap = Decimal.parse('0.03');

  /// How much of the larger request can the smaller quote's makers fill?
  /// Recompute from their advertised volumes: reserving the final maker's
  /// minimum may have reduced the preceding fills in the larger quote.
  Decimal marketCapacityForMakers(
    SwapPlan request,
    List<SwapMarketFill> fills,
    List<SwapOrderbookLevel> offers,
  ) {
    final ids = fills.map((fill) => fill.orderId).whereType<String>().toSet();
    final selected = offers.where((offer) => ids.contains(offer.orderId));
    return _marketAtLimit(
      request,
      selected.toList(),
      request.slippageCap,
      null,
    ).marketPayAmount;
  }

  /// The smallest selectable limit covering the requested principal in this
  /// snapshot. Use the same matching rules as a fresh market quote. Fees and
  /// the live book still need to be checked before the user can accept it.
  Decimal? fullAmountLimitPercent(
    SwapPlan plan,
    List<SwapOrderbookLevel> offers, {
    Decimal? minimumPayment,
  }) {
    final maximum = Decimal.fromInt(maxSwapSlippagePercent).shift(-2);
    if (!plan.hasLimitRemainder ||
        plan.slippageCap >= maximum ||
        plan.fills.length >= maxSwapTakerLegs) {
      return null;
    }
    final SwapPlan wider;
    try {
      wider = _marketAtLimit(plan, offers, maximum, minimumPayment);
    } on SwapQuoteUnavailableException {
      return null;
    }
    if (wider.hasLimitRemainder) return null;
    final reference = plan.referencePriceRelPerArrr.toRational();
    final buy = plan.side == SwapSide.buyArrr;
    var worst = Rational.zero;
    for (final leg in wider.executionLegs) {
      final price = leg.matchAmounts!.price;
      final distance = buy ? price - reference : reference - price;
      if (distance > worst) worst = distance;
    }
    // A rounded-down limit can exclude the very last offer.
    final tenths = (worst * Rational.fromInt(1000) / reference).ceil();
    final percent = Decimal.fromBigInt(tenths).shift(-1);
    return percent > plan.slippageCap.shift(2) ? percent : null;
  }

  SwapPlan withMarketExecutionLegs(
    SwapPlan indicative,
    List<SwapOrderbookLevel> offers, {
    Decimal? minimumPayment,
  }) {
    final pay = indicative.side == SwapSide.buyArrr
        ? indicative.pair.relAsset
        : indicative.pair.baseAsset;
    final minimum = minimumPayment ?? SwapFeePolicy.minimumTakerPayment(pay);
    if (indicative.plannedPayAmount < minimum) {
      throw UncollectibleTakerFee(pay, minimum);
    }
    if (minimumPayment == null &&
        indicative.fills.length == 1 &&
        indicative.marketPayAmount >= minimum) {
      return indicative;
    }
    final plan = _marketAtLimit(
      indicative,
      offers,
      indicative.slippageCap,
      minimum,
    );
    if (plan.hasMarketFill) return plan;

    // Do not let an unusable best price silently widen the user's limit.
    final wider = fullAmountLimitPercent(plan, offers, minimumPayment: minimum);
    throw SwapQuoteUnavailableException(
      wider == null
          ? 'No available orders'.tr
          : 'Try {percent}% for the full amount. You may get a worse price.'
                .trArgs({'percent': wider.toStringAsFixed(1)}),
    );
  }

  SwapPlan _marketAtLimit(
    SwapPlan indicative,
    List<SwapOrderbookLevel> offers,
    Decimal cap,
    Decimal? minimumPayment,
  ) {
    final buy = indicative.side == SwapSide.buyArrr;
    final reference = indicative.referencePriceRelPerArrr;
    final amount = indicative.plannedPayAmount;
    final legs = _takeOffers(
      side: indicative.side,
      pair: indicative.pair,
      amount: amount,
      price: reference * (buy ? Decimal.one + cap : Decimal.one - cap),
      offers: offers,
      market: true,
      minimumPayment: minimumPayment,
    );
    final arrr = legs.fold(Decimal.zero, (sum, leg) => sum + leg.arrrAmount);
    final rel = legs.fold(Decimal.zero, (sum, leg) => sum + leg.relAmount);
    final average = legs.isEmpty ? reference : _divide(rel, arrr, scale: 12);
    return SwapPlan(
      side: indicative.side,
      pair: indicative.pair,
      referencePriceLtcPerArrr: reference,
      marketArrrAmount: arrr,
      marketLtcAmount: rel,
      remainderLtcAmount: buy ? amount - rel : Decimal.zero,
      remainderArrrAmount: buy ? Decimal.zero : amount - arrr,
      slippageCap: cap,
      realizedSlippage: _divide(
        buy ? average - reference : reference - average,
        reference,
        scale: 8,
      ),
      fills: _fills(legs),
      appFeeArrrAmount: Decimal.zero,
      executionLegs: legs,
      keepRelInSwapBalance: indicative.keepRelInSwapBalance,
    );
  }

  List<SwapMarketFill> _fills(List<SwapExecutionLeg> legs) => [
    for (final leg in legs)
      SwapMarketFill(
        priceLtcPerArrr: leg.priceRelPerArrr,
        arrrAmount: leg.arrrAmount,
        ltcAmount: leg.relAmount,
        orderId: leg.orderId,
      ),
  ];

  Decimal _ceilToAtom(Rational value) {
    final floor = kdfAtomicAmount(value);
    return floor.toRational() == value ? floor : floor + Decimal.one.shift(-8);
  }

  /// Taking the entire best offer can leave less than the last maker's
  /// minimum. Release just enough principal, starting at the worst price.
  /// Keep the original matches intact if their minima prevent a full fill.
  bool _reserveForLastFill(List<_Match> matches, SwapSide side, Decimal extra) {
    final buy = side == SwapSide.buyArrr;
    var needed = extra;
    final replacements = <int, _Match>{};
    for (var i = matches.length - 1; i >= 0; i--) {
      final previous = matches[i];
      final old = previous.amounts;
      final price = old.price;
      final paid = kdfAtomicAmount(buy ? old.rel : old.arrr);
      final minimum = _ceilToAtom(
        buy ? previous.minimum * price : previous.minimum,
      );
      if (paid <= minimum) continue;
      final release = _minDecimal(paid - minimum, needed);
      final budget = (paid - release).toRational();
      final base = buy ? budget / price : budget;
      if (kdfAtomicAmount(base) <= Decimal.zero ||
          kdfAtomicAmount(base * price) <= Decimal.zero) {
        continue;
      }
      replacements[i] = (
        uuid: previous.uuid,
        minimum: previous.minimum,
        amounts: SwapMatchAmounts(arrr: base, rel: base * price),
      );
      needed -= release;
      if (needed == Decimal.zero) {
        for (final change in replacements.entries) {
          matches[change.key] = change.value;
        }
        return true;
      }
    }
    return false;
  }

  List<SwapExecutionLeg> _takeOffers({
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
    required List<SwapOrderbookLevel> offers,
    required bool market,
    Decimal? minimumPayment,
  }) {
    final buy = side == SwapSide.buyArrr;
    final priceLimit = price.toRational();
    final floor =
        (minimumPayment ??
                SwapFeePolicy.minimumTakerPayment(
                  buy ? pair.relAsset : pair.baseAsset,
                ))
            .toRational();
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
    final matches = <_Match>[];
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
      final makerMinimum = kdfOrderbookNumber(offer, 'base_min_volume');
      // Unknown minimum is not evidence that an advertised partial amount can
      // be matched. Keep that volume in the maker remainder instead.
      if (makerMinimum == null || makerMinimum < Rational.zero) continue;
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
      // Maker limits are in ARRR. For a buy, convert the payment floor at
      // this offer's exact price before reserving volume for later fills.
      final feeMinimum = buy ? floor / exactPrice : floor;
      final min = makerMinimum > feeMinimum ? makerMinimum : feeMinimum;
      // Taking a complete inverse bid must preserve its exact maker volume.
      // Rounding to eight places before matching can put it below a min=max
      // advertisement even though the native builder spends the floored atoms.
      final fullPay = kdfAtomicAmount(buy ? maximum * exactPrice : maximum);
      final pay = _minDecimal(remaining, fullPay);
      if (pay <= Decimal.zero || min > maximum) continue;
      Rational matchingVolume(Decimal budget) {
        if (budget == fullPay) return maximum;
        final volume = buy
            ? budget.toRational() / exactPrice
            : budget.toRational();
        // A targeted market buy specifies its pay budget exactly. Truncating
        // ARRR before matching could leave one unspendable quote-coin atom.
        return market ? volume : kdfAtomicAmount(volume).toRational();
      }

      var volume = matchingVolume(pay);
      if (market && volume < min) {
        final minPay = buy ? min * exactPrice : min;
        final needed = _minDecimal(_ceilToAtom(minPay), fullPay);
        if (needed <= remaining || needed > amount) continue;
        volume = matchingVolume(needed);
        if (volume < min ||
            volume > maximum ||
            kdfAtomicAmount(volume) <= Decimal.zero ||
            kdfAtomicAmount(volume * exactPrice) <= Decimal.zero) {
          continue;
        }
        if (_reserveForLastFill(matches, side, needed - remaining)) {
          remaining = needed;
        } else if (amount <= fullPay && remaining.toRational() < floor) {
          // When the budget cannot support two minima, a single later
          // offer within the original price limit can still fill it.
          volume = matchingVolume(amount);
          matches.clear();
          remaining = amount;
        } else {
          continue;
        }
      }
      if (volume < min || volume > maximum || volume <= Rational.zero) continue;
      final matching = SwapMatchAmounts(arrr: volume, rel: volume * exactPrice);
      final arrr = kdfAtomicAmount(matching.arrr);
      final rel = kdfAtomicAmount(matching.rel);
      if (arrr <= Decimal.zero ||
          rel <= Decimal.zero ||
          (buy ? rel > remaining : arrr > remaining)) {
        continue;
      }
      if (matches.length >= maxSwapTakerLegs) {
        throw const SwapQuoteUnavailableException(
          'This order spans too many offers. Reduce the amount and try again.',
        );
      }
      matches.add((uuid: uuid, minimum: min, amounts: matching));
      remaining -= buy ? rel : arrr;
    }
    return [
      for (final match in matches)
        SwapExecutionLeg(
          arrrAmount: kdfAtomicAmount(match.amounts.arrr),
          relAmount: kdfAtomicAmount(match.amounts.rel),
          priceRelPerArrr: match.amounts.price.toDecimal(
            scaleOnInfinitePrecision: 16,
          ),
          orderId: match.uuid,
          matchAmounts: match.amounts,
        ),
    ];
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
    Decimal? minimumPayment,
  }) {
    _validateQuoteInput(amount, Decimal.zero);
    if (amount <= Decimal.zero || price <= Decimal.zero) {
      throw const SwapQuoteUnavailableException(
        'Enter a positive order amount and price.',
      );
    }
    final buy = side == SwapSide.buyArrr;
    final legs = _takeOffers(
      side: side,
      pair: pair,
      amount: amount,
      price: price,
      offers: offers,
      market: false,
      minimumPayment: minimumPayment,
    );
    final fills = _fills(legs);
    final marketArrr = legs.fold(
      Decimal.zero,
      (sum, leg) => sum + leg.arrrAmount,
    );
    final marketRel = legs.fold(
      Decimal.zero,
      (sum, leg) => sum + leg.relAmount,
    );
    final remaining = amount - (buy ? marketRel : marketArrr);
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
