import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';

class _TestActiveWallet extends ActiveWalletNotifier {
  _TestActiveWallet(this._initial, {this.onSetActive});

  final String? _initial;
  final Future<void> Function(String id)? onSetActive;
  final activations = <String>[];

  @override
  String? build() => _initial;

  @override
  Future<void> setActiveWallet(String id) async {
    activations.add(id);
    if (onSetActive != null) {
      await onSetActive!(id);
    }
    state = id;
  }

  String? get externalActiveWallet => state;
  set externalActiveWallet(String? id) => state = id;
}

void main() {
  group('rescanWalletProvider unified lifecycle', () {
    test('active wallet case rescans without calling setActiveWallet', () async {
      final activeNotifier = _TestActiveWallet('wallet-a');
      final rescans = <(String, int)>[];
      var runtimeRefreshes = 0;

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(
            () => runtimeRefreshes += 1,
          ),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            rescans.add((walletId, height));
          }),
        ],
      );

      final genSub = container.listen(walletRescanGenerationProvider, (_, _) {});
      addTearDown(genSub.close);
      expect(container.read(walletRescanGenerationProvider), 0);

      await container.read(rescanWalletProvider)('wallet-a', 1500000);

      expect(activeNotifier.activations, isEmpty);
      expect(rescans, [('wallet-a', 1500000)]);
      expect(runtimeRefreshes, 2);
      expect(container.read(walletRescanGenerationProvider), 1);
    });

    test('rescanProvider delegates to rescanWalletProvider for active wallet', () async {
      final activeNotifier = _TestActiveWallet('wallet-a');
      final rescans = <(String, int)>[];

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(() {}),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            rescans.add((walletId, height));
          }),
        ],
      );

      await container.read(rescanProvider)(123456);
      expect(rescans, [('wallet-a', 123456)]);
    });

    test('inactive wallet activates first as a separate step before rescan', () async {
      final events = <String>[];
      final activeNotifier = _TestActiveWallet(
        'wallet-a',
        onSetActive: (id) async => events.add('activate:$id'),
      );
      var runtimeRefreshes = 0;

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(() {
            runtimeRefreshes += 1;
            events.add('refresh');
          }),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            events.add('rescan:$walletId:$height');
          }),
        ],
      );

      final genSub = container.listen(walletRescanGenerationProvider, (_, _) {});
      addTearDown(genSub.close);

      await container.read(rescanWalletProvider)('wallet-b', 2400000);

      expect(activeNotifier.activations, ['wallet-b']);
      expect(container.read(activeWalletProvider), 'wallet-b');
      expect(events, [
        'activate:wallet-b',
        'refresh',
        'rescan:wallet-b:2400000',
        'refresh',
      ]);
      expect(runtimeRefreshes, 2);
      expect(container.read(walletRescanGenerationProvider), 1);
    });

    test('activation failure aborts before backend rescan and does not bump generation', () async {
      final rescans = <(String, int)>[];
      final activeNotifier = _TestActiveWallet(
        'wallet-a',
        onSetActive: (_) async => throw StateError('activation denied'),
      );

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(() {}),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            rescans.add((walletId, height));
          }),
        ],
      );

      final genSub = container.listen(walletRescanGenerationProvider, (_, _) {});
      addTearDown(genSub.close);

      await expectLater(
        container.read(rescanWalletProvider)('wallet-b', 2400000),
        throwsA(isA<StateError>()),
      );

      expect(container.read(activeWalletProvider), 'wallet-a');
      expect(rescans, isEmpty);
      expect(container.read(walletRescanGenerationProvider), 0);
    });

    test('rescan backend failure propagates and does not bump generation', () async {
      final activeNotifier = _TestActiveWallet('wallet-a');

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(() {}),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            throw StateError('sync already running');
          }),
        ],
      );

      final genSub = container.listen(walletRescanGenerationProvider, (_, _) {});
      addTearDown(genSub.close);

      await expectLater(
        container.read(rescanWalletProvider)('wallet-b', 2400000),
        throwsA(isA<StateError>()),
      );

      expect(container.read(activeWalletProvider), 'wallet-b');
      expect(container.read(walletRescanGenerationProvider), 0);
    });

    test('concurrent wallet switch while rescan is pending preserves target walletId and does not clobber new active wallet', () async {
      final activeNotifier = _TestActiveWallet('wallet-a');
      final backendGate = Completer<void>();
      final rescans = <(String, int)>[];
      var runtimeRefreshes = 0;

      final container = ProviderContainer.test(
        overrides: [
          activeWalletProvider.overrideWith(() => activeNotifier),
          refreshWalletRuntimeProvider.overrideWithValue(
            () => runtimeRefreshes += 1,
          ),
          walletRescanBackendProvider.overrideWithValue((walletId, height) async {
            rescans.add((walletId, height));
            await backendGate.future;
          }),
        ],
      );

      final genSub = container.listen(walletRescanGenerationProvider, (_, _) {});
      addTearDown(genSub.close);

      final pendingRescan = container.read(rescanWalletProvider)(
        'wallet-b',
        2400000,
      );
      await Future<void>.delayed(Duration.zero);

      expect(rescans, [('wallet-b', 2400000)]);
      expect(runtimeRefreshes, 1);

      // Another wallet switch occurs before the backend call finishes.
      activeNotifier.externalActiveWallet = 'wallet-c';
      expect(container.read(walletRescanGenerationProvider), 0);

      backendGate.complete();
      await pendingRescan;

      // Must NOT bump wallet-c's generation or refresh wallet-c's runtime again.
      expect(container.read(activeWalletProvider), 'wallet-c');
      expect(container.read(walletRescanGenerationProvider), 0);
      expect(runtimeRefreshes, 1);
    });
  });
}
