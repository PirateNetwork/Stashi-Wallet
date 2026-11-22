import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/screens/passphrase_change_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/restored_wallet_api.dart';
import '../../support/tooltip_finder.dart';

class _PassphraseApi extends RestoredWalletApi {
  final verified = <String>[];
  String? changedCurrent;
  String? changedNew;

  @override
  Future<bool> crateApiVerifyAppPassphrase({required String passphrase}) async {
    verified.add(passphrase);
    return true;
  }

  @override
  Future<void> crateApiChangeAppPassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {
    changedCurrent = currentPassphrase;
    changedNew = newPassphrase;
  }
}

class _BiometricsOff extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;
}

class _Unlocked extends AppUnlockedNotifier {
  @override
  bool build() => true;
}

void main() {
  testWidgets(
    'current passphrase whitespace is preserved for verify and rekey',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _PassphraseApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricsEnabledProvider.overrideWith(_BiometricsOff.new),
            biometricAvailabilityProvider.overrideWith((ref) async => false),
            appUnlockedProvider.overrideWith(_Unlocked.new),
          ],
          child: const MaterialApp(home: PassphraseChangeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      const current = '  Current-passphrase-927!  ';
      const replacement = '  New-passphrase-529!  ';
      await tester.enterText(find.byType(TextField).first, current);
      await tester.tap(findMaterialTooltip('Show passphrase'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).obscureText,
        isFalse,
      );
      expect(
        tester
            .widget<TextField>(find.byType(TextField).first)
            .enableIMEPersonalizedLearning,
        isFalse,
      );
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(api.verified, [current]);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), replacement);
      await tester.enterText(fields.at(1), replacement);
      for (final input in tester.widgetList<TextField>(fields)) {
        expect(input.enableIMEPersonalizedLearning, isFalse);
        expect(input.enableSuggestions, isFalse);
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PassphraseChangeScreen)),
      );
      expect(container.read(appUnlockedProvider), isTrue);
      expect(container.read(appAuthenticationReadyProvider), isTrue);
      expect(
        tester
            .widget<PButton>(find.widgetWithText(PButton, 'Update passphrase'))
            .onPressed,
        isNotNull,
      );
      await tester.ensureVisible(find.text('Update passphrase'));
      await tester.tap(find.text('Update passphrase'));
      await tester.pumpAndSettle();
      expect(api.changedCurrent, current);
      expect(api.changedNew, replacement);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('new passphrase uses the same native policy as setup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PassphraseApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biometricsEnabledProvider.overrideWith(_BiometricsOff.new),
          biometricAvailabilityProvider.overrideWith((ref) async => false),
          appUnlockedProvider.overrideWith(_Unlocked.new),
        ],
        child: const MaterialApp(home: PassphraseChangeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    // Existing credentials are verified, not rechecked against creation policy.
    await tester.enterText(find.byType(TextField).first, 'old');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(api.verified, ['old']);

    for (final entry in {
      'short': false,
      'Abcd123!': false,
      'abcdefghijkl': true,
      'Ab1!xééé': false,
      'Ab1!éééé': true,
      '😀😃😄': true,
      '海洋星空': true,
      'Ab1!😀!1bA': false,
      'aaaaaaaaaaaa': false,
    }.entries) {
      await tester.enterText(find.byType(TextField).at(0), entry.key);
      await tester.enterText(find.byType(TextField).at(1), entry.key);
      await tester.pumpAndSettle();
      expect(
        tester
                .widget<PButton>(
                  find.widgetWithText(PButton, 'Update passphrase'),
                )
                .onPressed !=
            null,
        entry.value,
        reason: entry.key,
      );
    }
    await tester.enterText(find.byType(TextField).at(1), 'different');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PButton>(find.widgetWithText(PButton, 'Update passphrase'))
          .onPressed,
      isNull,
    );
    expect(find.text('Passphrases do not match'), findsOneWidget);
    expect(find.text('Passphrase guidance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
