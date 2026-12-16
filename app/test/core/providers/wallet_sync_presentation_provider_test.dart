import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';

SyncStatus _status({
  SyncStage stage = SyncStage.complete,
  int local = 1000,
  int target = 1000,
  double percent = 100,
}) => SyncStatus(
  localHeight: BigInt.from(local),
  targetHeight: BigInt.from(target),
  percent: percent,
  stage: stage,
  blocksPerSecond: 0,
  notesDecrypted: BigInt.zero,
  lastBatchMs: BigInt.zero,
);

class _FixedTunnel extends TunnelModeNotifier {
  _FixedTunnel(this.mode);
  final TunnelMode mode;

  @override
  TunnelMode build() => mode;
}

class _FixedTor extends TorStatusNotifier {
  _FixedTor({required this.ready});
  final bool ready;

  @override
  TorStatusDetails build() =>
      TorStatusDetails(status: ready ? 'ready' : 'bootstrapping');
}

class _FixedTransport extends TransportConfigNotifier {
  _FixedTransport(this.endpoint);
  final String endpoint;

  @override
  TransportConfig build() => TransportConfig(
    mode: 'i2p',
    dnsProvider: 'system',
    socks5Config: const {},
    i2pEndpoint: endpoint,
    tlsPins: const [],
    torBridge: const TorBridgeConfig(
      useBridges: false,
      fallbackToBridges: true,
      transport: 'snowflake',
      bridgeLines: [],
      transportPath: null,
    ),
  );
}

class _DecoyEnabled extends DecoyModeNotifier {
  @override
  bool build() => true;
}

class _ForbiddenTunnel extends TunnelModeNotifier {
  @override
  TunnelMode build() => throw StateError('Decoy must not read real transport');
}

