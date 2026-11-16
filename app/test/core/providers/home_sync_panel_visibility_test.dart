import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';

WalletSyncPresentation _presentation({
  SyncStage stage = SyncStage.complete,
  int local = 1000,
  int target = 1000,
  bool blocked = false,
}) => WalletSyncPresentation(
  connectionBlocked: blocked,
  status: SyncStatus(
    localHeight: BigInt.from(local),
    targetHeight: BigInt.from(target),
    percent: local >= target ? 100 : 50,
    stage: stage,
    blocksPerSecond: 0,
    notesDecrypted: BigInt.zero,
    lastBatchMs: BigInt.zero,
  ),
);

final _presentationProvider =
    NotifierProvider<_Presentation, WalletSyncPresentation>(_Presentation.new);

class _Presentation extends Notifier<WalletSyncPresentation> {
  @override
  WalletSyncPresentation build() => _presentation();

  WalletSyncPresentation get current => state;
  set current(WalletSyncPresentation value) => state = value;
}

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => 'first-wallet';

  WalletId? get selectedWallet => state;
  set selectedWallet(WalletId? id) => state = id;
}

class _Decoy extends DecoyModeNotifier {
  @override
  bool build() => true;
}

class _RescanApi extends Fake implements RustLibApi {
  _RescanApi(this.operation);

  final Future<void> Function(String walletId, int fromHeight) operation;

  @override
  Future<void> crateApiRescan({
    required String walletId,
    required int fromHeight,
  }) => operation(walletId, fromHeight);
}

ProviderContainer _container() => ProviderContainer(
  overrides: [
    activeWalletProvider.overrideWith(_ActiveWallet.new),
    walletSyncPresentationProvider.overrideWith(
      (ref) => ref.watch(_presentationProvider),
    ),
  ],
);

