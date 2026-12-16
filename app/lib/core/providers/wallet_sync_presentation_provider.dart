import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/transport_providers.dart';
import '../ffi/ffi_bridge.dart' show SyncStatusExtension;
import '../ffi/generated/models.dart';
import '../i18n/arb_text_localizer.dart';
import 'wallet_providers.dart';

/// The wallet state that status controls can substantiate from current signals.
///
/// Heights remain last-known observations when the selected transport is not
/// ready. They do not establish that the wallet is currently caught up.
class WalletSyncPresentation {
  const WalletSyncPresentation({this.status, this.connectionBlocked = false});

  final SyncStatus? status;
  final bool connectionBlocked;

  bool get isComplete => !connectionBlocked && (status?.isComplete ?? false);

  bool get isRepairPaused => status?.isRepairPaused ?? false;

  bool get isSyncing =>
      !connectionBlocked &&
      ((status?.isSyncing ?? false) ||
          (status?.stage == SyncStage.complete && !isComplete));

  BigInt? get walletHeight {
    final height = status?.localHeight;
    return height != null && height > BigInt.zero ? height : null;
  }

  BigInt? get chainHeight {
    final height = status?.targetHeight;
    return height != null && height > BigInt.zero ? height : null;
  }

  String get stageName {
    if (connectionBlocked && !isRepairPaused) return 'Connecting'.tr;
    final current = status;
    if (current == null) return 'Not synced'.tr;
    // A cached complete stage does not establish completion at a newer target.
    if (current.stage == SyncStage.complete && !isComplete) {
      return 'Syncing chain'.tr;
    }
    return current.stageName;
  }

  double? get progressPercent {
    final current = status;
    if (current == null ||
        !isSyncing ||
        current.stage == SyncStage.preparing ||
        walletHeight == null ||
        current.hasReachedTip ||
        chainHeight == null ||
        !current.percent.isFinite) {
      return null;
    }
    return current.percent.clamp(0.0, 99.9);
  }
}

/// Shared by Home, compact status controls and their live details.
///
/// Decoy mode branches before reading any real-wallet or transport providers.
/// It can use the cached public chain height, but never a real scan position.
final walletSyncPresentationProvider = Provider<WalletSyncPresentation>((ref) {
  if (ref.watch(decoyModeProvider)) {
    final height = ref.watch(decoySyncHeightProvider).asData?.value;
    if (height == null || height <= 0) return const WalletSyncPresentation();
    final blockHeight = BigInt.from(height);
    return WalletSyncPresentation(
      status: SyncStatus(
        localHeight: blockHeight,
        targetHeight: blockHeight,
        percent: 100,
        stage: SyncStage.complete,
        blocksPerSecond: 0,
        notesDecrypted: BigInt.zero,
        lastBatchMs: BigInt.zero,
      ),
    );
  }

  final status = ref.watch(syncProgressStreamProvider).asData?.value;
  final tunnel = ref.watch(tunnelModeProvider);
  final blocked = switch (tunnel) {
    TunnelMode_Tor() => !ref.watch(torStatusProvider).isReady,
    TunnelMode_I2p() =>
      ref.watch(transportConfigProvider).i2pEndpoint.trim().isEmpty,
    _ => false,
  };
  return WalletSyncPresentation(status: status, connectionBlocked: blocked);
});

/// Keep routine chain following quiet after a completed initial catchup. The
/// shared status presentation remains live, so hiding this large Home panel
/// never turns an unfinished block or wallet check into a "Synced" claim.
final homeSyncPanelVisibleProvider =
    NotifierProvider<HomeSyncPanelVisibility, bool>(
      HomeSyncPanelVisibility.new,
    );

class HomeSyncPanelVisibility extends Notifier<bool> {
  @override
  bool build() {
    if (ref.watch(decoyModeProvider)) {
      return !ref.watch(walletSyncPresentationProvider).isComplete;
    }
    ref.watch(activeWalletProvider);
    final initial = ref.read(walletSyncPresentationProvider);
    BigInt? completedHeight = initial.isComplete ? initial.walletHeight : null;

    bool showPanel(WalletSyncPresentation current) {
      final status = current.status;
      if (current.connectionBlocked ||
          status == null ||
          status.stage == SyncStage.preparing ||
          status.stage == SyncStage.repair ||
          status.stage == SyncStage.repairBlocked) {
        completedHeight = null;
      }
      final height = current.walletHeight;
      if (height != null &&
          completedHeight != null &&
          height < completedHeight!) {
        // A rewind is a new scan obligation, unlike a newer chain tip.
        completedHeight = null;
      }
      if (current.isComplete) {
        completedHeight = height;
      }
      return completedHeight == null;
    }

    ref.listen(appUnlockedProvider, (previous, current) {
      // The same wallet may reopen after a lock while its ID is unchanged.
      // Its new progress subscription will provide the next live completion.
      completedHeight = null;
      state = true;
    });
    ref.listen(walletRescanGenerationProvider, (previous, current) {
      if (previous != null && current > previous) {
        completedHeight = null;
        state = true;
      }
    });
    ref.listen(walletSyncPresentationProvider, (_, current) {
      state = showPanel(current);
    });
    return showPanel(initial);
  }
}
