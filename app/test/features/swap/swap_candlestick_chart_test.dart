import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_candlestick_chart.dart';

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
          interval: SwapCandleInterval.day1,
          onIntervalChanged: onIntervalChanged ?? (_) {},
        ),
      ),
    ),
  ),
);

String _inspectedTime(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(SwapCandlestickChart.selectedTimeKey)).data!;

void main() {
  testWidgets('shows real source, OHLC and volume with timeframe controls', (
    tester,
  ) async {
    SwapCandleInterval? picked;
    await tester.pumpWidget(
      _app(candles: _candles(3), onIntervalChanged: (value) => picked = value),
    );
    expect(find.text('ARRR/USDT'), findsOneWidget);
    expect(find.text('· 1D · MEXC'), findsOneWidget);
    expect(find.text('Volume (ARRR) 1.02K'), findsOneWidget);
    expect(find.text('03 Jan 2026 00:00 UTC'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('candle-interval-5m')));
    expect(picked, SwapCandleInterval.minute5);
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
                  interval: SwapCandleInterval.day1,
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
