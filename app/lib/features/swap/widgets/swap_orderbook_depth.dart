import 'package:decimal/decimal.dart';

import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_market_snapshot.dart';
import '../../../core/swaps/swap_models.dart';

/// Exact depth within the chosen price window. Outlying orders remain in the
/// order book and in the full-range view; they do not flatten the near view.
class SwapDepthChartData {
  const SwapDepthChartData._({
    required this.asks,
    required this.bids,
    required this.ordersOutsideView,
  });

  factory SwapDepthChartData.fromLevels({
    required List<SwapOrderbookLevel> asks,
    required List<SwapOrderbookLevel> bids,
    bool fullRange = false,
  }) {
    bool valid(SwapOrderbookLevel row) =>
        row.priceRelPerArrr > Decimal.zero && row.arrrAmount > Decimal.zero;
    final validAsks = asks.where(valid).toList();
    final validBids = bids.where(valid).toList();
    final market = SwapMarketSnapshot.fromLevels(
      asks: validAsks,
      bids: validBids,
    );
    final anchors = [
      market.bestAsk,
      market.bestBid,
    ].whereType<Decimal>().toList()..sort();
    Decimal? minimum;
    Decimal? maximum;
    if (!fullRange && anchors.isNotEmpty) {
      minimum = anchors.first * Decimal.parse('0.8');
      maximum = anchors.last * Decimal.parse('1.2');
    }
    bool visible(SwapOrderbookLevel row) =>
        minimum == null ||
        (row.priceRelPerArrr >= minimum && row.priceRelPerArrr <= maximum!);
    final shownAsks = validAsks.where(visible).toList();
    final shownBids = validBids.where(visible).toList();
    return SwapDepthChartData._(
      asks: _exactDepth(shownAsks, isBid: false),
      bids: _exactDepth(shownBids, isBid: true),
      ordersOutsideView:
          validAsks.length +
          validBids.length -
          shownAsks.length -
          shownBids.length,
    );
  }

  final List<SwapDepthLevel> asks;
  final List<SwapDepthLevel> bids;
  final int ordersOutsideView;

  bool get hasOrders => asks.isNotEmpty || bids.isNotEmpty;

  Decimal? get minimumPrice {
    final ask = asks.firstOrNull?.price;
    final bid = bids.lastOrNull?.price;
    return ask == null || (bid != null && bid < ask) ? bid : ask;
  }

  Decimal? get maximumPrice {
    final ask = asks.lastOrNull?.price;
    final bid = bids.firstOrNull?.price;
    return ask == null || (bid != null && bid > ask) ? bid : ask;
  }

  Decimal get maximumAmount {
    final ask = asks.lastOrNull?.cumulativeAmount ?? Decimal.zero;
    final bid = bids.lastOrNull?.cumulativeAmount ?? Decimal.zero;
    return ask > bid ? ask : bid;
  }
}

List<SwapDepthLevel> _exactDepth(
  List<SwapOrderbookLevel> raw, {
  required bool isBid,
}) {
  final sorted = raw.toList()
    ..sort(
      (a, b) => isBid
          ? b.priceRelPerArrr.compareTo(a.priceRelPerArrr)
          : a.priceRelPerArrr.compareTo(b.priceRelPerArrr),
    );
  final amounts = <Decimal, Decimal>{};
  for (final row in sorted) {
    amounts.update(
      row.priceRelPerArrr,
      (amount) => amount + row.arrrAmount,
      ifAbsent: () => row.arrrAmount,
    );
  }
  var amount = Decimal.zero;
  var cost = Decimal.zero;
  final result = <SwapDepthLevel>[];
  for (final entry in amounts.entries) {
    amount += entry.value;
    final orderCost = entry.key * entry.value;
    cost += orderCost;
    result.add(
      SwapDepthLevel(
        price: entry.key,
        amount: entry.value,
        cost: orderCost,
        cumulativeAmount: amount,
        cumulativeCost: cost,
      ),
    );
  }
  return List.unmodifiable(result);
}

/// A display bucket whose accounting always uses the original order prices.
class SwapDepthLevel {
  SwapDepthLevel({
    required this.price,
    required this.amount,
    required this.cost,
    Decimal? cumulativeAmount,
    Decimal? cumulativeCost,
    Decimal? minimumPrice,
    Decimal? maximumPrice,
    this.zeroBucketUpperBound,
  }) : cumulativeAmount = cumulativeAmount ?? amount,
       cumulativeCost = cumulativeCost ?? cost,
       minimumPrice = minimumPrice ?? price,
       maximumPrice = maximumPrice ?? price;

  /// Conservative bucket boundary for price selection. A sub-tick bid bucket
  /// uses its lowest actual positive price; its label must show the range.
  final Decimal price;
  final Decimal amount;
  final Decimal cost;
  final Decimal cumulativeAmount;
  final Decimal cumulativeCost;
  final Decimal minimumPrice;
  final Decimal maximumPrice;

