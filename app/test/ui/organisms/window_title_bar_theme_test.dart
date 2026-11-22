import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/themes/onyx_palette.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';

void main() {
  setUpAll(() async {
    // Load before widget tests so the engine's font notification runs outside fake async.
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  testWidgets('constant desktop title bar follows live theme changes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 180);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var light = false;
    late StateSetter rebuild;
    // Leave the compatibility palette dark to verify context-driven colors.
    AppColors.syncWithTheme(Brightness.dark);
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return MaterialApp(
            themeAnimationDuration: Duration.zero,
            theme: ThemeData(
              fontFamily: 'Inter',
              brightness: light ? Brightness.light : Brightness.dark,
              extensions: [if (light) onyxLightPalette else onyxDarkPalette],
            ),
            home: const RepaintBoundary(
              key: ValueKey('theme-capture'),
              child: Scaffold(
                body: Column(
                  children: [
                    RepaintBoundary(
                      key: ValueKey('caption-strip'),
                      child: PWindowTitleBar(title: 'Stashi Wallet'),
                    ),
                    Expanded(child: Center(child: Text('Wallet content'))),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    final title = find.text('Stashi Wallet');
    expect(
      tester.widget<Text>(title).style!.color,
      onyxDarkPalette.textPrimary,
    );
    rebuild(() => light = true);
    await tester.pumpAndSettle();
    final output = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
    if (output != null) {
      await expectLater(
        find.byKey(const ValueKey('theme-capture')),
        matchesGoldenFile(Uri.file('$output/quality-titlebar-live-light.png')),
      );
      await expectLater(
        find.byKey(const ValueKey('caption-strip')),
        matchesGoldenFile(
          Uri.file('$output/quality-titlebar-controls-light.png'),
        ),
      );
    }
    if (Platform.environment['PIRATE_REVIEW_BASELINE'] == 'true') return;
    expect(
      tester.widget<Text>(title).style!.color,
      onyxLightPalette.textPrimary,
    );
    expect(
      IconTheme.of(
        tester.element(find.byKey(const ValueKey('caption-close-glyph'))),
      ).color,
      onyxLightPalette.textPrimary,
    );
    final surface = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(PWindowTitleBar),
            matching: find.byType(Container),
          ),
        )
        .first;
    expect(
      (surface.decoration! as BoxDecoration).color,
      onyxLightPalette.backgroundBase,
    );
  });
}
