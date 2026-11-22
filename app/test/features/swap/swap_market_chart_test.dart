import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_candlestick_chart.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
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
  SwapCandleTextFetcher? fetchHistory,
  bool visible = true,
  ArrrPriceQuote? reference,
}) => ProviderScope(
  overrides: [
    swapCandleAccessProvider.overrideWith(
      (ref) => ref.watch(_chartAccessProvider),
    ),
    arrrUsdPriceQuoteProvider.overrideWith((ref) => Stream.value(reference)),
    if (fetchHistory == null)
      swapCandleHistoryProvider.overrideWith(
        loadHistory ?? (ref, interval) async => null,
      )
    else
      swapCandleTextFetcherProvider.overrideWithValue(fetchHistory),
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

Future<void> _pumpDepth(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
  await tester.ensureVisible(find.text('Depth'));
  await tester.tap(find.text('Depth'));
  await tester.pump();
}

void main() {
  testWidgets(
    'history intervals and source fallback never replace the market reference',
    (tester) async {
      final fetchedAt = DateTime.utc(2026, 11, 16, 12);
      await tester.pumpWidget(
        _app(
          at: fetchedAt,
          reference: ArrrPriceQuote(
            currency: CurrencyPreference.usd,
            pricePerArrr: .105,
            fetchedAt: fetchedAt,
            source: ArrrPriceSource.coinPaprika,
          ),
          loadHistory: (_, interval) async {
            final (source, price, closeTime) = switch (interval) {
              SwapCandleInterval.minute30 => (
                SwapCandleSource.gate,
                .10,
                fetchedAt,
              ),
              SwapCandleInterval.hour4 => (
                SwapCandleSource.coinGecko,
                .11,
                fetchedAt.subtract(const Duration(hours: 4)),
              ),
              SwapCandleInterval.day4 => (
                SwapCandleSource.coinGecko,
                .14,
                fetchedAt.subtract(const Duration(days: 3)),
              ),
            };
            return SwapCandleHistory(
              fetchedAt: fetchedAt,
              source: source,
              candles: [
                SwapCandle(
                  openTime: closeTime.subtract(interval.duration),
                  closeTime: closeTime,
                  open: price,
                  high: price,
                  low: price,
                  close: price,
                ),
              ],
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ARRR/USD reference price'), findsOneWidget);
      expect(find.text(r'$0.1050'), findsOneWidget);
      expect(find.textContaining('CoinPaprika · Updated'), findsOneWidget);
      expect(find.text('Period ends 16 Nov 2026 08:00 UTC'), findsOneWidget);
      expect(
        tester
            .widget<SwapCandlestickChart>(find.byType(SwapCandlestickChart))
            .referencePrice,
        .105,
      );
      for (final interval in [
        SwapCandleInterval.minute30,
        SwapCandleInterval.day4,
      ]) {
        await tester.tap(
          find.byKey(ValueKey('candle-interval-${interval.name}')),
        );
        await tester.pumpAndSettle();
        expect(find.text(r'$0.1050'), findsOneWidget);
        expect(find.textContaining('CoinPaprika · Updated'), findsOneWidget);
        expect(find.textContaining('History fetched'), findsOneWidget);
        expect(find.text('Historical candle'), findsOneWidget);
        if (interval == SwapCandleInterval.minute30) {
          expect(find.text('ARRR/USDT'), findsOneWidget);
          expect(find.text('· 30m · Gate'), findsOneWidget);
          expect(
            tester
                .widget<SwapCandlestickChart>(find.byType(SwapCandlestickChart))
                .referencePrice,
            isNull,
          );
        } else {
          expect(find.text('ARRR/USD'), findsOneWidget);
          expect(
            find.text('Period ends 13 Nov 2026 12:00 UTC'),
            findsOneWidget,
          );
          expect(
            tester
                .widget<SwapCandlestickChart>(find.byType(SwapCandlestickChart))
                .referencePrice,
            .105,
          );
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reference candles are the default and never borrow DEX prices', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(at: DateTime.now().toUtc(), loadHistory: (_, _) async => _history()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    expect(find.text('ARRR/USD'), findsOneWidget);
    expect(
      find.text(
        'CoinGecko market history. Swap prices come from the order book.',
      ),
      findsOneWidget,
    );
    expect(find.text('Best bid'), findsNothing);
    expect(find.text('Quotes'), findsNothing);
    expect(find.text('Volume (ARRR)'), findsNothing);
    await tester.tap(find.text('Depth'));
    await tester.pumpAndSettle();
    expect(find.text('Cumulative ARRR · LTC'), findsOneWidget);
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

  testWidgets(
    'loaded views and intervals return without downloads or loading flashes',
    (tester) async {
      var requests = 0;
      final shortHistory = Completer<String>();
      await tester.pumpWidget(
        _app(
          at: DateTime.now().toUtc(),
          fetchHistory: (uri) {
            requests++;
            return uri.queryParameters['days'] == '1'
                ? shortHistory.future
                : Future.value('[[1794528000000,0.14,0.15,0.13,0.145]]');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
      await tester.tap(find.text('Depth'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Price'));
      await tester.pump();
      expect(find.byType(SwapCandlestickChart), findsOneWidget);
      expect(find.text('Loading price history'), findsNothing);
      expect(requests, 1);

      await tester.tap(find.byKey(const ValueKey('candle-interval-minute30')));
      await tester.pump();
      expect(requests, 2);
      shortHistory.complete('[[1794528000000,0.14,0.15,0.13,0.145]]');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('candle-interval-hour4')));
      await tester.pump();
      expect(find.text('Loading price history'), findsNothing);
      expect(
        tester
            .widget<SwapCandlestickChart>(find.byType(SwapCandlestickChart))
            .interval,
        SwapCandleInterval.hour4,
      );
      expect(requests, 2);
      expect(tester.takeException(), isNull);
    },
  );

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

  testWidgets(
    'rate limiting is explained without exposing the server response',
    (tester) async {
      await tester.pumpWidget(
        _app(
          at: DateTime.now().toUtc(),
          loadHistory: (_, _) async => throw const SwapCandleFailure(
            SwapCandleFailureKind.rateLimited,
            httpStatus: 429,
            cause: 'private-response-marker',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('CoinGecko is busy. Try again shortly.'),
        findsOneWidget,
      );
      expect(find.textContaining('private-response-marker'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed refresh keeps its source and explains retained data', (
    tester,
  ) async {
    final previous = _history();
    await tester.pumpWidget(
      _app(
        at: DateTime.now().toUtc(),
        loadHistory: (_, _) async => SwapCandleHistory(
          candles: previous.candles,
          fetchedAt: previous.fetchedAt,
          source: SwapCandleSource.gate,
          refreshFailure: const SwapCandleFailure(
            SwapCandleFailureKind.rateLimited,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwapCandlestickChart), findsOneWidget);
    expect(find.text('ARRR/USDT'), findsOneWidget);
    expect(
      find.text('CoinGecko is busy. Showing the last update.'),
      findsOneWidget,
    );
    expect(
      find.text('Gate market history. Swap prices come from the order book.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('depth keeps sparse positive offers and exact pair units', (
    tester,
  ) async {
    await _pumpDepth(
      tester,
      _app(
        at: DateTime.now().toUtc(),
        asks: [_level('100')],
        bids: [_level('0.000001')],
      ),
    );
    expect(find.text('Cumulative ARRR · LTC'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^-\d')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'depth shows stale status without presenting old quotes as trades',
    (tester) async {
      final at = DateTime.now().toUtc().subtract(const Duration(minutes: 2));
      await _pumpDepth(tester, _app(at: at));
      expect(find.text('Market data is stale'), findsOneWidget);
      expect(find.text('Quotes'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('depth follows its local appearance theme', (tester) async {
    final at = DateTime.now().toUtc();
    final chartMaterial = find
        .descendant(
          of: find.byType(SwapMarketChart),
          matching: find.byType(Material),
        )
        .first;
    await _pumpDepth(tester, _app(at: at));
    final darkColor = tester.widget<Material>(chartMaterial).color;
    await _pumpDepth(tester, _app(at: at, theme: PTheme.light()));
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(chartMaterial).color, isNot(darkColor));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'crossed offers remain available in depth without invented trade history',
    (tester) async {
      await _pumpDepth(tester, _app(at: DateTime.now().toUtc()));
      expect(find.text('Buy orders'), findsOneWidget);
      expect(find.text('Sell orders'), findsOneWidget);
      expect(find.text('Quotes'), findsNothing);
      expect(find.text('Mid-price'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('changing pairs updates depth units', (tester) async {
    final now = DateTime.now().toUtc();
    await _pumpDepth(tester, _app(at: now));
    await _pumpDepth(tester, _app(at: now, pair: SwapPair.arrrVarrr));
    expect(find.text('Cumulative ARRR · vARRR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed book updates show unavailable status in depth', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    await _pumpDepth(tester, _app(at: now, error: 'Unavailable'));
    expect(find.text('Market data is stale'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'price and exact depth remain usable on a narrow enlarged phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpDepth(tester, _app(at: DateTime.now().toUtc(), scale: 2));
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
