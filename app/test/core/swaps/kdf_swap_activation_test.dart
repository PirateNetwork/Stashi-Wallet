import 'dart:async';

import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_arrr_activation_progress.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

class _DepositEngine extends KdfSwapEngine {
  _DepositEngine({required super.assetActivationForTesting})
    : super(rpcForTesting: _reloadedVersion);

  @override
  Future<void> ensureStarted(String walletId) async {}

  @override
  Future<String> getDepositAddress(SwapAsset asset) async =>
      'deposit-${asset.ticker}';
}

Future<void> _flushActivation() => Future<void>.delayed(Duration.zero);

Future<Map<String, dynamic>> _reloadedVersion(
  Map<String, dynamic> request,
) async {
  if (request['method'] == 'orderbook') {
    return {
      'base': 'ARRR',
      'rel': 'LTC',
      'net_id': 8762,
      'asks': <Object>[],
      'bids': <Object>[],
    };
  }
  expect(request['method'], 'version');
  return {'result': 'R0.5.1-beta.1-03be255'};
}

void main() {
  test(
    'ARRR activation reports progress from each pass and retains failure',
    () async {
      final updates = StreamController<kdf_types.ActivationProgress>();
      final engine = KdfSwapEngine(
        rpcForTesting: _reloadedVersion,
        assetActivationForTesting: (_) => updates.stream,
      );
      addTearDown(engine.dispose);
      final activation = expectLater(
        engine.activateAsset(SwapAsset.arrr),
        throwsA(isA<KdfSwapEngineException>()),
      );
      await _flushActivation();
      final progress = engine.arrrActivationProgress;
      expect(progress.value, (
        phase: KdfArrrActivationPhase.preparing,
        percent: null,
      ));

      Future<void> report(
        kdf_types.ActivationStep step,
        int current,
        int target,
      ) async {
        updates.add(
          kdf_types.ActivationProgress(
            status: 'fixture',
            progressDetails: kdf_types.ActivationProgressDetails(
              currentStep: step,
              stepCount: 4,
              additionalInfo: {
                'currentScannedBlock': current,
                'latestBlock': target,
              },
            ),
          ),
        );
        await _flushActivation();
      }

      await report(kdf_types.ActivationStep.blockchainSync, 300, 500);
      expect(progress.value, (
        phase: KdfArrrActivationPhase.downloading,
        percent: 0,
      ));
      await report(kdf_types.ActivationStep.blockchainSync, 400, 500);
      expect(progress.value?.percent, 50);
      await report(kdf_types.ActivationStep.blockchainSync, 501, 500);
      expect(progress.value?.percent, isNull);
      await report(kdf_types.ActivationStep.database, 400, 500);
      expect(progress.value, (
        phase: KdfArrrActivationPhase.scanning,
        percent: 0,
      ));
      await report(kdf_types.ActivationStep.database, 500, 500);
      expect(progress.value?.percent, 99);

      updates.add(kdf_types.ActivationProgress.error(message: 'Scan failed'));
      await updates.close();
      await activation;
      expect(progress.value, (
        phase: KdfArrrActivationPhase.failed,
        percent: null,
      ));
    },
  );

  test(
    'deposit addresses only require activation of their own asset',
    () async {
      final activations = <String>[];
      final engine = _DepositEngine(
        assetActivationForTesting: (ticker) {
          activations.add(ticker);
          return Stream.value(
            ticker == 'ARRR'
                ? kdf_types.ActivationProgress.error(message: 'Scan failed')
                : kdf_types.ActivationProgress.success(),
          );
        },
      );
      addTearDown(engine.dispose);
      final service = AtomicSwapService(
        engine: engine,
        intentStore: InMemorySwapIntentStore(),
      );

      for (final asset in [SwapAsset.ltc, SwapAsset.varrr]) {
        expect(
          await service.getFundingDepositAddress('wallet', asset: asset),
          'deposit-${asset.ticker}',
        );
      }
      expect(activations, ['LTC', 'vARRR']);
      await expectLater(
        service.getFundingDepositAddress('wallet', asset: SwapAsset.arrr),
        throwsA(isA<KdfSwapEngineException>()),
      );
      expect(activations, ['LTC', 'vARRR', 'ARRR']);
    },
  );

  test('overlapping pairs share each pending coin activation', () async {
    final calls = <String>[];
    final progress = <String, StreamController<kdf_types.ActivationProgress>>{};
    var versionCalls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async {
        if (request['method'] == 'version') versionCalls += 1;
        return _reloadedVersion(request);
      },
      assetActivationForTesting: (ticker) {
        calls.add(ticker);
        return (progress[ticker] =
                StreamController<kdf_types.ActivationProgress>())
            .stream;
      },
    );
    addTearDown(engine.dispose);

    final first = engine.activatePair(SwapPair.arrrLtc);
    final second = engine.activatePair(SwapPair.arrrLtc);
    final otherPair = engine.activatePair(SwapPair.arrrVarrr);
    await _flushActivation();
    expect(versionCalls, 1);
    expect(calls, ['LTC', 'vARRR']);

    for (final ticker in ['LTC', 'vARRR']) {
      progress[ticker]!.add(kdf_types.ActivationProgress.success());
      await progress[ticker]!.close();
    }
    await _flushActivation();
    expect(calls, ['LTC', 'vARRR', 'ARRR']);
    progress['ARRR']!.add(kdf_types.ActivationProgress.success());
    await progress['ARRR']!.close();
    await Future.wait([first, second, otherPair]);
  });

  test(
    'activation failure reaches every caller and a retry starts fresh',
    () async {
      final firstArrr = StreamController<kdf_types.ActivationProgress>();
      var arrrAttempts = 0;
      final engine = KdfSwapEngine(
        rpcForTesting: _reloadedVersion,
        assetActivationForTesting: (ticker) {
          if (ticker == 'ARRR' && ++arrrAttempts == 1) return firstArrr.stream;
          return Stream.value(kdf_types.ActivationProgress.success());
        },
      );
      addTearDown(engine.dispose);

      final first = expectLater(
        engine.activatePair(SwapPair.arrrLtc),
        throwsA(isA<KdfSwapEngineException>()),
      );
      final second = expectLater(
        engine.activatePair(SwapPair.arrrLtc),
        throwsA(isA<KdfSwapEngineException>()),
      );
      await _flushActivation();
      expect(arrrAttempts, 1);
      firstArrr.add(kdf_types.ActivationProgress.error(message: 'Task failed'));
      await firstArrr.close();
      await Future.wait([first, second]);
      expect(
        engine.arrrActivationProgress.value?.phase,
        KdfArrrActivationPhase.failed,
      );

      await engine.activatePair(SwapPair.arrrLtc);
      expect(arrrAttempts, 2);
      expect(engine.arrrActivationProgress.value, isNull);
    },
  );

  test('an old activation cannot complete in a replacement session', () async {
    final progress = <StreamController<kdf_types.ActivationProgress>>[];
    final cleanup = Completer<void>();
    var cancelled = false;
    var versionCalls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async {
        if (request['method'] == 'version') versionCalls += 1;
        return _reloadedVersion(request);
      },
      assetActivationForTesting: (ticker) {
        if (ticker != 'ARRR') {
          return Stream.value(kdf_types.ActivationProgress.success());
        }
        final controller = StreamController<kdf_types.ActivationProgress>(
          onCancel: progress.isEmpty
              ? () {
                  cancelled = true;
                  return cleanup.future;
                }
              : null,
        );
        progress.add(controller);
        return controller.stream;
      },
    );
    addTearDown(engine.dispose);

    final previous = expectLater(
      engine.activatePair(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
    await _flushActivation();
    expect(engine.arrrActivationProgress.value, isNotNull);
    var stopped = false;
    final stopping = engine.stopForTransportChange().then(
      (_) => stopped = true,
    );
    var disposed = false;
    final disposing = engine.dispose().then((_) => disposed = true);
    await _flushActivation();
    expect(cancelled, isTrue);
    expect(stopped, isFalse);
    expect(disposed, isFalse);
    expect(engine.arrrActivationProgress.value, isNull);
    cleanup.complete();
    await Future.wait([stopping, disposing]);
    final current = engine.activatePair(SwapPair.arrrLtc);
    await _flushActivation();
    expect(progress, hasLength(2));
    expect(versionCalls, 2);

    progress.first.add(kdf_types.ActivationProgress.success());
    await previous;
    await progress.first.close();
    progress.last.add(kdf_types.ActivationProgress.success());
    await progress.last.close();
    await current;
    expect(engine.arrrActivationProgress.value, isNull);
  });

  for (final version in ['fbdf870', 'R0.5.0-beta.2-c1b2834', '03be255']) {
    test('runtime $version cannot begin coin activation', () async {
      var activationStarted = false;
      final engine = KdfSwapEngine(
        rpcForTesting: (_) async => {'result': version},
        assetActivationForTesting: (_) {
          activationStarted = true;
          return Stream.value(kdf_types.ActivationProgress.success());
        },
      );
      addTearDown(engine.dispose);

      await expectLater(
        engine.activatePair(SwapPair.arrrLtc),
        throwsA(
          isA<KdfSwapEngineException>().having(
            (error) => error.message,
            'message',
            contains('bundled swap engine is incompatible'),
          ),
        ),
      );
      expect(activationStarted, isFalse);
    });
  }

  for (final network in [6133, 0, null, '8762']) {
    test(
      'rejects network $network (${network.runtimeType}) before activation',
      () async {
        var activationStarted = false;
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            if (request['method'] == 'version') {
              return {'result': 'R0.5.1-beta.1-03be255'};
            }
            return {
              'base': 'ARRR',
              'rel': 'LTC',
              'net_id': ?network,
              'asks': <Object>[],
              'bids': <Object>[],
            };
          },
          assetActivationForTesting: (_) {
            activationStarted = true;
            return Stream.value(kdf_types.ActivationProgress.success());
          },
        );
        addTearDown(engine.dispose);
        await expectLater(
          engine.activatePair(SwapPair.arrrLtc),
          throwsA(
            isA<KdfSwapEngineException>().having(
              (error) => error.message,
              'message',
              contains('only supports network 8762'),
            ),
          ),
        );
        expect(activationStarted, isFalse);
      },
    );
  }

  test('SDK startup default remains the reviewed 1/777 network', () {
    expect(kdf_types.kDefaultNetId, 8762);
  });

  test('a changed privacy policy stops an ongoing activation', () async {
    var policy = const KdfSwapNetworkPolicy.direct();
    final progress = StreamController<kdf_types.ActivationProgress>();
    final engine = KdfSwapEngine(
      networkPolicyReader: () => policy,
      rpcForTesting: _reloadedVersion,
      assetActivationForTesting: (_) => progress.stream,
    );
    addTearDown(engine.dispose);
    final completion = expectLater(
      engine.activatePair(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
    await _flushActivation();
    policy = const KdfSwapNetworkPolicy.socks5();
    progress.add(kdf_types.ActivationProgress.success());
    await completion;
    await progress.close();
  });
}
