import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/atoms/p_text_button.dart';

void main() {
  setUpAll(() async {
    // Load before widget tests so the engine's font notification runs outside fake async.
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  testWidgets(
    'full-width recovery actions reflow at 320 pixels and 160 percent text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const label = 'Manage keys & addresses';
      var activations = 0;
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 844),
              textScaler: TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(46),
                child: Column(
                  children: [
                    PTextButton(
                      label: label,
                      fullWidth: true,
                      wrapLabel: true,
                      onPressed: () => activations++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final text = tester.widget<Text>(find.text(label));
      expect(text.maxLines, isNull);
      expect(text.overflow, isNull);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.size.height, greaterThan(35));
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(activations, 1);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets('single-line utility actions remain the default', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: PTextButton(label: 'View all', onPressed: () {}),
        ),
      ),
    );
    final text = tester.widget<Text>(find.text('View all'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });
}
