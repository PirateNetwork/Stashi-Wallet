import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/onyx_palette.dart';
import 'package:pirate_wallet/ui/atoms/p_icon.dart';
import 'package:pirate_wallet/ui/organisms/p_nav.dart';

const _destinations = [
  PNavDestination(icon: Icons.home_outlined, label: 'Home'),
  PNavDestination(
    icon: Icons.account_balance_wallet_outlined,
    label: 'Wallets',
  ),
  PNavDestination(icon: Icons.receipt_long_outlined, label: 'Activity'),
  PNavDestination(icon: Icons.settings_outlined, label: 'Settings'),
];

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  Future<void> pumpNav(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.windows,
    Size size = const Size(1280, 900),
    double textScale = 1,
    int selected = 1,
    List<PNavDestination> destinations = _destinations,
    ValueChanged<int>? onSelected,
    VoidCallback? onPay,
    int? payIndex,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Center(
              child: PNav(
                currentIndex: selected,
                onDestinationSelected: onSelected ?? (_) {},
                destinations: destinations,
                onPayTap: onPay,
                payIndex: payIndex,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/icons/stashi-wallet-logo.png'),
        tester.element(find.byType(PNav)),
      ),
    );
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets(
    'desktop navigation retains a readable selected destination and full click target',
    (tester) async {
      var selected = -1;
      final semantics = tester.ensureSemantics();
      await pumpNav(tester, onSelected: (value) => selected = value);
      final rail = find.byKey(const ValueKey('desktop-navigation-rail'));
      final selectedItem = find.byKey(const ValueKey('desktop-nav-item-1'));
      expect(tester.getSize(rail).width, 204);
      final selectedMaterial = tester.widget<Material>(
        find
            .descendant(of: selectedItem, matching: find.byType(Material))
            .first,
      );
      expect(selectedMaterial.color, onyxDarkPalette.backgroundSurface);
      expect(tester.getSize(selectedItem).height, greaterThanOrEqualTo(44));
      final label = tester.widget<Text>(find.text('Wallets'));
      expect(label.style!.fontSize, greaterThanOrEqualTo(14));
      expect(label.style!.fontWeight, FontWeight.w600);
      expect(
        find.descendant(
          of: selectedItem,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is PIcon &&
                widget.icon == Icons.account_balance_wallet_outlined,
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .getSemantics(find.text('Wallets'))
            .hasFlag(ui.SemanticsFlag.isSelected),
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('desktop-nav-item-3')));
      expect(selected, 3);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets('desktop destinations remain usable with enlarged text', (
    tester,
  ) async {
    await pumpNav(tester, textScale: 2);
    final selected = find.byKey(const ValueKey('desktop-nav-item-1'));
    expect(tester.getSize(selected).height, greaterThanOrEqualTo(44));
    expect(find.text('Wallets'), findsOneWidget);
    expect(
      tester.getRect(find.text('Wallets')).right,
      lessThanOrEqualTo(tester.getRect(selected).right),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop navigation remains labelled on a scaled laptop', (
    tester,
  ) async {
    await pumpNav(
      tester,
      platform: TargetPlatform.linux,
      size: const Size(1097, 706),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('desktop-navigation-rail')))
          .width,
      204,
    );
    expect(find.text('Wallets'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('desktop-nav-item-0'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(tester.takeException(), isNull);
  });

  for (final label in ['Configuración', 'Einstellungen']) {
    testWidgets(
      'desktop translated $label is painted completely at 160 percent text',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpNav(
          tester,
          textScale: 1.6,
          selected: 0,
          destinations: [
            PNavDestination(icon: Icons.settings_outlined, label: label),
          ],
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(label),
        );
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: label.length),
        );
        final glyphBounds = boxes
            .map((box) => box.toRect())
            .reduce((a, b) => a.expandToInclude(b));
        final paintedBounds = MatrixUtils.transformRect(
          paragraph.getTransformTo(null),
          glyphBounds,
        );
        final item = tester.getRect(
          find.byKey(const ValueKey('desktop-nav-item-0')),
        );
        expect(paintedBounds.right, lessThanOrEqualTo(item.right - 10));
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  testWidgets('desktop destinations respond to native keyboard activation', (
    tester,
  ) async {
    var selected = -1;
    await pumpNav(tester, onSelected: (value) => selected = value);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets(
    'mobile labels remain complete without per-letter wrapping in landscape',
    (tester) async {
      var selected = -1;
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(844, 390),
        onSelected: (value) => selected = value,
      );
      expect(find.byKey(PNav.mobileNavigationKey), findsOneWidget);
      for (final destination in _destinations) {
        final label = tester.widget<Text>(find.text(destination.label));
        expect(label.maxLines, 1);
        expect(label.style!.fontSize, greaterThanOrEqualTo(11));
      }
      final navHeight = tester
          .getSize(find.byKey(PNav.mobileNavigationKey))
          .height;
      expect(navHeight, lessThanOrEqualTo(68));
      await tester.tap(find.text('Settings'));
      expect(selected, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow mobile navigation preserves visible labels and touch targets',
    (tester) async {
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(320, 640),
      );
      for (final destination in _destinations) {
        final label = find.text(destination.label);
        expect(label, findsOneWidget);
        expect(tester.widget<Text>(label).maxLines, 1);
        final ink = find
            .ancestor(of: label, matching: find.byType(InkWell))
            .first;
        expect(tester.getSize(ink).height, greaterThanOrEqualTo(44));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Linux phone-sized viewport uses bottom navigation', (
    tester,
  ) async {
    await pumpNav(
      tester,
      platform: TargetPlatform.linux,
      size: const Size(390, 844),
    );
    expect(find.byKey(PNav.mobileNavigationKey), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-navigation-rail')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'optional legacy action callback remains available without affecting page navigation',
    (tester) async {
      var pages = -1;
      var tools = 0;
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(390, 844),
        onSelected: (value) => pages = value,
        onPay: () => tools++,
        payIndex: 1,
      );
      await tester.tap(find.text('Wallets'));
      expect(tools, 1);
      expect(pages, -1);
      await tester.tap(find.text('Activity'));
      expect(pages, 2);
    },
  );
}
