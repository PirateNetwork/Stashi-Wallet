import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_orderbook_depth.dart';

SwapOrderbookLevel _level(String price, String amount) => SwapOrderbookLevel(
  priceLtcPerArrr: Decimal.parse(price),
  arrrAmount: Decimal.parse(amount),
);

Decimal _sumAmount(List<SwapDepthLevel> rows) =>
    rows.fold(Decimal.zero, (sum, row) => sum + row.amount);
Decimal _sumCost(List<SwapDepthLevel> rows) =>
    rows.fold(Decimal.zero, (sum, row) => sum + row.cost);

void main() {
  test(
    'near-market depth excludes disclosed outliers without erasing orders',
    () {
      final asks = [
        _level('1.01', '3'),
        _level('1.02', '5'),
        _level('1000', '1000000'),
      ];
      final bids = [
        _level('1', '2'),
        _level('0.99', '4'),
        _level('0.001', '2000000'),
      ];
      final near = SwapDepthChartData.fromLevels(asks: asks, bids: bids);
      expect(near.ordersOutsideView, 2);
      expect(near.minimumPrice, Decimal.parse('0.99'));
      expect(near.maximumPrice, Decimal.parse('1.02'));
      expect(near.asks.last.cumulativeAmount, Decimal.fromInt(8));
      expect(near.asks.last.cumulativeCost, Decimal.parse('8.13'));
      final full = SwapDepthChartData.fromLevels(
        asks: asks,
        bids: bids,
        fullRange: true,
      );
      expect(full.ordersOutsideView, 0);
      expect(full.minimumPrice, Decimal.parse('0.001'));
      expect(full.maximumPrice, Decimal.fromInt(1000));
      expect(full.bids.last.cumulativeAmount, Decimal.fromInt(2000006));
      expect(asks, hasLength(3));
      expect(bids, hasLength(3));
    },
  );

  test(
    'chart depth aggregates identical prices and preserves crossed quotes',
    () {
      final data = SwapDepthChartData.fromLevels(
        asks: [_level('1', '3'), _level('1', '5')],
        bids: [_level('1.01', '7'), _level('0', '1000000')],
      );
      expect(data.asks.single.amount, Decimal.fromInt(8));
      expect(data.asks.single.cost, Decimal.fromInt(8));
      expect(data.bids.single.price, Decimal.parse('1.01'));
      expect(data.ordersOutsideView, 0);
      expect(data.maximumAmount, Decimal.fromInt(8));
      final empty = SwapDepthChartData.fromLevels(
        asks: const [],
        bids: const [],
      );
      expect(empty.maximumAmount, Decimal.zero);
      expect(empty.minimumPrice, isNull);
    },
  );
  test('all groupings conserve original amounts and exact order costs', () {
    final raw = [
      _level('0.00250001', '17.12345678'),
      _level('0.00250199', '0.00000001'),
      _level('0.002509', '23.75'),
      _level('0.00251', '60'),
    ];
    final originalAmount = raw.fold(
      Decimal.zero,
      (sum, level) => sum + level.arrrAmount,
    );
    final originalCost = raw.fold(
      Decimal.zero,
      (sum, level) => sum + level.priceRelPerArrr * level.arrrAmount,
    );
    for (final bid in [false, true]) {
      for (final tick in ['0.00000001', '0.000001', '0.00001', '0.001', '1']) {
        final rows = aggregateSwapDepth(raw, Decimal.parse(tick), isBid: bid);
        expect(_sumAmount(rows), originalAmount);
        expect(_sumCost(rows), originalCost);
        expect(rows.last.cumulativeAmount, originalAmount);
        expect(rows.last.cumulativeCost, originalCost);
        expect(
          rows.last.cumulativeAveragePrice,
          (originalCost / originalAmount).toDecimal(
            scaleOnInfinitePrecision: 16,
          ),
        );
      }
    }
  });

  test('grouping floors bids, ceils asks and preserves exact boundaries', () {
    final raw = [
      _level('0.00250001', '10'),
      _level('0.00250999', '20'),
      _level('0.00251', '30'),
    ];
    final asks = aggregateSwapDepth(
      raw,
      Decimal.parse('0.00001'),
      isBid: false,
    );
    expect(asks, hasLength(1));
    expect(asks.single.price, Decimal.parse('0.00251'));
    expect(asks.single.minimumPrice, Decimal.parse('0.00250001'));
    expect(asks.single.maximumPrice, Decimal.parse('0.00251'));
    final bids = aggregateSwapDepth(raw, Decimal.parse('0.00001'), isBid: true);
    expect(bids.map((row) => row.price), [
      Decimal.parse('0.00251'),
      Decimal.parse('0.0025'),
    ]);
  });

  test('sub-tick bids form one honest positive-price interval', () {
    final rows = aggregateSwapDepth(
      [_level('0.01', '2'), _level('0.09', '3'), _level('0.1', '5')],
      Decimal.parse('0.1'),
      isBid: true,
    );
    expect(rows, hasLength(2));
    expect(rows.first.price, Decimal.parse('0.1'));
    expect(rows.first.zeroBucketUpperBound, isNull);
    expect(rows.last.zeroBucketUpperBound, Decimal.parse('0.1'));
    expect(rows.last.minimumPrice, Decimal.parse('0.01'));
    expect(rows.last.maximumPrice, Decimal.parse('0.09'));
    expect(rows.last.price, Decimal.parse('0.01'));
    expect(rows.last.amount, Decimal.fromInt(5));
    expect(rows.last.cost, Decimal.parse('0.29'));
    expect(rows.last.cumulativeAmount, Decimal.fromInt(10));
    expect(rows.last.cumulativeCost, Decimal.parse('0.79'));
    expect(rows.every((row) => row.price > Decimal.zero), isTrue);
  });

  test('cumulative statistics start at the best actual price on each side', () {
    final asks = aggregateSwapDepth(
      [_level('0.002501', '111'), _level('0.0025', '75')],
      Decimal.parse('0.000001'),
      isBid: false,
    );
    expect(asks.first.cumulativeAmount, Decimal.fromInt(75));
    expect(asks.last.cumulativeAmount, Decimal.fromInt(186));
    expect(asks.last.cumulativeCost, Decimal.parse('0.465111'));
    expect(
      asks.last.cumulativeAveragePrice,
      (Decimal.parse('0.465111') / Decimal.fromInt(186)).toDecimal(
        scaleOnInfinitePrecision: 16,
      ),
    );
    final bids = aggregateSwapDepth(
      [_level('0.002497', '90'), _level('0.002498', '60')],
      Decimal.parse('0.000001'),
      isBid: true,
    );
    expect(bids.first.price, Decimal.parse('0.002498'));
    expect(bids.last.cumulativeCost, Decimal.parse('0.37461'));
  });

  test('invalid orders do not enter depth, cost or grouping bounds', () {
    final raw = [
      _level('0', '10'),
      _level('-0.0025', '10'),
      _level('0.0025', '0'),
      _level('0.0025', '-10'),
      _level('0.0025', '10'),
    ];
    final rows = aggregateSwapDepth(
      raw,
      Decimal.parse('0.00001'),
      isBid: false,
    );
    expect(rows.single.amount, Decimal.fromInt(10));
    expect(rows.single.cost, Decimal.parse('0.025'));
    expect(aggregateSwapDepth(raw, Decimal.zero, isBid: false), isEmpty);
    expect(
      aggregateSwapDepth(raw, Decimal.parse('-0.1'), isBid: false),
      isEmpty,
    );
  });

  test('available grouping steps follow the lowest best quote per market', () {
    final steps = swapOrderbookGroupingSteps(
      asks: [_level('0.0025', '1')],
      bids: [_level('0.002498', '1'), _level('0.00000001', '1')],
    );
    expect(steps.first, Decimal.parse('0.00000001'));
    expect(steps.last, Decimal.parse('0.001'));
    final varrr = swapOrderbookGroupingSteps(
      asks: [_level('1.0001', '1')],
      bids: [_level('1', '1')],
    );
    expect(varrr.last, Decimal.one);
    final oneSided = swapOrderbookGroupingSteps(
      asks: [_level('0.05', '1')],
      bids: const [],
    );
    expect(oneSided.last, Decimal.parse('0.01'));
  });

  test('empty, tiny and extreme markets have bounded grouping choices', () {
    expect(
      swapOrderbookGroupingSteps(asks: const [], bids: const []).last,
      Decimal.parse('0.001'),
    );
    expect(
      swapOrderbookGroupingSteps(
        asks: [_level('0.000000000001', '1')],
        bids: const [],
      ),
      [Decimal.parse('0.00000001')],
    );
    final enormous = swapOrderbookGroupingSteps(
      asks: [_level('1000000000000000000000000', '1')],
      bids: const [],
    );
    expect(enormous, hasLength(17));
    expect(enormous.last, Decimal.fromInt(100000000));
    expect(isSwapOrderbookGroupingStep(Decimal.parse('0.00000001')), isTrue);
    expect(isSwapOrderbookGroupingStep(Decimal.fromInt(100000000)), isTrue);
    for (final value in ['0', '-1', '0.000000001', '0.02', '1000000000']) {
      expect(isSwapOrderbookGroupingStep(Decimal.parse(value)), isFalse);
    }
  });

  test('display formatting never erases a positive sub-unit amount', () {
    expect(swapMarketNumber(Decimal.parse('0.000000001')), '<0.00000001');
    expect(swapMarketNumber(Decimal.parse('0.00000001')), '0.00000001');
  });
}
