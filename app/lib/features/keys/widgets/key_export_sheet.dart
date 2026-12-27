import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/wallet_error_messages.dart';
import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/ffi/generated/models.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../core/security/clipboard_manager.dart';
import '../../../core/security/decoy_data.dart';
import '../../../core/security/screenshot_protection.dart';
import '../../../core/security/sensitive_action_authorization.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/molecules/inline_explain.dart';
import '../../../ui/molecules/p_dialog.dart';

/// Modes for exporting key material from a wallet or key group.
enum KeyExportScope {
  /// Export only read-only Sapling and Ironwood viewing keys.
  viewingOnly,

  /// Export only full-authority Sapling and Ironwood spending keys.
  spendingOnly,

  /// Export both viewing keys and spending keys in separated sections.
  allAvailable,
}

/// Display entry for key export dialogs.
///
/// Viewing-only exports construct [KeyExportDisplayEntry.viewingOnly] directly
/// from [KeyViewingExportInfo] so spending keys never cross FFI or enter Dart.
class KeyExportDisplayEntry {
  KeyExportDisplayEntry.viewingOnly({
    required this.keyGroup,
    required KeyViewingExportInfo viewingExport,
  }) : saplingViewingKey = viewingExport.saplingViewingKey,
       ironwoodViewingKey = viewingExport.ironwoodViewingKey,
       saplingSpendingKey = null,
       ironwoodSpendingKey = null;

  KeyExportDisplayEntry.full({
    required this.keyGroup,
    required KeyExportInfo export,
  }) : saplingViewingKey = export.saplingViewingKey,
       ironwoodViewingKey = export.ironwoodViewingKey,
       saplingSpendingKey = export.saplingSpendingKey,
       ironwoodSpendingKey = export.ironwoodSpendingKey;

  final KeyGroupInfo keyGroup;
  final String? saplingViewingKey;
  final String? ironwoodViewingKey;
  final String? saplingSpendingKey;
  final String? ironwoodSpendingKey;

  bool get hasViewingKey =>
      (saplingViewingKey?.isNotEmpty ?? false) ||
      (ironwoodViewingKey?.isNotEmpty ?? false);

  bool get hasSpendingKey =>
      (saplingSpendingKey?.isNotEmpty ?? false) ||
      (ironwoodSpendingKey?.isNotEmpty ?? false);
}

/// Opens a wallet-scoped modal displaying all viewing keys for [wallet].
///
/// Purpose: Allows inspecting both Sapling (`zxviews1…`) and Ironwood
/// (`pirate-extended-viewing-key1…`) viewing keys for [wallet] without mutating
/// the active wallet selection or retrieving spending key material over FFI.
/// Inputs: Surviving [context] and target [wallet].
/// Outputs: Completes when the dialog is dismissed.
/// Side effects: Requires biometric/passphrase auth and enables screenshot
/// protection while keys are visible.
Future<void> showWalletViewingKeysDialog(
  BuildContext context, {
  required WalletMeta wallet,
}) async {
  final authorization = await authorizeSensitiveAction(
    context,
    reason: 'Verify identity to export keys'.tr,
  );
  if (authorization == null || !context.mounted) return;

  await _showWalletKeyExportDialog(
    context,
    wallet: wallet,
    scope: KeyExportScope.viewingOnly,
    authorization: authorization,
  );
}

/// Opens a wallet-scoped warning and authentication gate, then displays all
/// spendable private keys for [wallet].
///
/// Purpose: Gives users a direct, clearly warned path from `...` to back up
/// spending keys, especially separately imported spending keys not covered by a
/// recovery phrase.
/// Inputs: Surviving [context] and target [wallet].
/// Outputs: Completes when cancelled or closed.
/// Side effects: Shows high-risk warning, requires biometric/passphrase auth,
/// and enables screenshot protection while keys are visible.
Future<void> showWalletSpendingKeysDialog(
  BuildContext context, {
  required WalletMeta wallet,
}) async {
  if (wallet.watchOnly) return;

  final proceed = await PDialog.show<bool>(
    context: context,
    title: 'Reveal spending keys?'.tr,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Wallet: {walletName}'.trArgs({'walletName': wallet.name}),
          style: PTypography.labelMedium(
            color: AppColors.of(context).textPrimary,
          ),
        ),
        const SizedBox(height: PSpacing.sm),
        InlineExplain(
          tone: InlineExplainTone.warning,
          icon: Icons.warning_amber_rounded,
          text:
              'Anyone with a spending key can spend all funds in that pool. Never share spending keys or store them in unencrypted screenshots or chats.'
                  .tr,
        ),
        const SizedBox(height: PSpacing.sm),
        Text(
          'Separately imported spending keys are not backed up by a 24-word recovery phrase. Record each imported key offline with its birthday height.'
              .tr,
          style: PTypography.bodySmall(
            color: AppColors.of(context).textSecondary,
          ),
        ),
      ],
    ),
    actions: [
      PDialogAction(label: 'Cancel'.tr, variant: PButtonVariant.outline),
      PDialogAction<bool>(
        label: 'Continue'.tr,
        variant: PButtonVariant.danger,
        result: true,
      ),
    ],
  );
  if (proceed != true || !context.mounted) return;

  final authorization = await authorizeSensitiveAction(
    context,
    reason: 'Verify identity to export keys'.tr,
  );
  if (authorization == null || !context.mounted) return;

  await _showWalletKeyExportDialog(
    context,
    wallet: wallet,
    scope: KeyExportScope.spendingOnly,
    authorization: authorization,
  );
}

