import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';

/// The advertised matching split is an estimate. Only confirmed child swaps
/// establish what traded and which part actually incurred taker fees.
class SwapExecutionSummary extends StatelessWidget {
  const SwapExecutionSummary({required this.plan, super.key});
  final SwapPlan plan;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final taker = plan.takerPayAmount;
    final remainder = plan.plannedPayAmount - taker;
    final remainderBelowOneAtom =
        remainder > Decimal.zero &&
        plan.limitReceiveForPay(remainder) == Decimal.zero;
    final swapCount = plan.executionLegs.where((leg) => !leg.isMaker).length;
    final payTicker = plan.side == SwapSide.buyArrr
        ? plan.pair.relTicker
        : 'ARRR';
    return Container(
      key: const ValueKey('swap-execution-summary'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.backgroundPanel,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in [
            if (taker > Decimal.zero) ('Match existing offers'.tr, taker),
            if (remainder > Decimal.zero)
              (
                remainderBelowOneAtom
                    ? 'Stays in swap balance'.tr
                    : 'Post to order book'.tr,
                remainder,
              ),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    entry.$1,
                    style: PTypography.bodySmall(color: colors.textSecondary),
                  ),
                  Text(
                    '${formatSwapAmount(entry.$2)} $payTicker',
                    style: PTypography.bodySmall(color: colors.textPrimary),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          if (swapCount > 1) ...[
            Text(
              '{count} atomic swaps'.trArgs({'count': swapCount.toString()}),
              style: PTypography.labelSmall(color: colors.textSecondary),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            taker > Decimal.zero
                ? 'Estimated from current offers. Unfilled amounts that meet the minimum go on the order book.'
                      .tr
                : 'Maker order: 0% service fee. Network fees still apply.'.tr,
            style: PTypography.labelSmall(color: colors.textTertiary),
          ),
          if (swapCount > 1)
            Text(
              'Fills can overlap once earlier payments and fees confirm.'.tr,
              style: PTypography.labelSmall(color: colors.textTertiary),
            ),
        ],
      ),
    );
  }
}
