import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
    EdgeInsets safePadding = EdgeInsets.zero,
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
            padding: safePadding,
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

  for (final selected in [0, 1, 2, 3]) {
    testWidgets(
      '320px navigation reflows without shrinking 200 percent labels with destination $selected selected',
      (tester) async {
        var activated = -1;
        final semantics = tester.ensureSemantics();
        await pumpNav(
          tester,
          platform: TargetPlatform.android,
          size: const Size(320, 844),
          textScale: 2,
          selected: selected,
          onSelected: (value) => activated = value,
        );
        final nav = find.byKey(PNav.mobileNavigationKey);
        expect(
          find.descendant(of: nav, matching: find.byType(FittedBox)),
          findsNothing,
        );
        final targetBounds = <Rect>[];
        for (var index = 0; index < _destinations.length; index++) {
          final label = _destinations[index].label;
          final finder = find.text(label);
          final paragraph = tester.renderObject<RenderParagraph>(finder);
          final glyphBounds = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              )
              .map((box) => box.toRect())
              .reduce((a, b) => a.expandToInclude(b));
          final paintedBounds = MatrixUtils.transformRect(
            paragraph.getTransformTo(null),
            glyphBounds,
          );
          final target = find
              .ancestor(of: finder, matching: find.byType(InkWell))
              .first;
          final bounds = tester.getRect(target);
          targetBounds.add(bounds);
          expect(bounds.width, greaterThanOrEqualTo(140));
          expect(bounds.height, greaterThanOrEqualTo(56));
          expect(paragraph.textScaler.scale(12), 24);
          expect(paragraph.getTransformTo(null).getMaxScaleOnAxis(), 1);
          expect(paintedBounds.left, greaterThanOrEqualTo(bounds.left + 8));
          expect(paintedBounds.right, lessThanOrEqualTo(bounds.right - 8));
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(tester.widget<Text>(finder).maxLines, isNull);
          expect(
            tester.getSemantics(finder).hasFlag(ui.SemanticsFlag.isSelected),
            index == selected,
          );
          // The outer edges remain part of the destination's touch target.
          await tester.tapAt(Offset(bounds.right - 1, bounds.center.dy));
          expect(activated, index);
        }
        expect(targetBounds[0].top, targetBounds[1].top);
        expect(targetBounds[2].top, targetBounds[3].top);
        expect(
          targetBounds[2].top,
          greaterThanOrEqualTo(targetBounds[0].bottom),
        );
        expect(targetBounds[0].left, targetBounds[2].left);
        expect(targetBounds[1].left, targetBounds[3].left);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  testWidgets('normal phone navigation remains a compact single row', (
    tester,
  ) async {
    await pumpNav(
      tester,
      platform: TargetPlatform.android,
      size: const Size(320, 640),
    );
    final nav = find.byKey(PNav.mobileNavigationKey);
    final labels = _destinations
        .map((destination) => tester.getRect(find.text(destination.label)))
        .toList();
    for (final label in labels.skip(1)) {
      expect(label.top, labels.first.top);
    }
    expect(tester.getSize(nav).height, lessThan(100));
    expect(
      find.descendant(of: nav, matching: find.byType(FittedBox)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android navigation reserves the system bar inset once', (
    tester,
  ) async {
    for (final bottom in [0.0, 24.0, 48.0]) {
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(390, 840),
        safePadding: EdgeInsets.only(bottom: bottom),
      );
      final bar = tester.getRect(find.byType(PNav));
      final controls = tester.getRect(find.byKey(PNav.mobileNavigationKey));
      expect(bar.bottom - controls.bottom, bottom);
    }
  });

  testWidgets('Android navigation clears a cutout and side navigation bar', (
    tester,
  ) async {
    const insets = EdgeInsets.only(left: 80, right: 48);
    for (final padding in [insets, insets.flipped]) {
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(840, 390),
        safePadding: padding,
      );
      final controls = tester.getRect(find.byKey(PNav.mobileNavigationKey));
      expect(controls.left, padding.left);
      expect(controls.right, 840 - padding.right);
    }
  });

  testWidgets('landscape safe-area insets participate in navigation reflow', (
    tester,
  ) async {
    await pumpNav(
      tester,
      platform: TargetPlatform.iOS,
      size: const Size(600, 390),
      textScale: 2,
      safePadding: const EdgeInsets.symmetric(horizontal: 90),
    );
    final nav = tester.getRect(find.byKey(PNav.mobileNavigationKey));
    expect(nav.left, 90);
    expect(nav.right, 510);
    final first = tester.getRect(
      find.byKey(const ValueKey('mobile-nav-item-0')),
    );
    final third = tester.getRect(
      find.byKey(const ValueKey('mobile-nav-item-2')),
    );
    expect(third.top, greaterThanOrEqualTo(first.bottom));
    for (final destination in _destinations) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text(destination.label),
      );
      expect(paragraph.getTransformTo(null).getMaxScaleOnAxis(), 1);
      expect(paragraph.didExceedMaxLines, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'accessible navigation allows translated labels to wrap naturally',
    (tester) async {
      final destinations = [
        const PNavDestination(icon: Icons.home_outlined, label: 'Home'),
        const PNavDestination(icon: Icons.wallet_outlined, label: 'My wallets'),
        const PNavDestination(icon: Icons.receipt_outlined, label: 'Activity'),
        const PNavDestination(
          icon: Icons.settings_outlined,
          label: 'App settings',
        ),
      ];
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: const Size(320, 844),
        textScale: 2,
        destinations: destinations,
      );
      for (final destination in destinations) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(destination.label),
        );
        expect(paragraph.textScaler.scale(12), 24);
        expect(paragraph.getTransformTo(null).getMaxScaleOnAxis(), 1);
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      final settings = tester.renderObject<RenderParagraph>(
        find.text('App settings'),
      );
      final lines = settings
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 12),
          )
          .map((box) => box.top)
          .toSet();
      expect(lines.length, greaterThan(1));
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(800, 1280), const Size(1280, 800)]) {
    testWidgets('tablet navigation retains full labels and targets at $size', (
      tester,
    ) async {
      var activated = -1;
      await pumpNav(
        tester,
        platform: TargetPlatform.android,
        size: size,
        textScale: 2,
        onSelected: (value) => activated = value,
      );
      for (var index = 0; index < _destinations.length; index++) {
        final label = find.text(_destinations[index].label);
        expect(label, findsOneWidget);
        expect(tester.widget<Text>(label).maxLines, 1);
        final target = find
            .ancestor(of: label, matching: find.byType(InkWell))
            .first;
        expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        await tester.tap(label);
        expect(activated, index);
      }
      expect(tester.takeException(), isNull);
    });
  }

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
