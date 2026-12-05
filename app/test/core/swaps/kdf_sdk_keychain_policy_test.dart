import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// Close the SDK's test database before removing its directory.
// ignore: depend_on_referenced_packages
import 'package:hive_ce/hive.dart';
import 'package:komodo_defi_local_auth/komodo_defi_local_auth.dart';
import 'package:komodo_defi_sdk/komodo_defi_sdk.dart';
// Exercise the storage boundary used by the SDK's balance manager.
// ignore: implementation_imports
import 'package:komodo_defi_sdk/src/assets/asset_history_storage.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const secureStorage = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  late List<String> keychainReads;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    keychainReads = [];
    messenger.setMockMethodCallHandler(secureStorage, (call) async {
      final arguments = call.arguments as Map;
      final options = arguments['options'] as Map;
      if (call.method == 'read') {
        final key = arguments['key'] as String;
        keychainReads.add(key);
        if (key == 'rpc_password') return 'unused-test-password';
      }
      if (options['usesDataProtectionKeychain'] != 'false') {
        throw PlatformException(
          code: 'Unexpected security result code',
          details: -34018, // errSecMissingEntitlement
        );
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(secureStorage, null);
    messenger.setMockMethodCallHandler(pathProvider, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('explicit KDF host skips the SDK fallback RPC password', () async {
    final workspace = await Directory.systemTemp.createTemp('stashi-kdf-test-');
    addTearDown(() async {
      await Hive.close();
      await workspace.delete(recursive: true);
    });
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => workspace.path,
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));

    final sdk = KomodoDefiSdk(
      host: RemoteConfig(
        https: false,
        ipAddress: server.address.address,
        port: server.port,
        rpcPassword: 'disposable-test-password',
      ),
      config: const KomodoDefiSdkConfig(
        defaultAssets: {'ARRR', 'LTC', 'vARRR'},
        preActivateDefaultAssets: false,
        preActivateHistoricalAssets: false,
        preActivateCustomTokenAssets: false,
      ),
    );
    addTearDown(sdk.dispose);

    await sdk.initialize();
    expect(keychainReads, isNot(contains('rpc_password')));
  });

  test('KDF wallet metadata uses the standard macOS Keychain', () async {
    expect(await KomodoDefiLocalAuth.storedAuthOptions('test-wallet'), isNull);
    expect(keychainReads, ['user_test-wallet']);
  });

  test('KDF balance history uses the standard macOS Keychain', () async {
    final walletId = WalletId.fromName(
      'test-wallet',
      const AuthOptions(derivationMethod: DerivationMethod.hdWallet),
    );
    expect(await AssetHistoryStorage().getWalletAssets(walletId), isEmpty);
    expect(keychainReads, ['wallet_assets_test-wallet']);
  });
}