/// Shows categorized key material for a single [keyGroup] already exported via
/// FFI, used by `KeyDetailScreen`.
Future<void> showCategorizedKeyGroupExportDialog(
  BuildContext context, {
  required KeyGroupInfo keyGroup,
  required KeyExportInfo export,
  String? walletName,
  WalletId? walletId,
  SensitiveActionAuthorization? authorization,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (authorization != null &&
      walletId != null &&
      !authorization.isStillValidForWallet(container, walletId)) {
    return;
  }

  final protection = ScreenshotProtection.protect();
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: AppColors.of(context).backgroundOverlay,
      builder: (_) => _SessionGuardedKeyExportDialog(
        title: 'Export keys'.tr,
        entries: [KeyExportDisplayEntry.full(keyGroup: keyGroup, export: export)],
        scope: KeyExportScope.allAvailable,
        walletName: walletName,
        walletId: walletId,
        authorization: authorization,
      ),
    );
  } finally {
    protection.dispose();
  }
}

Future<void> _showWalletKeyExportDialog(
  BuildContext context, {
  required WalletMeta wallet,
  required KeyExportScope scope,
  required SensitiveActionAuthorization authorization,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);

  bool stillAuthorized() =>
      context.mounted &&
      authorization.isStillValidForWallet(container, wallet.id);

  if (!stillAuthorized()) return;

  try {
    final groups = authorization.isDecoy
        ? DecoyData.keyGroups()
        : await FfiBridge.listKeyGroups(wallet.id);
    if (!stillAuthorized()) return;

    final activeGroups = groups.where((g) => g.archivedAtHeight == null).where((
      g,
    ) {
      if (scope == KeyExportScope.spendingOnly) {
        return g.spendable;
      }
      return true;
    }).toList();

    final entries = <KeyExportDisplayEntry>[];
    for (final group in activeGroups) {
      if (!stillAuthorized()) return;

      final KeyExportDisplayEntry entry;
      if (scope == KeyExportScope.viewingOnly) {
        final exported = authorization.isDecoy
            ? DecoyData.exportKeyGroupViewingKeys(group.id)
            : await FfiBridge.exportKeyGroupViewingKeys(
                walletId: wallet.id,
                keyId: group.id,
              );
        if (!stillAuthorized()) return;
        entry = KeyExportDisplayEntry.viewingOnly(
          keyGroup: group,
          viewingExport: exported,
        );
      } else {
        final exported = authorization.isDecoy
            ? DecoyData.exportKeyGroup(group.id)
            : await FfiBridge.exportKeyGroupKeys(
                walletId: wallet.id,
                keyId: group.id,
              );
        if (!stillAuthorized()) return;
        entry = KeyExportDisplayEntry.full(keyGroup: group, export: exported);
      }

      final hasMatching = switch (scope) {
        KeyExportScope.viewingOnly => entry.hasViewingKey,
        KeyExportScope.spendingOnly => entry.hasSpendingKey,
        KeyExportScope.allAvailable =>
          entry.hasViewingKey || entry.hasSpendingKey,
      };
      if (hasMatching) {
        entries.add(entry);
      }
    }

    if (!context.mounted || !stillAuthorized()) return;
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No exportable keys for this key group.'.tr),
          backgroundColor: AppColors.of(context).error,
        ),
      );
      return;
    }

    final title = switch (scope) {
      KeyExportScope.viewingOnly => 'Viewing keys'.tr,
      KeyExportScope.spendingOnly => 'Spending keys'.tr,
      KeyExportScope.allAvailable => 'Export keys'.tr,
    };

    final resolvedWalletName =
        container.read(walletMetaByIdProvider(wallet.id))?.name ?? wallet.name;

    final protection = ScreenshotProtection.protect();
    try {
      if (!context.mounted || !stillAuthorized()) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierColor: AppColors.of(context).backgroundOverlay,
        builder: (_) => _SessionGuardedKeyExportDialog(
          title: title,
          entries: entries,
          scope: scope,
          walletName: resolvedWalletName,
          walletId: wallet.id,
          authorization: authorization,
        ),
      );
    } finally {
      protection.dispose();
    }
  } catch (e) {
    if (!context.mounted || !stillAuthorized()) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          walletOperationErrorMessage(
            e,
            fallback:
                'Could not export the keys. Reopen this page and try again.'.tr,
          ),
        ),
        backgroundColor: AppColors.of(context).error,
      ),
    );
  }
}

