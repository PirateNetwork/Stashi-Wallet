import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ffi/generated/models.dart';

/// Capabilities carried by one persisted key group.
///
/// Recovery-phrase accounts and diversified addresses are different levels of
/// the key hierarchy. An imported account key can derive addresses inside that
/// account, but it cannot recover sibling accounts without the parent seed.
extension KeyGroupCapabilities on KeyGroupInfo {
  bool get isRecoveryPhraseAccount =>
      keyType == KeyTypeInfo.seed && seedAccountIndex != null;

  bool get isSecondarySeedAccount =>
      keyType == KeyTypeInfo.seed && (seedAccountIndex ?? 0) > 0;

  bool get isArchived => archivedAtHeight != null;

  bool get canGenerateSaplingAddresses => hasSapling;

  bool get canGenerateIronwoodAddresses => hasIronwood;
}

extension WalletKeyCapabilities on Iterable<KeyGroupInfo> {
  bool get supportsSeedAccountDerivation =>
      any((key) => key.isRecoveryPhraseAccount);

  bool get hasSpendableKeyGroups => any((key) => key.spendable);

  bool get hasImportedSpendingKeyGroups =>
      any((key) => key.keyType == KeyTypeInfo.importedSpending);
}

/// Recovery material required to restore a wallet before removing it locally.
enum WalletRecoveryRequirement {
  /// View-only wallet (or viewing-only key inventory): needs its viewing key.
  viewingKeyOnly,

  /// Seed-backed wallet without separately imported spending keys.
  recoveryPhraseOnly,

  /// Wallet holding separately imported spending keys without a seed phrase.
  importedSpendingKeysOnly,

  /// Seed-backed wallet that also holds separately imported spending keys.
  recoveryPhraseAndImportedSpendingKeys,

  /// Non-watch-only wallet with an empty resolved key inventory.
  verifyKeysBeforeRemoval,
}

/// Resolved wallet-level key capabilities derived from wallet metadata and a
/// successfully loaded key inventory (or directly from watch-only metadata).
///
/// Callers can only obtain an instance through [WalletKeyInventoryReady],
/// guaranteeing capability flags are never guessed from loading/error states.
final class WalletKeyInventoryCapabilities {
  const WalletKeyInventoryCapabilities._({
    required this.walletId,
    required this.isWatchOnly,
    required this.hasSeed,
    required this.hasSpendableKeys,
    required this.hasImportedSpendingKeys,
    required this.hasAnyKeys,
    required this.recoveryRequirement,
  });

  /// Constructs capabilities for a watch-only wallet from metadata alone
  /// without performing a key-inventory lookup.
  factory WalletKeyInventoryCapabilities.watchOnly({required String walletId}) {
    return WalletKeyInventoryCapabilities._(
      walletId: walletId,
      isWatchOnly: true,
      hasSeed: false,
      hasSpendableKeys: false,
      hasImportedSpendingKeys: false,
      hasAnyKeys: false,
      recoveryRequirement: WalletRecoveryRequirement.viewingKeyOnly,
    );
  }

  /// Constructs capabilities from a successfully resolved [keys] inventory for
  /// [wallet].
  factory WalletKeyInventoryCapabilities.fromResolvedInventory({
    required WalletMeta wallet,
    required List<KeyGroupInfo> keys,
  }) {
    if (wallet.watchOnly) {
      return WalletKeyInventoryCapabilities.watchOnly(walletId: wallet.id);
    }

    final hasSeed = keys.supportsSeedAccountDerivation;
    final hasSpendableKeys = keys.hasSpendableKeyGroups;
    final hasImportedSpendingKeys = keys.hasImportedSpendingKeyGroups;
    final hasAnyKeys = keys.isNotEmpty;

    final WalletRecoveryRequirement recoveryRequirement;
    if (hasSeed && hasImportedSpendingKeys) {
      recoveryRequirement =
          WalletRecoveryRequirement.recoveryPhraseAndImportedSpendingKeys;
    } else if (hasSeed) {
      recoveryRequirement = WalletRecoveryRequirement.recoveryPhraseOnly;
    } else if (hasImportedSpendingKeys || hasSpendableKeys) {
      recoveryRequirement = WalletRecoveryRequirement.importedSpendingKeysOnly;
    } else if (hasAnyKeys) {
      recoveryRequirement = WalletRecoveryRequirement.viewingKeyOnly;
    } else {
      recoveryRequirement = WalletRecoveryRequirement.verifyKeysBeforeRemoval;
    }

    return WalletKeyInventoryCapabilities._(
      walletId: wallet.id,
      isWatchOnly: false,
      hasSeed: hasSeed,
      hasSpendableKeys: hasSpendableKeys,
      hasImportedSpendingKeys: hasImportedSpendingKeys,
      hasAnyKeys: hasAnyKeys,
      recoveryRequirement: recoveryRequirement,
    );
  }

  final String walletId;
  final bool isWatchOnly;
  final bool hasSeed;
  final bool hasSpendableKeys;
  final bool hasImportedSpendingKeys;
  final bool hasAnyKeys;
  final WalletRecoveryRequirement recoveryRequirement;
}

/// Resolution state for a wallet's key-inventory capabilities.
///
/// Only [WalletKeyInventoryReady] exposes [WalletKeyInventoryCapabilities];
/// [WalletKeyInventoryLoading] and [WalletKeyInventoryError] expose no
/// capability flags so callers cannot accidentally act on unverified defaults.
sealed class WalletKeyInventoryState {
  const WalletKeyInventoryState({required this.walletId});

  final String walletId;

  /// Resolves [WalletKeyInventoryState] from [wallet] metadata and an optional
  /// Riverpod [inventory] state.
  ///
  /// Watch-only wallets resolve synchronously from metadata alone and do not
  /// require [inventory]. Non-watch-only wallets require [AsyncData] to produce
  /// [WalletKeyInventoryReady].
  factory WalletKeyInventoryState.resolve({
    required WalletMeta wallet,
    AsyncValue<List<KeyGroupInfo>>? inventory,
  }) {
    if (wallet.watchOnly) {
      return WalletKeyInventoryReady(
        WalletKeyInventoryCapabilities.watchOnly(walletId: wallet.id),
      );
    }
    // A refresh can retain the previous inventory, which may omit keys
    // imported since the last successful read.
    if (inventory == null || inventory.isLoading) {
      return WalletKeyInventoryLoading(walletId: wallet.id);
    }
    return inventory.when(
      data: (keys) => WalletKeyInventoryReady(
        WalletKeyInventoryCapabilities.fromResolvedInventory(
          wallet: wallet,
          keys: keys,
        ),
      ),
      loading: () => WalletKeyInventoryLoading(walletId: wallet.id),
      error: (error, stackTrace) => WalletKeyInventoryError(
        walletId: wallet.id,
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }
}

final class WalletKeyInventoryLoading extends WalletKeyInventoryState {
  const WalletKeyInventoryLoading({required super.walletId});
}

final class WalletKeyInventoryError extends WalletKeyInventoryState {
  const WalletKeyInventoryError({
    required super.walletId,
    required this.error,
    this.stackTrace,
  });

  final Object error;
  final StackTrace? stackTrace;
}

final class WalletKeyInventoryReady extends WalletKeyInventoryState {
  WalletKeyInventoryReady(this.capabilities)
    : super(walletId: capabilities.walletId);

  final WalletKeyInventoryCapabilities capabilities;
}
