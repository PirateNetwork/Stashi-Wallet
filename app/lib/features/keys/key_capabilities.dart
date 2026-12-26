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

/// Resolved wallet-level key capabilities used to gate backup, spending-key,
/// and watch-only actions across menus and settings screens.
class WalletKeyInventoryCapabilities {
  const WalletKeyInventoryCapabilities({
    required this.isWatchOnly,
    required this.hasSeed,
    required this.hasSpendableKeys,
    required this.hasImportedSpendingKeys,
    required this.isResolved,
  });

  /// Synchronously known watch-only wallet capabilities.
  static const watchOnly = WalletKeyInventoryCapabilities(
    isWatchOnly: true,
    hasSeed: false,
    hasSpendableKeys: false,
    hasImportedSpendingKeys: false,
    isResolved: true,
  );

  /// Conservative fallback for non-watch-only wallets while key groups load.
  static const unresolvedFullWallet = WalletKeyInventoryCapabilities(
    isWatchOnly: false,
    hasSeed: true,
    hasSpendableKeys: true,
    hasImportedSpendingKeys: false,
    isResolved: false,
  );

  /// Derives capabilities from [wallet] metadata and optional loaded [keys].
  factory WalletKeyInventoryCapabilities.fromWalletAndKeys({
    required WalletMeta wallet,
    List<KeyGroupInfo>? keys,
  }) {
    if (wallet.watchOnly) {
      return watchOnly;
    }
    if (keys == null || keys.isEmpty) {
      return unresolvedFullWallet;
    }
    return WalletKeyInventoryCapabilities(
      isWatchOnly: false,
      hasSeed: keys.supportsSeedAccountDerivation,
      hasSpendableKeys: keys.hasSpendableKeyGroups,
      hasImportedSpendingKeys: keys.hasImportedSpendingKeyGroups,
      isResolved: true,
    );
  }

  final bool isWatchOnly;
  final bool hasSeed;
  final bool hasSpendableKeys;
  final bool hasImportedSpendingKeys;
  final bool isResolved;
}