class _SessionGuardedKeyExportDialog extends ConsumerStatefulWidget {
  const _SessionGuardedKeyExportDialog({
    required this.title,
    required this.entries,
    required this.scope,
    this.walletName,
    this.walletId,
    this.authorization,
  });

  final String title;
  final List<KeyExportDisplayEntry> entries;
  final KeyExportScope scope;
  final String? walletName;
  final WalletId? walletId;
  final SensitiveActionAuthorization? authorization;

  @override
  ConsumerState<_SessionGuardedKeyExportDialog> createState() =>
      _SessionGuardedKeyExportDialogState();
}

class _SessionGuardedKeyExportDialogState
    extends ConsumerState<_SessionGuardedKeyExportDialog> {
  bool _dismissing = false;

  bool _isSessionValid() {
    final authorization = widget.authorization;
    if (authorization == null) return true;
    final container = ProviderScope.containerOf(context, listen: false);
    final walletId = widget.walletId;
    return walletId == null
        ? authorization.isStillValid(container)
        : authorization.isStillValidForWallet(container, walletId);
  }

  void _dismissIfInvalid() {
    if (_dismissing || !mounted) return;
    if (_isSessionValid()) return;
    _dismissing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(context).maybePop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.authorization != null) {
      ref.listen<bool>(appUnlockedProvider, (_, _) => _dismissIfInvalid());
      ref.listen<bool>(decoyModeProvider, (_, _) => _dismissIfInvalid());
      if (widget.walletId != null && !widget.authorization!.isDecoy) {
        ref.listen<AsyncValue<List<WalletMeta>>>(
          walletsProvider,
          (_, _) => _dismissIfInvalid(),
        );
      }
    }

    if (!_isSessionValid()) {
      _dismissIfInvalid();
      return const SizedBox.shrink();
    }

    return PDialog(
      title: widget.title,
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.68,
        ),
        child: SingleChildScrollView(
          child: CategorizedKeyExportContent(
            entries: widget.entries,
            scope: widget.scope,
            walletName: widget.walletName,
          ),
        ),
      ),
      actions: [PDialogAction(label: 'Close'.tr)],
    );
  }
}

/// Renders clearly separated Viewing Key (read-only) and Spending Key
/// (full spend authority) cards with Sapling vs. Ironwood guidance.
class CategorizedKeyExportContent extends StatelessWidget {
  const CategorizedKeyExportContent({
    required this.entries,
    required this.scope,
    this.walletName,
    super.key,
  });

  final List<KeyExportDisplayEntry> entries;
  final KeyExportScope scope;
  final String? walletName;

  bool get _includeViewing =>
      scope == KeyExportScope.viewingOnly ||
      scope == KeyExportScope.allAvailable;

  bool get _includeSpending =>
      scope == KeyExportScope.spendingOnly ||
      scope == KeyExportScope.allAvailable;

