import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ffi/ffi_bridge.dart';
import '../../core/platform/platform_utils.dart';
import '../../core/ffi/generated/models.dart' show WalletMeta;
import '../../core/providers/wallet_providers.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../features/onboarding/onboarding_flow.dart';
import '../atoms/p_badge.dart';
import '../atoms/p_button.dart';
import '../atoms/p_input.dart';
import '../atoms/p_text_button.dart';
import '../atoms/p_icon.dart';
import '../state/balance_visibility_provider.dart';
import '../../core/formatting/arrr_amount.dart';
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
            ...wallets.map(
              (wallet) => Padding(
                key: ValueKey('wallet-inventory-${wallet.id}'),
                padding: const EdgeInsets.only(bottom: PSpacing.sm),
                child: _WalletRow(
                  wallet: wallet,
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
                  onRename: () => _renameWallet(context, ref, wallet),
                  onDelete: () => _deleteWallet(context, ref, wallet),
                ),
              ),
            ),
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
    context.push('/onboarding/create-or-import');
  }

  void _startWatchOnlyFlow(BuildContext context, WidgetRef ref) {
    context.push('/onboarding/import-ivk');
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
    final confirmed = await PDialog.show<bool>(
      context: context,
      title: 'Remove wallet?'.tr,
      content: Text(
        'This deletes "{walletName}" from this device. Make sure you have the seed saved if you want it back.'
            .trArgs({'walletName': wallet.name}),
        style: PTypography.bodyMedium(
          color: AppColors.of(context).textSecondary,
        ),
      ),
      actions: [
        PDialogAction(label: 'Cancel'.tr, variant: PButtonVariant.outline),
        PDialogAction<bool>(
          label: 'Remove'.tr,
          variant: PButtonVariant.danger,
          result: true,
        ),
      ],
    );

    if (confirmed ?? false) {
      try {
        await FfiBridge.deleteWallet(wallet.id);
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
        _showSnack(context, 'Could not remove wallet: $e');
      }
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

class _WalletRow extends StatelessWidget {
  const _WalletRow({
    required this.wallet,
    required this.isActive,
    required this.onSelect,
    required this.onRename,
    required this.onDelete,
    this.inventory = false,
  });

  final WalletMeta wallet;
  final bool isActive;
  final VoidCallback onSelect;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final bool inventory;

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
                        wallet.watchOnly
                            ? (inventory && isActive
                                  ? '${'View only'.tr} · ${'Selected wallet'.tr}'
                                  : 'View only'.tr)
                            : inventory && isActive
                            ? 'Selected wallet'.tr
                            : 'Full access'.tr,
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
                PopupMenuButton<_WalletAction>(
                  icon: PIcon(
                    Icons.more_horiz,
                    color: AppColors.of(context).textSecondary,
                  ),
                  color: AppColors.of(context).backgroundElevated,
                  onSelected: (action) {
                    switch (action) {
                      case _WalletAction.rename:
                        onRename();
                        break;
                      case _WalletAction.delete:
                        onDelete();
                        break;
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: _WalletAction.rename,
                      child: Text('Rename'.tr),
                    ),
                    PopupMenuItem(
                      value: _WalletAction.delete,
                      child: Text(
                        'Remove'.tr,
                        style: TextStyle(color: AppColors.of(context).error),
                      ),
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
                      onPressed: () => context.push('/settings/keys'),
                      fullWidth: true,
                      wrapLabel: true,
                    ),
                    PTextButton(
                      label: 'View only wallet'.tr,
                      onPressed: () => context.push('/settings/watch-only'),
                      fullWidth: true,
                      wrapLabel: true,
                    ),
                    if (!wallet.watchOnly)
                      PTextButton(
                        label: 'Backup seed phrase'.tr,
                        onPressed: () => context.push(
                          Uri(
                            path: '/settings/export-seed',
                            queryParameters: {
                              'walletId': wallet.id,
                              'walletName': wallet.name,
                            },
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

enum _WalletAction { rename, delete }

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
