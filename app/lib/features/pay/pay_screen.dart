import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/swaps/swap_availability.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_icon.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/state/balance_visibility_provider.dart';

/// The route remains /pay for saved links. Its content is now the real Wallets
/// inventory, using the same mutation handlers as the wallet switcher.
class PayScreen extends ConsumerWidget {
  const PayScreen({super.key, this.useScaffold = true});
  final bool useScaffold;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = PPageBody(
      maxWidth: 940,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Wallets'.tr,
                      maxLines: 1,
                      softWrap: false,
                      style: PTypography.heading1(
                        color: AppColors.of(context).textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: ref.watch(balancesHiddenProvider)
                    ? 'Show balance'.tr
                    : 'Hide balance'.tr,
                onPressed: () =>
                    ref.read(balancesHiddenProvider.notifier).toggle(),
                icon: PIcon(
                  ref.watch(balancesHiddenProvider)
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: AppColors.of(context).textSecondary,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          const WalletManagementList(inventory: true),
          const SizedBox(height: 36),
          Text(
            'Payment tools'.tr,
            style: PTypography.labelSmall(
              color: AppColors.of(context).textSecondary,
            ).copyWith(letterSpacing: 1),
          ),
          const SizedBox(height: 12),
          PaymentToolRow(
            title: 'Verify payment'.tr,
            detail: 'Check a shared payment proof'.tr,
            icon: Icons.fact_check_outlined,
            onTap: () => context.push('/payment-disclosure'),
          ),
          PaymentToolRow(
            title: 'Swap'.tr,
            detail: kKdfReloadedPreviewEnabled
                ? 'Browse swap markets'.tr
                : kAtomicSwapsEnabled
                ? 'Swap ARRR'.tr
                : 'Unavailable in this release'.tr,
            icon: Icons.swap_horiz,
            onTap: kAtomicSwapsEnabled || kKdfReloadedPreviewEnabled
                ? () => context.push('/swap')
                : null,
          ),
        ],
      ),
    );
    return useScaffold
        ? PScaffold(title: 'Wallets'.tr, body: content)
        : content;
  }
}

/// Secondary tools remain reachable from Home without displacing its primary
/// Send/Receive actions. Default retains all four actions for existing callers.
class PaySheet extends StatelessWidget {
  const PaySheet({
    required this.onSend,
    required this.onReceive,
    required this.onVerify,
    required this.onSwap,
    this.toolsOnly = false,
    super.key,
  });
  final VoidCallback onSend;
  final VoidCallback onReceive;
  final VoidCallback onVerify;
  final VoidCallback onSwap;
  final bool toolsOnly;
  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.of(context).backgroundSurface,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 3,
                  decoration: BoxDecoration(
                    color: AppColors.of(context).textDisabled,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Wallet tools'.tr,
                      style: PTypography.heading3(
                        color: AppColors.of(context).textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close'.tr,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const PIcon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!toolsOnly) ...[
                PaymentToolRow(
                  title: 'Send'.tr,
                  detail: 'Send ARRR'.tr,
                  icon: Icons.north_east,
                  onTap: onSend,
                ),
                PaymentToolRow(
                  title: 'Receive'.tr,
                  detail: 'Receive ARRR'.tr,
                  icon: Icons.south_west,
                  onTap: onReceive,
                ),
              ],
              PaymentToolRow(
                title: 'Verify payment'.tr,
                detail: 'Check a shared payment proof'.tr,
                icon: Icons.fact_check_outlined,
                onTap: onVerify,
              ),
              PaymentToolRow(
                title: 'Swap'.tr,
                detail: kKdfReloadedPreviewEnabled
                    ? 'Browse swap markets'.tr
                    : kAtomicSwapsEnabled
                    ? 'Swap ARRR'.tr
                    : 'Unavailable in this release'.tr,
                icon: Icons.swap_horiz,
                onTap: kAtomicSwapsEnabled || kKdfReloadedPreviewEnabled
                    ? onSwap
                    : null,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PaymentToolRow extends StatelessWidget {
  const PaymentToolRow({
    super.key,
    required this.title,
    required this.detail,
    required this.icon,
    this.onTap,
  });
  final String title;
  final String detail;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          children: [
            // Alignment slot and artwork size are separate. A tight wide slot
            // must never stretch a square glyph (the prototype's 34×20 defect).
            SizedBox(
              width: 34,
              child: Center(
                child: PIcon(
                  icon,
                  size: 22,
                  color: onTap == null
                      ? colors.textSecondary
                      : colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: PTypography.labelLarge(
                      color: onTap == null
                          ? colors.textSecondary
                          : colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    detail,
                    style: PTypography.bodySmall(color: colors.textSecondary),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              PIcon(Icons.chevron_right, color: colors.textSecondary, size: 16),
          ],
        ),
      ),
    );
  }
}
