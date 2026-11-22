import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_orderbook_panel.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_orderbook_preferences.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_dropdown.dart';
import 'package:pirate_wallet/main.dart' show PirateScrollBehavior;

class _MemoryGrouping extends SwapOrderbookPreferenceStore {
  _MemoryGrouping([Map<SwapPair, Decimal>? initial]) : values = initial ?? {};

  final Map<SwapPair, Decimal> values;

  @override
  Future<Decimal?> read(SwapPair pair) async => values[pair];

  @override
  Future<void> write(SwapPair pair, Decimal step) async {
    values[pair] = step;
  }
}

class _DelayedGrouping extends _MemoryGrouping {
  final firstMarket = Completer<Decimal?>();

  @override
  Future<Decimal?> read(SwapPair pair) => pair == SwapPair.arrrLtc
      ? firstMarket.future
      : Future.value(Decimal.parse('0.01'));
}

SwapOrderbookLevel _level(String price, String amount) => SwapOrderbookLevel(
  priceLtcPerArrr: Decimal.parse(price),
  arrrAmount: Decimal.parse(amount),
);

List<SwapOrderbookLevel> _asks(SwapPair pair) => pair == SwapPair.arrrLtc
    ? [_level('0.0025', '75'), _level('0.002501', '111')]
    : [_level('1.0001', '75'), _level('1.0002', '111')];

List<SwapOrderbookLevel> _bids(SwapPair pair) => pair == SwapPair.arrrLtc
    ? [_level('0.002498', '60'), _level('0.002497', '90')]
    : [_level('0.9999', '60'), _level('0.9998', '90')];

Widget _app({
  required SwapPair pair,
  required SwapOrderbookPreferenceStore preferences,
  required ValueChanged<SwapOrderbookSelection> onSelected,
  List<SwapOrderbookLevel>? bids,
  double textScale = 1,
}) => MaterialApp(
  theme: PTheme.dark(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SwapOrderBookPanel(
        key: const ValueKey('tested-orderbook'),
        pair: pair,
        asks: _asks(pair),
        bids: bids ?? _bids(pair),
        isLoading: false,
        preferenceStore: preferences,
        onLevelSelected: onSelected,
      ),
    ),
  ),
);

void _ignoreSelection(SwapOrderbookSelection level) {}

Decimal _stat(WidgetTester tester, String key) {
  final text = tester.widget<Text>(find.byKey(ValueKey(key)).last).data!;
  final value = RegExp(r'\d+(?:\.\d+)?').firstMatch(text.replaceAll(',', ''));
  expect(value, isNotNull, reason: 'Missing number in $text');
  return Decimal.parse(value!.group(0)!);
}

