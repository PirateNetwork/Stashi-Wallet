import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/onboarding/screens/backup_warning_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/passphrase_setup_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/welcome_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/test_font_loader.dart';

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  required Size size,
  double textScale = 1,
}) async {
  debugDefaultTargetPlatformOverride = size.shortestSide >= 600
      ? TargetPlatform.windows
      : TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: PTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _continueButton() => find.byWidgetPredicate(
  (widget) => widget is PButton && widget.text == 'Continue',
);

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
  });

  const variants = [
    (size: Size(320, 568), scale: 1.0),
    (size: Size(320, 844), scale: 1.6),
    (size: Size(844, 390), scale: 1.0),
    (size: Size(800, 1280), scale: 1.0),
    (size: Size(1165, 707), scale: 1.0),
    (size: Size(2560, 1440), scale: 1.0),
  ];
  const pages = [
    (name: 'welcome', screen: WelcomeScreen()),
    (name: 'backup warning', screen: BackupWarningScreen()),
    (name: 'passphrase setup', screen: PassphraseSetupScreen()),
  ];
  for (final page in pages) {
    for (final variant in variants) {
      testWidgets(
        '${page.name} keeps its scroll viewport full width at '
        '${variant.size.width}x${variant.size.height} text ${variant.scale}',
        (tester) async {
          try {
            await _pumpPage(
              tester,
              page.screen,
              size: variant.size,
              textScale: variant.scale,
            );
            final scroll = tester.getRect(find.byType(SingleChildScrollView));
            expect(scroll.left, 0);
            expect(scroll.right, variant.size.width);
            expect(tester.takeException(), isNull);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  }

  testWidgets('setup footer remains bounded while resizing preserves inputs', (
    tester,
  ) async {
    try {
      await _pumpPage(
        tester,
        const PassphraseSetupScreen(),
        size: const Size(1165, 707),
      );
      await tester.enterText(
        find.byType(TextField).first,
        'My private phrase!',
      );
      await tester.enterText(find.byType(TextField).last, 'My private phrase!');
      FocusManager.instance.primaryFocus?.unfocus();
      for (final size in [
        const Size(2560, 1440),
        const Size(800, 1280),
        const Size(320, 568),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final footer = tester.getRect(_continueButton());
        final scroll = tester.getRect(find.byType(SingleChildScrollView));
        expect(footer.width, lessThanOrEqualTo(760));
        expect(footer.center.dx, closeTo(size.width / 2, 0.1));
        expect(footer.bottom, lessThanOrEqualTo(size.height));
        expect(footer.top, greaterThanOrEqualTo(scroll.bottom));
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'My private phrase!',
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField).last)
              .controller!
              .text,
          'My private phrase!',
        );
        expect(tester.takeException(), isNull);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
