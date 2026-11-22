import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/themes/wallet_palette.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';

void main() {
  double contrast(Color a, Color b) {
    final luminance = [a.computeLuminance(), b.computeLuminance()]..sort();
    return (luminance.last + .05) / (luminance.first + .05);
  }

  for (final light in [false, true]) {
    testWidgets('system high contrast reaches custom and Material $light', (
      tester,
    ) async {
      final normal = light ? PTheme.light() : PTheme.dark();
      final high = light
          ? PTheme.light(highContrast: true)
          : PTheme.dark(highContrast: true);
      final source = normal.extension<WalletPalette>()!;
      final expected = high.extension<WalletPalette>()!;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      late WalletPalette actual;
      await tester.pumpWidget(
        MaterialApp(
          theme: normal,
          darkTheme: normal,
          highContrastTheme: high,
          highContrastDarkTheme: high,
          themeMode: light ? ThemeMode.light : ThemeMode.dark,
          home: Builder(
            builder: (context) {
              actual = AppColors.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(actual, expected);
      expect(actual.textSecondary, source.textPrimary);
      expect(actual.borderDefault, source.textSecondary);
      expect(high.colorScheme.outline, actual.borderDefault);
      expect(actual.backgroundBase, source.backgroundBase);
      expect(actual.gradientAStart, source.gradientAStart);
      expect(actual.textOnAccent, source.textOnAccent);
      for (final surface in [
        actual.backgroundBase,
        actual.backgroundSurface,
        actual.backgroundElevated,
      ]) {
        expect(contrast(actual.textSecondary, surface), greaterThan(7));
        expect(contrast(actual.borderDefault, surface), greaterThan(3));
      }

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await tester.pumpAndSettle();
      expect(actual, source);
    });
  }

  test(
    'increased contrast preserves saved theme identities and status hues',
    () {
      for (final theme in WalletThemes.all) {
        for (final base in [theme.light, theme.dark]) {
          final high = base.withIncreasedContrast();
          expect(high.gradientAStart, base.gradientAStart);
          expect(high.success, base.success);
          expect(high.warning, base.warning);
          expect(high.error, base.error);
          expect(high.info, base.info);
          expect(high.qrBackground, base.qrBackground);
          expect(high.qrForeground, base.qrForeground);
        }
      }
    },
  );
}
