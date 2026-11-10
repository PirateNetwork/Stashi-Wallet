import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_chart.dart';

SwapOrderbookLevel _level(String price) => SwapOrderbookLevel(
  priceLtcPerArrr: Decimal.parse(price),
  arrrAmount: Decimal.one,
);

Widget _app({
  required DateTime at,
  SwapPair pair = SwapPair.arrrLtc,
  List<SwapOrderbookLevel>? asks,
  List<SwapOrderbookLevel>? bids,
  String? error,
  double scale = 1,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme ?? PTheme.dark(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SwapMarketChart(
        key: const ValueKey('market-chart'),
        pair: pair,
        asks: asks ?? [_level('0.0037')],
        bids: bids ?? [_level('0.0043')],
        updatedAt: at,
        error: error,
      ),
    ),
  ),
);

void main() {
  testWidgets('sparse positive quotes never produce a negative price axis', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        at: DateTime.now().toUtc(),
        asks: [_level('100')],
        bids: [_level('0.000001')],
      ),
    );
    expect(find.text('0'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^-\d')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'recorded quote history retains its time and shows stale status',
    (tester) async {
      final at = DateTime.now().toUtc().subtract(const Duration(minutes: 2));
      await tester.pumpWidget(_app(at: at));
      expect(find.text('Market data is stale'), findsOneWidget);
      expect(find.text('Waiting for the next quote.'), findsNothing);
      expect(find.text('Observed quotes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('retained price chart follows its local appearance theme', (
    tester,
  ) async {
    final at = DateTime.now().toUtc();
    final chartMaterial = find
        .descendant(
          of: find.byType(SwapMarketChart),
          matching: find.byType(Material),
        )
        .first;
    await tester.pumpWidget(_app(at: at));
    final darkColor = tester.widget<Material>(chartMaterial).color;
    await tester.pumpWidget(_app(at: at, theme: PTheme.light()));
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(chartMaterial).color, isNot(darkColor));
    expect(find.text('Waiting for the next quote.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'crossed live quotes are visible without invented trade history',
    (tester) async {
      await tester.pumpWidget(_app(at: DateTime.now().toUtc()));
      expect(find.text('Best bid'), findsOneWidget);
      expect(find.text('Best ask'), findsOneWidget);
      expect(find.text('0.0037'), findsOneWidget);
      expect(find.text('0.0043'), findsOneWidget);
      expect(find.text('Waiting for the next quote.'), findsOneWidget);
      expect(find.text('Observed quotes'), findsOneWidget);
      expect(
        find.text('Prices overlap. Compare offers in the order book.'),
        findsOneWidget,
      );
      expect(
        find.text('Based on buy and sell quotes, not completed trades.'),
        findsOneWidget,
      );
      expect(find.text('Mid-price'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'successful observations accumulate and a pair change resets them',
    (tester) async {
      final now = DateTime.now().toUtc();
      await tester.pumpWidget(
        _app(at: now.subtract(const Duration(seconds: 20))),
      );
      await tester.pumpWidget(_app(at: now));
      expect(find.text('Waiting for the next quote.'), findsNothing);
      await tester.pumpWidget(_app(at: now, pair: SwapPair.arrrVarrr));
      expect(find.text('Waiting for the next quote.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed snapshots do not become new price observations', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    await tester.pumpWidget(
      _app(at: now.subtract(const Duration(seconds: 20))),
    );
    await tester.pumpWidget(_app(at: now, error: 'Unavailable'));
    expect(find.text('Market data is stale'), findsOneWidget);
    await tester.pumpWidget(
      _app(at: now.subtract(const Duration(seconds: 20))),
    );
    expect(find.text('Waiting for the next quote.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'price and exact depth remain usable on a narrow enlarged phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_app(at: DateTime.now().toUtc(), scale: 2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Depth'));
      await tester.pumpAndSettle();
      expect(find.text('Near market'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Near market'));
      await tester.pumpAndSettle();
      expect(find.text('Full range'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
