import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/organisms/balance_hero.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

void main() {
  setUpAll(() => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));

  testWidgets('main amount copies on tap and keyboard activation', (
    tester,
  ) async {
    var copied = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SelectionArea(
            child: BalanceHero(
              balanceText: '12.34567890 ARRR',
              onCopy: () => copied++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(BalanceHero.amountKey));
    await tester.pump();
    expect(copied, 1);
    expect(findMaterialTooltip('Copy balance'), findsOneWidget);
    final control = tester.element(find.byKey(BalanceHero.amountKey));
    Focus.of(control).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(copied, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden amount has no copy action even with a callback', (
    tester,
  ) async {
    var copied = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: BalanceHero(
            balanceText: '12.34567890 ARRR',
            isHidden: true,
            onCopy: () => copied++,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(BalanceHero.amountKey));
    expect(copied, 0);
    expect(findMaterialTooltip('Copy balance'), findsNothing);
  });

  testWidgets('selecting an amount does not trigger its one-click copy', (
    tester,
  ) async {
    SelectedContent? selected;
    var copied = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SelectionArea(
            onSelectionChanged: (value) => selected = value,
            child: BalanceHero(
              balanceText: '12.34567890 ARRR',
              onCopy: () => copied++,
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(BalanceHero.amountKey));
    final gesture = await tester.startGesture(
      rect.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(rect.centerRight - const Offset(1, 0));
    await gesture.up();
    await tester.pump();
    expect(selected?.plainText, '12.34567890');
    expect(copied, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hiding also removes the amount from an existing selection', (
    tester,
  ) async {
    SelectedContent? selected;
    var hidden = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SelectionArea(
            onSelectionChanged: (value) => selected = value,
            child: StatefulBuilder(
              builder: (context, setState) => BalanceHero(
                balanceText: '12.34567890 ARRR',
                isHidden: hidden,
                onCopy: () {},
                onToggleVisibility: () => setState(() => hidden = !hidden),
              ),
            ),
          ),
        ),
      ),
    );
    final selection = tester.state<SelectableRegionState>(
      find.byType(SelectableRegion),
    );
    selection.selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    expect(selected?.plainText, contains('12.34567890'));
    await tester.tap(findMaterialTooltip('Hide balance'));
    await tester.pump();
    expect(selected?.plainText ?? '', isNot(contains('12.34567890')));
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.6, 2.0]) {
    testWidgets('large-text balance has a readable hierarchy at $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: BalanceHero(
                label: 'Wallet balance',
                balanceText: '22,475.23456789 ARRR',
                secondaryText: r'USD $5,618.81',
                onToggleVisibility: () {},
                onSwapDisplay: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.renderObject<RenderParagraph>(
        find.byKey(BalanceHero.labelKey),
      );
      final labelLines = label
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 14),
          )
          .map((box) => box.top.round())
          .toSet();
      expect(
        labelLines,
        hasLength(1),
        reason: 'An invisible balancing spacer must not force a second line.',
      );
      final amount = tester.renderObject<RenderParagraph>(
        find.byKey(BalanceHero.amountKey),
      );
      expect(amount.text.toPlainText(), '22,475.23456789');
      final span =
          tester.widget<Text>(find.byKey(BalanceHero.amountKey)).textSpan!
              as TextSpan;
      expect(
        span.children!.where((child) => child.style?.fontSize != null),
        isEmpty,
        reason:
            'Do not shrink individual fractional digits in the reading layout.',
      );
      final effectiveFont =
          span.style!.fontSize! *
          scale *
          amount.getTransformTo(null).getMaxScaleOnAxis();
      expect(effectiveFont, greaterThanOrEqualTo(28));
      expect(
        effectiveFont,
        greaterThan(12 * scale),
        reason:
            'The exact amount must remain stronger than secondary fiat text.',
      );
      final painted = MatrixUtils.transformRect(
        amount.getTransformTo(null),
        Offset.zero & amount.size,
      );
      expect(painted.left, closeTo(16, .1));
      expect(painted.right, lessThanOrEqualTo(304.1));
      expect(findMaterialTooltip('Hide balance'), findsOneWidget);
      expect(findMaterialTooltip('Swap balance display'), findsOneWidget);
      final conversion = tester.getRect(find.text(r'USD $5,618.81'));
      final swap = tester.getRect(findMaterialTooltip('Swap balance display'));
      final currency = tester.getRect(find.text('ARRR'));
      expect(
        swap.center.dy,
        closeTo(conversion.center.dy, .1),
        reason: 'Keep the swap control beside its value, not on its own row.',
      );
      expect(currency.center.dy, closeTo(conversion.center.dy, .1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('hiding removes every balance immediately, including pending', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var hidden = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => BalanceHero(
              balanceText: '12.34567890 ARRR',
              secondaryText: r'$25.00',
              helperText: 'Pending: 0.12345678 ARRR',
              isHidden: hidden,
              onToggleVisibility: () => setState(() => hidden = !hidden),
            ),
          ),
        ),
      ),
    );
    await tester.tap(findMaterialTooltip('Hide balance'));
    await tester.pump(); // No animation time may be required for privacy.
    expect(find.text('12.34567890 ARRR'), findsNothing);
    expect(find.text(r'$25.00'), findsNothing);
    expect(find.text('Pending: 0.12345678 ARRR'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('12.34567890|25.00|0.12345678')),
      findsNothing,
    );
    expect(find.text('*******'), findsNWidgets(2));
    await tester.tap(findMaterialTooltip('Show balance'));
    await tester.pump();
    expect(find.bySemanticsLabel('12.34567890 ARRR'), findsOneWidget);
    expect(find.text('Pending: 0.12345678 ARRR'), findsOneWidget);
    semantics.dispose();
  });
}
