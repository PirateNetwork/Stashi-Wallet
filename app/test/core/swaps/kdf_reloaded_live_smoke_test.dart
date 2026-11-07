import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' show WalletMeta;
import 'package:pirate_wallet/core/swaps/kdf_reloaded_rpc.dart';
import 'package:pirate_wallet/core/swaps/kdf_reloaded_session.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final executable = Platform.environment['STASHI_KDF_RELOADED_EXECUTABLE'];
  final relay = Platform.environment['STASHI_KDF_RELOADED_RELAYS'];
  final checkPublicBook =
      Platform.environment['STASHI_KDF_RELOADED_SMOKE_PUBLIC_BOOK'] == 'true';
  final params = Platform.environment['STASHI_KDF_RELOADED_SMOKE_PARAMS'];
  final birthday = int.tryParse(
    Platform.environment['STASHI_KDF_RELOADED_SMOKE_HEIGHT'] ?? '',
  );
  final lightwalletd = Platform.environment['STASHI_KDF_RELOADED_SMOKE_LIGHTD'];

  test(
    'authenticates the pinned beta and detects the absence of peers',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = KdfReloadedSession(
          executable: File(executable!),
          relays: [],
        );
        addTearDown(session.close);
        await session.connect();
        await expectLater(
          session.loadOrderbook(SwapPair.arrrLtc),
          throwsA(
            isA<KdfReloadedException>().having(
              (error) => error.message,
              'message',
              'Waiting for a KDF Reloaded peer.',
            ),
          ),
        );
        await session.close();
        await expectLater(
          session.connect(),
          throwsA(isA<KdfReloadedException>()),
        );
      }, _LiveHttpOverrides());
    },
    skip: executable == null,
  );

  test(
    'reads both ARRR markets through a live Reloaded relay',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = KdfReloadedSession.fromEnvironment();
        addTearDown(session.close);
        final clock = Stopwatch()..start();
        for (final pair in SwapPair.values) {
          while (true) {
            try {
              final book = await session.loadOrderbook(pair);
              if (checkPublicBook && pair == SwapPair.arrrLtc) {
                expect(
                  book.isEmpty,
                  isFalse,
                  reason: 'Expected live ARRR/LTC liquidity.',
                );
              }
              break;
            } on KdfReloadedException catch (error) {
              if (error.message != 'Waiting for a KDF Reloaded peer.' ||
                  clock.elapsed >= const Duration(seconds: 20)) {
                rethrow;
              }
              await Future<void>.delayed(const Duration(milliseconds: 500));
            }
          }
        }
      }, _LiveHttpOverrides());
    },
    timeout: const Timeout(Duration(seconds: 45)),
    skip: executable == null || (relay == null && !checkPublicBook),
  );

  test(
    'scans ARRR from an explicit birthday on live lightwalletd',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = KdfReloadedSession(
          executable: File(executable!),
          relays: [],
        );
        addTearDown(session.close);
        final rpc = await session.connect();
        final start = await rpc.scanArrr(
          wallet: WalletMeta(
            id: 'reload-smoke',
            name: 'Reloaded Smoke',
            createdAt: 0,
            watchOnly: false,
            birthdayHeight: birthday!,
            networkType: 'mainnet',
          ),
          lightwalletdServers: lightwalletd!.split(',').map(Uri.parse),
          provingParamsDirectory: params!,
          timeout: const Duration(minutes: 2),
        );
        expect(start, birthday);
      }, _LiveHttpOverrides());
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip:
        executable == null ||
        params == null ||
        birthday == null ||
        lightwalletd == null,
  );
}

// The widget test binding substitutes an HTTP 400 client by default.
class _LiveHttpOverrides extends HttpOverrides {}