void main() {
  test(
    'completion requires an engine-complete stage and a known reached tip',
    () {
      final complete = WalletSyncPresentation(status: _status());
      expect(complete.isComplete, isTrue);
      expect(complete.isSyncing, isFalse);
      expect(complete.stageName, 'Synced');
      expect(complete.progressPercent, isNull);

      for (final stage in [SyncStage.verify, SyncStage.repair]) {
        final checking = WalletSyncPresentation(status: _status(stage: stage));
        expect(checking.isComplete, isFalse);
        expect(checking.isSyncing, isTrue);
        expect(checking.progressPercent, isNull);
        expect(
          checking.stageName,
          stage == SyncStage.verify ? 'Checking wallet' : 'Repairing wallet',
        );
      }
    },
  );

  test(
    'an old complete stage cannot label a newer or unknown target synced',
    () {
      final behind = WalletSyncPresentation(
        status: _status(local: 500, target: 1000),
      );
      expect(behind.isComplete, isFalse);
      expect(behind.isSyncing, isTrue);
      expect(behind.stageName, 'Syncing chain');
      expect(behind.progressPercent, 99.9);

      final unknown = WalletSyncPresentation(status: _status(target: 0));
      expect(unknown.isComplete, isFalse);
      expect(unknown.stageName, 'Syncing chain');
      expect(unknown.chainHeight, isNull);
      expect(unknown.progressPercent, isNull);
    },
  );

  test(
    'repair paused retains its state even when the transport is blocked',
    () {
      final paused = WalletSyncPresentation(
        status: _status(stage: SyncStage.repairBlocked),
        connectionBlocked: true,
      );
      expect(paused.isComplete, isFalse);
      expect(paused.isSyncing, isFalse);
      expect(paused.isRepairPaused, isTrue);
      expect(paused.stageName, 'Repair paused');
      expect(paused.progressPercent, isNull);
    },
  );

  test(
    'a blocked transport keeps last-known heights without claiming synced',
    () {
      final blocked = WalletSyncPresentation(
        status: _status(),
        connectionBlocked: true,
      );
      expect(blocked.isComplete, isFalse);
      expect(blocked.isSyncing, isFalse);
      expect(blocked.stageName, 'Connecting');
      expect(blocked.walletHeight, BigInt.from(1000));
      expect(blocked.chainHeight, BigInt.from(1000));
      expect(blocked.progressPercent, isNull);
    },
  );

  test(
    'missing observations do not become block zero or a complete status',
    () {
      const missing = WalletSyncPresentation();
      expect(missing.isComplete, isFalse);
      expect(missing.isSyncing, isFalse);
      expect(missing.walletHeight, isNull);
      expect(missing.chainHeight, isNull);
      expect(missing.stageName, 'Not synced');
      final zero = WalletSyncPresentation(status: _status(local: 0, target: 0));
      expect(zero.walletHeight, isNull);
      expect(zero.chainHeight, isNull);
    },
  );

  test('preparation and a missing height cannot establish zero progress', () {
    final preparing = WalletSyncPresentation(
      status: _status(stage: SyncStage.preparing, local: 500, percent: 0),
    );
    expect(preparing.walletHeight, BigInt.from(500));
    expect(preparing.progressPercent, isNull);
    final missing = WalletSyncPresentation(
      status: _status(stage: SyncStage.headers, local: 0, percent: 0),
    );
    expect(missing.progressPercent, isNull);
    final started = WalletSyncPresentation(
      status: _status(stage: SyncStage.headers, local: 1, percent: 0),
    );
    expect(started.progressPercent, 0);
  });

  test('progress stays below complete and omits invalid percentages', () {
    final active = WalletSyncPresentation(
      status: _status(stage: SyncStage.notes, local: 500, percent: 50),
    );
    expect(active.progressPercent, 50);
    final invalid = WalletSyncPresentation(
      status: _status(stage: SyncStage.notes, local: 500, percent: double.nan),
    );
    expect(invalid.progressPercent, isNull);
  });

  for (final ready in [false, true]) {
    test('Tor readiness gates completion: ready=$ready', () async {
      final container = ProviderContainer(
        overrides: [
          syncProgressStreamProvider.overrideWith(
            (ref) => Stream.value(_status()),
          ),
          tunnelModeProvider.overrideWith(
            () => _FixedTunnel(const TunnelMode.tor()),
          ),
          torStatusProvider.overrideWith(() => _FixedTor(ready: ready)),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        walletSyncPresentationProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      await container.read(syncProgressStreamProvider.future);
      final presentation = container.read(walletSyncPresentationProvider);
      expect(presentation.connectionBlocked, !ready);
      expect(presentation.isComplete, ready);
      expect(presentation.walletHeight, BigInt.from(1000));
    });
  }

  for (final endpoint in ['', '  ', 'http://wallet.i2p:9067']) {
    test('I2P readiness uses the configured endpoint: "$endpoint"', () async {
      final container = ProviderContainer(
        overrides: [
          syncProgressStreamProvider.overrideWith(
            (ref) => Stream.value(_status()),
          ),
          tunnelModeProvider.overrideWith(
            () => _FixedTunnel(const TunnelMode.i2P()),
          ),
          transportConfigProvider.overrideWith(() => _FixedTransport(endpoint)),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        walletSyncPresentationProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      await container.read(syncProgressStreamProvider.future);
      final presentation = container.read(walletSyncPresentationProvider);
      expect(presentation.connectionBlocked, endpoint.trim().isEmpty);
      expect(presentation.isComplete, endpoint.trim().isNotEmpty);
    });
  }

  for (final cachedHeight in [0, 4200000]) {
    test('decoy reads only cached public height: $cachedHeight', () async {
      var readRealSync = false;
      final container = ProviderContainer(
        overrides: [
          decoyModeProvider.overrideWith(_DecoyEnabled.new),
          decoySyncHeightProvider.overrideWith((ref) async => cachedHeight),
          syncProgressStreamProvider.overrideWith((ref) {
            readRealSync = true;
            throw StateError('Decoy must not read a real scan position');
          }),
          tunnelModeProvider.overrideWith(_ForbiddenTunnel.new),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        walletSyncPresentationProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      await container.read(decoySyncHeightProvider.future);
      final presentation = container.read(walletSyncPresentationProvider);
      expect(readRealSync, isFalse);
      expect(presentation.isComplete, cachedHeight > 0);
      expect(
        presentation.walletHeight,
        cachedHeight > 0 ? BigInt.from(cachedHeight) : isNull,
      );
      expect(presentation.chainHeight, presentation.walletHeight);
    });
  }
}
