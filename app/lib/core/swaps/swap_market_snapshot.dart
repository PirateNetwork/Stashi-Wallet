import 'package:decimal/decimal.dart';

import 'swap_models.dart';

/// Top-of-book facts from independently advertised maker orders.
///
/// A decentralized book can be crossed: bids and asks are not automatically
/// matched by a central exchange. Keep those offers, but do not present their
/// negative gap as a normal market spread. The midpoint is indicative; it
/// establishes neither a completed trade nor an executable offer.
class SwapMarketSnapshot {
  const SwapMarketSnapshot._({required this.bestAsk, required this.bestBid});

  factory SwapMarketSnapshot.fromLevels({
    required List<SwapOrderbookLevel> asks,
    required List<SwapOrderbookLevel> bids,
  }) {
    Decimal? bestAsk;
    Decimal? bestBid;
    for (final level in asks) {
      if (level.arrrAmount > Decimal.zero &&
          level.priceRelPerArrr > Decimal.zero &&
          (bestAsk == null || level.priceRelPerArrr < bestAsk)) {
        bestAsk = level.priceRelPerArrr;
      }
    }
    for (final level in bids) {
      if (level.arrrAmount > Decimal.zero &&
          level.priceRelPerArrr > Decimal.zero &&
          (bestBid == null || level.priceRelPerArrr > bestBid)) {
        bestBid = level.priceRelPerArrr;
      }
    }
    return SwapMarketSnapshot._(bestAsk: bestAsk, bestBid: bestBid);
  }

  final Decimal? bestAsk;
  final Decimal? bestBid;

  bool get isCrossed =>
      bestAsk != null && bestBid != null && bestBid! > bestAsk!;

  Decimal? get spread => bestAsk != null && bestBid != null && !isCrossed
      ? bestAsk! - bestBid!
      : null;

  Decimal? get midPrice => bestAsk == null || bestBid == null
      ? null
      : ((bestAsk! + bestBid!) / Decimal.fromInt(2)).toDecimal(
          scaleOnInfinitePrecision: 16,
        );
}
