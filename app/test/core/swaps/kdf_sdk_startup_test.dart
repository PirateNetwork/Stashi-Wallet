import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:komodo_defi_framework/komodo_defi_framework.dart';
// Exercise the SDK's diagnostic boundaries with disposable data.
// ignore: implementation_imports
import 'package:komodo_defi_framework/src/operations/kdf_operations_remote.dart';
// ignore: implementation_imports
import 'package:komodo_defi_framework/src/operations/stashi_kdf_startup_diagnostics.dart';
import 'package:komodo_defi_local_auth/komodo_defi_local_auth.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart';
import 'package:path/path.dart' as path;
import 'package:pirate_wallet/core/swaps/kdf_seed_nodes.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'classifies startup output without relaying paths or wallet data',
    () async {
      final output = Stream.fromIterable([
        utf8.encode(
          '07 02:54:02, mm2:514] KDF-Reloaded DeFi Framework version\r\n',
        ),
        utf8.encode('dyld[42]: Library not '),
        utf8.encode(
          'loaded: /private/path\r\nwallet contents: synthetic-secret\n',
        ),
        utf8.encode('unrecognized text ${'x' * 16384}\n'),
        utf8.encode(
          "07 02:54:02, mm2:566] mm2:691] Couldn't parse mm2 config to JSON format!",
        ),
      ]);
      expect(await kdfStartupOutputCodes(output).toList(), [
        'nativeStarted',
        'dynamicLibrary',
        'configInvalid',
      ]);
    },
  );

  test('reports loopback HTTP failures without reading out the body', () async {
    final failures = <(String, int?)>[];
    final remote = KdfOperationsRemote.create(
      logCallback: (_) {},
      rpcUrl: Uri.http('127.0.0.1:7783'),
      userpass: 'test-only-password',
    );
    final version = await http.runWithClient(
      () => remote.version(
        onFailure: (code, [detail]) {
          failures.add((code, detail));
        },
      ),
      () =>
          MockClient((_) async => http.Response('synthetic-private-body', 403)),
    );
    expect(version, isNull);
    expect(failures, [('rpcHttp', 403)]);
  });

  test('reports a launch failure before trying to list swap wallets', () async {
    final workspace = await Directory.systemTemp.createTemp('kdf-startup-');
    addTearDown(() => workspace.delete(recursive: true));
    final cache = Directory(path.join(workspace.path, 'Caches', 'test-app'));
    expect(cache.existsSync(), isFalse);

    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (call) async =>
          call.method == 'getTemporaryDirectory' ? cache.path : workspace.path,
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

    // macOS can return a cache path that has not been created yet. Startup
    // must get past writing the coin config and try to spawn the missing
    // helper. The test binding blocks network requests.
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
    expect(
      events.where((event) => event.startsWith('KDF startup diagnostic:')),
      ['KDF startup diagnostic: preparingLaunch'],
    );
    expect(await cache.list().isEmpty, isTrue);
    expect(events.join('\n'), isNot(contains(workspace.path)));
  }, skip: !(Platform.isLinux || Platform.isMacOS || Platform.isWindows));

  test(
    'swap engine config preserves the fee budget used by trade previews',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'kdf-fee-policy-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => workspace.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

      final config = await withKdfSeedRegistry(KdfStartupConfig.noAuthStartup);
      final params = config.encodeStartParams();
      expect(params['min_fee_retry'], isFalse);
      final coins = (params['coins'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        coins.map((coin) => coin['coin']),
        containsAll(['ARRR', 'LTC', 'vARRR']),
      );
      // Upstream gives a coin-level switch precedence over the global switch.
      expect(coins.where((coin) => coin['min_fee_retry'] == true), isEmpty);
    },
  );
}
