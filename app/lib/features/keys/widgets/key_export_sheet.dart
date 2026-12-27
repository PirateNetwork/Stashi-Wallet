import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/wallet_error_messages.dart';
import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/ffi/generated/models.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../core/security/biometric_auth.dart';
import '../../../core/security/clipboard_manager.dart';
import '../../../core/security/decoy_data.dart';
import '../../../core/security/screenshot_protection.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/atoms/p_input.dart';
import '../../../ui/molecules/inline_explain.dart';
import '../../../ui/molecules/p_dialog.dart';
import '../../settings/providers/preferences_providers.dart';

/// Modes for exporting key material from a wallet or key group.
enum KeyExportScope {
  /// Export only read-only Sapling and Ironwood viewing keys.
  viewingOnly,

  /// Export only full-authority Sapling and Ironwood spending keys.
  spendingOnly,

  /// Export both viewing keys and spending keys in separated sections.
  allAvailable,
}

/// Authorizes a sensitive key operation using biometrics (if enabled) or the
/// local app passphrase.
///
/// Purpose: Reuses the standard biometric + passphrase gate before revealing
/// viewing keys, spending keys, or removing imported keys.
/// Inputs: [context], [ref], and localized biometric prompt [reason].
/// Outputs: `true` if the user authenticated successfully; `false` otherwise.
/// Side effects: Prompts OS biometric dialog or modal passphrase dialog.
Future<bool> authorizeSensitiveKeyOperation(
  BuildContext context, {
  required String reason,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(decoyModeProvider)) {
    return true;
  }

  final biometricsEnabled = container.read(biometricsEnabledProvider);
  var biometricAvailable = false;
  try {
    biometricAvailable = await container.read(
      biometricAvailabilityProvider.future,
    );
  } catch (_) {
    biometricAvailable = false;
  }

  if (biometricsEnabled && biometricAvailable) {
    try {
      final authenticated = await BiometricAuth.authenticate(
        reason: reason,
        biometricOnly: true,
      );
      if (authenticated) return true;
    } catch (_) {
      // Fall back to passphrase verification dialog.
    }
  }

  if (!context.mounted) return false;
  final verified = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppColors.of(context).backgroundOverlay,
    builder: (_) => const _KeyExportPassphraseDialog(),
  );
  // Allow dialog exit animation before disposing or opening protected content.
  await Future<void>.delayed(const Duration(milliseconds: 120));
  return verified ?? false;
}

/// Opens a wallet-scoped modal displaying all viewing keys for [wallet].
///
/// Purpose: Allows inspecting both Sapling (`zxviews1…`) and Ironwood
/// (`pirate-extended-viewing-key1…`) viewing keys for [wallet] without mutating
/// the active wallet selection.
/// Inputs: [context], [ref], and target [wallet].
/// Outputs: Completes when the dialog is dismissed.
/// Side effects: Requires biometric/passphrase auth and enables screenshot
/// protection while keys are visible.
Future<void> showWalletViewingKeysDialog(
  BuildContext context, {
  required WalletMeta wallet,
}) async {
  final authorized = await authorizeSensitiveKeyOperation(
    context,
    reason: 'Verify identity to export keys'.tr,
  );
  if (!authorized || !context.mounted) return;

  await _showWalletKeyExportDialog(
    context,
    wallet: wallet,
    scope: KeyExportScope.viewingOnly,
  );
}

/// Opens a wallet-scoped warning and authentication gate, then displays all
/// spendable private keys for [wallet].
///
/// Purpose: Gives users a direct, clearly warned path from `...` to back up
/// spending keys, especially separately imported spending keys not covered by a
/// recovery phrase.
/// Inputs: [context], [ref], and target [wallet].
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

  final authorized = await authorizeSensitiveKeyOperation(
    context,
    reason: 'Verify identity to export keys'.tr,
  );
  if (!authorized || !context.mounted) return;

  await _showWalletKeyExportDialog(
    context,
    wallet: wallet,
    scope: KeyExportScope.spendingOnly,
  );
}