Future<void> _chooseGrouping(WidgetTester tester, String value) async {
  final dropdown = find.byKey(const ValueKey('swap-orderbook-grouping'));
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  final option = find.text(value).last;
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a failed first snapshot offers retry without calling it stale', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SwapOrderBookPanel(
            pair: SwapPair.arrrLtc,
            asks: const [],
            bids: const [],
            isLoading: false,
            error: 'Could not load the market.',
            onRefresh: () => retries++,
            preferenceStore: _MemoryGrouping(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Market unavailable'), findsOneWidget);
    expect(find.text('Market data is stale'), findsNothing);
    expect(find.text('No available orders'), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
  });

  testWidgets('failed refresh keeps the old snapshot visibly stale', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SwapOrderBookPanel(
            pair: SwapPair.arrrLtc,
            asks: _asks(SwapPair.arrrLtc),
            bids: _bids(SwapPair.arrrLtc),
            isLoading: false,
            error: 'Refresh failed.',
            updatedAt: DateTime.now().toUtc(),
            preferenceStore: _MemoryGrouping(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Market data is stale'), findsOneWidget);
    expect(find.text('Market unavailable'), findsNothing);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'));
    await font.load();
  });

  testWidgets('side filters select immediately without filling an order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selections = 0;
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: _MemoryGrouping(),
        onSelected: (priceRelPerArrr) => selections++,
      ),
    );
    await tester.pumpAndSettle();
    final bid = find.byKey(const ValueKey('swap-orderbook-bid-0.002498'));
    final ask = find.byKey(const ValueKey('swap-orderbook-ask-0.0025'));
    Finder button(String label) => find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == label,
    );

    expect(bid, findsOneWidget);
    expect(ask, findsOneWidget);
    expect(tester.widget<IconButton>(button('Both sides')).isSelected, isTrue);
    for (final (label, visible, hidden) in [
      ('Buy orders', bid, ask),
      ('Sell orders', ask, bid),
    ]) {
      final filter = button(label);
      expect(tester.getSize(filter), const Size.square(44));
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(filter).isSelected, isTrue);
      expect(visible, findsOneWidget);
      expect(hidden, findsNothing);
    }
    await tester.tap(button('Both sides'));
    await tester.pumpAndSettle();
    expect(bid, findsOneWidget);
    expect(ask, findsOneWidget);
    expect(selections, 0);
  });

  testWidgets('desktop book reserves a gutter beside the scrolling values', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark().copyWith(platform: TargetPlatform.windows),
        scrollBehavior: const PirateScrollBehavior(),
        home: Scaffold(
          body: SwapOrderBookPanel(
            pair: SwapPair.arrrLtc,
            asks: _asks(SwapPair.arrrLtc),
            bids: [
              for (var index = 0; index < 8; index++)
                _level('0.00249$index', '600.23456789'),
            ],
            isLoading: false,
            preferenceStore: _MemoryGrouping(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bid = find.byKey(const ValueKey('swap-orderbook-bid-0.002497'));
    final list = find.ancestor(of: bid, matching: find.byType(ListView));
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      greaterThan(0),
    );
    expect(
      tester.getRect(list).right - tester.getRect(bid).right,
      greaterThan(10),
    );
    final totalHeader = find.text('Total (LTC)');
    final bidTotal = find.descendant(of: bid, matching: find.byType(Text)).last;
    expect(tester.getRect(totalHeader).right, tester.getRect(bidTotal).right);
  });

  testWidgets('grouping clears old inspection without selecting an order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selections = 0;
    final store = _MemoryGrouping();
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: store,
        onSelected: (priceRelPerArrr) => selections++,
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('swap-orderbook-ask-0.002501'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(selections, 1);
    expect(find.text('Selected depth'), findsNothing);
    expect(find.text('Use cumulative amount'), findsNothing);
    expect(find.byKey(const ValueKey('orderbook-sum-ARRR')), findsNothing);
    await _chooseGrouping(tester, '0.00001');
    expect(selections, 1);
    expect(find.byKey(const ValueKey('orderbook-sum-ARRR')), findsNothing);
    expect(store.values[SwapPair.arrrLtc], Decimal.parse('0.00001'));
    expect(
      find.byKey(const ValueKey('swap-orderbook-ask-0.00251')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection fills the depth through that price on either side', (
    tester,
  ) async {
    SwapOrderbookSelection? selected;
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: _MemoryGrouping(),
        onSelected: (level) => selected = level,
      ),
    );
    await tester.pumpAndSettle();
    for (final (side, price, arrr, rel) in [
      ('bid', '0.002498', 60, '0.14988'),
      ('bid', '0.002497', 150, '0.37461'),
      ('ask', '0.0025', 75, '0.1875'),
      ('ask', '0.002501', 186, '0.465111'),
    ]) {
      final row = find.byKey(ValueKey('swap-orderbook-$side-$price'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      expect(selected, (
        priceRelPerArrr: Decimal.parse(price),
        cumulativeArrr: Decimal.fromInt(arrr),
        cumulativeRel: Decimal.parse(rel),
      ));
    }
    await _chooseGrouping(tester, '0.001');
    final grouped = find.byKey(const ValueKey('swap-orderbook-ask-0.003'));
    await tester.ensureVisible(grouped);
    await tester.tap(grouped);
    expect(selected, (
      priceRelPerArrr: Decimal.parse('0.003'),
      cumulativeArrr: Decimal.fromInt(186),
      cumulativeRel: Decimal.parse('0.465111'),
    ));
  });

  testWidgets('the second bid adds each level at ARRR ticket precision', (
    tester,
  ) async {
    SwapOrderbookSelection? selected;
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: _MemoryGrouping({
          SwapPair.arrrLtc: Decimal.parse('0.0000001'),
        }),
        bids: [
          _level('0.0043669373', '124.624390299815'),
          _level('0.0041381313', '138.510344697216'),
          _level('0.0039113282', '1'),
        ],
        onSelected: (level) => selected = level,
      ),
    );
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('swap-orderbook-bid-0.0043669'));
    final second = find.byKey(const ValueKey('swap-orderbook-bid-0.0041381'));
    await tester.ensureVisible(first);
    await tester.tap(first);
    expect(selected!.cumulativeArrr, Decimal.parse('124.62439029'));
    await tester.ensureVisible(second);
    await tester.tap(second);
    expect(selected, (
      priceRelPerArrr: Decimal.parse('0.0041381'),
      cumulativeArrr: Decimal.parse('263.13473498'),
      cumulativeRel: Decimal.parse('1.1174008912553588590603'),
    ));
  });

  testWidgets('hover shows weighted totals using original order prices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selections = 0;
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: _MemoryGrouping(),
        onSelected: (priceRelPerArrr) => selections++,
      ),
    );
    await tester.pumpAndSettle();
    await _chooseGrouping(tester, '0.00001');
    final row = find.byKey(const ValueKey('swap-orderbook-ask-0.00251'));
    await tester.ensureVisible(row);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(row));
    await tester.pump(const Duration(seconds: 1));
    expect(_stat(tester, 'orderbook-sum-ARRR'), Decimal.fromInt(186));
    expect(_stat(tester, 'orderbook-sum-LTC'), Decimal.parse('0.465111'));
    final average = _stat(tester, 'orderbook-average-price');
    expect(average, greaterThanOrEqualTo(Decimal.parse('0.00250059')));
    expect(average, lessThanOrEqualTo(Decimal.parse('0.00250060')));
    expect(selections, 0, reason: 'Inspection must not fill an order.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('each market restores its own grouping', (tester) async {
    final store = _MemoryGrouping({
      SwapPair.arrrLtc: Decimal.parse('0.00001'),
      SwapPair.arrrVarrr: Decimal.parse('0.01'),
    });
    for (final pair in [
      SwapPair.arrrLtc,
      SwapPair.arrrVarrr,
      SwapPair.arrrLtc,
    ]) {
      await tester.pumpWidget(
        _app(pair: pair, preferences: store, onSelected: _ignoreSelection),
      );
      await tester.pumpAndSettle();
      final dropdown = tester.widget<SwapDropdown<Decimal>>(
        find.byKey(const ValueKey('swap-orderbook-grouping')),
      );
      expect(dropdown.value, store.values[pair]);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('keyboard focus exposes depth before any order selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selections = 0;
    await tester.pumpWidget(
      _app(
        pair: SwapPair.arrrLtc,
        preferences: _MemoryGrouping(),
        onSelected: (priceRelPerArrr) => selections++,
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('swap-orderbook-ask-0.002501'));
    await tester.ensureVisible(row);
    final price = find.descendant(of: row, matching: find.byType(Text)).first;
    Focus.of(tester.element(price)).requestFocus();
    await tester.pump(const Duration(seconds: 1));
    expect(_stat(tester, 'orderbook-sum-ARRR'), Decimal.fromInt(186));
    expect(_stat(tester, 'orderbook-sum-LTC'), Decimal.parse('0.465111'));
    expect(selections, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selections, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'late previous-market preference cannot replace the current one',
    (tester) async {
      final store = _DelayedGrouping();
      await tester.pumpWidget(
        _app(
          pair: SwapPair.arrrLtc,
          preferences: store,
          onSelected: _ignoreSelection,
        ),
      );
      await tester.pump();
      await tester.pumpWidget(
        _app(
          pair: SwapPair.arrrVarrr,
          preferences: store,
          onSelected: _ignoreSelection,
        ),
      );
      await tester.pumpAndSettle();
      store.firstMarket.complete(Decimal.parse('0.0001'));
      await tester.pumpAndSettle();
      final dropdown = tester.widget<SwapDropdown<Decimal>>(
        find.byKey(const ValueKey('swap-orderbook-grouping')),
      );
      expect(dropdown.value, Decimal.parse('0.01'));
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 390.0, 768.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('book controls and inspection fit $width at $scale text', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _app(
            pair: SwapPair.arrrLtc,
            preferences: _MemoryGrouping(),
            onSelected: _ignoreSelection,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        final dropdown = find.byKey(const ValueKey('swap-orderbook-grouping'));
        expect(tester.getRect(dropdown).height, greaterThanOrEqualTo(44));
        await _chooseGrouping(tester, '0.00001');
        final row = find.byKey(const ValueKey('swap-orderbook-ask-0.00251'));
        await tester.ensureVisible(row);
        for (final element
            in find
                .descendant(of: row, matching: find.byType(Text))
                .evaluate()) {
          final text = element.widget as Text;
          if (!RegExp(r'^\d').hasMatch(text.data ?? '')) continue;
          final paragraph = element.findRenderObject()! as RenderParagraph;
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(paragraph.size.width + 0.1),
            reason:
                'The full monetary value ${text.data} must fit on one line.',
          );
          final lines = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.data!.length),
              )
              .map((box) => box.top)
              .toSet();
          expect(
            lines.length,
            lessThanOrEqualTo(1),
            reason: 'A monetary value must not split across lines.',
          );
        }
        final rowRect = tester.getRect(row);
        await tester.tapAt(Offset(rowRect.left + 24, rowRect.center.dy));
        await tester.pumpAndSettle();
        expect(find.text('Selected depth'), findsNothing);
        expect(find.text('Use cumulative amount'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
