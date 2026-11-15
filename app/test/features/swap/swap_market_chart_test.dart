import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_candlestick_chart.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_chart.dart';

final _chartAccessProvider = NotifierProvider<_ChartAccess, bool>(
  _ChartAccess.new,
);

class _ChartAccess extends Notifier<bool> {
  @override
  bool build() => true;
  void disable() => state = false;
}

SwapCandleHistory _history() => SwapCandleHistory(
  fetchedAt: DateTime.now().toUtc(),
  candles: [
    SwapCandle(
      openTime: DateTime.utc(2026, 11, 15),
      open: .14,
      high: .15,
      low: .13,
      close: .1475,
      volume: 100,
    ),
  ],
);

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
  Future<SwapCandleHistory?> Function(Ref, SwapCandleInterval)? loadHistory,
  bool visible = true,
}) => ProviderScope(
  overrides: [
    swapCandleAccessProvider.overrideWith(
      (ref) => ref.watch(_chartAccessProvider),
    ),
    swapCandleHistoryProvider.overrideWith(
      loadHistory ?? (ref, interval) async => null,
    ),
  ],
  child: MaterialApp(
    theme: theme ?? PTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: TickerMode(
          enabled: visible,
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
    ),
  ),
);

Future<void> _pumpQuotes(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
  await tester.ensureVisible(find.text('Quotes'));
  await tester.tap(find.text('Quotes'));
  await tester.pump();
}

void main() {
  testWidgets('reference candles are the default and never borrow DEX prices', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(at: DateTime.now().toUtc(), loadHistory: (_, _) async => _history()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    expect(find.text('ARRR/USDT'), findsOneWidget);
    expect(
      find.text('MEXC market history. Swap prices come from the order book.'),
      findsOneWidget,
    );
    expect(find.text('Best bid'), findsNothing);
    await tester.tap(find.text('Quotes'));
    await tester.pumpAndSettle();
    expect(find.text('0.0043'), findsOneWidget);
    expect(find.byType(SwapCandlestickChart), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('revoking access hides already loaded candles immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(at: DateTime.now().toUtc(), loadHistory: (_, _) async => _history()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SwapMarketChart)),
    );
    container.read(_chartAccessProvider.notifier).disable();
    await tester.pump();
    expect(find.byType(SwapCandlestickChart), findsNothing);
    expect(find.text('Price chart is off'), findsOneWidget);
  });

  testWidgets('refresh failure retains history with an explicit warning', (
    tester,
  ) async {
    var requests = 0;
    final refresh = Completer<SwapCandleHistory?>();
    await tester.pumpWidget(
      _app(
        at: DateTime.now().toUtc(),
        loadHistory: (_, _) {
          return ++requests == 1 ? Future.value(_history()) : refresh.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Refresh'));
    await tester.tap(find.text('Refresh'));
    await tester.pump();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    refresh.completeError(StateError('Unavailable'));
    await tester.pumpAndSettle();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    expect(
      find.text('Could not refresh the chart. Showing the last update.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden mobile chart does not subscribe to price history', (
    tester,
  ) async {
    var requests = 0;
    await tester.pumpWidget(
      _app(
        at: DateTime.now().toUtc(),
        visible: false,
        loadHistory: (_, _) async {
          requests++;
          return _history();
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, 0);
    expect(find.byType(SwapCandlestickChart), findsNothing);
  });

  testWidgets('sparse positive quotes never produce a negative price axis', (
    tester,
  ) async {
    await _pumpQuotes(
      tester,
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
      await _pumpQuotes(tester, _app(at: at));
      expect(find.text('Market data is stale'), findsOneWidget);
      expect(find.text('Waiting for the next quote.'), findsNothing);
      expect(find.text('Best offers over time'), findsOneWidget);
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
    await _pumpQuotes(tester, _app(at: at));
    final darkColor = tester.widget<Material>(chartMaterial).color;
    await _pumpQuotes(tester, _app(at: at, theme: PTheme.light()));
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(chartMaterial).color, isNot(darkColor));
    expect(find.text('Waiting for the next quote.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'crossed live quotes are visible without invented trade history',
    (tester) async {
      await _pumpQuotes(tester, _app(at: DateTime.now().toUtc()));
      expect(find.text('Best bid'), findsOneWidget);
      expect(find.text('Best ask'), findsOneWidget);
      expect(find.text('0.0037'), findsOneWidget);
      expect(find.text('0.0043'), findsOneWidget);
      expect(find.text('Waiting for the next quote.'), findsOneWidget);
      expect(find.text('Quotes'), findsOneWidget);
      expect(find.text('Best offers over time'), findsOneWidget);
      expect(
        find.text(
          'Prices offered during this session. Completed trade history is unavailable.',
        ),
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
      await _pumpQuotes(
        tester,
        _app(at: now.subtract(const Duration(seconds: 20))),
      );
      await _pumpQuotes(tester, _app(at: now));
      expect(find.text('Waiting for the next quote.'), findsNothing);
      await _pumpQuotes(tester, _app(at: now, pair: SwapPair.arrrVarrr));
      expect(find.text('Waiting for the next quote.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed snapshots do not become new price observations', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    await _pumpQuotes(
      tester,
      _app(at: now.subtract(const Duration(seconds: 20))),
    );
    await _pumpQuotes(tester, _app(at: now, error: 'Unavailable'));
    expect(find.text('Market data is stale'), findsOneWidget);
    await _pumpQuotes(
      tester,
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
      await _pumpQuotes(tester, _app(at: DateTime.now().toUtc(), scale: 2));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Depth'));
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
