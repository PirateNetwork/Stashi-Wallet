import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/providers/wallet_sync_presentation_provider.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../atoms/p_button.dart';
import 'p_bottom_sheet.dart';
import 'p_dialog.dart';

/// A quiet sync summary with the same details on pointer, touch and keyboard.
class WalletSyncStatusAction extends ConsumerWidget {
  const WalletSyncStatusAction({this.child, super.key});

  static const actionKey = Key('wallet-sync-status-action');
  static const walletHeightKey = Key('wallet-sync-details-height');
  static const chainHeightKey = Key('wallet-sync-details-chain-height');

  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(walletSyncPresentationProvider);
    final summary = [
      status.stageName,
      '${'Current wallet block height'.tr}: ${_height(context, status.walletHeight)}',
      '${'Last known chain height'.tr}: ${_height(context, status.chainHeight)}',
    ].join('\n');
    return Tooltip(
      message: summary,
      triggerMode: TooltipTriggerMode.longPress,
      child: TextButton(
        key: actionKey,
        onPressed: () => _showDetails(context),
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: AppColors.of(context).textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(PSpacing.radiusXS),
          ),
        ),
        child:
            child ??
            Text(
              status.stageName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PTypography.caption(
                color: AppColors.of(context).textSecondary,
              ),
            ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    if (PSpacing.isHandset(MediaQuery.sizeOf(context))) {
      PBottomSheet.show<void>(
        context: context,
        title: 'Wallet sync status'.tr,
        content: const _WalletSyncDetails(),
        footer: SafeArea(
          top: false,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PButton(
              variant: PButtonVariant.secondary,
              text: 'Close'.tr,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      );
    } else {
      PDialog.show<void>(
        context: context,
        title: 'Wallet sync status'.tr,
        content: const _WalletSyncDetails(),
        actions: [
          PDialogAction<void>(
            label: 'Close'.tr,
            variant: PButtonVariant.secondary,
          ),
        ],
      );
    }
  }
}

String _height(BuildContext context, BigInt? height) => height == null
    ? 'Unavailable'.tr
    : MaterialLocalizations.of(context).formatDecimal(height.toInt());

class _WalletSyncDetails extends ConsumerWidget {
  const _WalletSyncDetails();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep an open sheet current while the engine follows new blocks. This
    // consumes the existing stream and never starts another network request.
    final status = ref.watch(walletSyncPresentationProvider);
    final colors = AppColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(status.stageName, style: PTypography.bodyMedium()),
        const SizedBox(height: PSpacing.lg),
        _HeightDetail(
          label: 'Current wallet block height'.tr,
          value: _height(context, status.walletHeight),
          valueKey: WalletSyncStatusAction.walletHeightKey,
        ),
        const SizedBox(height: PSpacing.md),
        Divider(color: colors.borderSubtle, height: 1),
        const SizedBox(height: PSpacing.md),
        _HeightDetail(
          label: 'Last known chain height'.tr,
          value: _height(context, status.chainHeight),
          valueKey: WalletSyncStatusAction.chainHeightKey,
        ),
      ],
    );
  }
}

class _HeightDetail extends StatelessWidget {
  const _HeightDetail({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: PTypography.bodySmall(
          color: AppColors.of(context).textSecondary,
        ),
      ),
      const SizedBox(height: PSpacing.xs),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          value,
          key: valueKey,
          maxLines: 1,
          softWrap: false,
          style: PTypography.heading3(color: AppColors.of(context).textPrimary)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    ],
  );
}
