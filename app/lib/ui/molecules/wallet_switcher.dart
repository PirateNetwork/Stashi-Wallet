import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/wallet_error_messages.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/platform/platform_utils.dart';
import '../../core/ffi/generated/models.dart' show WalletMeta;
import '../../core/providers/wallet_providers.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../features/keys/key_capabilities.dart';
import '../../features/keys/widgets/key_export_sheet.dart';
import '../../features/onboarding/onboarding_flow.dart';
import '../../features/settings/widgets/wallet_rescan_dialog.dart';
import '../atoms/p_badge.dart';
import '../atoms/p_button.dart';
import '../atoms/p_input.dart';
import '../atoms/p_text_button.dart';
import '../atoms/p_icon.dart';
import '../state/balance_visibility_provider.dart';
import '../../core/formatting/arrr_amount.dart';
import '../molecules/inline_explain.dart';
import '../molecules/p_bottom_sheet.dart';
import '../molecules/p_dialog.dart';
import '../../core/i18n/arb_text_localizer.dart';

class WalletSwitcherButton extends ConsumerWidget {
  const WalletSwitcherButton({
    super.key,
    this.compact = false,
    this.fullWidth = false,
  });

  final bool compact;
  final bool fullWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final walletMeta = ref.watch(activeWalletMetaProvider);
    final label = walletMeta?.name ?? 'Wallets'.tr;
    final isWatchOnly = walletMeta?.watchOnly ?? false;
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (compact ? PTypography.labelSmall : PTypography.labelMedium)(
        color: AppColors.of(context).textPrimary,
      ),
    );

    return InkWell(
      onTap: () => _showSwitcher(context, ref),
      borderRadius: BorderRadius.circular(PSpacing.radiusMD),
      child: Container(
        width: fullWidth ? double.infinity : null,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? PSpacing.sm : PSpacing.md,
          vertical: compact ? PSpacing.xs : PSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        ),
        child: Row(
          mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
          children: [
            PIcon(
              Icons.account_balance_wallet_outlined,
              size: compact ? PSpacing.iconSM : PSpacing.iconMD,
              color: AppColors.of(context).textSecondary,
            ),
            SizedBox(width: compact ? PSpacing.xs : PSpacing.sm),
            if (fullWidth)
              Expanded(child: labelText)
            else
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: labelText,
                ),
              ),
            if (isWatchOnly && !compact) ...[
              const SizedBox(width: PSpacing.xs),
              PBadge(
                label: 'View'.tr,
                variant: PBadgeVariant.info,
                size: PBadgeSize.small,
              ),
            ],
            const SizedBox(width: PSpacing.xs),
            PIcon(
              Icons.expand_more,
              size: compact ? PSpacing.iconSM : PSpacing.iconMD,
              color: AppColors.of(context).textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSwitcher(BuildContext context, WidgetRef ref) async {
    if (isDesktopPlatform) {
      await PDialog.show<void>(
        context: context,
        title: 'Wallets'.tr,
        content: const Padding(
          // Keep cards and their actions clear of the desktop scrollbar.
          padding: EdgeInsetsDirectional.only(end: PSpacing.md),
          child: WalletManagementList(),
        ),
        actions: [
          PDialogAction(label: 'Close'.tr, variant: PButtonVariant.outline),
        ],
      );
      return;
    }

    await PBottomSheet.show<void>(
      context: context,
      title: 'Wallets'.tr,
      content: const WalletManagementList(),
    );
  }
}

class WalletManagementList extends ConsumerWidget {
  const WalletManagementList({super.key, this.inventory = false});
  final bool inventory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final walletsAsync = ref.watch(walletsProvider);
    final activeWalletId = ref.watch(activeWalletProvider);

    return walletsAsync.when(
      data: (wallets) {
        if (wallets.isEmpty) {
          return _EmptyWalletState(
            onAddWallet: () => _startAddWalletFlow(context, ref),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...wallets.map((wallet) {
              final inventoryAsync = wallet.watchOnly
                  ? null
                  : ref.watch(walletKeyGroupsProvider(wallet.id));
              final inventoryState = WalletKeyInventoryState.resolve(
                wallet: wallet,
                inventory: inventoryAsync,
              );
              return Padding(
                key: ValueKey('wallet-inventory-${wallet.id}'),
                padding: const EdgeInsets.only(bottom: PSpacing.sm),
                child: _WalletRow(
                  wallet: wallet,
                  inventoryState: inventoryState,
                  isActive: wallet.id == activeWalletId,
                  inventory: inventory,
                  onSelect: () async {
                    if (wallet.id != activeWalletId) {
                      try {
                        await ref
                            .read(activeWalletProvider.notifier)
                            .setActiveWallet(wallet.id);
                      } catch (e) {
                        if (context.mounted) {
                          _showSnack(context, 'Could not switch wallet: $e');
                        }
                        return;
                      }
                    }
                    if (!context.mounted) return;
                    if (!inventory && Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    }
                  },
                  onAction: (action) => _handleOverflowAction(
                    context,
                    ref,
                    wallet: wallet,
                    inventoryState: inventoryState,
                    action: action,
                  ),
                ),
              );
            }),
            const SizedBox(height: PSpacing.md),
            PButton(
              onPressed: () => _startAddWalletFlow(context, ref),
              variant: PButtonVariant.outline,
              fullWidth: true,
              icon: const PIcon(Icons.add),
              text: 'Add wallet'.tr,
            ),
            const SizedBox(height: PSpacing.sm),
            PTextButton(
              label: 'Import view only wallet'.tr,
              trailingIcon: Icons.visibility_outlined,
              onPressed: () => _startWatchOnlyFlow(context, ref),
              fullWidth: true,
              wrapLabel: true,
              variant: PTextButtonVariant.subtle,
            ),
          ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _WalletErrorState(
        message: error.toString(),
        onRetry: () => ref.invalidate(walletsProvider),
      ),
    );
  }

  void _startAddWalletFlow(BuildContext context, WidgetRef ref) {
    ref.read(onboardingControllerProvider.notifier).reset();
    _pushFromWalletList(context, '/onboarding/create-or-import');
  }

  void _startWatchOnlyFlow(BuildContext context, WidgetRef ref) {
    _pushFromWalletList(context, '/onboarding/import-ivk');
  }

  void _pushFromWalletList(BuildContext context, String location) {
    final router = GoRouter.maybeOf(context);
    if (!inventory && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    router?.push(location);
  }

  BuildContext _dismissSwitcherIfModal(BuildContext context) {
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    if (!inventory && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    return rootContext;
  }

  Future<void> _handleOverflowAction(
    BuildContext context,
    WidgetRef ref, {
    required WalletMeta wallet,
    required WalletKeyInventoryState inventoryState,
    required WalletOverflowAction action,
  }) async {
    final query = <String, String>{'walletId': wallet.id};

    switch (action) {
      case WalletOverflowAction.keysAndAddresses:
        _pushFromWalletList(
          context,
          Uri(path: '/settings/keys', queryParameters: query).toString(),
        );
        return;
      case WalletOverflowAction.viewingKeys:
        final hostContext = _dismissSwitcherIfModal(context);
        if (!hostContext.mounted) return;
        await showWalletViewingKeysDialog(hostContext, ref, wallet: wallet);
        return;
      case WalletOverflowAction.birthdayHeight:
        _pushFromWalletList(
          context,
          Uri(
            path: '/settings/birthday-height',
            queryParameters: query,
          ).toString(),
        );
        return;
      case WalletOverflowAction.rescan:
        final hostContext = _dismissSwitcherIfModal(context);
        if (!hostContext.mounted) return;
        await showWalletRescanDialog(hostContext, ref, wallet: wallet);
        return;
      case WalletOverflowAction.retryInventory:
        if (!wallet.watchOnly) {
          ref.invalidate(walletKeyGroupsProvider(wallet.id));
        }
        return;
      case WalletOverflowAction.backupSeed:
        if (inventoryState is! WalletKeyInventoryReady ||
            !inventoryState.capabilities.hasSeed) {
          return;
        }
        _pushFromWalletList(
          context,
          Uri(path: '/settings/export-seed', queryParameters: query).toString(),
        );
        return;
      case WalletOverflowAction.exportSpendingKeys:
        if (inventoryState is! WalletKeyInventoryReady ||
            !inventoryState.capabilities.hasSpendableKeys) {
          return;
        }
        final hostContext = _dismissSwitcherIfModal(context);
        if (!hostContext.mounted) return;
        await showWalletSpendingKeysDialog(hostContext, ref, wallet: wallet);
        return;
      case WalletOverflowAction.rename:
        await _renameWallet(context, ref, wallet);
        return;
      case WalletOverflowAction.delete:
        await _deleteWallet(context, ref, wallet);
        return;
    }
  }

  Future<void> _renameWallet(
    BuildContext context,
    WidgetRef ref,
    WalletMeta wallet,
  ) async {
    var enteredName = wallet.name;

    final confirmed = await PDialog.show<bool>(
      context: context,
      title: 'Rename wallet'.tr,
      content: PInput(
        value: wallet.name,
        onChanged: (value) => enteredName = value,
        label: 'Wallet name'.tr,
        hint: 'e.g. Savings'.tr,
        autofocus: true,
      ),
      actions: [
        PDialogAction(label: 'Cancel'.tr, variant: PButtonVariant.outline),
        PDialogAction<bool>(label: 'Save'.tr, result: true),
      ],
    );

    if (confirmed ?? false) {
      final newName = enteredName.trim();
      if (newName.isEmpty || newName == wallet.name) {
        return;
      }

      try {
        await FfiBridge.renameWallet(wallet.id, newName);
        ref.read(refreshWalletsProvider)();
      } catch (e) {
        if (!context.mounted) return;
        _showSnack(context, 'Could not rename wallet: $e');
      }
    }
  }

  Future<void> _deleteWallet(
    BuildContext context,
    WidgetRef ref,
    WalletMeta wallet,
  ) async {
    if (!wallet.watchOnly) {
      // Force a fresh inventory read so newly imported keys are reflected in
      // the recovery instructions before allowing destructive removal.
      ref.invalidate(walletKeyGroupsProvider(wallet.id));
    }

    final confirmedCapabilities =
        await showDialog<WalletKeyInventoryCapabilities>(
          context: context,
          barrierDismissible: true,
          barrierColor: AppColors.of(context).backgroundOverlay,
          builder: (_) => _RemoveWalletDialog(wallet: wallet),
        );

    if (confirmedCapabilities == null ||
        confirmedCapabilities.walletId != wallet.id) {
      return;
    }

    if (!wallet.watchOnly) {
      final latestState = WalletKeyInventoryState.resolve(
        wallet: wallet,
        inventory: ref.read(walletKeyGroupsProvider(wallet.id)),
      );
      if (latestState is! WalletKeyInventoryReady ||
          latestState.capabilities.walletId != wallet.id ||
          latestState.capabilities.recoveryRequirement !=
              confirmedCapabilities.recoveryRequirement) {
        if (context.mounted) {
          _showSnack(
            context,
            'Wallet keys changed before removal. Review the updated backup warning and try again.'
                .tr,
          );
        }
        return;
      }
    }

    try {
      await FfiBridge.deleteWallet(wallet.id);
      ref.invalidate(walletKeyGroupsProvider(wallet.id));
      ref.read(refreshWalletsProvider)();
      ref.invalidate(walletsExistProvider);

      final newActive = await FfiBridge.getActiveWallet();
      final notifier = ref.read(activeWalletProvider.notifier);
      if (newActive == null) {
        notifier.clearActiveWallet();
        ref.read(appUnlockedProvider.notifier).unlocked = false;
        ref.read(onboardingControllerProvider.notifier).reset();
        if (context.mounted) {
          context.go('/onboarding/welcome');
        }
      } else {
        await notifier.setActiveWallet(newActive);
      }
    } catch (e) {
      if (!context.mounted) return;
      _showSnack(
        context,
        walletOperationErrorMessage(
          e,
          fallback: 'Could not remove wallet. Please try again.'.tr,
        ),
      );
    }
  }

  void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.of(context).error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class _RemoveWalletDialog extends ConsumerWidget {
  const _RemoveWalletDialog({required this.wallet});

  final WalletMeta wallet;

  String _recoveryWarning(WalletRecoveryRequirement requirement) {
    final args = {'walletName': wallet.name};
    return switch (requirement) {
      WalletRecoveryRequirement.viewingKeyOnly =>
        'This removes "{walletName}" from this device. You will need its viewing key to add it again.'
            .trArgs(args),
      WalletRecoveryRequirement.recoveryPhraseOnly =>
        'This deletes "{walletName}" from this device. Make sure you have the seed saved if you want it back.'
            .trArgs(args),
      WalletRecoveryRequirement.importedSpendingKeysOnly =>
        'This deletes "{walletName}" from this device. Make sure you have exported its spending keys offline if you want it back.'
            .trArgs(args),
      WalletRecoveryRequirement.recoveryPhraseAndImportedSpendingKeys =>
        'This deletes "{walletName}" from this device. Save both your recovery phrase and any separately imported spending keys. Your seed phrase alone cannot restore imported keys.'
            .trArgs(args),
      WalletRecoveryRequirement.verifyKeysBeforeRemoval =>
        'This deletes "{walletName}" from this device. Verify your backups under Keys & addresses before removing it.'
            .trArgs(args),
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final inventoryAsync = wallet.watchOnly
        ? null
        : ref.watch(walletKeyGroupsProvider(wallet.id));
    final inventoryState = WalletKeyInventoryState.resolve(
      wallet: wallet,
      inventory: inventoryAsync,
    );

    final Widget body;
    final List<Widget> actionButtons;

    switch (inventoryState) {
      case WalletKeyInventoryLoading():
        body = Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: PSpacing.sm),
            Expanded(
              child: Text(
                'Checking wallet keys before removal...'.tr,
                style: PTypography.bodyMedium(color: colors.textSecondary),
              ),
            ),
          ],
        );
        actionButtons = [
          PButton(
            onPressed: () => Navigator.of(context).pop(),
            variant: PButtonVariant.outline,
            child: Text('Cancel'.tr),
          ),
        ];
      case WalletKeyInventoryError():
        body = Text(
          "Could not verify this wallet's keys before removing it. Retry before removing so you do not lose separately imported keys."
              .tr,
          style: PTypography.bodyMedium(color: colors.textSecondary),
        );
        actionButtons = [
          PButton(
            onPressed: () => Navigator.of(context).pop(),
            variant: PButtonVariant.outline,
            child: Text('Cancel'.tr),
          ),
          PButton(
            onPressed: () => ref.invalidate(walletKeyGroupsProvider(wallet.id)),
            variant: PButtonVariant.primary,
            child: Text('Retry'.tr),
          ),
        ];
      case WalletKeyInventoryReady(:final capabilities)
          when capabilities.walletId != wallet.id:
        body = Text(
          "Could not verify this wallet's keys before removing it. Retry before removing so you do not lose separately imported keys."
              .tr,
          style: PTypography.bodyMedium(color: colors.textSecondary),
        );
        actionButtons = [
          PButton(
            onPressed: () => Navigator.of(context).pop(),
            variant: PButtonVariant.outline,
            child: Text('Cancel'.tr),
          ),
          PButton(
            onPressed: () => ref.invalidate(walletKeyGroupsProvider(wallet.id)),
            variant: PButtonVariant.primary,
            child: Text('Retry'.tr),
          ),
        ];
      case WalletKeyInventoryReady(:final capabilities):
        body = Text(
          _recoveryWarning(capabilities.recoveryRequirement),
          style: PTypography.bodyMedium(color: colors.textSecondary),
        );
        actionButtons = [
          PButton(
            onPressed: () => Navigator.of(context).pop(),
            variant: PButtonVariant.outline,
            child: Text('Cancel'.tr),
          ),
          PButton(
            onPressed: () => Navigator.of(context).pop(capabilities),
            variant: PButtonVariant.danger,
            child: Text('Remove'.tr),
          ),
        ];
    }

    final maxHeight = MediaQuery.of(context).size.height * 0.84;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width < 400 ? 16 : 40,
        vertical: 24,
      ),
      backgroundColor: colors.backgroundElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusXL),
      ),
      child: Container(
        constraints: BoxConstraints(maxWidth: 500, maxHeight: maxHeight),
        padding: EdgeInsets.all(PSpacing.dialogPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SelectionArea(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Remove wallet?'.tr,
                        style: PTypography.heading4(color: colors.textPrimary),
                      ),
                      SizedBox(height: PSpacing.md),
                      body,
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: PSpacing.lg),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: PSpacing.sm,
                runSpacing: PSpacing.sm,
                children: actionButtons,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow({
    required this.wallet,
    required this.inventoryState,
    required this.isActive,
    required this.onSelect,
    required this.onAction,
    this.inventory = false,
  });

  final WalletMeta wallet;
  final WalletKeyInventoryState inventoryState;
  final bool isActive;
  final VoidCallback onSelect;
  final ValueChanged<WalletOverflowAction> onAction;
  final bool inventory;

  String _accessSummary() {
    final String base;
    switch (inventoryState) {
      case WalletKeyInventoryLoading():
        base = 'Checking keys...'.tr;
      case WalletKeyInventoryError():
        base = 'Could not load key details'.tr;
      case WalletKeyInventoryReady(:final capabilities):
        if (capabilities.isWatchOnly) {
          base = 'View only'.tr;
        } else if (!capabilities.hasSeed &&
            capabilities.hasImportedSpendingKeys) {
          base = 'Imported key'.tr;
        } else if (capabilities.hasSeed &&
            capabilities.hasImportedSpendingKeys) {
          base = 'Seed + imported keys'.tr;
        } else if (!capabilities.hasAnyKeys) {
          base = 'No keys found'.tr;
        } else {
          return inventory && isActive ? 'Selected wallet'.tr : 'Full access'.tr;
        }
    }
    return inventory && isActive ? '$base · ${'Selected wallet'.tr}' : base;
  }

  PopupMenuItem<WalletOverflowAction> _groupHeader(
    BuildContext context,
    String title,
  ) {
    return PopupMenuItem<WalletOverflowAction>(
      enabled: false,
      height: 24,
      child: Text(
        title,
        style: PTypography.labelSmall(
          color: AppColors.of(context).textTertiary,
        ),
      ),
    );
  }

  PopupMenuItem<WalletOverflowAction> _menuItem(
    BuildContext context, {
    required WalletOverflowAction value,
    required IconData icon,
    required String label,
    bool destructive = false,
  }) {
    final colors = AppColors.of(context);
    final foreground = destructive ? colors.error : colors.textPrimary;
    final iconColor = destructive ? colors.error : colors.textSecondary;
    return PopupMenuItem<WalletOverflowAction>(
      value: value,
      height: 40,
      child: Row(
        children: [
          PIcon(icon, size: 18, color: iconColor),
          const SizedBox(width: PSpacing.sm),
          Flexible(
            child: Text(
              label,
              style: PTypography.bodyMedium(color: foreground),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final background = isActive && !inventory
        ? AppColors.of(context).selectedBackground
        : AppColors.of(context).backgroundSurface;
    final border = inventory
        ? Colors.transparent
        : isActive
        ? AppColors.of(context).selectedBorder
        : AppColors.of(context).borderDefault;

    return InkWell(
      onTap: onSelect,
      borderRadius: BorderRadius.circular(PSpacing.radiusMD),
      child: Container(
        padding: EdgeInsets.all(inventory ? 22 : PSpacing.md),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(
            inventory ? 24 : PSpacing.radiusMD,
          ),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PIcon(
                  wallet.watchOnly
                      ? Icons.visibility_outlined
                      : Icons.account_balance_wallet_outlined,
                  size: PSpacing.iconMD,
                  color: AppColors.of(context).textSecondary,
                ),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        wallet.name,
                        style: PTypography.labelLarge(
                          color: AppColors.of(context).textPrimary,
                        ),
                      ),
                      const SizedBox(height: PSpacing.xxs),
                      Text(
                        _accessSummary(),
                        style: PTypography.bodySmall(
                          color: AppColors.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isActive && !inventory)
                  PBadge(
                    label: 'Active'.tr,
                    variant: PBadgeVariant.success,
                    size: PBadgeSize.small,
                  ),
                const SizedBox(width: PSpacing.xs),
                PopupMenuButton<WalletOverflowAction>(
                  tooltip: 'Wallet actions'.tr,
                  icon: PIcon(
                    Icons.more_horiz,
                    color: AppColors.of(context).textSecondary,
                  ),
                  color: AppColors.of(context).backgroundElevated,
                  onSelected: onAction,
                  itemBuilder: (menuContext) => [
                    _groupHeader(menuContext, 'Inspect & sync'.tr),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.keysAndAddresses,
                      icon: Icons.vpn_key_outlined,
                      label: 'Keys & addresses'.tr,
                    ),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.viewingKeys,
                      icon: Icons.visibility_outlined,
                      label: 'Viewing keys'.tr,
                    ),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.birthdayHeight,
                      icon: Icons.cake_outlined,
                      label: 'Birthday height'.tr,
                    ),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.rescan,
                      icon: Icons.refresh_outlined,
                      label: 'Rescan blockchain'.tr,
                    ),
                    if (inventoryState case WalletKeyInventoryReady(
                      :final capabilities,
                    ) when capabilities.hasSeed ||
                        capabilities.hasSpendableKeys) ...[
                      const PopupMenuDivider(height: 10),
                      _groupHeader(menuContext, 'Backup & keys'.tr),
                      if (capabilities.hasSeed)
                        _menuItem(
                          menuContext,
                          value: WalletOverflowAction.backupSeed,
                          icon: Icons.shield_outlined,
                          label: 'Backup seed phrase'.tr,
                        ),
                      if (capabilities.hasSpendableKeys)
                        _menuItem(
                          menuContext,
                          value: WalletOverflowAction.exportSpendingKeys,
                          icon: Icons.key_outlined,
                          label: 'Export spending keys'.tr,
                        ),
                    ] else if (inventoryState is WalletKeyInventoryError) ...[
                      const PopupMenuDivider(height: 10),
                      _menuItem(
                        menuContext,
                        value: WalletOverflowAction.retryInventory,
                        icon: Icons.refresh_outlined,
                        label: 'Retry key check'.tr,
                      ),
                    ],
                    const PopupMenuDivider(height: 10),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.rename,
                      icon: Icons.edit_outlined,
                      label: 'Rename'.tr,
                    ),
                    const PopupMenuDivider(height: 10),
                    _menuItem(
                      menuContext,
                      value: WalletOverflowAction.delete,
                      icon: Icons.delete_outline,
                      label: 'Remove'.tr,
                      destructive: true,
                    ),
                  ],
                ),
              ],
            ),
            if (inventory && isActive) ...[
              const SizedBox(height: 24),
              const _SelectedWalletBalance(),
              const SizedBox(height: 22),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  if (!wallet.watchOnly)
                    PButton(
                      text: 'Send'.tr,
                      icon: const PIcon(Icons.north_east),
                      onPressed: () => context.push('/send'),
                    ),
                  PButton(
                    text: 'Receive'.tr,
                    icon: const PIcon(Icons.south_west),
                    variant: PButtonVariant.secondary,
                    onPressed: () => context.push('/receive'),
                  ),
                ],
              ),
              if (wallet.watchOnly) ...[
                const SizedBox(height: 14),
                InlineExplain(
                  icon: Icons.visibility_outlined,
                  text:
                      'View-only wallet: monitors incoming payments and generates receive addresses. Cannot spend, swap, or export a seed phrase.'
                          .tr,
                ),
              ],
              const SizedBox(height: 16),
              Material(
                color: Colors.transparent,
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: Text(
                    'Accounts & addresses'.tr,
                    style: PTypography.labelLarge(
                      color: AppColors.of(context).textPrimary,
                    ),
                  ),
                  trailing: PIcon(
                    Icons.expand_more,
                    color: AppColors.of(context).textSecondary,
                  ),
                  children: [
                    PTextButton(
                      label: 'Manage keys & addresses'.tr,
                      onPressed: () => context.push(
                        Uri(
                          path: '/settings/keys',
                          queryParameters: {'walletId': wallet.id, 'walletName': wallet.name},
                        ).toString(),
                      ),
                      fullWidth: true,
                      wrapLabel: true,
                    ),
                    PTextButton(
                      label: 'View only wallet'.tr,
                      onPressed: () => context.push('/settings/watch-only'),
                      fullWidth: true,
                      wrapLabel: true,
                    ),
                    if (inventoryState case WalletKeyInventoryReady(
                      :final capabilities,
                    ) when capabilities.hasSeed)
                      PTextButton(
                        label: 'Backup seed phrase'.tr,
                        onPressed: () => context.push(
                          Uri(
                            path: '/settings/export-seed',
                            queryParameters: {'walletId': wallet.id, 'walletName': wallet.name},
                          ).toString(),
                        ),
                        fullWidth: true,
                        wrapLabel: true,
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Actions exposed by the per-wallet `...` overflow menu.
enum WalletOverflowAction {
  keysAndAddresses,
  viewingKeys,
  birthdayHeight,
  rescan,
  retryInventory,
  backupSeed,
  exportSpendingKeys,
  rename,
  delete,
}

class _SelectedWalletBalance extends ConsumerWidget {
  const _SelectedWalletBalance();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(balancesHiddenProvider);
    final balance = ref.watch(balanceStreamProvider);
    return balance.when(
      data: (value) {
        final amount = value == null
            ? null
            : formatArrrAtomic(
                value.total,
                minimumFractionDigits: 8,
                groupThousands: true,
              );
        final visible = hidden
            ? '••••••••'
            : amount == null
            ? 'Balance unavailable'.tr
            : '$amount ARRR';
        final split = amount?.indexOf('.') ?? -1;
        final style =
            PTypography.heading2(color: AppColors.of(context).textPrimary)
                .copyWith(
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                );
        return Semantics(
          label: visible,
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text.rich(
                TextSpan(
                  style: style,
                  children: [
                    if (!hidden &&
                        amount != null &&
                        split > 0 &&
                        amount.substring(0, split) != '0') ...[
                      TextSpan(text: amount.substring(0, split)),
                      TextSpan(
                        text: amount.substring(split),
                        style: style.copyWith(fontSize: 22),
                      ),
                      TextSpan(
                        text: ' ARRR',
                        style: style.copyWith(fontSize: 11),
                      ),
                    ] else
                      TextSpan(text: visible),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        );
      },
      loading: () =>
          Text('Loading balance...'.tr, style: PTypography.bodyMedium()),
      error: (_, _) =>
          Text('Balance unavailable'.tr, style: PTypography.bodyMedium()),
    );
  }
}

class _EmptyWalletState extends StatelessWidget {
  const _EmptyWalletState({required this.onAddWallet});

  final VoidCallback onAddWallet;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'No wallets yet.'.tr,
          style: PTypography.heading4(color: AppColors.of(context).textPrimary),
        ),
        const SizedBox(height: PSpacing.xs),
        Text(
          'Create a new wallet or import an existing one.'.tr,
          style: PTypography.bodyMedium(
            color: AppColors.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: PSpacing.lg),
        PButton(
          onPressed: onAddWallet,
          icon: const PIcon(Icons.add),
          text: 'Add wallet'.tr,
          fullWidth: true,
        ),
      ],
    );
  }
}

class _WalletErrorState extends StatelessWidget {
  const _WalletErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Could not load wallets.'.tr,
          style: PTypography.heading4(color: AppColors.of(context).textPrimary),
        ),
        const SizedBox(height: PSpacing.xs),
        Text(
          message,
          style: PTypography.bodySmall(
            color: AppColors.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: PSpacing.md),
        PButton(
          onPressed: onRetry,
          variant: PButtonVariant.outline,
          text: 'Try again'.tr,
          fullWidth: true,
        ),
      ],
    );
  }
}
