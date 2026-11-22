import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/onboarding/screens/backup_warning_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/create_or_import_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/passphrase_setup_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/welcome_screen.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/screens/currency_screen.dart';
import 'package:pirate_wallet/features/settings/screens/language_screen.dart';
import 'package:pirate_wallet/features/settings/screens/seed_phrase_language_screen.dart';
import 'package:pirate_wallet/features/settings/screens/theme_screen.dart';

import '../../support/test_font_loader.dart';

const _captureKey = ValueKey('onyx-setup-capture');

const _pages = <(String, Widget)>[
  ('welcome', WelcomeScreen()),
  ('wallet-setup', CreateOrImportScreen()),
  ('backup-warning', BackupWarningScreen()),
  ('passphrase-setup', PassphraseSetupScreen()),
  ('currency', CurrencyScreen()),
  ('language', LanguageScreen()),
  ('seed-language', SeedPhraseLanguageScreen()),
  ('theme', ThemeScreen()),
];

Widget _app(Widget page) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: PTheme.dark(palette: WalletThemes.onyxTheme.dark),
    home: RepaintBoundary(key: _captureKey, child: page),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    for (final family in [
      'NotoSans',
      'NotoSansSymbols2',
      'NotoSansArabic',
      'NotoSansDevanagari',
      'NotoSansSC',
      'NotoSansJP',
      'NotoSansKR',
    ]) {
      await loadTestFont(family, 'assets/fonts/$family/$family.ttf');
    }
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppColors.syncWithTheme(
      Brightness.dark,
      light: WalletThemes.onyxTheme.light,
      dark: WalletThemes.onyxTheme.dark,
    );
  });

  for (final (label, size, scale) in <(String, Size, double)>[
    ('phone', const Size(390, 844), 1),
    ('narrow-large-text', const Size(320, 700), 1.5),
    ('desktop', const Size(1280, 900), 1),
  ]) {
    for (final (name, page) in _pages) {
      testWidgets('$name is scrollable and free of overflow at $label', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await tester.pumpWidget(_app(page));
        if (page is WelcomeScreen) {
          await tester.runAsync(
            () => precacheImage(
              const AssetImage('assets/icons/stashi-wallet-logo.png'),
              tester.element(find.byType(WelcomeScreen)),
            ),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$name / $label');

        final directory = Platform.environment['STASHI_ONYX_SETUP_CAPTURE_DIR'];
        if (directory != null) {
          await expectLater(
            find.byKey(_captureKey),
            matchesGoldenFile(Uri.file('$directory/$name-$label.png')),
          );
        }
      });
    }
  }

  testWidgets(
    'grouped currency choices retain selectable native radio inputs',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(const CurrencyScreen()));
      await tester.pumpAndSettle();

      final euro = CurrencyPreference.values.firstWhere(
        (preference) => preference.code == 'EUR',
      );
      final label = find.text(euro.code);
      await tester.ensureVisible(label);
      await tester.tap(label);
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(CurrencyScreen));
      final container = ProviderScope.containerOf(context);
      expect(container.read(currencyPreferenceProvider), euro);
      expect(find.byType(Radio<CurrencyPreference>), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
