import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Used only to close the SDK's isolated test database before removing it.
// ignore: depend_on_referenced_packages
import 'package:hive_ce/hive.dart';
import 'package:komodo_defi_sdk/komodo_defi_sdk.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_payloads.dart';

/// Opt-in network check of the SDK path used by KdfSwapEngine. The native
/// executable, encrypted wallet, secure storage and activation database are all
/// disposable. This test never supplies a Stashi identity or sends any funds.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final executable = Platform.environment['STASHI_KDF_RELOADED_EXECUTABLE'];
  final params = Platform.environment['STASHI_KDF_RELOADED_SMOKE_PARAMS'];
  final birthday = int.tryParse(
    Platform.environment['STASHI_KDF_RELOADED_SMOKE_HEIGHT'] ?? '',
  );
  final enabled = Platform.environment['STASHI_KDF_SDK_SMOKE'] == 'true';

  test(
    'activates an unfunded ARRR wallet through the production SDK strategy',
    () async {
      final engineFile = File(executable!);
      expect(
        (await sha256.bind(engineFile.openRead()).first).toString(),
        '38e022564fc9c56e4a7472a331149fa5e5b21da758ebbd2ac8c0fdcc9dcd272a',
      );
      // The SDK uses this fixed port. Refuse to attach to any other session.
      Socket? occupied;
      try {
        occupied = await Socket.connect(
          InternetAddress.loopbackIPv4,
          7783,
          timeout: const Duration(milliseconds: 300),
        );
      } on SocketException {
        // A refused connection is the required initial state.
      }
      if (occupied != null) {
        occupied.destroy();
        fail('Port 7783 is in use. Close the other KDF session first.');
      }

      final previousDirectory = Directory.current;
      final workspace = await Directory.systemTemp.createTemp(
        'stashi-sdk-smoke-',
      );
      final rpcPassword = _password();
      final walletPassword = _password();
      await engineFile.copy('${workspace.path}/kdf.exe');
      Directory.current = workspace;
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => workspace.path,
      );
      FlutterSecureStorage.setMockInitialValues({});

      var phase = 'initialization';
      final sdk = KomodoDefiSdk(
        host: LocalConfig(https: false, rpcPassword: rpcPassword),
        config: const KomodoDefiSdkConfig(
          defaultAssets: {'ARRR', 'LTC', 'vARRR'},
          preActivateDefaultAssets: false,
          preActivateHistoricalAssets: false,
          preActivateCustomTokenAssets: false,
        ),
      );
      // SDK failures can include RPC bodies or the generated mnemonic. Suppress
      // its debug output and report only the phase and a fixed classification.
      await runZoned(() async {
        StateError? failure;
        try {
          await HttpOverrides.runWithHttpOverrides(() async {
            Zone.root.print('SDK smoke: initialization');
            await sdk.initialize().timeout(const Duration(seconds: 45));
            phase = 'HD registration';
            Zone.root.print('SDK smoke: HD registration');
            await sdk.auth.register(
              walletName: 'disposable-smoke',
              password: walletPassword,
              options: const kdf_types.AuthOptions(
                derivationMethod: kdf_types.DerivationMethod.hdWallet,
                allowWeakPassword: true,
              ),
            );
            phase = 'runtime verification';
            Zone.root.print('SDK smoke: runtime verification');
            final version = await sdk.client.executeRpc({
              'method': 'version',
              'userpass': rpcPassword,
            });
            if (version['result'] != 'd8b108e') {
              throw StateError('Unexpected engine version.');
            }
            phase = 'network verification';
            final market = await sdk.client.executeRpc(
              KdfSwapPayloads.orderbook(
                rpcPass: rpcPassword,
                base: 'ARRR',
                rel: 'LTC',
              ),
            );
            if (market['result'] is! Map ||
                (market['result'] as Map)['net_id'] != 8762) {
              throw StateError('Unexpected engine network.');
            }
            phase = 'ARRR activation';
            Zone.root.print('SDK smoke: ARRR activation');
            final arrr = sdk.assets.findAssetsByConfigId('ARRR').single;
            await sdk.activationConfigService.setOneShotSyncParams(
              arrr.id,
              ZhtlcSyncParams.height(birthday!),
            );
            await sdk.activationConfigService.saveZhtlcConfig(
              arrr.id,
              ZhtlcUserConfig(zcashParamsPath: params!),
            );
            await ensureKdfAssetActivated(
              sdk.assets.activateAsset(arrr),
              ticker: 'ARRR',
            ).timeout(const Duration(seconds: 100));
          }, _LiveHttpOverrides());
        } catch (error) {
          failure = StateError(
            'SDK smoke failed during $phase (${_failureCategory(error)}).',
          );
        } finally {
          // Keep the live HTTP override in scope for shutdown as well. The
          // widget binding's fake HTTP client would otherwise reject stop.
          await HttpOverrides.runWithHttpOverrides(() async {
            try {
              await sdk.auth.signOut().timeout(const Duration(seconds: 10));
            } catch (_) {
              // Dispose also stops the engine after a failed login.
            }
            await sdk.dispose();
            await Future<void>.delayed(const Duration(milliseconds: 500));
            Socket? remaining;
            try {
              remaining = await Socket.connect(
                InternetAddress.loopbackIPv4,
                7783,
                timeout: const Duration(milliseconds: 300),
              );
            } on SocketException {
              // Expected: the SDK stopped its process.
            }
            if (remaining != null) {
              remaining.destroy();
              failure ??= StateError('SDK shutdown left its engine running.');
              await _stopDisposableEngine(rpcPassword);
            }
          }, _LiveHttpOverrides());
          await Hive.close();
          Directory.current = previousDirectory;
          binding.defaultBinaryMessenger.setMockMethodCallHandler(
            pathProvider,
            null,
          );
          try {
            await workspace.delete(recursive: true);
          } on FileSystemException {
            failure ??= StateError('Disposable SDK workspace cleanup failed.');
          }
        }
        final result = failure;
        if (result != null) throw result;
      }, zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}));
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip:
        !enabled ||
        !Platform.isWindows ||
        executable == null ||
        params == null ||
        birthday == null,
  );
}

class _LiveHttpOverrides extends HttpOverrides {}

Future<void> _stopDisposableEngine(String password) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final request = await client
        .postUrl(Uri.http('127.0.0.1:7783', '/'))
        .timeout(const Duration(seconds: 3));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'method': 'stop', 'userpass': password}));
    await (await request.close()).drain<void>().timeout(
      const Duration(seconds: 3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
  } catch (_) {
    // A failed startup may never have opened its local RPC listener.
  } finally {
    client.close(force: true);
  }
}

String _password() {
  final random = Random.secure();
  String password;
  do {
    password =
        'Aa1!${List.generate(22, (_) => random.nextInt(16).toRadixString(16)).join()}';
  } while (RegExp(r'(.)\1\1').hasMatch(password));
  return password;
}

String _failureCategory(Object error) {
  final raw = error is KdfSwapEngineException ? error.cause : error;
  final text = raw?.toString() ?? '';
  for (final category in const [
    'NoSuchMethod',
    'InvalidActivationParams',
    'Transport',
    'NotSufficientBalance',
    'CoinIsAlreadyActivated',
    'InvalidBip39',
    'MissingPluginException',
    'TimeoutException',
  ]) {
    if (text.contains(category)) return category;
  }
  return error.runtimeType.toString();
}
