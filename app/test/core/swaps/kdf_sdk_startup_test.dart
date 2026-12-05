import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_defi_framework/komodo_defi_framework.dart';
import 'package:komodo_defi_local_auth/komodo_defi_local_auth.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart';
import 'package:path/path.dart' as path;
import 'package:pirate_wallet/core/swaps/kdf_seed_nodes.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('reports a launch failure before trying to list swap wallets', () async {
    final workspace = await Directory.systemTemp.createTemp('kdf-startup-');
    addTearDown(() => workspace.delete(recursive: true));

    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => workspace.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

    final host = LocalConfig(https: false, rpcPassword: 'test-only-password');
    final events = <String>[];
    final framework = KomodoDefiFramework.create(
      hostConfig: host,
      externalLogger: events.add,
    );
    addTearDown(framework.dispose);
    final auth = KomodoDefiLocalAuth(kdf: framework, hostConfig: host);
    addTearDown(auth.dispose);

    // A missing fixture causes a real Process.start failure. The test
    // binding blocks network requests other than the bundled seed fixture.
    await expectLater(
      runZoned(
        () => withKdfSeedRegistry(auth.getUsers),
        zoneValues: {
          #stashiKdfSmokeExecutable: path.join(workspace.path, 'missing-kdf'),
        },
      ),
      throwsA(
        isA<AuthException>()
            .having(
              (error) => error.type,
              'type',
              AuthExceptionType.walletStartFailed,
            )
            .having(
              (error) => error.details?['kdf_error'],
              'startup result',
              'spawnError',
            ),
      ),
    );
    expect(
      events.where((event) => event.startsWith('KDF desktop launch failed:')),
      [matches(r'^KDF desktop launch failed: spawn -?\d+$')],
    );
    expect(events.join('\n'), isNot(contains(workspace.path)));
  }, skip: !(Platform.isLinux || Platform.isMacOS || Platform.isWindows));
}
