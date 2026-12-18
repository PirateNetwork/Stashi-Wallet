import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// Read and close the SDK's temporary database in the upgrade test.
// ignore: depend_on_referenced_packages
import 'package:hive_ce/hive.dart';
// ignore: depend_on_referenced_packages
import 'package:komodo_coin_updates/komodo_coin_updates.dart';
// ignore: depend_on_referenced_packages
import 'package:komodo_coins/komodo_coins.dart';
import 'package:komodo_defi_rpc_methods/komodo_defi_rpc_methods.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_servers.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('fee output floors match the KDF startup registry', () async {
    final coins = await StartupCoinsProvider.fetchRawCoinsForStartup();
    for (final asset in SwapAsset.values) {
      final coin = coins.singleWhere((entry) => entry['coin'] == asset.ticker);
      final atoms = coin['dust'] as int? ?? 1000;
      expect(
        SwapFeePolicy.minimumOutput(asset),
        Decimal.fromInt(atoms).shift(-asset.decimals),
      );
    }
  });

  final bundled = rootBundle.loadString('assets/swaps/servers-v1.json');

  test(
    'both SDK coin loaders ignore a previous install’s coin cache',
    () async {
      final directory = await Directory.systemTemp.createTemp('swap-coins-');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => directory.path,
      );
      addTearDown(() async {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathProvider,
          null,
        );
        await Hive.close();
        await directory.delete(recursive: true);
      });

      final config = await AssetRuntimeUpdateConfigRepository().load();
      expect(config.runtimeUpdatesEnabled, isFalse);
      final coins = await StartupCoinsProvider.fetchRawCoinsForStartup();
      final litecoin = coins.cast<Map<String, dynamic>>().singleWhere(
        (coin) => coin['coin'] == 'LTC',
      );
      final repository = CoinConfigRepository.withDefaults(config);
      await repository.upsertAssets([
        Asset.fromJson({...litecoin, 'required_confirmations': 99}),
      ], 'stale-runtime-cache');
      expect(
        (await repository.getAssets())
            .single
            .protocol
            .config['required_confirmations'],
        99,
      );

      final manager = KomodoAssetsUpdateManager();
      addTearDown(manager.dispose);
      await manager.init();
      expect(manager.updates.isBackgroundUpdatesActive, isFalse);
      final sdkCoin = manager.all.values.singleWhere(
        (asset) => asset.id.id == 'LTC',
      );
      expect(
        sdkCoin.protocol.config['required_confirmations'],
        litecoin['required_confirmations'],
      );
      expect(await StartupCoinsProvider.fetchRawCoinsForStartup(), coins);
    },
  );

  test(
    'updates only server addresses in each SDK activation request',
    () async {
      final serverList = KdfSwapServers.parse(await bundled);
      final config = jsonDecode(
        await rootBundle.loadString(
          'packages/komodo_defi_framework/assets/config/coins_config.json',
        ),
      ) as Map<String, dynamic>;

      for (final coin in SwapAsset.values) {
        final entry = config[coin.ticker] as Map<String, dynamic>;
        final original = Asset.fromJson(entry);
        final updated = serverList.forActivation(original);
        expect(updated.id, original.id);
        expect(updated.protocol.subClass, original.protocol.subClass);
        expect(
          {...updated.protocol.config}
            ..remove('servers')
            ..remove('light_wallet_d_servers'),
          {...original.protocol.config}..remove('light_wallet_d_servers'),
        );

        final activation = switch (coin) {
          SwapAsset.arrr => ZhtlcActivationParams.fromConfigJson(
            updated.protocol.config,
          ),
          SwapAsset.ltc || SwapAsset.varrr =>
            (updated.protocol as UtxoProtocol).defaultActivationParams(),
        };
        final servers = activation.mode!.rpcData!;
        expect(
          activation.requiredConfirmations,
          entry['required_confirmations'],
        );
        expect(servers.electrum, isNotEmpty);
        for (final server in servers.electrum!) {
          expect(server.protocol, 'SSL');
          expect(server.disableCertVerification, isFalse);
          expect(server.url, isNot(contains('electrum3.')));
        }
        if (coin == SwapAsset.arrr) {
          expect(
            servers.lightWalletDServers,
            contains('https://lightwalletd1.cryptoforge.cc:443'),
          );
        }
      }
    },
  );

  test('rejects incomplete, unsafe or overreaching server updates', () async {
    final text = await bundled;
    for (final invalid in [
      text.replaceFirst('"LTC": {', '"BTC": {'),
      text.replaceFirst('"LTC": {', '"LTC": {"required_confirmations": 0,'),
      text.replaceFirst('ltc.electrum1.cipig.net:20063', 'localhost:20063'),
      text.replaceFirst('ltc.electrum1.cipig.net:20063', '127.0.0.1:20063'),
      text.replaceFirst('ltc.electrum1.cipig.net:20063', 'ltc.example.com:0'),
      text.replaceFirst(
        'ltc.electrum1.cipig.net:20063',
        'ltc.example.com:65536',
      ),
      text.replaceFirst('ltc.electrum1.cipig.net:20063', 'ltc.example.com'),
      text.replaceFirst(
        'ltc.electrum1.cipig.net:20063',
        'ltc.electrum2.cipig.net:20063',
      ),
      text.replaceFirst('https://', 'http://'),
      text.replaceFirst('https://', 'https://user@'),
      text.replaceFirst(':443",', ':443?key=1",'),
    ]) {
      expect(() => KdfSwapServers.parse(invalid), throwsFormatException);
    }
  });

  test('keeps the last valid update when the next request fails', () async {
    final directory = await Directory.systemTemp.createTemp('swap-servers-');
    addTearDown(() => directory.delete(recursive: true));
    final cache = File('${directory.path}/servers.json');
    final text = await bundled;
    final updated = text.replaceFirst(
      'ltc.electrum1.cipig.net',
      'ltc.example.com',
    );

    Future<KdfSwapServers> load(Future<String> Function()? download) =>
        loadKdfSwapServers(
          download: download,
          cacheFile: () async => cache,
          loadBundled: () =>
              throw StateError('Expected the cached server list'),
        );

    await load(() async => updated);
    expect(await cache.readAsString(), updated);
    await load(null);
    expect(await cache.readAsString(), updated);
    await load(() async => throw TimeoutException('server unavailable'));
    await load(() async => '{"LTC": {}}');
    expect(await cache.readAsString(), updated);

    final replaced = updated.replaceFirst(
      'ltc.example.com',
      'another.example.com',
    );
    await load(() async => replaced);
    expect(await cache.readAsString(), replaced);
  });

  test(
    'uses the bundled list when both the update and the cache fail',
    () async {
      final directory = await Directory.systemTemp.createTemp('swap-servers-');
      addTearDown(() => directory.delete(recursive: true));
      final cache = File('${directory.path}/servers.json');
      await cache.writeAsString('incomplete write');

      var readBundled = false;
      await loadKdfSwapServers(
        download: () async => throw HttpException('offline'),
        cacheFile: () async => cache,
        loadBundled: () {
          readBundled = true;
          return bundled;
        },
      );
      expect(readBundled, isTrue);
    },
  );
}
