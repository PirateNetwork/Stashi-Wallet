import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/default_palette.dart';
import 'package:pirate_wallet/design/themes/onyx_palette.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/themes/wallet_palette.dart';
import 'package:pirate_wallet/design/tokens/typography.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/atoms/p_gradient_button.dart';
import 'package:pirate_wallet/ui/atoms/p_icon.dart';
import 'package:pirate_wallet/ui/atoms/p_input.dart';
import 'package:pirate_wallet/ui/atoms/p_toggle.dart';
import 'package:pirate_wallet/ui/atoms/p_checkbox.dart';
import 'package:pirate_wallet/ui/atoms/p_radio.dart';
import 'package:pirate_wallet/ui/atoms/p_tag.dart';
import 'package:pirate_wallet/ui/molecules/p_card.dart';
import 'package:pirate_wallet/ui/molecules/p_list_tile.dart';

void main() {
  testWidgets('Inter attribution is included in the distributable assets', (
    tester,
  ) async {
    final license = await rootBundle.loadString('assets/fonts/Inter/OFL.txt');
    expect(license, contains('Copyright 2020 The Inter Project Authors'));
    expect(license, contains('SIL OPEN FONT LICENSE Version 1.1'));
  });

  test(
    'Onyx is the new fallback without changing persisted legacy identities',
    () {
      expect(WalletThemes.resolve(null), WalletThemes.onyxTheme);
      expect(WalletThemes.resolve('removed-style'), WalletThemes.onyxTheme);
      expect(WalletThemes.resolve('default').dark, defaultDarkPalette);
      expect(WalletThemes.resolve('pirate-gold').id, 'pirate-gold');
      expect(
        WalletThemes.all.map((theme) => theme.id).toSet().length,
        WalletThemes.all.length,
      );
      expect(PTheme.dark().extension<WalletPalette>(), onyxDarkPalette);
      expect(PTheme.light().extension<WalletPalette>(), onyxLightPalette);
      expect(PTypography.fontFamilyUI, 'Inter');
      expect(File('assets/fonts/Inter/Inter.ttf').existsSync(), isTrue);
      expect(
        File('assets/fonts/Inter/OFL.txt').readAsStringSync(),
        contains('SIL OPEN FONT LICENSE'),
      );
    },
  );

  test(
    'body and action colours retain readable contrast in both appearances',
    () {
      double contrast(Color a, Color b) {
        final values = [a.computeLuminance(), b.computeLuminance()]..sort();
        return (values.last + .05) / (values.first + .05);
      }

      for (final palette in [onyxDarkPalette, onyxLightPalette]) {
        expect(
          contrast(palette.textPrimary, palette.backgroundBase),
          greaterThan(4.5),
        );
        expect(
          contrast(palette.textSecondary, palette.backgroundSurface),
          greaterThan(4.5),
        );
        expect(
          contrast(palette.textTertiary, palette.backgroundBase),
          greaterThan(4.5),
        );
        expect(
          contrast(palette.textOnAccent, palette.gradientAStart),
          greaterThan(4.5),
        );
        expect(palette.gradientAStart, palette.gradientAEnd);
      }
    },
  );

  test(
    'every production Material identifier has a deliberate Stashi mapping',
    () {
      final identifiers = RegExp(r'Icons\.([A-Za-z0-9_]+)');
      final used = <String>{};
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart') || file.path.endsWith('p_icon.dart')) {
          continue;
        }
        used.addAll(
          identifiers
              .allMatches(file.readAsStringSync())
              .map((m) => m.group(1)!),
        );
      }
      final mapped = identifiers
          .allMatches(File('lib/ui/atoms/p_icon.dart').readAsStringSync())
          .map((m) => m.group(1)!)
          .toSet();
      expect(
        used.difference(mapped),
        isEmpty,
        reason: 'New feature icons must join the designed vector family.',
      );
      expect(PIcon.glyphs[Icons.paste], StashiGlyph.clipboard);
      expect(PIcon.glyphs[Icons.fact_check_outlined], StashiGlyph.proof);
      expect(PIcon.glyphs[Icons.security_outlined], StashiGlyph.shield);
      expect(PIcon.glyphs[Icons.star], isNot(PIcon.glyphs[Icons.star_border]));
      expect(
        PIcon.glyphs[Icons.push_pin],
        isNot(PIcon.glyphs[Icons.push_pin_outlined]),
      );
    },
  );

  test('non-square alignment slots never stretch the icon viewport', () {
    expect(
      StashiIconPainter.viewportFor(const Size(34, 20)),
      const Rect.fromLTWH(7, 0, 20, 20),
    );
    expect(
      StashiIconPainter.viewportFor(const Size(20, 34)),
      const Rect.fromLTWH(0, 7, 20, 20),
    );
    expect(StashiIconPainter.viewportFor(Size.zero), Rect.zero);
  });

  testWidgets('tight 34 by 20 slot paints a circular rather than oval glyph', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: const SizedBox(
              width: 34,
              height: 20,
              child: PIcon(
                Icons.circle_outlined,
                size: 20,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = (await tester.runAsync(boundary.toImage))!;
    final bytes = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    var minX = image.width;
    var minY = image.height;
    var maxX = -1;
    var maxY = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (bytes.getUint8((y * image.width + x) * 4 + 3) > 30) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    expect(maxX - minX, maxY - minY);
    expect((minX + maxX) / 2, closeTo(16.5, .5));
    image.dispose();
  });

  testWidgets('primary and compatibility actions respond to the keyboard', (
    tester,
  ) async {
    var activations = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              PButton(
                text: 'Continue',
                autofocus: true,
                onPressed: () => activations++,
              ),
              PGradientButton(text: 'Review', onPressed: () => activations++),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activations, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(activations, 2);
  });

  testWidgets('large touch slots preserve the requested visual icon extent', (
    tester,
  ) async {
    for (final sample in [(40.0, 16.0), (48.0, 18.0), (48.0, 24.0)]) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox.square(
                dimension: sample.$1,
                child: PIcon(
                  Icons.circle_outlined,
                  size: sample.$2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      );
      final paint = tester.getSize(
        find.descendant(
          of: find.byType(PIcon),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(paint, Size.square(sample.$2));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = (await tester.runAsync(boundary.toImage))!;
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      var minX = image.width;
      var maxX = -1;
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          if (bytes.getUint8((y * image.width + x) * 4 + 3) > 30) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
          }
        }
      }
      expect(maxX - minX + 1, lessThanOrEqualTo(sample.$2));
      expect((minX + maxX) / 2, closeTo((sample.$1 - 1) / 2, .5));
      image.dispose();
    }
  });

  testWidgets('busy and disabled actions never activate', (tester) async {
    var activations = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              PButton(
                text: 'Saving',
                loading: true,
                onPressed: () => activations++,
              ),
              const PButton(text: 'Unavailable', onPressed: null),
              PGradientButton(
                text: 'Preparing',
                isLoading: true,
                onPressed: () => activations++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Saving'));
    await tester.tap(find.text('Unavailable'));
    await tester.tap(find.text('Preparing'));
    expect(activations, 0);
  });

  testWidgets(
    'all custom glyphs render without font fallback or paint exceptions',
    (tester) async {
      for (final glyph in StashiGlyph.values) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: CustomPaint(
              size: const Size(34, 20),
              painter: StashiIconPainter(glyph: glyph, color: Colors.white),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: glyph.name);
      }
    },
  );

  for (final light in [false, true]) {
    final appearance = light ? 'light' : 'dark';
    final colors = light ? onyxLightPalette : onyxDarkPalette;
    final theme = light ? PTheme.light() : PTheme.dark();

    testWidgets(
      'the complete $appearance vector family fits its review atlas',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(20),
                  child: GridView.count(
                    crossAxisCount: 10,
                    childAspectRatio: 1,
                    children: [
                      for (final glyph in StashiGlyph.values)
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CustomPaint(
                              size: const Size.square(32),
                              painter: StashiIconPainter(
                                glyph: glyph,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              glyph.name,
                              style: const TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await capture(
          tester,
          boundaryKey,
          'stashi-vector-atlas-$appearance.png',
        );
      },
    );

    testWidgets(
      '$appearance shared controls retain a considered visual hierarchy',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Stashi / $appearance',
                          style: PTypography.heading2(
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            PButton(
                              text: 'Send ARRR',
                              icon: const PIcon(Icons.north_east),
                              onPressed: () {},
                            ),
                            PButton(
                              text: 'Receive',
                              icon: const PIcon(Icons.south_west),
                              variant: PButtonVariant.secondary,
                              onPressed: () {},
                            ),
                            PButton(
                              text: 'Cancel',
                              variant: PButtonVariant.outline,
                              onPressed: () {},
                            ),
                            const PButton(text: 'Unavailable', onPressed: null),
                          ],
                        ),
                        const SizedBox(height: 28),
                        const PInput(
                          label: 'Recipient',
                          hint: 'Shielded address',
                          prefixIcon: PIcon(Icons.qr_code_scanner),
                        ),
                        const SizedBox(height: 16),
                        const PInput(
                          label: 'Amount',
                          value: '0.00000001',
                          helperText: 'Amounts retain all eight decimal places',
                        ),
                        const SizedBox(height: 16),
                        const PInput(
                          label: 'Passphrase',
                          sensitive: true,
                          obscureText: true,
                          value: 'synthetic preview',
                          suffixIcon: PIcon(Icons.visibility_off_outlined),
                        ),
                        const SizedBox(height: 16),
                        const PInput(
                          label: 'Validation feedback',
                          errorText: 'Enter a valid shielded address',
                          value: 'example',
                        ),
                        const SizedBox(height: 20),
                        PCard(
                          child: Column(
                            children: [
                              PListTile(
                                title: 'Privacy and network',
                                subtitle: 'Connection and transport settings',
                                leading: const PIcon(Icons.shield_outlined),
                                trailing: const PIcon(Icons.chevron_right),
                                onTap: () {},
                              ),
                              PListTile(
                                title: 'Payment verification',
                                subtitle: 'Check a disclosed payment',
                                leading: const PIcon(Icons.fact_check_outlined),
                                trailing: const PIcon(Icons.chevron_right),
                                onTap: () {},
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            PToggle(
                              value: true,
                              onChanged: (_) {},
                              label: 'Privacy shield',
                            ),
                            PCheckbox(
                              value: true,
                              onChanged: (_) {},
                              label: 'Selected',
                            ),
                            PRadio(
                              value: 1,
                              groupValue: 1,
                              onChanged: (_) {},
                              label: 'Active',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            const PTag(label: 'View-only', selected: true),
                            PTag(label: 'Removable', onDelete: () {}),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await capture(tester, boundaryKey, 'stashi-controls-$appearance.png');
      },
    );
  }
}

Future<void> capture(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  final output = Platform.environment['STASHI_ICON_CAPTURE_DIR'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(output).create(recursive: true);
    await File('$output/$filename').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
