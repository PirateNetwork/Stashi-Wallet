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
import 'package:komodo_defi_framework/src/operations/kdf_operations_local_executable.dart';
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

  test('local KDF RPC avoids proxies and redirects', () async {
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    var proxyRequests = 0;
    proxy.listen((request) async {
      proxyRequests++;
      await request.drain<void>();
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
    });

    final kdf = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => kdf.close(force: true));
    final localRequests = <Object?>[];
    var redirect = false;
    kdf.listen((request) async {
      localRequests.add(jsonDecode(await utf8.decoder.bind(request).join()));
      if (redirect) {
        await request.response.redirect(
          Uri.http('127.0.0.1:${proxy.port}', '/redirect'),
          status: HttpStatus.seeOther,
        );
        return;
      }
      request.response.write('{"result":"test-kdf"}');
      await request.response.close();
    });

    const password = 'test-only-password';
    final local = KdfOperationsLocalExecutable.create(
      logCallback: (_) {},
      config: LocalConfig(https: false, rpcPassword: password),
    );
    addTearDown(local.dispose);

    await HttpOverrides.runWithHttpOverrides(() async {
      expect(await local.version(), 'test-kdf');
      redirect = true;
      expect(await local.version(), isNull);
    }, _KdfProxyOverrides(kdf.port, proxy.port));

    expect(localRequests, [
      {'method': 'version', 'userpass': password},
      {'method': 'version', 'userpass': password},
    ]);
    expect(proxyRequests, 0);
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

class _KdfProxyOverrides extends HttpOverrides {
  _KdfProxyOverrides(this.kdfPort, this.proxyPort);

  final int kdfPort;
  final int proxyPort;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, proxyHost, proxyPort) {
          // Map the SDK's fixed endpoint to this test's disposable socket.
          final port = uri.port == 7783 ? kdfPort : uri.port;
          return Socket.startConnect(proxyHost ?? uri.host, proxyPort ?? port);
        };

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'PROXY 127.0.0.1:$proxyPort';
}
