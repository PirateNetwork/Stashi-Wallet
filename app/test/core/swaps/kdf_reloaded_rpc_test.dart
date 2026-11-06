import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' show WalletMeta;
import 'package:pirate_wallet/core/swaps/kdf_reloaded_arrr_scan.dart';
import 'package:pirate_wallet/core/swaps/kdf_reloaded_rpc.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

void main() {
  test('sends an explicit birthday or the earliest Sapling block', () {
    final servers = [
      Uri.parse('https://lightd.example:443'),
      Uri.parse('https://LIGHTD.example/'),
    ];
    for (final (height, wire) in <(int?, Object)>[
      (null, 'earliest'),
      (0, 'earliest'),
      (155000, {'height': 155000}),
    ]) {
      final scan = KdfReloadedArrrScan(birthdayHeight: height);
      expect(
        scan.activationParams(
          lightwalletdServers: servers,
          provingParamsDirectory: '/tmp/params',
        ),
        {
          'ticker': 'ARRR',
          'activation_params': {
            'mode': {
              'rpc': 'Light',
              'rpc_data': {
                'light_wallet_d_servers': ['https://lightd.example'],
                'sync_params': wire,
                'skip_sync_params': false,
              },
            },
            'zcash_params_path': '/tmp/params',
            'required_confirmations': 2,
            'requires_notarization': false,
          },
        },
      );
    }
  });

  test('validates the scan anchor and refuses a birthday past the tip', () {
    final scan = KdfReloadedArrrScan(birthdayHeight: 155000);
    final result = {
      'ticker': 'ARRR',
      'current_block': 160000,
      'first_sync_block': {
        'requested': 155000,
        'actual': 155000,
        'is_pre_sapling': false,
      },
    };
    expect(scan.verifyResult(result), 155000);
    expect(
      () => scan.verifyResult({...result, 'current_block': 154999}),
      throwsFormatException,
    );
    expect(
      () => scan.verifyResult({
        ...result,
        'first_sync_block': {
          'requested': 155000,
          'actual': 157120,
          'is_pre_sapling': false,
        },
      }),
      throwsFormatException,
    );
    expect(
      KdfReloadedArrrScan(birthdayHeight: 1).verifyResult({
        ...result,
        'first_sync_block': {
          'requested': 1,
          'actual': 152855,
          'is_pre_sapling': true,
        },
      }),
      152855,
    );
  });

  test(
    'uses the wallet birthday and preserves an earlier saved scan start',
    () {
      const wallet = WalletMeta(
        id: 'selected-wallet',
        name: 'Selected Wallet',
        createdAt: 0,
        watchOnly: false,
        birthdayHeight: 3000000,
        networkType: 'mainnet',
      );
      for (final (saved, expected) in <(int?, int?)>[
        (null, 3000000),
        (3100000, 3000000),
        (2800000, 2800000),
        (0, null),
      ]) {
        final scan = KdfReloadedArrrScan.forWallet(
          wallet,
          previousStartHeight: saved,
        );
        expect(scan.requestedHeight, expected);
      }
    },
  );

  test(
    'requires a peer and verifies the market before returning prices',
    () async {
      final requests = <Map<String, dynamic>>[];
      var hasPeer = false;
      var netId = kdfReloadedNetId;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final payload = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        requests.add(payload);
        request.response.write(
          jsonEncode(switch (payload['method']) {
            'get_public_key_hash' => {
              'result': {'public_key_hash': 'fixture'},
            },
            'get_directly_connected_peers' => {
              'result': {
                if (hasPeer) 'peer': ['/dns4/example.test/tcp/1234'],
              },
            },
            'orderbook' => {
              'base': 'ARRR',
              'rel': 'vARRR',
              'netid': netId,
              'asks': [
                {'price': '1.01', 'base_max_volume': '25'},
              ],
              'bids': <Object>[],
            },
            _ => throw StateError('Unexpected RPC'),
          }),
        );
        await request.response.close();
      });
      final rpc = KdfReloadedRpc(port: server.port, password: 'disposable');
      addTearDown(rpc.close);
      await rpc.verifySession();
      await expectLater(
        rpc.loadOrderbook(SwapPair.arrrVarrr),
        throwsA(isA<KdfReloadedException>()),
      );
      expect(requests.map((request) => request['method']), [
        'get_public_key_hash',
        'get_directly_connected_peers',
      ]);
      hasPeer = true;
      final book = await rpc.loadOrderbook(SwapPair.arrrVarrr);
      expect(book.asks.single.arrrAmount.toString(), '25');
      expect(book.asks.single.priceRelPerArrr.toString(), '1.01');
      expect(requests.last, {
        'method': 'orderbook',
        'base': 'ARRR',
        'rel': 'vARRR',
      });
      netId = 6133;
      await expectLater(
        rpc.loadOrderbook(SwapPair.arrrVarrr),
        throwsA(isA<KdfReloadedException>()),
      );
    },
  );
}
