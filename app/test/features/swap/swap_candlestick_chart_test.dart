import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_candlestick_chart.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_colors.dart';

List<SwapCandle> _candles([int count = 100]) => [
  for (var i = 0; i < count; i++)
    SwapCandle(
      openTime: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
      open: 0.14 + i * 0.001,
      high: 0.15 + i * 0.001,
      low: 0.13 + i * 0.001,
      close: 0.145 + i * 0.001,
      volume: 1000 + i * 10,
    ),
];

Widget _app({
  List<SwapCandle>? candles,
  ValueChanged<SwapCandleInterval>? onIntervalChanged,
  ThemeData? theme,
  double textScale = 1,
  double? referencePrice,
}) => MaterialApp(
  theme: theme ?? PTheme.dark(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SwapCandlestickChart(
          candles: candles ?? _candles(),
          interval: SwapCandleInterval.hour4,
          referencePrice: referencePrice,
          onIntervalChanged: onIntervalChanged ?? (_) {},
        ),
      ),
    ),
  ),
);

String _inspectedTime(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(SwapCandlestickChart.selectedTimeKey)).data!;

_CandlePaintCanvas _paintedCandles(WidgetTester tester) {
  final chart = find.byKey(SwapCandlestickChart.canvasKey);
  final painter = tester.widget<CustomPaint>(
    find.descendant(of: chart, matching: find.byType(CustomPaint)).first,
  );
  final colors = SwapMarketColors.of(tester.element(chart));
  final canvas = _CandlePaintCanvas(colors.buy, colors.sell);
  painter.painter!.paint(canvas, tester.getSize(chart));
  return canvas;
}

