import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/rust_init_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/splash/splash_screen.dart';

import '../../support/test_font_loader.dart';

const _captureKey = ValueKey('onyx-splash-capture');

void main() {
  setUpAll(() async => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));

  for (final brightness in Brightness.values) {
    for (final hasError in [false, true]) {
      testWidgets(
        'splash ${hasError ? 'failure' : 'loading'} fits narrow ${brightness.name}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 700);
          tester.platformDispatcher.textScaleFactorTestValue = 1.6;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          AppColors.syncWithTheme(
            brightness,
            light: WalletThemes.onyxTheme.light,
            dark: WalletThemes.onyxTheme.dark,
          );
          var attempts = 0;
          final pendingCore = Completer<void>();
          final pendingWallets = Completer<bool>();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                rustInitProvider.overrideWith((ref) {
                  attempts++;
                  if (hasError) {
                    throw StateError('Preview core could not initialise.');
                  }
                  return pendingCore.future;
                }),
                walletsExistProvider.overrideWith(
                  (ref) => pendingWallets.future,
                ),
              ],
              child: MaterialApp(
                theme: brightness == Brightness.dark
                    ? PTheme.dark(palette: WalletThemes.onyxTheme.dark)
                    : PTheme.light(palette: WalletThemes.onyxTheme.light),
                home: const RepaintBoundary(
                  key: _captureKey,
                  child: SplashScreen(),
                ),
              ),
            ),
          );
          await tester.runAsync(
            () => precacheImage(
              const AssetImage('assets/icons/stashi-wallet-logo.png'),
              tester.element(find.byType(SplashScreen)),
            ),
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.takeException(), isNull);
          if (hasError) {
            expect(find.text('Retry'), findsOneWidget);
            await tester.tap(find.text('Retry'));
            await tester.pump();
            expect(attempts, 2);
          } else {
            expect(find.text('Initializing core...'), findsOneWidget);
          }
          final directory =
              Platform.environment['STASHI_ONYX_SETUP_CAPTURE_DIR'];
          if (directory != null) {
            await expectLater(
              find.byKey(_captureKey),
              matchesGoldenFile(
                Uri.file(
                  '$directory/splash-${hasError ? 'failure' : 'loading'}-${brightness.name}.png',
                ),
              ),
            );
          }
        },
      );
    }
  }
}
