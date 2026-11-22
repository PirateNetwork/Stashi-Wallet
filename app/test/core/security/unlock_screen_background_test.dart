import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/unlock/unlock_screen.dart';

class _EnabledBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => true;
}

void main() {
  testWidgets(
    'unlock waits for foreground readiness and forgets typed passphrase on lock',
    (tester) async {
      const storage = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      const biometrics = MethodChannel('plugins.flutter.io/local_auth');
      final messenger = tester.binding.defaultBinaryMessenger;
      var prompts = 0;
      final oldBiometricPrompt = Completer<bool>();
      messenger.setMockMethodCallHandler(storage, (call) async {
        if (call.method == 'read') return 'c2VhbGVk';
        return null;
      });
      messenger.setMockMethodCallHandler(biometrics, (call) async {
        if (call.method == 'authenticate') {
          prompts++;
          if (prompts == 1) return oldBiometricPrompt.future;
          return false; // User cancels: no backend or unsealed secrets required.
        }
        return false;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(storage, null);
        messenger.setMockMethodCallHandler(biometrics, null);
      });
      final container = ProviderContainer(
        overrides: [
          biometricsEnabledProvider.overrideWith(_EnabledBiometrics.new),
          lockAppProvider.overrideWithValue(() async {}),
          walletsExistProvider.overrideWith((ref) async => true),
          hasAppPassphraseProvider.overrideWith((ref) async => true),
        ],
      );
      addTearDown(container.dispose);
      final session = container.read(appUnlockedProvider.notifier);
      session.foreground = false;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: UnlockScreen()),
        ),
      );
      await tester.pump();
      expect(prompts, 0);

      final passphrase = find.byType(TextField);
      await tester.enterText(passphrase, 'temporary local test passphrase');
      expect(
        tester.widget<TextField>(passphrase).controller!.text,
        'temporary local test passphrase',
      );

      session.foreground = true;
      await tester.pump();
      await tester.pump();
      expect(prompts, 1);
      expect(container.read(appUnlockedProvider), isFalse);
      expect(tester.widget<TextField>(passphrase).enabled, isFalse);
      session.foreground = false;
      await session.lock();
      await tester.pump();
      expect(tester.widget<TextField>(passphrase).controller!.text, isEmpty);
      expect(prompts, 1);

      session.foreground = true;
      await tester.pump();
      await tester.pump();
      expect(prompts, 1, reason: 'the old native prompt is still completing');
      oldBiometricPrompt.complete(false);
      await tester.pump();
      await tester.pump();
      expect(prompts, 2);
      expect(container.read(appUnlockedProvider), isFalse);
      expect(find.text('Invalid passphrase. Please try again.'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    // Exercise the actual Windows native channel used by this local test host.
    // Other platforms' lifecycle and stale-auth behavior are covered separately.
    skip: !Platform.isWindows,
  );
}
