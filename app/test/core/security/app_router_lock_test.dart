import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/routes/app_router.dart';

void main() {
  testWidgets(
    'first wallet requires a fresh unlock after leaving seed confirmation',
    (tester) async {
      var hasPassphrase = false;
      final container = ProviderContainer.test(
        overrides: [
          walletsExistProvider.overrideWith((ref) async => false),
          walletsProvider.overrideWith((ref) async => const []),
          hasAppPassphraseProvider.overrideWith((ref) async => hasPassphrase),
          lockAppProvider.overrideWithValue(() async {}),
        ],
      );
      final router = container.read(appRouterProvider);
      final contextKey = GlobalKey();
      await tester.pumpWidget(MaterialApp(home: SizedBox(key: contextKey)));
      Future<Uri> redirect(String path) async {
        final result = await router.routeInformationParser
            .parseRouteInformationWithDependencies(
              RouteInformation(uri: Uri.parse(path)),
              contextKey.currentContext!,
            );
        return result.uri;
      }

      expect(await container.read(hasAppPassphraseProvider.future), isFalse);
      expect(await container.read(walletsExistProvider.future), isFalse);
      hasPassphrase = true;
      container.read(onboardingControllerProvider.notifier)
        ..setMode(OnboardingMode.create)
        ..setPassphrase('fixture passphrase')
        ..setMnemonic('fixture words');
      const confirm = '/onboarding/seed-confirm';
      expect((await redirect(confirm)).path, confirm);
      final session = container.read(appUnlockedProvider.notifier);
      session.foreground = false;
      await session.lock();
      session.foreground = true;

      final locked = await redirect(confirm);
      expect(locked.path, '/unlock');
      expect(locked.queryParameters['redirect'], confirm);
      expect(session.unlocked, isFalse);
      expect(await container.read(hasAppPassphraseProvider.future), isTrue);
      session.unlocked = true;
      expect((await redirect(confirm)).path, confirm);
    },
  );

  testWidgets(
    'a known session lock redirects despite loading wallet metadata',
    (tester) async {
      final walletsExist = Completer<bool>();
      final wallets = Completer<List<WalletMeta>>();
      final hasPassphrase = Completer<bool>();
      var backendLocks = 0;
      final container = ProviderContainer(
        overrides: [
          walletsExistProvider.overrideWith((ref) => walletsExist.future),
          walletsProvider.overrideWith((ref) => wallets.future),
          hasAppPassphraseProvider.overrideWith((ref) => hasPassphrase.future),
          lockAppProvider.overrideWithValue(() async => backendLocks++),
        ],
      );
      addTearDown(container.dispose);
      final session = container.read(appUnlockedProvider.notifier);
      session.unlocked = true;
      final router = container.read(appRouterProvider);
      final contextKey = GlobalKey();
      await tester.pumpWidget(MaterialApp(home: SizedBox(key: contextKey)));

      final unlockedRoute = await router.routeInformationParser
          .parseRouteInformationWithDependencies(
            RouteInformation(uri: Uri.parse('/home')),
            contextKey.currentContext!,
          );
      expect(unlockedRoute.uri.path, '/home');

      await session.lock();
      expect(container.read(walletsExistProvider).isLoading, isTrue);
      expect(container.read(hasAppPassphraseProvider).isLoading, isTrue);
      expect(backendLocks, 1);

      final lockedRoute = await router.routeInformationParser
          .parseRouteInformationWithDependencies(
            RouteInformation(uri: Uri.parse('/home')),
            contextKey.currentContext!,
          );
      expect(lockedRoute.uri.path, '/unlock');

      // Old metadata finishing cannot grant access again.
      walletsExist.complete(true);
      wallets.complete(const []);
      hasPassphrase.complete(true);
      await tester.pump();
      final loadedRoute = await router.routeInformationParser
          .parseRouteInformationWithDependencies(
            RouteInformation(uri: Uri.parse('/home')),
            contextKey.currentContext!,
          );
      expect(loadedRoute.uri.path, '/unlock');
      expect(container.read(appUnlockedProvider), isFalse);
    },
  );

  for (final (savedDisabledKey, expectedPath) in [
    (null, '/swap'),
    ('ui_external_api_komodo_swaps_v1', '/pay'),
    ('ui_external_api_master_v1', '/pay'),
  ]) {
    testWidgets(
      'the swap route respects saved outbound settings ($savedDisabledKey)',
      (tester) async {
        final values = <String, String>{?savedDisabledKey: 'false'};
        FlutterSecureStorage.setMockInitialValues(values);
        const native = MethodChannel('com.pirate.wallet/keystore');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          native,
          (call) async => values[(call.arguments as Map)['key']],
        );
        addTearDown(() => messenger.setMockMethodCallHandler(native, null));

        final container = ProviderContainer(
          overrides: [
            walletsExistProvider.overrideWith((ref) async => true),
            walletsProvider.overrideWith((ref) async => const []),
            hasAppPassphraseProvider.overrideWith((ref) async => true),
          ],
        );
        addTearDown(container.dispose);
        container.read(appUnlockedProvider.notifier).unlocked = true;
        final router = container.read(appRouterProvider);
        expect(container.read(allowKomodoSwapApisProvider), isFalse);
        final contextKey = GlobalKey();
        await tester.pumpWidget(MaterialApp(home: SizedBox(key: contextKey)));

        final route = await router.routeInformationParser
            .parseRouteInformationWithDependencies(
              RouteInformation(uri: Uri.parse('/swap')),
              contextKey.currentContext!,
            );
        expect(route.uri.path, expectedPath);
        expect(
          container.read(allowKomodoSwapApisProvider),
          expectedPath == '/swap',
        );
      },
    );
  }
}
