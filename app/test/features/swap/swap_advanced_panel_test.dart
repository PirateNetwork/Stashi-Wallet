import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_advanced_panel.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_price_protection.dart';

SwapOrderbookLevel level(String price, String amount) => SwapOrderbookLevel(
  priceLtcPerArrr: Decimal.parse(price),
  arrrAmount: Decimal.parse(amount),
);

Future<void> _pump(WidgetTester tester, Widget widget) => tester.pumpWidget(
  ProviderScope(
    overrides: [swapCandleAccessProvider.overrideWithValue(false)],
    child: widget,
  ),
);

void main() {
  test('grouping preserves original cost and exact tick boundaries', () {
    final rows = aggregateSwapDepth(
      [
        level('0.00000101', '10'),
        level('0.00000199', '20'),
        level('0.000002', '30'),
      ],
      Decimal.parse('0.000001'),
      isBid: false,
    );
    expect(rows, hasLength(1));
    expect(rows.single.price, Decimal.parse('0.000002'));
    expect(rows.single.amount, Decimal.fromInt(60));
    expect(rows.single.cost, Decimal.parse('0.0001099'));
    expect(rows.single.cumulativeCost, rows.single.cost);
    final bids = aggregateSwapDepth(
      [level('0.00000001', '1')],
      Decimal.parse('0.001'),
      isBid: true,
    );
    expect(bids.single.price, Decimal.parse('0.00000001'));
  });

  test('small nonzero numbers are never presented as zero', () {
    expect(swapMarketNumber(Decimal.parse('0.000000001')), '<0.00000001');
    expect(swapMarketNumber(Decimal.parse('0.00000001')), '0.00000001');
  });

  testWidgets('price protection presets wait for explicit apply', (
    tester,
  ) async {
    double? applied;
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SwapPriceProtection(
            payAsset: 'ARRR',
            onPayAmountChanged: (_) {},
            percent: 1,
            onChanged: (value) => applied = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Price protection · 1.0%'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.0%'));
    await tester.pump();
    expect(applied, isNull);
    expect(find.text('Apply limit'), findsOneWidget);
    await tester.tap(find.text('Apply limit'));
    await tester.pumpAndSettle();
    expect(applied, 2);
    expect(find.text('Apply limit'), findsNothing);
  });

  testWidgets('the limit for the full amount requires explicit approval', (
    tester,
  ) async {
    double? applied;
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.light(),
        home: Scaffold(
          body: SwapPriceProtection(
            percent: 1,
            payAsset: 'LTC',
            onPayAmountChanged: (_) => fail('Unexpected size change'),
            onChanged: (limit) => applied = limit,
            notice: (
              payAmount: Decimal.parse('0.25'),
              fullAmountLimitPercent: Decimal.parse('2.4'),
              balancePercent: null,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Adjust limit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.4%'));
    await tester.pump();
    expect(applied, isNull);
    await tester.tap(find.text('Apply limit'));
    await tester.pumpAndSettle();
    expect(applied, 2.4);
  });

  testWidgets(
    'custom limits allow local decimals and reject values outside the cap',
    (tester) async {
      double? applied;
      await _pump(
        tester,
        MaterialApp(
          theme: PTheme.dark(),
          home: Scaffold(
            body: SwapPriceProtection(
              payAsset: 'ARRR',
              onPayAmountChanged: (_) {},
              percent: 1,
              onChanged: (value) => applied = value,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Price protection · 1.0%'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Large limits'), findsNothing);
      for (final bad in ['0.4', '25.1']) {
        await tester.enterText(find.byType(TextField), bad);
        await tester.pumpAndSettle();
        expect(find.text('Enter a value from 0.5 to 25.'), findsOneWidget);
        expect(
          tester
              .widget<PButton>(find.widgetWithText(PButton, 'Apply limit'))
              .onPressed,
          isNull,
        );
      }
      await tester.enterText(find.byType(TextField), '25');
      await tester.pumpAndSettle();
      expect(find.textContaining('Large limits'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '1,7');
      await tester.pumpAndSettle();
      expect(find.textContaining('Large limits'), findsNothing);
      expect(applied, isNull);
      await tester.tap(find.text('Apply limit'));
      await tester.pumpAndSettle();
      expect(applied, 1.7);
    },
  );

  testWidgets('balance shortcuts request a budget without UI arithmetic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    int? requestedPortion;
    var rawAmountChanged = false;
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SwapAdvancedPanel(
              state: SwapViewModelState(
                fundingSource: SwapFundingSource.swapBalance,
                fundingLtcBalance: Decimal.parse('1.5'),
              ),
              walletBalance: '250',
              onPayAmountChanged: (_) => rawAmountChanged = true,
              onLtcAddressChanged: (_) {},
              onSlippageChanged: (_) {},
              onLimitPriceChanged: (_) {},
              onOrderTypeChanged: (_) {},
              onSideChanged: (_) {},
              onOrderbookLevelSelected: (priceRelPerArrr) {},
              onBalancePortion: (portion) => requestedPortion = portion,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('25%'));
    final shortcuts = [
      for (final label in ['25%', '50%', '75%', 'Max'])
        tester.getRect(
          find
              .ancestor(of: find.text(label), matching: find.byType(TextButton))
              .first,
        ),
    ];
    for (final button in shortcuts) {
      expect(button.width, greaterThanOrEqualTo(44));
      expect(button.height, greaterThanOrEqualTo(44));
    }
    for (var index = 1; index < shortcuts.length; index++) {
      expect(
        shortcuts[index].left - shortcuts[index - 1].right,
        greaterThanOrEqualTo(7.9),
      );
    }
    await tester.tap(find.text('25%'));
    expect(requestedPortion, 25);
    expect(rawAmountChanged, isFalse);
    await tester.tap(find.text('Max'));
    expect(requestedPortion, 100);
    expect(rawAmountChanged, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery refresh preserves expanded fee details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var state = const SwapViewModelState(
      side: SwapSide.sellArrr,
      payAmountText: '100',
    );
    late StateSetter update;
    String? feeLabel = 'Estimated blockchain costs';
    var retries = 0;
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SwapAdvancedPanel(
                  state: state,
                  walletBalance: '250',
                  feeLabel: feeLabel,
                  onRetryQuote: () => retries++,
                  onPayAmountChanged: (_) {},
                  onLtcAddressChanged: (_) {},
                  onSlippageChanged: (_) {},
                  onLimitPriceChanged: (_) {},
                  onOrderTypeChanged: (_) {},
                  onSideChanged: (_) {},
                  onOrderbookLevelSelected: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(
      const PageStorageKey('trade-fees-arrrLtc-sellArrr'),
    );
    await tester.ensureVisible(tile);
    await tester.tap(find.text('Fees'));
    await tester.pumpAndSettle();
    expect(
      find.text('Estimated blockchain costs').hitTestable(),
      findsOneWidget,
    );
    update(
      () => state = state.copyWith(
        useSwapReceivingAddress: false,
        isQuoting: true,
      ),
    );
    await tester.pump();
    expect(find.text('Estimating…'), findsOneWidget);
    expect(
      ExpansibleController.of(tester.element(find.text('Fees'))).isExpanded,
      isTrue,
    );
    update(() => state = state.copyWith(isQuoting: false));
    await tester.pumpAndSettle();
    expect(
      find.text('Estimated blockchain costs').hitTestable(),
      findsOneWidget,
    );
    expect(find.text('100'), findsOneWidget);
    update(() {
      feeLabel = null;
      state = state.copyWith(quoteError: 'Quote timed out. Try again.');
    });
    await tester.pumpAndSettle();
    expect(find.text('Fees'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nearest asks stay visible with more than twenty levels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Decimal? selected;
    final asks = List.generate(
      30,
      (index) => level(
        (Decimal.parse('0.0025') +
                Decimal.parse('0.000001') * Decimal.fromInt(index))
            .toString(),
        '1',
      ),
    );
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SwapOrderBookPanel(
            pair: SwapPair.arrrLtc,
            asks: asks,
            bids: [level('0.002499', '1')],
            isLoading: false,
            onLevelSelected: (level) => selected = level.priceRelPerArrr,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('0.0025'), findsWidgets);
    expect(find.text('0.002529'), findsNothing);
    await tester.tap(find.text('0.0025').first);
    expect(selected, Decimal.parse('0.0025'));
    expect(find.byIcon(Icons.arrow_downward), findsNothing);
    expect(find.text('Mid-price'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    for (final scale in [1.0, 1.6, 2.0]) {
      testWidgets('trade and market layouts fit $width at text scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var side = SwapSide.buyArrr;
        await _pump(
          tester,
          MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 1000),
                  textScaler: TextScaler.linear(scale),
                ),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SwapAdvancedPanel(
                      state: SwapViewModelState(
                        payAmountText: '0.12345678',
                        receiveAmountText: '123.12345678',
                        orderbookAsks: [level('0.0025', '50')],
                        orderbookBids: [level('0.0024', '50')],
                      ),
                      walletBalance: '200',
                      onPayAmountChanged: (_) {},
                      onLtcAddressChanged: (_) {},
                      onSlippageChanged: (_) {},
                      onLimitPriceChanged: (_) {},
                      onOrderTypeChanged: (_) {},
                      onSideChanged: (value) => side = value,
                      onOrderbookLevelSelected: (priceRelPerArrr) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Focus.of(tester.element(find.text('Sell'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(side, SwapSide.sellArrr);
        final bookTab = find.text('Order book');
        if (find.text('Order').evaluate().isNotEmpty) {
          await tester.ensureVisible(bookTab.first);
          await tester.tap(bookTab.first);
          await tester.pumpAndSettle();
          final depthTab = find.text('Chart').first;
          await tester.ensureVisible(depthTab);
          await tester.tap(depthTab);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('phone order action stays above secondary trading settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SwapAdvancedPanel(
              state: const SwapViewModelState(
                payAmountText: '0.25',
                receiveAmountText: '99.9999',
              ),
              walletBalance: '200',
              totalDebitLabel: '0.25127 LTC',
              feeLabel: '0.00125 LTC service fee',
              fundingControl: const Text('Funding controls'),
              tradeAction: const SizedBox(
                height: 52,
                child: Center(child: Text('Buy ARRR')),
              ),
              onPayAmountChanged: (_) {},
              onLtcAddressChanged: (_) {},
              onSlippageChanged: (_) {},
              onLimitPriceChanged: (_) {},
              onOrderTypeChanged: (_) {},
              onSideChanged: (_) {},
              onOrderbookLevelSelected: (priceRelPerArrr) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Buy ARRR')).dy,
      lessThan(tester.getTopLeft(find.text('Funding controls')).dy),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('large text keeps the complete received amount on one line', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const amount = '102.04071632';
    await tester.runAsync(() async {
      final font = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'));
      await font.load();
    });
    await _pump(
      tester,
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: SingleChildScrollView(
              child: SwapAdvancedPanel(
                state: const SwapViewModelState(receiveAmountText: amount),
                walletBalance: null,
                onPayAmountChanged: (_) {},
                onLtcAddressChanged: (_) {},
                onSlippageChanged: (_) {},
                onLimitPriceChanged: (_) {},
                onOrderTypeChanged: (_) {},
                onSideChanged: (_) {},
                onOrderbookLevelSelected: (priceRelPerArrr) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(find.text(amount));
    final viewport = tester.getSize(
      find
          .ancestor(
            of: find.text(amount),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    expect(paragraph.size.width, lessThanOrEqualTo(viewport.width));
    final boxes = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: amount.length),
    );
    expect(boxes.map((box) => box.top).toSet(), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
