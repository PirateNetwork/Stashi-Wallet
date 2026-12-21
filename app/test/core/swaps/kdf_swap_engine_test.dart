import 'dart:async';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart'
    show TestDefaultBinaryMessengerBinding, TestWidgetsFlutterBinding;
import 'package:komodo_defi_framework/komodo_defi_framework.dart'
    as kdf_framework;
import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/network/transport_change_barrier.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/secure_swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_keychain_access.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_quote_engine.dart';
import 'package:test/test.dart';

void main() {
  group('desktop swap engine restart', () {
    test('waits for the previous listener to release the RPC port', () async {
      final previous = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = previous.port;
      final check = KdfSwapEngine.checkDesktopRpcPort(port);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await previous.close();
      await check;
      final next = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      await next.close();
    });

    test('refuses a persistent listener without contacting it', () async {
      final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(other.close);
      other.listen((socket) {
        socket.destroy();
        fail('Startup contacted an unknown listener.');
      });
      await expectLater(
        KdfSwapEngine.checkDesktopRpcPort(other.port),
        throwsA(
          isA<KdfSwapEngineException>().having(
            (error) => error.cause,
            'cause',
            isA<SocketException>(),
          ),
        ),
      );
    });
  });

  group('KDF trading balances', () {
    for (final (asset, accountPath) in [
      (SwapAsset.ltc, "m/44'/2'/0'"),
      (SwapAsset.varrr, "m/44'/141'/0'"),
    ]) {
      test('reads only the active HD address for ${asset.ticker}', () async {
        final methods = <String>[];
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            final method = request['method'] as String;
            methods.add(method);
            expect(request['mmrpc'], '2.0');
            if (method == 'task::account_balance::init') {
              expect(request['params'], {
                'coin': asset.ticker,
                'account_index': 0,
              });
              return {
                'result': {'task_id': 7},
              };
            }
            expect(method, 'task::account_balance::status');
            expect(request['params'], {
              'task_id': 7,
              'forget_if_finished': true,
            });
            return {
              'result': {
                'status': 'Ok',
                'details': {
                  'account_index': 0,
                  'addresses': [
                    {
                      'derivation_path': '$accountPath/1/0',
                      'balance': {
                        asset.ticker: {'spendable': '20'},
                      },
                    },
                    {
                      'derivation_path': '$accountPath/0/0',
                      'balance': {
                        asset.ticker: {'spendable': '1.25', 'unspendable': '3'},
                      },
                    },
                  ],
                },
              },
            };
          },
        );

        expect(
          await engine.spendableTradingBalance(asset),
          Decimal.parse('1.25'),
        );
        expect(methods, [
          'task::account_balance::init',
          'task::account_balance::status',
        ]);
      });
    }

    test('rejects an HD balance without a trading address', () async {
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async =>
            request['method'] == 'task::account_balance::init'
            ? {
                'result': {'task_id': 7},
              }
            : {
                'result': {
                  'status': 'Ok',
                  'details': {
                    'account_index': 0,
                    'total_balance': {
                      'LTC': {'spendable': '25'},
                    },
                    'addresses': <Map<String, dynamic>>[],
                  },
                },
              },
      );

      await expectLater(
        engine.spendableTradingBalance(SwapAsset.ltc),
        throwsA(isA<KdfSwapEngineException>()),
      );
    });
  });

  group('KDF swap startup coordination', () {
    test(
      'cancelled macOS authorization blocks startup and recovery until retry',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const channel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        var journalReads = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'read');
          journalReads += 1;
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final access = SwapKeychainAccess();
        final store = SecureStorageSwapIntentStore(
          storage: const FlutterSecureStorage(),
          keychainAccess: access,
        );
        final prompt = Completer<void>();
        var startupAttempts = 0;
        final engine = KdfSwapEngine(
          keychainAccess: access,
          startupForTesting: (_, _, _) async {
            if (++startupAttempts == 1) await prompt.future;
          },
        );
        addTearDown(engine.dispose);
        final declined = throwsA(isA<SwapKeychainAccessDeclined>());
        final startup = expectLater(engine.ensureStarted('wallet-a'), declined);
        final history = expectLater(store.load('wallet-a'), declined);
        await Future<void>.delayed(Duration.zero);
        expect(startupAttempts, 1);
        expect(journalReads, 0);
        prompt.completeError(
          PlatformException(
            code: 'Unexpected security result code',
            details: -128,
          ),
        );
        await Future.wait([startup, history]);

        await expectLater(engine.ensureStarted('wallet-a'), declined);
        await expectLater(store.save('wallet-a', []), declined);
        expect(startupAttempts, 1);
        expect(journalReads, 0);
        expect(await store.load('wallet-b'), isEmpty);

        expect(access.allowRetry('wallet-a'), isTrue);
        await engine.ensureStarted('wallet-a');
        expect(await store.load('wallet-a'), isEmpty);
        expect(startupAttempts, 2);
        expect(journalReads, 2);
      },
    );

    test(
      'a failed child stop stays blocked on repeated transport changes',
      () async {
        var stops = 0;
        final engine = KdfSwapEngine(
          stopForTesting: () async => ++stops == 1
              ? kdf_framework.StopStatus.errorStopping
              : kdf_framework.StopStatus.notRunning,
        );
        final unregister = transportChangeBarrier.register(
          engine.stopForTransportChange,
        );
        addTearDown(unregister);
        var applied = false;
        for (var attempt = 0; attempt < 2; attempt++) {
          await expectLater(
            transportChangeBarrier.run(() async => applied = true),
            throwsA(isA<KdfSwapEngineException>()),
          );
        }
        expect(stops, 1);
        expect(applied, isFalse);
        await expectLater(
          engine.ensureStarted('wallet-after-failed-stop'),
          throwsA(isA<KdfSwapEngineException>()),
        );
      },
    );

    test('Quit joins a transport change already stopping KDF', () async {
      final barrier = TransportChangeBarrier();
      final stopping = Completer<kdf_framework.StopStatus>();
      final started = Completer<void>();
      var stops = 0;
      final engine = KdfSwapEngine(
        stopForTesting: () {
          if (++stops == 1) started.complete();
          return stopping.future;
        },
      );
      barrier.register(
        engine.stopForTransportChange,
        shutdown: engine.shutdown,
      );
      var applied = false;
      final change = expectLater(
        barrier.run(() async => applied = true),
        throwsStateError,
      );
      await started.future;
      final exit = barrier.shutdown();
      await Future<void>.delayed(Duration.zero);
      stopping.complete(kdf_framework.StopStatus.ok);
      await Future.wait([change, exit]);
      expect(stops, 1);
      expect(applied, isFalse);
      await expectLater(
        engine.ensureStarted('wallet'),
        throwsA(isA<KdfSwapEngineException>()),
      );
    });

    test('transport changes wait for every superseded startup', () async {
      final starter = _StartupRecorder();
      final engine = KdfSwapEngine(startupForTesting: starter.start);
      addTearDown(engine.dispose);
      final unregister = transportChangeBarrier.register(
        engine.stopForTransportChange,
      );
      addTearDown(unregister);
      final first = engine.ensureStarted('wallet-a');
      final second = engine.ensureStarted('wallet-b');
      var applied = false;
      final change = transportChangeBarrier.run(() async => applied = true);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        engine.ensureStarted('wallet-c'),
        throwsA(isA<KdfSwapEngineException>()),
      );
      starter.complete(1);
      await second;
      await Future<void>.delayed(Duration.zero);
      expect(applied, isFalse);
      starter.complete(0);
      await first;
      await change;
      expect(applied, isTrue);
    });

    test('an active transport change blocks RPC before dispatch', () async {
      var calls = 0;
      final engine = KdfSwapEngine(
        rpcForTesting: (_) async {
          calls += 1;
          return {'result': true};
        },
      );
      await transportChangeBarrier.run(() async {
        await expectLater(
          engine.estimateWithdrawalFee(SwapAsset.ltc),
          throwsA(isA<KdfSwapEngineException>()),
        );
      });
      expect(calls, 0);
    });

    test(
      'reuses an in-flight startup for the same wallet and network',
      () async {
        final starter = _StartupRecorder();
        final engine = KdfSwapEngine(startupForTesting: starter.start);
        addTearDown(engine.dispose);

        final first = engine.ensureStarted('wallet-a');
        await Future<void>.delayed(Duration.zero);
        final second = engine.ensureStarted('wallet-a');
        await Future<void>.delayed(Duration.zero);

        expect(starter.starts, hasLength(1));
        expect(starter.starts.single.walletId, 'wallet-a');

        starter.complete(0);
        await Future.wait([first, second]);
      },
    );

    test('supersedes an in-flight startup when wallet changes', () async {
      final starter = _StartupRecorder();
      final engine = KdfSwapEngine(startupForTesting: starter.start);
      addTearDown(engine.dispose);

      final first = engine.ensureStarted('wallet-a');
      await Future<void>.delayed(Duration.zero);
      final second = engine.ensureStarted('wallet-b');
      await Future<void>.delayed(Duration.zero);

      expect(starter.starts, hasLength(2));
      expect(starter.starts[0].walletId, 'wallet-a');
      expect(starter.starts[0].generation, 1);
      expect(starter.starts[1].walletId, 'wallet-b');
      expect(starter.starts[1].generation, 2);

      starter.complete(1);
      await second;
      starter.complete(0);
      await first;
    });

    test(
      'desktop shutdown waits for superseded startups and blocks new ones',
      () async {
        final starter = _StartupRecorder();
        final engine = KdfSwapEngine(startupForTesting: starter.start);
        final first = engine.ensureStarted('wallet-a');
        final second = engine.ensureStarted('wallet-b');

        var shutdownComplete = false;
        final closing = engine.shutdown().then((_) {
          shutdownComplete = true;
        });
        await expectLater(
          engine.ensureStarted('wallet-c'),
          throwsA(isA<KdfSwapEngineException>()),
        );
        expect(starter.starts.map((call) => call.walletId), [
          'wallet-a',
          'wallet-b',
        ]);

        starter.complete(1);
        await second;
        await Future<void>.delayed(Duration.zero);
        expect(shutdownComplete, isFalse);

        starter.complete(0);
        await first;
        await closing;
        expect(shutdownComplete, isTrue);
      },
    );

    test('a Tor wallet permits startup with its own swap policy', () async {
      final starter = _StartupRecorder();
      final engine = KdfSwapEngine(
        networkPolicyReader: () =>
            KdfSwapNetworkPolicy.forWalletTransport(const TunnelMode.tor()),
        startupForTesting: starter.start,
      );
      addTearDown(engine.dispose);

      final startup = engine.ensureStarted('wallet-a');
      expect(starter.starts.single.policyName, 'wallet-tor');
      starter.complete(0);
      await startup;
    });

    test(
      'stale Direct policy cannot start KDF after switching to Tor',
      () async {
        RustLib.initMock(api: _TorWalletApi());
        addTearDown(RustLib.dispose);
        final engine = KdfSwapEngine();
        addTearDown(engine.dispose);

        await expectLater(
          engine.ensureStarted('wallet-a'),
          throwsA(
            isA<KdfSwapEngineException>().having(
              (error) => error.message,
              'message',
              'Swaps are paused while the network connection changes.',
            ),
          ),
        );
      },
    );
  });

  group('KDF swap error helpers', () {
    test(
      'rendered errors never include raw RPC credentials or signed bytes',
      () {
        final error = KdfSwapEngineException('Withdrawal needs review.', {
          'userpass': 'private-rpc-password',
          'tx_hex': 'private-signed-transaction',
        });
        expect(error.toString(), 'Withdrawal needs review.');
      },
    );
    test('detects structured insufficient balance errors', () {
      final error = KdfSwapEngineException('trade_preimage failed', {
        'error_type': 'NotSufficientBalance',
        'error_data': {'coin': 'LTC', 'available': '0', 'required': '0.001'},
      });

      expect(isKdfInsufficientBalanceError(error, coin: 'LTC'), isTrue);
      expect(isKdfInsufficientBalanceError(error, coin: 'ARRR'), isFalse);
    });

    test('detects wrapped HTTP insufficient balance errors', () {
      final error = KdfSwapEngineException('trade_preimage failed', {
        'code': 400,
        'message':
            '{"error_type":"NotSufficientBalance","error_data":{"coin":"LTC"}}',
      });

      expect(isKdfInsufficientBalanceError(error, coin: 'LTC'), isTrue);
    });
  });

  test(
    'SDK activation must explicitly succeed and emitted errors fail closed',
    () async {
      await ensureKdfAssetActivated(
        Stream.fromIterable([kdf_types.ActivationProgress.success()]),
        ticker: 'LTC',
      );
      for (final steps in <List<kdf_types.ActivationProgress>>[
        [],
        [const kdf_types.ActivationProgress(status: 'Connecting')],
        [kdf_types.ActivationProgress.error(message: 'Connection failed')],
        [
          kdf_types.ActivationProgress.success(),
          kdf_types.ActivationProgress.error(message: 'Index failed'),
        ],
      ]) {
        await expectLater(
          ensureKdfAssetActivated(Stream.fromIterable(steps), ticker: 'LTC'),
          throwsA(isA<KdfSwapEngineException>()),
        );
      }
    },
  );

  test(
    'wallet lease blocks other startup until the funded operation releases it',
    () async {
      final starter = _StartupRecorder();
      final release = Completer<void>();
      final engine = KdfSwapEngine(startupForTesting: starter.start);
      addTearDown(engine.dispose);
      final operation = engine.withWallet('wallet-a', () => release.future);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        engine.ensureStarted('wallet-b'),
        throwsA(isA<KdfSwapEngineException>()),
      );
      expect(starter.starts, hasLength(1));
      starter.complete(0);
      await Future<void>.delayed(Duration.zero);
      release.complete();
      await operation;
      final next = engine.ensureStarted('wallet-b');
      expect(starter.starts, hasLength(2));
      starter.complete(1);
      await next;
    },
  );

  test(
    'persistent wallet retain survives polling gaps and releases idempotently',
    () async {
      final starter = _StartupRecorder();
      final engine = KdfSwapEngine(startupForTesting: starter.start);
      addTearDown(engine.dispose);
      final first = engine.retainWallet('wallet-a');
      starter.complete(0);
      final releaseFirst = await first;
      final second = engine.retainWallet('wallet-a');
      starter.complete(1);
      final releaseSecond = await second;
      releaseFirst();
      releaseFirst();
      await expectLater(
        engine.ensureStarted('wallet-b'),
        throwsA(isA<KdfSwapEngineException>()),
      );
      releaseSecond();
      final other = engine.ensureStarted('wallet-b');
      starter.complete(2);
      await other;
    },
  );

  group('signed withdrawal RPC contract', () {
    final hash = 'ab' * 32;
    test(
      'preparing never broadcasts; explicit broadcast verifies returned hash',
      () async {
        final calls = <Map<String, dynamic>>[];
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            calls.add(request);
            return request['method'] == 'withdraw'
                ? {
                    'result': {
                      'coin': 'LTC',
                      'to': ['destination'],
                      'tx_hex': '01020304',
                      'tx_hash': hash,
                      'total_amount': '5',
                    },
                  }
                : {'tx_hash': hash};
          },
        );
        final signed = await engine.prepareWithdrawal(
          asset: SwapAsset.ltc,
          address: 'destination',
          amount: Decimal.one,
        );
        expect(calls.map((call) => call['method']), ['withdraw']);
        expect(signed.amount, Decimal.one);
        expect(await engine.broadcastWithdrawal(signed), hash);
        expect(calls.last['method'], 'send_raw_transaction');
        expect(calls.last['mmrpc'], isNull);
        expect(calls.last['tx_hex'], signed.txHex);
        expect(calls.last['coin'], 'LTC');
      },
    );

    test(
      'unverified acknowledgement throws instead of reporting delivery',
      () async {
        final engine = KdfSwapEngine(
          rpcForTesting: (_) async => {
            'result': {'tx_hash': 'cd' * 32},
          },
        );
        final signed = PreparedKdfWithdrawal(
          coin: 'LTC',
          address: 'destination',
          amount: Decimal.one,
          txHex: '01020304',
          txHash: hash,
        );
        await expectLater(
          engine.broadcastWithdrawal(signed),
          throwsA(isA<KdfSwapEngineException>()),
        );
      },
    );

    test(
      'lookup needs exact bytes and coherent mined history for confirmation',
      () async {
        var minedHeight = 90;
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async =>
              request['method'] == 'get_raw_transaction'
              ? {
                  'result': {'tx_hex': '01020304'},
                }
              : {
                  'result': {
                    'current_block': 100,
                    'transactions': [
                      {
                        'coin': 'LTC',
                        'tx_hash': hash,
                        'block_height': minedHeight,
                        'confirmations': 11,
                      },
                    ],
                  },
                },
        );
        final signed = PreparedKdfWithdrawal(
          coin: 'LTC',
          address: 'destination',
          amount: Decimal.one,
          txHex: '01020304',
          txHash: hash,
        );
        expect(
          await engine.withdrawalStatus(signed),
          KdfWithdrawalObservation.confirmed,
        );
        minedHeight = 0;
        expect(
          await engine.withdrawalStatus(signed),
          KdfWithdrawalObservation.broadcast,
        );
        minedHeight = 101;
        expect(
          await engine.withdrawalStatus(signed),
          KdfWithdrawalObservation.broadcast,
        );
      },
    );

    test(
      'missing or different bytes never prove that a transaction was not sent',
      () async {
        final signed = PreparedKdfWithdrawal(
          coin: 'LTC',
          address: 'destination',
          amount: Decimal.one,
          txHex: '01020304',
          txHash: hash,
        );
        for (final response in <Map<String, dynamic>>[
          {'error_type': 'RpcError', 'error_data': 'not indexed'},
          {
            'result': {'tx_hex': '05060708'},
          },
        ]) {
          final engine = KdfSwapEngine(rpcForTesting: (_) async => response);
          expect(
            await engine.withdrawalStatus(signed),
            KdfWithdrawalObservation.unknown,
          );
        }
      },
    );
  });

  test('only a typed no-swap result becomes matching', () async {
    final engine = KdfSwapEngine(
      rpcForTesting: (_) async => {
        'error_type': 'NoSwapWithUuid',
        'error_data': 'order',
      },
    );
    expect((await engine.inspectSwap('order')).phase, KdfSwapPhase.notFound);
    final broken = KdfSwapEngine(
      rpcForTesting: (_) async => {
        'error_type': 'DbError',
        'error_data': 'unavailable',
      },
    );
    await expectLater(
      broken.inspectSwap('order'),
      throwsA(isA<KdfSwapEngineException>()),
    );
  });

  test(
    'only explicit valid address results authorise the reviewed destination',
    () async {
      final calls = <Map<String, dynamic>>[];
      final valid = KdfSwapEngine(
        rpcForTesting: (request) async {
          calls.add(request);
          return {
            'result': {'is_valid': true},
          };
        },
      );
      await valid.validateAddress(SwapAsset.varrr, 'reviewed-address');
      expect(calls.single['coin'], 'vARRR');
      expect(calls.single['address'], 'reviewed-address');
      expect(calls.single['method'], 'validateaddress');
      for (final response in <Map<String, dynamic>>[
        {
          'result': {'is_valid': false, 'reason': 'sensitive-address'},
        },
        {
          'result': {'is_valid': 'true'},
        },
        {'result': <String, dynamic>{}},
        {'error': 'sensitive-address invalid'},
      ]) {
        final invalid = KdfSwapEngine(rpcForTesting: (_) async => response);
        try {
          await invalid.validateAddress(SwapAsset.varrr, 'reviewed-address');
          fail(
            'An invalid or incomplete result must not authorise the address.',
          );
        } on KdfSwapEngineException catch (error) {
          expect(error.cause, isNull);
          expect(error.toString(), isNot(contains('sensitive-address')));
          expect(error.toString(), isNot(contains('reviewed-address')));
        }
      }
    },
  );

  test(
    'market entries submit explicit fill-or-kill orders at accepted ratio',
    () async {
      final calls = <Map<String, dynamic>>[];
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          calls.add(request);
          return {
            'result': {'uuid': 'order'},
          };
        },
      );
      final plan = const SwapQuoteEngine().planBuyArrrWithLtc(
        ltcAmount: Decimal.parse('0.25'),
        asks: [
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.0025'),
            arrrAmount: Decimal.fromInt(100),
          ),
        ],
      );
      await engine.startMarketBuyPair(plan, pair: SwapPair.arrrLtc);
      await engine.startMarketSell(
        arrrAmount: Decimal.fromInt(100),
        expectedLtcAmount: Decimal.parse('0.25'),
      );
      expect(calls.map((call) => call['method']), ['buy', 'sell']);
      for (final call in calls) {
        expect(call['order_type'], {'type': 'FillOrKill'});
        expect(call['price'], '0.0025');
        expect(call['volume'], '100');
      }
    },
  );

  group('actual fill settlement history', () {
    final receiveHash = 'ca' * 32;
    final feeHash = 'fe' * 32;
    Map<String, dynamic> completed() => {
      'result': {
        'type': 'Taker',
        'data': {
          'events': [
            {
              'event': {
                'type': 'Started',
                'data': {
                  'maker_coin': 'ARRR',
                  'maker_amount': '100',
                  'taker_coin': 'LTC',
                  'taker_amount': '0.25',
                },
              },
            },
            {
              'event': {
                'type': 'TakerFeeSent',
                'data': {'tx_hash': feeHash},
              },
            },
            {
              'event': {
                'type': 'MakerPaymentSpent',
                'data': {'tx_hash': receiveHash},
              },
            },
            {
              'event': {'type': 'Finished'},
            },
          ],
        },
      },
    };
    Map<String, dynamic> credit() => {
      'coin': 'ARRR',
      'tx_hash': receiveHash,
      'spent_by_me': '0',
      'received_by_me': '99.9999',
      'my_balance_change': '99.9999',
      // The shielded history currently reports a placeholder zero. The actual
      // deduction must come from the verified gross amount minus net credit.
      'transaction_fee': '0',
      'block_height': 90,
      'confirmations': 11,
    };
    Map<String, dynamic> feePayment() => {
      'coin': 'LTC',
      'tx_hash': feeHash,
      'spent_by_me': '1',
      'received_by_me': '0.999655',
      'my_balance_change': '-0.000345',
      'fee_details': {'amount': '0.00002'},
      'block_height': 90,
      'confirmations': 11,
    };

    test(
      'uses redemption net credit and actual protocol payment per fill',
      () async {
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            if (request['method'] == 'my_swap_status') return completed();
            return {
              'result': {
                'current_block': 100,
                'transactions': [
                  if (request['method'] == 'z_coin_tx_history')
                    credit()
                  else
                    feePayment(),
                ],
              },
            };
          },
        );
        final result = await engine.inspectSwap('s');
        expect(result.isSuccessful, isTrue);
        expect(result.netReceivedAmount, Decimal.parse('99.9999'));
        expect(result.receiveNetworkFee, Decimal.parse('0.0001'));
        expect(result.protocolFee, Decimal.parse('0.000325'));
        expect(result.receiveTxHash, receiveHash);
        expect(result.protocolFeeTxHash, feeHash);
        expect(result.receiveConfirmed, isTrue);
      },
    );

    test(
      'unmined or inconsistent receipt confirmations do not authorise fees',
      () async {
        for (final receipt in [
          {...credit(), 'block_height': 0, 'confirmations': 0},
          {...credit(), 'confirmations': 999},
          {...credit()}..remove('block_height'),
        ]) {
          final engine = KdfSwapEngine(
            rpcForTesting: (request) async {
              if (request['method'] == 'my_swap_status') return completed();
              return {
                'result': {
                  'current_block': 100,
                  'transactions': [
                    if (request['method'] == 'z_coin_tx_history')
                      receipt
                    else
                      {...feePayment(), 'block_height': 0, 'confirmations': 0},
                  ],
                },
              };
            },
          );
          final result = await engine.inspectSwap('s');
          expect(result.netReceivedAmount, Decimal.parse('99.9999'));
          expect(result.receiveConfirmed, isFalse);
          expect(result.protocolFee, isNull);
        }
      },
    );

    test(
      'recorded shielded send fee restores the actual protocol receipt',
      () async {
        final response = completed();
        final events =
            ((response['result'] as Map)['data'] as Map)['events'] as List;
        final started = ((events.first as Map)['event'] as Map)['data'] as Map;
        started.addAll(<String, String>{
          'maker_coin': 'LTC',
          'maker_amount': '0.25',
          'taker_coin': 'ARRR',
          'taker_amount': '100',
        });
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            if (request['method'] == 'my_swap_status') return response;
            return {
              'result': {
                'current_block': 100,
                'transactions': [
                  if (request['method'] == 'z_coin_tx_history')
                    {
                      ...feePayment(),
                      'coin': 'ARRR',
                      'transaction_fee': '0.00002',
                    }..remove('fee_details')
                  else
                    {
                      ...credit(),
                      'coin': 'LTC',
                      'received_by_me': '0.2499',
                      'my_balance_change': '0.2499',
                    },
                ],
              },
            };
          },
        );
        final result = await engine.inspectSwap('s');
        expect(result.protocolFee, Decimal.parse('0.000325'));
        expect(result.receiveConfirmed, isTrue);
      },
    );

    test(
      'placeholder zero or malformed shielded transaction fee remains unknown',
      () async {
        for (final minerFee in <Object?>['0', '-0.1', 'bad', 0.00002, null]) {
          final response = completed();
          final events =
              ((response['result'] as Map)['data'] as Map)['events'] as List;
          final started =
              ((events.first as Map)['event'] as Map)['data'] as Map;
          started.addAll(<String, String>{
            'maker_coin': 'LTC',
            'maker_amount': '0.25',
            'taker_coin': 'ARRR',
            'taker_amount': '100',
          });
          final engine = KdfSwapEngine(
            rpcForTesting: (request) async {
              if (request['method'] == 'my_swap_status') return response;
              return {
                'result': {
                  'current_block': 100,
                  'transactions': [
                    if (request['method'] == 'z_coin_tx_history')
                      {
                        ...feePayment(),
                        'coin': 'ARRR',
                        'transaction_fee': minerFee,
                      }..remove('fee_details')
                    else
                      {
                        ...credit(),
                        'coin': 'LTC',
                        'received_by_me': '0.2499',
                        'my_balance_change': '0.2499',
                      },
                  ],
                },
              };
            },
          );
          final result = await engine.inspectSwap('s');
          expect(result.protocolFee, isNull);
        }
      },
    );

    test(
      'rescanned ARRR receipt without its recorded fee stays unknown',
      () async {
        final response = completed();
        final events =
            ((response['result'] as Map)['data'] as Map)['events'] as List;
        final started = ((events.first as Map)['event'] as Map)['data'] as Map;
        started.addAll(<String, String>{
          'maker_coin': 'LTC',
          'maker_amount': '0.25',
          'taker_coin': 'ARRR',
          'taker_amount': '100',
        });
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            if (request['method'] == 'my_swap_status') return response;
            expect(
              request['method'],
              isIn(['z_coin_tx_history', 'my_tx_history']),
              reason: 'A current engine version or fee quote is not a receipt.',
            );
            return {
              'result': {
                'current_block': 100,
                'transactions': [
                  if (request['method'] == 'z_coin_tx_history')
                    {...feePayment(), 'coin': 'ARRR', 'transaction_fee': '0'}
                      ..remove('fee_details')
                  else
                    {
                      ...credit(),
                      'coin': 'LTC',
                      'received_by_me': '0.2499',
                      'my_balance_change': '0.2499',
                    },
                ],
              },
            };
          },
        );
        expect((await engine.inspectSwap('s')).protocolFee, isNull);
        expect((await engine.inspectSwap('s')).protocolFee, isNull);
      },
    );

    test(
      'missing, inconsistent or wrong-coin history never becomes actual fees',
      () async {
        for (final invalidCredit in <Map<String, dynamic>>[
          {...credit(), 'coin': 'LTC'},
          {...credit(), 'spent_by_me': '1'},
          {...credit(), 'my_balance_change': '101', 'received_by_me': '101'},
          {...credit(), 'tx_hash': '00' * 32},
          {...credit()}..remove('received_by_me'),
        ]) {
          final engine = KdfSwapEngine(
            rpcForTesting: (request) async {
              if (request['method'] == 'my_swap_status') return completed();
              return {
                'result': {
                  'transactions': [
                    invalidCredit,
                    {...feePayment()}..remove('fee_details'),
                  ],
                },
              };
            },
          );
          final result = await engine.inspectSwap('s');
          expect(result.isSuccessful, isTrue);
          expect(result.netReceivedAmount, isNull);
          expect(result.receiveNetworkFee, isNull);
          expect(result.protocolFee, isNull);
        }
      },
    );

    test(
      'unsupported history leaves settlement unknown without losing completion',
      () async {
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async =>
              request['method'] == 'my_swap_status'
              ? completed()
              : {'error_type': 'NoSuchMethod'},
        );
        final result = await engine.inspectSwap('s');
        expect(result.isSuccessful, isTrue);
        expect(result.netReceivedAmount, isNull);
        expect(result.protocolFee, isNull);
      },
    );

    test(
      'searches older receipts with typed shielded and UTXO cursors',
      () async {
        final cursors = <String, Object?>{};
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            if (request['method'] == 'my_swap_status') return completed();
            final params = request['params'] as Map;
            final coin = params['coin'] as String;
            final paging = params['paging_options'] as Map?;
            if (paging != null) cursors[coin] = paging['FromId'];
            return {
              'result': {
                'current_block': 100,
                'transactions': [
                  if (paging == null)
                    {
                      'coin': coin,
                      'tx_hash': '00' * 32,
                      'internal_id': coin == 'ARRR' ? 456 : 'aabb',
                    }
                  else if (coin == 'ARRR')
                    credit()
                  else
                    feePayment(),
                ],
              },
            };
          },
        );
        final result = await engine.inspectSwap('s');
        expect(result.netReceivedAmount, Decimal.parse('99.9999'));
        expect(result.protocolFee, Decimal.parse('0.000325'));
        expect(cursors, {'ARRR': 456, 'LTC': 'aabb'});
      },
    );

    test(
      'bounded history and repeated cursors remain explicitly unknown',
      () async {
        for (final repeatsCursor in [false, true]) {
          var shieldedPages = 0;
          final engine = KdfSwapEngine(
            rpcForTesting: (request) async {
              if (request['method'] == 'my_swap_status') return completed();
              final params = request['params'] as Map;
              if (params['coin'] == 'LTC') {
                return {
                  'result': {
                    'transactions': [feePayment()],
                  },
                };
              }
              shieldedPages += 1;
              return {
                'result': {
                  'transactions': [
                    {
                      'coin': 'ARRR',
                      'tx_hash': '00' * 32,
                      'internal_id': repeatsCursor ? 1 : shieldedPages,
                    },
                  ],
                },
              };
            },
          );
          final result = await engine.inspectSwap('s');
          expect(result.isSuccessful, isTrue);
          expect(result.netReceivedAmount, isNull);
          expect(shieldedPages, repeatsCursor ? 2 : 20);
        }
      },
    );

    test('V2 matches exact redemption bytes rather than guessing a transaction hash', () async {
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          if (request['method'] == 'my_swap_status') {
            return {
              'result': {
                'swap_type': 'TakerV2',
                'swap_data': {
                  'my_coin': 'ARRR',
                  'other_coin': 'LTC',
                  'maker_volume': {'decimal': '0.25'},
                  'taker_volume': {'decimal': '100'},
                  'dex_fee': {'decimal': '0.13'},
                  'events': [
                    {
                      'MakerPaymentSpent': {'maker_payment_spend': '01020304'},
                    },
                    'Completed',
                  ],
                },
              },
            };
          }
          return {
            'result': {
              'transactions': [
                {
                  'coin': 'LTC',
                  'tx_hash': receiveHash,
                  'tx_hex': '01020304',
                  'spent_by_me': '0',
                  'received_by_me': '0.24998',
                  'my_balance_change': '0.24998',
                },
              ],
            },
          };
        },
      );
      final result = await engine.inspectSwap('s');
      expect(result.netReceivedAmount, Decimal.parse('0.24998'));
      expect(result.receiveNetworkFee, Decimal.parse('0.00002'));
      expect(result.protocolFee, Decimal.parse('0.13'));
    });
  });

  test('SOCKS requests fail before any network transport call', () async {
    var called = false;
    final engine = KdfSwapEngine(
      networkPolicyReader: () => const KdfSwapNetworkPolicy.socks5(),
      rpcForTesting: (_) async {
        called = true;
        return {};
      },
    );
    await expectLater(
      engine.inspectSwap('order'),
      throwsA(isA<KdfSwapEngineException>()),
    );
    expect(called, isFalse);
  });

  test(
    'withdrawal miner reserve keeps its denomination and rejects unknown fees',
    () async {
      final good = KdfSwapEngine(
        rpcForTesting: (_) async => {
          'result': {'coin': 'LTC', 'amount': '0.00002'},
        },
      );
      expect(
        await good.estimateWithdrawalFee(SwapAsset.ltc),
        Decimal.parse('0.00002'),
      );
      final wrongAsset = KdfSwapEngine(
        rpcForTesting: (_) async => {
          'result': {'coin': 'ARRR', 'amount': '0.00002'},
        },
      );
      await expectLater(
        wrongAsset.estimateWithdrawalFee(SwapAsset.ltc),
        throwsA(isA<KdfSwapEngineException>()),
      );
    },
  );
}

class _TorWalletApi implements RustLibApi {
  @override
  Future<TunnelMode> crateApiGetTunnel() async => const TunnelMode.tor();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StartupRecorder {
  final List<_StartupCall> starts = [];
  final List<Completer<void>> completers = [];

  Future<void> start(
    String walletId,
    KdfSwapNetworkPolicy policy,
    int generation,
  ) {
    starts.add(
      _StartupCall(
        walletId: walletId,
        policyName: policy.name,
        generation: generation,
      ),
    );
    final completer = Completer<void>();
    completers.add(completer);
    return completer.future;
  }

  void complete(int index) {
    completers[index].complete();
  }
}

class _StartupCall {
  const _StartupCall({
    required this.walletId,
    required this.policyName,
    required this.generation,
  });

  final String walletId;
  final String policyName;
  final int generation;
}
