import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';

SyncStatus _status(SyncStage stage, {int local = 1000, int target = 1000}) =>
    SyncStatus(
      stage: stage,
      localHeight: BigInt.from(local),
      targetHeight: BigInt.from(stage == SyncStage.preparing ? 0 : target),
      percent: stage == SyncStage.complete ? 100 : 0,
      blocksPerSecond: 0,
      notesDecrypted: BigInt.zero,
      lastBatchMs: BigInt.zero,
    );

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => 'wallet';

  WalletId? get selected => state;
  set selected(WalletId? value) => state = value;
}

class _DirectTunnel extends TunnelModeNotifier {
  @override
  TunnelMode build() => const TunnelMode.direct();
}

class _SyncApi extends Fake implements RustLibApi {
  _SyncApi({this.running = false, this.failStart = false});

  bool running;
  final bool failStart;
  SyncStatus current = _status(SyncStage.complete);
  final startedWallets = <String>[];
  int get starts => startedWallets.length;
  Completer<void>? pendingSwitch;
  String? switchingTo;

  @override
  Future<void> crateApiSwitchWallet({required String walletId}) async {
    switchingTo = walletId;
    running = false;
    await pendingSwitch?.future;
  }

  @override
  Future<TunnelMode> crateApiGetTunnel() async => const TunnelMode.direct();

  @override
  Future<bool> crateApiIsSyncRunning({required String walletId}) async =>
      running;

  @override
  Future<SyncStatus> crateApiSyncStatus({required String walletId}) async =>
      current;

  @override
  Future<bool> crateApiIsDecoyMode() async => false;

  @override
  Future<void> crateApiStartSync({
    required String walletId,
    required SyncMode mode,
  }) async {
    startedWallets.add(walletId);
    if (failStart) throw StateError('Startup failed');
    running = true;
    current = _status(SyncStage.preparing);
  }
}

void main() {
  setUp(() => FfiBridge.setAppActive(true));
  tearDown(RustLib.dispose);

  testWidgets('stored Complete does not finish a newly opened wallet', (
    tester,
  ) async {
    final api = _SyncApi();
    RustLib.initMock(api: api);
    final observations = <SyncStatus?>[];
    final subscription = FfiBridge.syncProgressStream(
      'wallet',
      restart: () => FfiBridge.startSync('wallet', SyncMode.compact),
    ).listen(observations.add);
    await tester.pump();
    expect(observations, [null]);
    expect(api.starts, 0);

    await tester.pump(const Duration(seconds: 1));
    expect(api.starts, 1);
    expect(observations.last?.stage, SyncStage.preparing);
    expect(
      observations.whereType<SyncStatus>().any((s) => s.isComplete),
      isFalse,
    );

    api.current = _status(SyncStage.complete);
    await tester.pump(const Duration(milliseconds: 500));
    expect(observations.last?.isComplete, isTrue);
    final cancellation = subscription.cancel();
    await tester.pump(const Duration(seconds: 2));
    await cancellation;
  });

  testWidgets('failed startup keeps persisted completion out of live status', (
    tester,
  ) async {
    final api = _SyncApi(failStart: true);
    RustLib.initMock(api: api);
    final observations = <SyncStatus?>[];
    final subscription = FfiBridge.syncProgressStream(
      'wallet',
      restart: () => FfiBridge.startSync('wallet', SyncMode.compact),
    ).listen(observations.add);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(api.starts, 1);
    expect(observations, [null, null]);
    final cancellation = subscription.cancel();
    await tester.pump(const Duration(seconds: 2));
    await cancellation;
  });

  testWidgets('an already running wallet may complete between observations', (
    tester,
  ) async {
    final api = _SyncApi(running: true);
    RustLib.initMock(api: api);
    final observations = <SyncStatus?>[];
    final subscription = FfiBridge.syncProgressStream('wallet')
        .listen(observations.add);
    await tester.pump();
    expect(observations.single?.isComplete, isTrue);
    expect(api.starts, 0);
    final cancellation = subscription.cancel();
    await tester.pump(const Duration(seconds: 2));
    await cancellation;
  });

  testWidgets(
    'a polling tick cannot restart the wallet being switched away from',
    (tester) async {
      final api = _SyncApi(running: true)..pendingSwitch = Completer<void>();
      RustLib.initMock(api: api);
      final container = ProviderContainer(
        overrides: [activeWalletProvider.overrideWith(_ActiveWallet.new)],
      );
      container.read(appUnlockedProvider.notifier).unlocked = true;
      final observations = container.listen(
        syncProgressStreamProvider,
        (_, _) {},
      );
      await tester.pump();
      expect(observations.read().asData?.value?.isComplete, isTrue);

      final selection = container
          .read(activeWalletProvider.notifier)
          .setActiveWallet('other-wallet');
      await tester.pump();
      expect(api.switchingTo, 'other-wallet');
      expect(container.read(activeWalletProvider), 'wallet');

      // The native switch has stopped the original wallet and has not yet
      // returned. The original poller sees two ticks with a stopped scanner.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(api.startedWallets, isEmpty);

      api.pendingSwitch!.complete();
      await tester.pump();
      await selection;
      expect(container.read(activeWalletProvider), 'other-wallet');
      expect(api.startedWallets, ['other-wallet']);
      container.dispose();
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('Home shows reopened catchup, then quietly follows new blocks', (
    tester,
  ) async {
    final api = _SyncApi();
    RustLib.initMock(api: api);
    final container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(_ActiveWallet.new),
        tunnelModeProvider.overrideWith(_DirectTunnel.new),
      ],
    );
    final session = container.read(appUnlockedProvider.notifier);
    session.unlocked = true;
    final listener = container.listen(homeSyncPanelVisibleProvider, (_, _) {});
    await tester.pump();
    expect(listener.read(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(listener.read(), isTrue);
    api.current = _status(SyncStage.notes, target: 2500);
    await tester.pump(const Duration(milliseconds: 500));
    expect(listener.read(), isTrue);
    api.current = _status(SyncStage.complete, local: 2500, target: 2500);
    await tester.pump(const Duration(milliseconds: 500));
    expect(listener.read(), isFalse);
    api.current = _status(SyncStage.headers, local: 2500, target: 2501);
    await tester.pump(const Duration(seconds: 1));
    expect(listener.read(), isFalse);

    // Reopening the same wallet must end its old observation lifetime. A
    // stopped backend still has the previous persisted completion snapshot.
    session.unlocked = false;
    await tester.pump();
    expect(container.read(syncProgressStreamProvider).asData?.value, isNull);
    expect(listener.read(), isTrue);
    api
      ..running = false
      ..current = _status(SyncStage.complete, local: 2500, target: 2500);
    session.unlocked = true;
    await tester.pump();
    expect(listener.read(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(listener.read(), isTrue);
    api.current = _status(SyncStage.complete, local: 4000, target: 4000);
    await tester.pump(const Duration(milliseconds: 500));
    expect(listener.read(), isFalse);

    // Wallet switching must not accept the previous wallet's Complete data.
    api.running = false;
    (container.read(activeWalletProvider.notifier) as _ActiveWallet).selected =
        'other-wallet';
    await tester.pump();
    expect(listener.read(), isTrue);
    container.dispose();
    await tester.pump(const Duration(seconds: 2));
  });
}
