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
import 'package:komodo_defi_framework/komodo_defi_framework.dart'
    as kdf_framework;
import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_seed_nodes.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_payloads.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_servers.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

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
  final checkPublicBook =
      Platform.environment['STASHI_KDF_RELOADED_SMOKE_PUBLIC_BOOK'] == 'true';

  test(
    'activates the supported swap coins with the bundled server list',
    () async {
      final engineFile = File(executable!);
      expect(
        (await sha256.bind(engineFile.openRead()).first).toString(),
        'ff87c7237fb530e31be8cb47728d577085893eb2004caeb6f56ec5623304c5fc',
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

      const walletName = 'disposable-smoke';
      const authOptions = kdf_types.AuthOptions(
        derivationMethod: kdf_types.DerivationMethod.hdWallet,
        allowWeakPassword: true,
      );
      var phase = 'initialization';
      var launches = 0;
      var exits = 0;
      KomodoDefiSdk newSdk() => KomodoDefiSdk(
        host: LocalConfig(https: false, rpcPassword: rpcPassword),
        onLog: (message) {
          if (message.startsWith('Launched executable: ')) launches++;
          if (RegExp(r'^KDF process exited with code: -?\d+$')
              .hasMatch(message)) {
            exits++;
          }
        },
        config: const KomodoDefiSdkConfig(
          defaultAssets: {'ARRR', 'LTC', 'vARRR'},
          preActivateDefaultAssets: false,
          preActivateHistoricalAssets: false,
          preActivateCustomTokenAssets: false,
        ),
      );
      var sdk = newSdk();

      Future<void> closeSdk() async {
        final framework = sdk.client as kdf_framework.KomodoDefiFramework;
        await sdk.dispose();
        final status = await framework.kdfStop().timeout(
          const Duration(seconds: 20),
        );
        if (status.isError ||
            launches == 0 ||
            exits != launches ||
            await framework.kdfMainStatus() !=
                kdf_framework.MainStatus.notRunning) {
          throw StateError('SDK engine exit was not verified.');
        }
        await framework.dispose();
      }

      // SDK failures can include RPC bodies or the generated mnemonic. Suppress
      // its debug output and report only the phase and a fixed classification.
      Future<void> runSmoke() async {
        StateError? failure;
        try {
          await HttpOverrides.runWithHttpOverrides(() async {
            Zone.root.print('SDK smoke: initialization');
            await withKdfSeedRegistry(() async {
              await sdk.initialize().timeout(const Duration(seconds: 45));
              phase = 'HD registration';
              Zone.root.print('SDK smoke: HD registration');
              await sdk.auth.register(
                walletName: walletName,
                password: walletPassword,
                options: authOptions,
              );
              final registeredSeed = (await sdk.auth.getMnemonicPlainText(
                walletPassword,
              )).plaintextMnemonic;

              phase = 'reopening stored wallet';
              await closeSdk();
              final launchesBeforeReopen = launches;
              sdk = newSdk();
              await sdk.initialize().timeout(const Duration(seconds: 45));

              phase = 'sign-in with a missing wallet record';
              final record = File('${workspace.path}/.kdf/$walletName.json');
              final heldRecord = await record.rename('${record.path}.held');
              try {
                var refused = false;
                try {
                  await sdk.auth.signIn(
                    walletName: walletName,
                    password: walletPassword,
                    options: authOptions,
                  );
                } on kdf_types.AuthException catch (error) {
                  refused =
                      error.type != kdf_types.AuthExceptionType.walletNotFound;
                }
                if (!refused ||
                    launches != launchesBeforeReopen ||
                    record.existsSync()) {
                  throw StateError('Sign-in attempted to replace a wallet.');
                }
              } finally {
                await heldRecord.rename(record.path);
              }

              phase = 'reopening stored wallet';
              await sdk.auth.signIn(
                walletName: walletName,
                password: walletPassword,
                options: authOptions,
              );
              final reopenedSeed = (await sdk.auth.getMnemonicPlainText(
                walletPassword,
              )).plaintextMnemonic;
              if (registeredSeed == null || reopenedSeed != registeredSeed) {
                throw StateError('Reopening loaded a different wallet.');
              }
              if (launches - launchesBeforeReopen != 1) {
                throw StateError('Reopening did not use exactly one launch.');
              }
              Zone.root.print(
                'SDK smoke: saved wallet reopened with one launch',
              );
            });
            phase = 'runtime verification';
            Zone.root.print('SDK smoke: runtime verification');
            final version = await sdk.client.executeRpc({
              'method': 'version',
              'userpass': rpcPassword,
            });
            if (version['result'] != 'R0.5.3-beta.1-46f2cf5') {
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
            phase = 'recovery RPC dispatch';
            final missingSwap = await sdk.client.executeRpc(
              KdfSwapPayloads.recoverFunds(
                rpcPass: rpcPassword,
                uuid: '8c33bc00-bd67-4cb9-ad3b-ca7620ffc1db',
              ),
            );
            if (!missingSwap.toString().contains('swap data is not found')) {
              throw StateError('Missing swap did not reach the recovery RPC.');
            }
            phase = 'recovery status and preview';
            await _verifyRecoveryRecord(sdk, workspace, rpcPassword);
            Zone.root.print('SDK smoke: recovery record and preview verified');
            if (checkPublicBook) {
              phase = 'market connectivity';
              for (final pair in SwapPair.values) {
                final clock = Stopwatch()..start();
                while (true) {
                  final response = await sdk.client.executeRpc(
                    KdfSwapPayloads.orderbook(
                      rpcPass: rpcPassword,
                      base: pair.baseTicker,
                      rel: pair.relTicker,
                    ),
                  );
                  final result = response['result'];
                  if (result is! Map ||
                      result['net_id'] != 8762 ||
                      result['asks'] is! List ||
                      result['bids'] is! List) {
                    throw StateError('Unexpected market response.');
                  }
                  final book = parseKdfOrderbook(response);
                  if (!book.isEmpty ||
                      (pair != SwapPair.arrrLtc &&
                          clock.elapsed >= const Duration(seconds: 45))) {
                    Zone.root.print(
                      'SDK smoke: ${pair.baseTicker}/${pair.relTicker} '
                      '${book.asks.length} asks, ${book.bids.length} bids '
                      '(netid 8762, observed ${clock.elapsed.inSeconds}s)',
                    );
                    break;
                  }
                  if (clock.elapsed >= const Duration(seconds: 45)) {
                    throw StateError('No ARRR/LTC liquidity received.');
                  }
                  await Future<void>.delayed(const Duration(seconds: 1));
                }
              }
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
            final servers = KdfSwapServers.parse(
              await rootBundle.loadString('assets/swaps/servers-v1.json'),
            );
            await ensureKdfAssetActivated(
              sdk.assets.activateAsset(servers.forActivation(arrr)),
              ticker: 'ARRR',
              timeout: const Duration(seconds: 65),
            );
            Zone.root.print('SDK smoke: ARRR activation complete');
            for (final coin in [SwapAsset.ltc, SwapAsset.varrr]) {
              final ticker = coin.ticker;
              phase = '$ticker activation';
              final asset = sdk.assets.findAssetsByConfigId(ticker).single;
              await ensureKdfAssetActivated(
                sdk.assets.activateAsset(servers.forActivation(asset)),
                ticker: ticker,
                timeout: const Duration(seconds: 90),
              );
              Zone.root.print('SDK smoke: $ticker activation complete');
            }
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
              await closeSdk();
              Zone.root.print('SDK smoke: engine stop verified');
            } catch (_) {
              failure ??= StateError('SDK engine exit was not verified.');
            }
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
      }

      await runZoned(
        runSmoke,
        zoneValues: {#stashiKdfSmokeExecutable: '${workspace.path}/kdf.exe'},
        zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
      );
    },
    // Startup, optional market discovery and activation have separate limits.
    // Leave time for their combined budget and disposable-session shutdown.
    timeout: const Timeout(Duration(minutes: 8)),
    skip:
        !enabled ||
        !Platform.isWindows ||
        executable == null ||
        params == null ||
        birthday == null,
  );
}

// Use a finished synthetic swap in this test's disposable database. With
// neither coin activated, KDF must refuse recovery without building a payment.
Future<void> _verifyRecoveryRecord(
  KomodoDefiSdk sdk,
  Directory workspace,
  String password,
) async {
  const uuid = 'c7cb764e-8fb0-4397-8590-92653b78d820';
  // KDF also creates an all-zero database before wallet sign-in.
  final folders = await Directory('${workspace.path}/.kdf')
      .list(followLinks: false)
      .where(
        (item) =>
            item is Directory &&
            !item.path.endsWith('0' * 40) &&
            Directory('${item.path}/SWAPS/MY').existsSync(),
      )
      .toList();
  final file = File('${folders.single.path}/SWAPS/MY/$uuid.json');
  await file.writeAsString(
    jsonEncode({
      'type': 'Taker',
      'uuid': uuid,
      'my_order_uuid': uuid,
      'success_events': ['Started', 'Finished'],
      'error_events': <String>[],
      'events': [
        {
          'timestamp': 1699990000000,
          'event': {
            'type': 'Started',
            'data': {
              'uuid': uuid,
              'maker_coin': 'ARRR',
              'taker_coin': 'LTC',
              'maker': '00' * 32,
              'my_persistent_pub': '00' * 33,
              'maker_amount': '1.25',
              'taker_amount': '0.01',
              'maker_payment_confirmations': 1,
              'taker_payment_confirmations': 2,
              'lock_duration': 7800,
              'started_at': 1699990000,
              'maker_payment_wait': 1699995000,
              'taker_payment_lock': 1700000000,
              'maker_coin_start_block': 11,
              'taker_coin_start_block': 12,
            },
          },
        },
        {
          'timestamp': 1700000010000,
          'event': {'type': 'Finished'},
        },
      ],
    }),
  );
  final engine = KdfSwapEngine(
    rpcForTesting: (payload) async =>
        sdk.client.executeRpc({...payload, 'userpass': password}),
  );
  try {
    // This synthetic record has no row in KDF's swap index. The legacy
    // status reader and the two recovery methods read the saved file directly.
    final response = await sdk.client.executeRpc(
      KdfSwapPayloads.swapStatus(rpcPass: password, uuid: uuid)
        ..remove('mmrpc'),
    );
    final fill = KdfSwapExecution.fromResponse(response, uuid: uuid);
    if (!fill.recoveryOffered ||
        fill.myCoin != 'LTC' ||
        fill.otherCoin != 'ARRR') {
      throw StateError('Expected the finished test swap.');
    }
    final preview = await engine.recoveryStatus(fill, preview: true);
    if (preview.preview != null ||
        preview.hasAttempt ||
        preview.refundNotBefore?.millisecondsSinceEpoch != 1700003700000) {
      throw StateError('Expected a read-only refusal.');
    }
    try {
      await engine.recoverFunds(uuid);
      throw StateError('Inactive coins must prevent recovery.');
    } on KdfSwapEngineException {
      final record = await engine.recoveryStatus(fill);
      if (!record.hasAttempt ||
          record.receipts.isNotEmpty ||
          !record.canRecover) {
        throw StateError('Expected a recorded refusal without a send.');
      }
    }
  } finally {
    await engine.dispose();
    await file.delete();
  }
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
  final text = raw?.toString().toLowerCase() ?? '';
  for (final category in const [
    'NoSuchMethod',
    'InvalidActivationParams',
    'Transport',
    'NotSufficientBalance',
    'CoinIsAlreadyActivated',
    'InvalidBip39',
    'MissingPluginException',
    'TimeoutException',
    'Bad Gateway',
    'lightwalletd',
    'Zcash parameters',
    'ZcashParams',
    'UnknownCoin',
    'InvalidProtocol',
    'NoAvailableServers',
    'Failed to connect',
  ]) {
    if (text.contains(category.toLowerCase())) return category;
  }
  return error.runtimeType.toString();
}