/// Shows categorized key material for a single [keyGroup] already exported via
/// FFI, used by `KeyDetailScreen`.
Future<void> showCategorizedKeyGroupExportDialog(
  BuildContext context, {
  required KeyGroupInfo keyGroup,
  required KeyExportInfo export,
  String? walletName,
}) async {
  final protection = ScreenshotProtection.protect();
  try {
    await PDialog.show<void>(
      context: context,
      title: 'Export keys'.tr,
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.68,
        ),
        child: SingleChildScrollView(
          child: CategorizedKeyExportContent(
            entries: [(keyGroup: keyGroup, export: export)],
            scope: KeyExportScope.allAvailable,
            walletName: walletName,
          ),
        ),
      ),
      actions: [PDialogAction(label: 'Close'.tr)],
    );
  } finally {
    protection.dispose();
  }
}

Future<void> _showWalletKeyExportDialog(
  BuildContext context, {
  required WalletMeta wallet,
  required KeyExportScope scope,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final isDecoy = container.read(decoyModeProvider);
  try {
    final groups = isDecoy
        ? DecoyData.keyGroups()
        : await FfiBridge.listKeyGroups(wallet.id);
    final activeGroups = groups.where((g) => g.archivedAtHeight == null).where((
      g,
    ) {
      if (scope == KeyExportScope.spendingOnly) {
        return g.spendable;
      }
      return true;
    }).toList();

    final entries = <({KeyGroupInfo keyGroup, KeyExportInfo export})>[];
    for (final group in activeGroups) {
      final exported = isDecoy
          ? DecoyData.exportKeyGroup(group.id)
          : await FfiBridge.exportKeyGroupKeys(
              walletId: wallet.id,
              keyId: group.id,
            );
      final hasMatching = switch (scope) {
        KeyExportScope.viewingOnly =>
          (exported.saplingViewingKey?.isNotEmpty ?? false) ||
              (exported.ironwoodViewingKey?.isNotEmpty ?? false),
        KeyExportScope.spendingOnly =>
          (exported.saplingSpendingKey?.isNotEmpty ?? false) ||
              (exported.ironwoodSpendingKey?.isNotEmpty ?? false),
        KeyExportScope.allAvailable =>
          (exported.saplingViewingKey?.isNotEmpty ?? false) ||
              (exported.ironwoodViewingKey?.isNotEmpty ?? false) ||
              (exported.saplingSpendingKey?.isNotEmpty ?? false) ||
              (exported.ironwoodSpendingKey?.isNotEmpty ?? false),
      };
      if (hasMatching) {
        entries.add((keyGroup: group, export: exported));
      }
    }

    if (!context.mounted) return;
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

    final protection = ScreenshotProtection.protect();
    try {
      await PDialog.show<void>(
        context: context,
        title: title,
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.68,
          ),
          child: SingleChildScrollView(
            child: CategorizedKeyExportContent(
              entries: entries,
              scope: scope,
              walletName: wallet.name,
            ),
          ),
        ),
        actions: [PDialogAction(label: 'Close'.tr)],
      );
    } finally {
      protection.dispose();
    }
  } catch (e) {
    if (!context.mounted) return;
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

/// Renders clearly separated Viewing Key (read-only) and Spending Key
/// (full spend authority) cards with Sapling vs. Ironwood guidance.
class CategorizedKeyExportContent extends StatelessWidget {
  const CategorizedKeyExportContent({
    required this.entries,
    required this.scope,
    this.walletName,
    super.key,
  });

  final List<({KeyGroupInfo keyGroup, KeyExportInfo export})> entries;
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
        _includeViewing &&
        entries.any(
          (e) =>
              (e.export.saplingViewingKey?.isNotEmpty ?? false) ||
              (e.export.ironwoodViewingKey?.isNotEmpty ?? false),
        );
    final hasAnySpending =
        _includeSpending &&
        entries.any(
          (e) =>
              (e.export.saplingSpendingKey?.isNotEmpty ?? false) ||
              (e.export.ironwoodSpendingKey?.isNotEmpty ?? false),
        );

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
                  if ((entry.export.saplingViewingKey?.isNotEmpty ?? false) ||
                      (entry.export.ironwoodViewingKey?.isNotEmpty ??
                          false)) ...[
                    if (entries.length > 1) ...[
                      Text(
                        _groupLabel(entry.keyGroup),
                        style: PTypography.labelMedium(
                          color: colors.gradientAStart,
                        ),
                      ),
                      const SizedBox(height: PSpacing.xs),
                    ],
                    if (entry.export.saplingViewingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Sapling viewing key'.tr,
                        value: entry.export.saplingViewingKey!,
                        dataType: ClipboardDataType.viewingKey,
                      ),
                    if (entry.export.ironwoodViewingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Ironwood viewing key'.tr,
                        value: entry.export.ironwoodViewingKey!,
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
                  if ((entry.export.saplingSpendingKey?.isNotEmpty ?? false) ||
                      (entry.export.ironwoodSpendingKey?.isNotEmpty ??
                          false)) ...[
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
                    if (entry.export.saplingSpendingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Sapling spending key'.tr,
                        value: entry.export.saplingSpendingKey!,
                        dataType: ClipboardDataType.spendingKey,
                      ),
                    if (entry.export.ironwoodSpendingKey?.isNotEmpty ?? false)
                      _KeyCopyField(
                        label: 'Ironwood spending key'.tr,
                        value: entry.export.ironwoodSpendingKey!,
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

class _KeyExportPassphraseDialog extends StatefulWidget {
  const _KeyExportPassphraseDialog();

  @override
  State<_KeyExportPassphraseDialog> createState() =>
      _KeyExportPassphraseDialogState();
}

class _KeyExportPassphraseDialogState
    extends State<_KeyExportPassphraseDialog> {
  final _controller = TextEditingController();
  bool _isVerifying = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final passphrase = _controller.text.trim();
    if (passphrase.isEmpty) {
      setState(() => _error = 'Enter your passphrase'.tr);
      return;
    }
    setState(() {
      _isVerifying = true;
      _error = null;
    });
    try {
      final ok = await FfiBridge.verifyAppPassphrase(passphrase);
      if (!mounted) return;
      if (ok) {
        _controller.clear();
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _error = 'Passphrase is incorrect'.tr;
        _isVerifying = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Unable to verify passphrase'.tr;
        _isVerifying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Dialog(
      backgroundColor: colors.backgroundElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusXL),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(PSpacing.dialogPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Verify passphrase'.tr,
                style: PTypography.heading4(color: colors.textPrimary),
              ),
              const SizedBox(height: PSpacing.sm),
              Text(
                'Enter your app passphrase to continue.'.tr,
                style: PTypography.bodySmall(color: colors.textSecondary),
              ),
              const SizedBox(height: PSpacing.md),
              PInput(
                controller: _controller,
                label: 'Passphrase'.tr,
                obscureText: true,
                sensitive: true,
                autofocus: true,
                enabled: !_isVerifying,
                errorText: _error,
                onSubmitted: (_) => _verify(),
              ),
              const SizedBox(height: PSpacing.lg),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: PSpacing.sm,
                runSpacing: PSpacing.sm,
                children: [
                  PButton(
                    onPressed: _isVerifying
                        ? null
                        : () => Navigator.of(context).pop(false),
                    variant: PButtonVariant.outline,
                    text: 'Cancel'.tr,
                  ),
                  PButton(
                    onPressed: _isVerifying ? null : _verify,
                    loading: _isVerifying,
                    text: 'Verify'.tr,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