void main() {
  testWidgets('current reference moves independently of historical OHLC', (
    tester,
  ) async {
    final candles = _candles(3);
    await tester.pumpWidget(_app(candles: candles, referencePrice: .105));
    var semantics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(SwapCandlestickChart.canvasKey),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(semantics.properties.label, contains('Reference 0.1050'));
    final before = _paintedCandles(tester);
    expect(before.markerFill, isNotNull);
    // A quote below every historical candle remains in the automatic range.
    expect(
      before.markerFill!.bottom,
      lessThanOrEqualTo(before.clips.first.bottom),
    );
    expect(before.markerFill!.top, greaterThan(before.wicks.last.$2.dy));
    await tester.pumpWidget(_app(candles: candles, referencePrice: .11));
    semantics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(SwapCandlestickChart.canvasKey),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(semantics.properties.label, contains('Reference 0.1100'));
    expect(semantics.properties.label, contains('Close price 0.1470'));
    expect(candles.last.close, .147);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a forming candle keeps its scheduled close distinct from completion',
    (tester) async {
      await tester.pumpWidget(
        _app(
          candles: [
            SwapCandle(
              openTime: DateTime.utc(2026, 11, 16),
              closeTime: DateTime.utc(2026, 11, 16, 4),
              isClosed: false,
              open: .1,
              high: .12,
              low: .09,
              close: .11,
            ),
          ],
        ),
      );
      expect(find.text('Historical candle'), findsOneWidget);
      expect(find.text('16 Nov 2026 00:00 UTC'), findsOneWidget);
      expect(find.text('Period ends 16 Nov 2026 04:00 UTC'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows real source, OHLC and volume with timeframe controls', (
    tester,
  ) async {
    SwapCandleInterval? picked;
    await tester.pumpWidget(
      _app(candles: _candles(3), onIntervalChanged: (value) => picked = value),
    );
    expect(find.text('ARRR/USD'), findsOneWidget);
    expect(find.text('· 4H · CoinGecko'), findsOneWidget);
    expect(find.text('Volume (ARRR) 1.02K'), findsOneWidget);
    expect(find.text('03 Jan 2026 00:00 UTC'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('candle-interval-minute30')));
    expect(picked, SwapCandleInterval.minute30);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hover and keyboard inspect actual candles without changing data',
    (tester) async {
      await tester.pumpWidget(_app(candles: _candles(3)));
      final canvas = find.byKey(SwapCandlestickChart.canvasKey);
      final left = tester.getTopLeft(canvas) + const Offset(12, 40);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: left);
      await mouse.moveTo(left);
      await tester.pump();
      expect(_inspectedTime(tester), '01 Jan 2026 00:00 UTC');
      await tester.tapAt(left);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(_inspectedTime(tester), '02 Jan 2026 00:00 UTC');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(kDoubleTapTimeout);
      expect(_inspectedTime(tester), '03 Jan 2026 00:00 UTC');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dragging moves into history and reset returns to newest bars', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(200)));
    final canvas = find.byKey(SwapCandlestickChart.canvasKey);
    await tester.drag(canvas, const Offset(170, 0));
    await tester.pumpAndSettle();
    final rect = tester.getRect(canvas);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    await mouse.moveTo(Offset(rect.right - 110, rect.top + 40));
    await tester.pump();
    final historical = _inspectedTime(tester);
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(_inspectedTime(tester), isNot(historical));
    expect(_inspectedTime(tester), '19 Jul 2026 00:00 UTC');
    expect(tester.takeException(), isNull);
  });

  testWidgets('rolling a fixed-length history preserves the inspected candle', (
    tester,
  ) async {
    final history = _candles(201);
    await tester.pumpWidget(_app(candles: history.take(200).toList()));
    final canvas = find.byKey(SwapCandlestickChart.canvasKey);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    final point = tester.getTopLeft(canvas) + const Offset(25, 40);
    await mouse.addPointer();
    await mouse.moveTo(point);
    await tester.pump();
    final selected = _inspectedTime(tester);
    await tester.pumpWidget(_app(candles: history.skip(1).toList()));
    expect(_inspectedTime(tester), selected);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rolling history retains a panned time window', (tester) async {
    final history = _candles(201);
    await tester.pumpWidget(_app(candles: history.take(200).toList()));
    final canvas = find.byKey(SwapCandlestickChart.canvasKey);
    await tester.drag(canvas, const Offset(170, 0));
    await tester.pumpAndSettle();
    final rect = tester.getRect(canvas);
    final point = Offset(rect.right - 110, rect.top + 40);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    await mouse.moveTo(point);
    await tester.pump();
    final selected = _inspectedTime(tester);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pumpWidget(_app(candles: history.skip(1).toList()));
    await mouse.moveTo(point);
    await tester.pump();
    expect(_inspectedTime(tester), selected);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wheel zoom narrows the visible history and reset restores it', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(200)));
    final canvas = find.byKey(SwapCandlestickChart.canvasKey);
    final point = tester.getTopLeft(canvas) + const Offset(15, 40);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    await mouse.moveTo(point);
    await tester.pump();
    final before = _inspectedTime(tester);
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: tester.getTopLeft(canvas) + const Offset(320, 40),
        scrollDelta: const Offset(0, -250),
      ),
    );
    await tester.pump();
    await mouse.moveTo(point + const Offset(1, 0));
    await tester.pump();
    expect(_inspectedTime(tester), isNot(before));
    await tester.tap(find.text('Reset'));
    await tester.pump();
    await mouse.moveTo(point);
    await tester.pump();
    expect(_inspectedTime(tester), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scroll zoom and long press remain usable on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(candles: _candles(3)));
    final canvas = find.byKey(SwapCandlestickChart.canvasKey);
    final at = tester.getTopLeft(canvas) + const Offset(12, 40);
    final gesture = await tester.startGesture(at);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    expect(_inspectedTime(tester), '01 Jan 2026 00:00 UTC');
    await gesture.up();
    await tester.pump();
    expect(_inspectedTime(tester), '03 Jan 2026 00:00 UTC');
    tester.binding.handlePointerEvent(
      PointerScrollEvent(position: at, scrollDelta: const Offset(0, -100)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging the date axis left zooms in and right zooms out', (
    tester,
  ) async {
    var intervalChanges = 0;
    await tester.pumpWidget(
      _app(candles: _candles(200), onIntervalChanged: (_) => intervalChanges++),
    );
    final initial = _paintedCandles(tester).wicks.length;
    final axis = find.byKey(SwapCandlestickChart.timeAxisKey);
    await tester.drag(axis, const Offset(-140, 0));
    await tester.pumpAndSettle();
    final zoomed = _paintedCandles(tester).wicks.length;
    expect(zoomed, lessThan(initial));
    await tester.drag(axis, const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(_paintedCandles(tester).wicks.length, greaterThan(zoomed));
    expect(intervalChanges, 0);
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(_paintedCandles(tester).wicks.length, initial);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging the price axis scales price without changing time', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(200)));
    final initial = _paintedCandles(tester);
    final initialHeight =
        (initial.wicks.first.$2 - initial.wicks.first.$1).distance;
    final axis = find.byKey(SwapCandlestickChart.priceAxisKey);
    await tester.drag(axis, const Offset(0, -100));
    await tester.pumpAndSettle();
    final zoomed = _paintedCandles(tester);
    final zoomedHeight =
        (zoomed.wicks.first.$2 - zoomed.wicks.first.$1).distance;
    expect(zoomedHeight, greaterThan(initialHeight));
    expect(zoomed.wicks.length, initial.wicks.length);
    // Candle drawing is clipped to the price pane, not allowed to bleed into
    // the separate volume pane when the visible price range is narrowed.
    expect(zoomed.clips, hasLength(2));
    expect(zoomed.clips.first.bottom, lessThan(zoomed.clips.last.top));
    await tester.drag(axis, const Offset(0, 140));
    await tester.pumpAndSettle();
    final zoomedOut = _paintedCandles(tester);
    expect(
      (zoomedOut.wicks.first.$2 - zoomedOut.wicks.first.$1).distance,
      lessThan(zoomedHeight),
    );
    await tester.tap(find.text('Reset'));
    await tester.pump();
    final reset = _paintedCandles(tester);
    expect(
      (reset.wicks.first.$2 - reset.wicks.first.$1).distance,
      closeTo(initialHeight, 0.001),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'wheel over prices scales only price and ignores horizontal noise',
    (tester) async {
      await tester.pumpWidget(_app(candles: _candles(200)));
      final before = _paintedCandles(tester);
      final initialHeight =
          (before.wicks.first.$2 - before.wicks.first.$1).distance;
      final priceAxis = find.byKey(SwapCandlestickChart.priceAxisKey);
      void scroll(Offset delta) => tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(priceAxis),
          scrollDelta: delta,
        ),
      );
      scroll(const Offset(0, -180));
      await tester.pump();
      final zoomed = _paintedCandles(tester);
      final zoomedHeight =
          (zoomed.wicks.first.$2 - zoomed.wicks.first.$1).distance;
      expect(zoomed.wicks.length, before.wicks.length);
      expect(zoomedHeight, greaterThan(initialHeight));
      scroll(const Offset(120, 0));
      await tester.pump();
      final unchanged = _paintedCandles(tester);
      expect(unchanged.wicks, zoomed.wicks);
      scroll(const Offset(0, 180));
      await tester.pump();
      final restored = _paintedCandles(tester);
      expect(restored.wicks.length, before.wicks.length);
      expect(
        (restored.wicks.first.$2 - restored.wicks.first.$1).distance,
        closeTo(initialHeight, .001),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('native trackpad price pan stays monotonic as labels resize', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(200)));
    final axis = find.byKey(SwapCandlestickChart.priceAxisKey);
    final width = tester.getSize(axis).width;
    final point = tester.getCenter(axis);
    final initial = _paintedCandles(tester);
    var priorHeight =
        (initial.wicks.first.$2 - initial.wicks.first.$1).distance;
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(point);
    for (final distance in [
      -40.0,
      -120.0,
      -240.0,
      -480.0,
      -720.0,
      -960.0,
      -1200.0,
    ]) {
      await trackpad.panZoomUpdate(point, pan: Offset(0, distance));
      await tester.pump();
      final current = _paintedCandles(tester);
      final height = (current.wicks.first.$2 - current.wicks.first.$1).distance;
      expect(height, greaterThanOrEqualTo(priorHeight));
      expect(current.wicks.length, initial.wicks.length);
      expect(
        current.wicks.every(
          (wick) => wick.$1.dy.isFinite && wick.$2.dy.isFinite,
        ),
        isTrue,
      );
      priorHeight = height;
    }
    expect(tester.getSize(axis).width, greaterThan(width));
    final beforeSignal = _paintedCandles(tester);
    // A fallback wheel signal must not fight an accepted native axis gesture.
    tester.binding.handlePointerEvent(
      PointerScrollEvent(position: point, scrollDelta: const Offset(0, 400)),
    );
    await tester.pump();
    expect(_paintedCandles(tester).wicks, beforeSignal.wicks);
    await trackpad.panZoomUpdate(point, pan: const Offset(0, -1000));
    await tester.pump();
    final reversed = _paintedCandles(tester);
    expect(
      (reversed.wicks.first.$2 - reversed.wicks.first.$1).distance,
      lessThan(priorHeight),
    );
    expect(reversed.wicks.length, initial.wicks.length);
    await trackpad.panZoomEnd();
    await tester.tap(find.text('Reset'));
    await tester.pump();
    final reset = _paintedCandles(tester);
    expect(reset.wicks.length, initial.wicks.length);
    expect(
      (reset.wicks.first.$2 - reset.wicks.first.$1).distance,
      closeTo((initial.wicks.first.$2 - initial.wicks.first.$1).distance, .001),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('date-axis wheel uses the dominant movement direction', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(200)));
    final count = _paintedCandles(tester).wicks.length;
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: tester.getCenter(
          find.byKey(SwapCandlestickChart.timeAxisKey),
        ),
        scrollDelta: const Offset(-200, 1),
      ),
    );
    await tester.pump();
    expect(_paintedCandles(tester).wicks.length, lessThan(count));
    expect(tester.takeException(), isNull);
  });

  testWidgets('absent source volume removes the pane instead of showing zero', (
    tester,
  ) async {
    await tester.pumpWidget(_app(candles: _candles(3)));
    final withVolume = _paintedCandles(tester);
    await tester.pumpWidget(
      _app(
        candles: [
          for (final candle in _candles(3))
            SwapCandle(
              openTime: candle.openTime,
              open: candle.open,
              high: candle.high,
              low: candle.low,
              close: candle.close,
            ),
        ],
      ),
    );
    expect(find.textContaining('Volume (ARRR)'), findsNothing);
    final withoutVolume = _paintedCandles(tester);
    expect(withoutVolume.clips, hasLength(1));
    expect(
      withoutVolume.clips.single.height,
      greaterThan(withVolume.clips.first.height),
    );
    final axis = find.byKey(SwapCandlestickChart.priceAxisKey);
    await tester.drag(axis, const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 768.0, 1440.0]) {
    for (final light in [false, true]) {
      testWidgets(
        'fits width $width at 200% text in ${light ? 'light' : 'dark'}',
        (tester) async {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            _app(theme: light ? PTheme.light() : PTheme.dark(), textScale: 2),
          );
          expect(tester.takeException(), isNull);
          if (width < 500) {
            await tester.tap(
              find.byKey(const ValueKey('candle-chart-controls')),
            );
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(find.text('Reset'));
          await tester.tap(find.text('Reset'));
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'constant price and zero volume remain finite; absence stays empty',
    (tester) async {
      final same = [
        for (var i = 0; i < 3; i++)
          SwapCandle(
            openTime: DateTime.utc(2026, 1, i + 1),
            open: 0.14,
            high: 0.14,
            low: 0.14,
            close: 0.14,
            volume: 0,
          ),
      ];
      await tester.pumpWidget(_app(candles: same));
      expect(find.text('Volume (ARRR) 0.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(_app(candles: []));
      expect(find.byKey(SwapCandlestickChart.canvasKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('enlarged date-axis labels do not overlap on a narrow plot', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(textScale: 2));
    final chart = find.byKey(SwapCandlestickChart.canvasKey);
    final paint = tester.widget<CustomPaint>(
      find.descendant(of: chart, matching: find.byType(CustomPaint)).first,
    );
    final size = tester.getSize(chart);
    final canvas = _ParagraphBoundsCanvas();
    paint.painter!.paint(canvas, size);
    final dates =
        canvas.paragraphs.where((rect) => rect.top > size.height - 60).toList()
          ..sort((a, b) => a.left.compareTo(b.left));
    expect(dates, isNotEmpty);
    expect(dates.length, lessThanOrEqualTo(2));
    for (var i = 1; i < dates.length; i++) {
      expect(dates[i].left - dates[i - 1].right, greaterThanOrEqualTo(16));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a vertical phone gesture over candles scrolls the trading page',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.dark(),
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                const SizedBox(height: 100),
                SwapCandlestickChart(
                  candles: _candles(),
                  interval: SwapCandleInterval.hour4,
                  onIntervalChanged: (_) {},
                ),
                const SizedBox(height: 900),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final chart = find.byKey(SwapCandlestickChart.canvasKey);
      final start = tester.getTopLeft(chart) + const Offset(80, 40);
      await tester.dragFrom(start, const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(40));
      expect(tester.takeException(), isNull);
    },
  );
}

class _ParagraphBoundsCanvas implements ui.Canvas {
  final paragraphs = <Rect>[];

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    paragraphs.add(
      Rect.fromLTWH(
        offset.dx,
        offset.dy,
        paragraph.maxIntrinsicWidth,
        paragraph.height,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CandlePaintCanvas implements ui.Canvas {
  _CandlePaintCanvas(this.up, this.down);

  final Color up;
  final Color down;
  final wicks = <(Offset, Offset)>[];
  final clips = <Rect>[];
  Rect? markerFill;

  @override
  void drawRRect(RRect rrect, Paint paint) {
    markerFill = rrect.outerRect;
  }

  @override
  void drawLine(Offset from, Offset to, Paint paint) {
    final color = paint.color.toARGB32();
    if (from.dx == to.dx &&
        (color == up.toARGB32() || color == down.toARGB32())) {
      wicks.add((from, to));
    }
  }

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) {
    clips.add(rect);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