  /// A bid interval beginning at zero is displayed as `< upper`, never `0`.
  final Decimal? zeroBucketUpperBound;

  Decimal get cumulativeAveragePrice => cumulativeAmount > Decimal.zero
      ? (cumulativeCost / cumulativeAmount).toDecimal(
          scaleOnInfinitePrecision: 16,
        )
      : Decimal.zero;
}

class _DepthBucket {
  _DepthBucket(SwapOrderbookLevel level)
    : amount = level.arrrAmount,
      cost = level.priceRelPerArrr * level.arrrAmount,
      minimumPrice = level.priceRelPerArrr,
      maximumPrice = level.priceRelPerArrr;

  Decimal amount;
  Decimal cost;
  Decimal minimumPrice;
  Decimal maximumPrice;

  void add(SwapOrderbookLevel level) {
    amount += level.arrrAmount;
    cost += level.priceRelPerArrr * level.arrrAmount;
    if (level.priceRelPerArrr < minimumPrice) {
      minimumPrice = level.priceRelPerArrr;
    }
    if (level.priceRelPerArrr > maximumPrice) {
      maximumPrice = level.priceRelPerArrr;
    }
  }
}

List<SwapDepthLevel> aggregateSwapDepth(
  List<SwapOrderbookLevel> raw,
  Decimal tick, {
  required bool isBid,
}) {
  if (tick <= Decimal.zero) return const [];
  final buckets = <BigInt, _DepthBucket>{};
  for (final level in raw) {
    if (level.priceRelPerArrr <= Decimal.zero ||
        level.arrrAmount <= Decimal.zero) {
      continue;
    }
    final steps = level.priceRelPerArrr / tick;
    final whole = steps.numerator ~/ steps.denominator;
    final index = !isBid && steps.numerator % steps.denominator != BigInt.zero
        ? whole + BigInt.one
        : whole;
    final bucket = buckets[index];
    if (bucket == null) {
      buckets[index] = _DepthBucket(level);
    } else {
      bucket.add(level);
    }
  }
  final indices = buckets.keys.toList()
    ..sort((a, b) => isBid ? b.compareTo(a) : a.compareTo(b));
  var amount = Decimal.zero;
  var cost = Decimal.zero;
  final rows = <SwapDepthLevel>[];
  for (final index in indices) {
    final bucket = buckets[index]!;
    amount += bucket.amount;
    cost += bucket.cost;
    rows.add(
      SwapDepthLevel(
        price: index == BigInt.zero
            ? bucket.minimumPrice
            : tick * Decimal.fromBigInt(index),
        amount: bucket.amount,
        cost: bucket.cost,
        cumulativeAmount: amount,
        cumulativeCost: cost,
        minimumPrice: bucket.minimumPrice,
        maximumPrice: bucket.maximumPrice,
        zeroBucketUpperBound: index == BigInt.zero ? tick : null,
      ),
    );
  }
  return List.unmodifiable(rows);
}

final _groupingSteps = List<Decimal>.unmodifiable([
  for (var exponent = -8; exponent <= 8; exponent++)
    if (exponent < 0)
      Decimal.parse('0.${'0' * (-exponent - 1)}1')
    else
      Decimal.fromBigInt(BigInt.from(10).pow(exponent)),
]);

bool isSwapOrderbookGroupingStep(Decimal value) =>
    _groupingSteps.contains(value);

/// Display grouping follows the market scale, never the order-entry precision.
/// Keep the finest option for sub-unit prices; the model labels those bands.
List<Decimal> swapOrderbookGroupingSteps({
  required List<SwapOrderbookLevel> asks,
  required List<SwapOrderbookLevel> bids,
}) {
  Decimal? bestAsk;
  Decimal? bestBid;
  for (final level in asks) {
    if (level.priceRelPerArrr > Decimal.zero &&
        level.arrrAmount > Decimal.zero &&
        (bestAsk == null || level.priceRelPerArrr < bestAsk)) {
      bestAsk = level.priceRelPerArrr;
    }
  }
  for (final level in bids) {
    if (level.priceRelPerArrr > Decimal.zero &&
        level.arrrAmount > Decimal.zero &&
        (bestBid == null || level.priceRelPerArrr > bestBid)) {
      bestBid = level.priceRelPerArrr;
    }
  }
  final reference = bestAsk == null
      ? bestBid
      : bestBid == null || bestAsk < bestBid
      ? bestAsk
      : bestBid;
  final ceiling = reference ?? Decimal.parse('0.001');
  final steps = _groupingSteps.where((step) => step <= ceiling).toList();
  return List.unmodifiable(steps.isEmpty ? [_groupingSteps.first] : steps);
}

String swapMarketNumber(Decimal value, {int decimals = 8}) {
  final shown = formatSwapAmount(value, fractionDigits: decimals);
  if (value > Decimal.zero && Decimal.parse(shown) == Decimal.zero) {
    return '<0.${'0' * (decimals - 1)}1';
  }
  return shown;
}