  String _groupLabel(KeyGroupInfo key) {
    if (key.keyType == KeyTypeInfo.seed) {
      final index = key.seedAccountIndex;
      if (index != null && index > 0) {
        return 'Seed account {index}'.trArgs({'index': index});
      }
      final trimmed = key.label?.trim();
      if (trimmed == null || trimmed.isEmpty || trimmed == 'Seed') {
        return 'Default wallet keys'.tr;
      }
    }
    final trimmed = key.label?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return switch (key.keyType) {
      KeyTypeInfo.seed => 'Default wallet keys'.tr,
      KeyTypeInfo.importedSpending => 'Imported spending key'.tr,
      KeyTypeInfo.importedViewing => 'Viewing key'.tr,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final hasAnyViewing =
        _includeViewing && entries.any((e) => e.hasViewingKey);
    final hasAnySpending =
        _includeSpending && entries.any((e) => e.hasSpendingKey);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (walletName != null && walletName!.isNotEmpty) ...[
          Text(
            'Wallet: {walletName}'.trArgs({'walletName': walletName}),
            style: PTypography.labelMedium(color: colors.textPrimary),
          ),
          const SizedBox(height: PSpacing.sm),
        ],
        if (hasAnyViewing) ...[
          Container(
            padding: const EdgeInsets.all(PSpacing.md),
            decoration: BoxDecoration(
              color: colors.backgroundSurface,
              borderRadius: BorderRadius.circular(PSpacing.radiusMD),
              border: Border.all(color: colors.borderDefault),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PIcon(
                      Icons.visibility_outlined,
                      size: 18,
                      color: colors.info,
                    ),
                    const SizedBox(width: PSpacing.xs),
                    Expanded(
                      child: Text(
                        'Viewing keys (read-only, cannot spend)'.tr,
                        style: PTypography.labelLarge(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: PSpacing.xs),
                Text(
                  'Sapling (zxviews1…) monitors zs1… addresses. Ironwood (pirate-extended-viewing-key1…) monitors pirate1… addresses. Viewing keys cannot spend funds, but reveal incoming history and memos. Share only with your own view-only devices or trusted auditors.'
                      .tr,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
                const SizedBox(height: PSpacing.md),
                for (final entry in entries) ...[
                  if (entry.hasViewingKey) ...[
                    if (entries.length > 1) ...[
                      Text(
                        _groupLabel(entry.keyGroup),
                        style: PTypography.labelMedium(
                          color: colors.gradientAStart,
                        ),
                      ),
                      const SizedBox(height: PSpacing.xs),
                    ],
                    if (entry.saplingViewingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Sapling viewing key'.tr,
                        value: entry.saplingViewingKey!,
                        dataType: ClipboardDataType.viewingKey,
                      ),
                    if (entry.ironwoodViewingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Ironwood viewing key'.tr,
                        value: entry.ironwoodViewingKey!,
                        dataType: ClipboardDataType.viewingKey,
                      ),
                  ],
                ],
              ],
            ),
          ),
        ],
        if (hasAnyViewing && hasAnySpending)
          const SizedBox(height: PSpacing.md),
        if (hasAnySpending) ...[
          Container(
            padding: const EdgeInsets.all(PSpacing.md),
            decoration: BoxDecoration(
              color: colors.error.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(PSpacing.radiusMD),
              border: Border.all(color: colors.error.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PIcon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: colors.error,
                    ),
                    const SizedBox(width: PSpacing.xs),
                    Expanded(
                      child: Text(
                        'Spending keys (full spend authority, never share)'.tr,
                        style: PTypography.labelLarge(color: colors.error),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: PSpacing.xs),
                Text(
                  'Anyone with a spending key can spend funds from that pool. Never share it. Separately imported spending keys are not backed up by your recovery phrase.'
                      .tr,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
                const SizedBox(height: PSpacing.md),
                for (final entry in entries) ...[
                  if (entry.hasSpendingKey) ...[
                    if (entries.length > 1 ||
                        entry.keyGroup.keyType ==
                            KeyTypeInfo.importedSpending) ...[
                      Text(
                        '${_groupLabel(entry.keyGroup)} · ${'Birthday {height}'.trArgs({'height': entry.keyGroup.birthdayHeight})}',
                        style: PTypography.labelMedium(
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: PSpacing.xs),
                    ],
                    if (entry.saplingSpendingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Sapling spending key'.tr,
                        value: entry.saplingSpendingKey!,
                        dataType: ClipboardDataType.spendingKey,
                      ),
                    if (entry.ironwoodSpendingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Ironwood spending key'.tr,
                        value: entry.ironwoodSpendingKey!,
                        dataType: ClipboardDataType.spendingKey,
                      ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _KeyCopyField extends StatelessWidget {
  const _KeyCopyField({
    required this.label,
    required this.value,
    required this.dataType,
  });

  final String label;
  final String value;
  final ClipboardDataType dataType;

  Future<void> _copy(BuildContext context) async {
    if (dataType == ClipboardDataType.viewingKey) {
      await ClipboardManager.copyViewingKey(value);
    } else {
      await ClipboardManager.copySensitive(value, dataType: dataType);
    }
    if (!context.mounted) return;
    final message = dataType == ClipboardDataType.viewingKey
        ? 'Viewing key copied. Clears in 30 seconds.'.tr
        : 'Copied. Clears in 30 seconds.'.tr;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.of(context).success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: PSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: PTypography.labelMedium(color: colors.textPrimary),
          ),
          const SizedBox(height: PSpacing.xxs),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: PTypography.codeSmall(color: colors.textSecondary),
                ),
              ),
              IconButton(
                icon: const PIcon(Icons.copy, size: 18),
                tooltip: 'Copy'.tr,
                onPressed: () => _copy(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
