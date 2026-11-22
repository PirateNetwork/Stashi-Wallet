import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/routes/app_router.dart';

void main() {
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
}