void main() {
  test(
    'new blocks and their final checks stay in compact status after catchup',
    () {
      final container = _container();
      addTearDown(container.dispose);
      final listener = container.listen(
        homeSyncPanelVisibleProvider,
        (_, _) {},
      );
      addTearDown(listener.close);
      expect(listener.read(), isFalse);
      final source = container.read(_presentationProvider.notifier);
      for (final stage in [
        SyncStage.headers,
        SyncStage.notes,
        SyncStage.witness,
      ]) {
        source.current = _presentation(stage: stage, target: 1001);
        expect(listener.read(), isFalse);
        expect(
          container.read(walletSyncPresentationProvider).isComplete,
          isFalse,
        );
      }
      source.current = _presentation(
        stage: SyncStage.verify,
        local: 1001,
        target: 1001,
      );
      expect(listener.read(), isFalse);
      expect(
        container.read(walletSyncPresentationProvider).stageName,
        'Checking wallet',
      );
      source.current = _presentation(local: 1001, target: 1001);
      expect(listener.read(), isFalse);
      expect(container.read(walletSyncPresentationProvider).isComplete, isTrue);
    },
  );

  test('initial wallet checks remain visible until actual completion', () {
    final container = _container();
    addTearDown(container.dispose);
    final source = container.read(_presentationProvider.notifier);
    source.current = _presentation(stage: SyncStage.verify);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    expect(listener.read(), isTrue);
    source.current = _presentation();
    expect(listener.read(), isFalse);
  });

  test('a new engine run checks its initial catchup before hiding Home', () {
    final container = _container();
    addTearDown(container.dispose);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    final source = container.read(_presentationProvider.notifier);
    expect(listener.read(), isFalse);

    source.current = _presentation(stage: SyncStage.preparing);
    expect(listener.read(), isTrue);
    source.current = _presentation(stage: SyncStage.headers, target: 2500);
    expect(listener.read(), isTrue);
    source.current = _presentation(
      stage: SyncStage.verify,
      local: 2500,
      target: 2500,
    );
    expect(listener.read(), isTrue);
    source.current = _presentation(local: 2500, target: 2500);
    expect(listener.read(), isFalse);
    source.current = _presentation(
      stage: SyncStage.headers,
      local: 2500,
      target: 2501,
    );
    expect(listener.read(), isFalse);
  });

  test('unlocking the same wallet waits for a new completion observation', () {
    final container = _container();
    addTearDown(container.dispose);
    final session = container.read(appUnlockedProvider.notifier);
    session.unlocked = true;
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    final source = container.read(_presentationProvider.notifier);
    expect(listener.read(), isFalse);

    session.unlocked = false;
    expect(listener.read(), isTrue);
    session.unlocked = true;
    expect(listener.read(), isTrue);
    expect(container.read(walletSyncPresentationProvider).isComplete, isTrue);
    source.current = _presentation(stage: SyncStage.notes, target: 2500);
    expect(listener.read(), isTrue);
    source.current = _presentation(local: 2500, target: 2500);
    expect(listener.read(), isFalse);
  });

  test('foreground focus alone does not create another unlock session', () {
    final container = _container();
    addTearDown(container.dispose);
    final session = container.read(appUnlockedProvider.notifier);
    session.unlocked = true;
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    expect(listener.read(), isFalse);
    session.foreground = false;
    session.foreground = true;
    session.unlocked = true;
    expect(listener.read(), isFalse);
  });

  test('an accepted rescan resets Home without reusing its cached completion', () {
    final container = _container();
    addTearDown(container.dispose);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    expect(listener.read(), isFalse);
    container.read(walletRescanGenerationProvider.notifier).started();
    expect(listener.read(), isTrue);
    // Reading the existing complete snapshot does not create a new observation.
    expect(container.read(walletSyncPresentationProvider).isComplete, isTrue);
    expect(listener.read(), isTrue);
    container.read(_presentationProvider.notifier).current = _presentation();
    expect(listener.read(), isFalse);
  });

  test('rewinds and repairs regain the full panel after completion', () {
    final container = _container();
    addTearDown(container.dispose);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    final source = container.read(_presentationProvider.notifier);
    expect(listener.read(), isFalse);
    source.current = _presentation(stage: SyncStage.headers, local: 900);
    expect(listener.read(), isTrue);
    source.current = _presentation(stage: SyncStage.verify);
    expect(listener.read(), isTrue);
    source.current = _presentation();
    expect(listener.read(), isFalse);
    for (final stage in [SyncStage.repair, SyncStage.repairBlocked]) {
      source.current = _presentation(stage: stage);
      expect(listener.read(), isTrue);
    }
    source.current = _presentation(stage: SyncStage.verify);
    expect(listener.read(), isTrue);
    source.current = _presentation();
    expect(listener.read(), isFalse);
  });

  test(
    'a rejected rescan never publishes an accepted scan obligation',
    () async {
      RustLib.initMock(
        api: _RescanApi((_, _) async => throw StateError('Rejected')),
      );
      addTearDown(RustLib.dispose);
      final container = ProviderContainer(
        overrides: [
          activeWalletProvider.overrideWith(_ActiveWallet.new),
          walletSyncPresentationProvider.overrideWith(
            (ref) => ref.watch(_presentationProvider),
          ),
          refreshWalletRuntimeProvider.overrideWithValue(() {}),
        ],
      );
      addTearDown(container.dispose);
      final listener = container.listen(
        homeSyncPanelVisibleProvider,
        (_, _) {},
      );
      addTearDown(listener.close);
      expect(listener.read(), isFalse);
      await expectLater(container.read(rescanProvider)(0), throwsStateError);
      expect(container.read(walletRescanGenerationProvider), 0);
      expect(listener.read(), isFalse);
    },
  );

  for (final preparingAlreadyObserved in [false, true]) {
    test(
      'rescan can complete before another active status is observed: preparing=$preparingAlreadyObserved',
      () async {
        final accepted = Completer<void>();
        final events = <String>[];
        RustLib.initMock(
          api: _RescanApi((_, _) {
            events.add('native-request');
            return accepted.future;
          }),
        );
        addTearDown(RustLib.dispose);
        final container = ProviderContainer(
          overrides: [
            activeWalletProvider.overrideWith(_ActiveWallet.new),
            walletSyncPresentationProvider.overrideWith(
              (ref) => ref.watch(_presentationProvider),
            ),
            refreshWalletRuntimeProvider.overrideWithValue(
              () => events.add('refresh'),
            ),
          ],
        );
        addTearDown(container.dispose);
        final listener = container.listen(
          homeSyncPanelVisibleProvider,
          (_, _) {},
        );
        addTearDown(listener.close);
        final started = container.listen(
          walletRescanGenerationProvider,
          (_, _) => events.add('started'),
        );
        addTearDown(started.close);
        final source = container.read(_presentationProvider.notifier);
        final request = container.read(rescanProvider)(900);
        expect(container.read(walletRescanGenerationProvider), 0);
        if (preparingAlreadyObserved) {
          source.current = _presentation(stage: SyncStage.preparing);
        }
        accepted.complete();
        await request;
        expect(events, ['refresh', 'native-request', 'refresh', 'started']);
        expect(container.read(walletRescanGenerationProvider), 1);
        expect(listener.read(), isTrue);
        // The rescan finished between polls. Its next fresh status can be Complete
        // without another Preparing/Headers observation after API acceptance.
        source.current = _presentation();
        expect(listener.read(), isFalse);
        container.invalidate(homeSyncPanelVisibleProvider);
        expect(listener.read(), isFalse);
      },
    );
  }

  test('unknown observations and connection problems are not hidden', () {
    final container = _container();
    addTearDown(container.dispose);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    final source = container.read(_presentationProvider.notifier);
    expect(listener.read(), isFalse);
    source.current = const WalletSyncPresentation();
    expect(listener.read(), isTrue);
    source.current = _presentation(blocked: true);
    expect(listener.read(), isTrue);
    source.current = _presentation();
    expect(listener.read(), isFalse);
  });

  test('a different wallet starts with its own catchup obligation', () {
    final container = _container();
    addTearDown(container.dispose);
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    addTearDown(listener.close);
    expect(listener.read(), isFalse);
    container.read(_presentationProvider.notifier).current = _presentation(
      stage: SyncStage.headers,
      local: 1500,
      target: 2000,
    );
    expect(listener.read(), isFalse);
    (container.read(
      activeWalletProvider.notifier,
    ) as _ActiveWallet).selectedWallet = 'second-wallet';
    expect(listener.read(), isTrue);
  });

  test(
    'decoy visibility does not read real wallet identity or rescan state',
    () {
      final container = ProviderContainer(
        overrides: [
          decoyModeProvider.overrideWith(_Decoy.new),
          walletSyncPresentationProvider.overrideWithValue(_presentation()),
          activeWalletProvider.overrideWith(
            () => throw StateError('Real identity read'),
          ),
          walletRescanGenerationProvider.overrideWith(
            () => throw StateError('Real rescan read'),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(homeSyncPanelVisibleProvider), isFalse);
    },
  );
}
