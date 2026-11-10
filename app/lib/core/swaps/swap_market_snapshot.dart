import 'package:decimal/decimal.dart';

import 'swap_models.dart';

/// Top-of-book facts from independently advertised maker orders.
///
/// A decentralized book can be crossed: bids and asks are not automatically
/// matched by a central exchange. Keep those offers, but do not present their
/// negative gap or midpoint as a normal market spread or traded price.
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

  Decimal? get midPrice => spread == null
      ? null
      : ((bestAsk! + bestBid!) / Decimal.fromInt(2)).toDecimal(
          scaleOnInfinitePrecision: 16,
        );
}

class SwapQuoteObservation {
  const SwapQuoteObservation._({
    required this.observedAt,
    required this.bestAsk,
    required this.bestBid,
    required this.connectsToPrevious,
  });

  final DateTime observedAt;
  final Decimal? bestAsk;
  final Decimal? bestBid;
  final bool connectsToPrevious;
}

/// Retains only actual, strictly newer observations of advertised quotes.
/// This is session-local quote history, not a record of completed trades.
List<SwapQuoteObservation> recordSwapQuoteObservation(
  List<SwapQuoteObservation> previous, {
  required SwapMarketSnapshot snapshot,
  required DateTime observedAt,
  bool connectsToPrevious = true,
}) {
  if (previous.isNotEmpty && !observedAt.isAfter(previous.last.observedAt)) {
    return previous;
  }
  final updated = [
    ...previous,
    SwapQuoteObservation._(
      observedAt: observedAt.toUtc(),
      bestAsk: snapshot.bestAsk,
      bestBid: snapshot.bestBid,
      connectsToPrevious: connectsToPrevious,
    ),
  ];
  return List.unmodifiable(
    updated.length <= 120 ? updated : updated.sublist(updated.length - 120),
  );
}
