import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/molecules/p_card.dart';

class SwapReviewSheet extends StatelessWidget {
  const SwapReviewSheet({
    required this.side,
    required this.pair,
    required this.payAmount,
    required this.receiveAmount,
    required this.rateLabel,
    required this.feeLabel,
    this.destinationAddress,
    this.minimumReceiveLabel,
    this.quoteExpiresAt,
    this.isLimit = false,
    this.requiresFunding = false,
    this.feeDetails = const [],
    super.key,
  });

  final SwapSide side;
  final SwapPair pair;
  final String payAmount;
  final String receiveAmount;
  final String? rateLabel;
  final String? feeLabel;
  final String? destinationAddress;
  final String? minimumReceiveLabel;
  final DateTime? quoteExpiresAt;
  final bool isLimit;
  final bool requiresFunding;
  final List<String> feeDetails;

  bool get isBuy => side == SwapSide.buyArrr;

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(PSpacing.sm),
                decoration: BoxDecoration(
                  color: AppColors.accentPrimary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: PIcon(
                  Icons.receipt_long_outlined,
                  color: AppColors.accentPrimary,
                ),
              ),
              const SizedBox(width: PSpacing.md),
              Expanded(
                child: Text(
                  isLimit
                      ? 'Review limit order'.tr
                      : requiresFunding
                      ? 'Review funding'.tr
                      : 'Review swap'.tr,
                  style: PTypography.heading5(color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: PSpacing.xl),
          Container(
            padding: const EdgeInsets.all(PSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.backgroundElevated,
              borderRadius: BorderRadius.circular(PSpacing.radiusLG),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Column(
              children: [
                _ReviewRow(
                  label: requiresFunding ? 'Trade amount'.tr : 'Total debit'.tr,
                  value:
                      '${formatSwapAmount(_parse(payAmount))} ${isBuy ? pair.relTicker : 'ARRR'}',
                  valueColor: AppColors.textPrimary,
                  isBold: true,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: PSpacing.sm),
                  child: Divider(color: AppColors.borderSubtle, height: 1),
                ),
                _ReviewRow(
                  label: 'Estimated receive'.tr,
                  value:
                      '${formatSwapAmount(_parse(receiveAmount))} ${isBuy ? 'ARRR' : pair.relTicker}',
                  valueColor: AppColors.success,
                  isBold: true,
                ),
              ],
            ),
          ),
          if (rateLabel != null || feeLabel != null) ...[
            const SizedBox(height: PSpacing.lg),
            Container(
              padding: const EdgeInsets.all(PSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.backgroundSurface,
                borderRadius: BorderRadius.circular(PSpacing.radiusLG),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Column(
                children: [
                  if (rateLabel != null)
                    _ReviewRow(label: 'Rate'.tr, value: rateLabel!),
                  if (rateLabel != null && feeLabel != null)
                    const SizedBox(height: PSpacing.sm),
                  if (feeLabel != null)
                    _ReviewRow(label: 'Estimated fees'.tr, value: feeLabel!),
                  if (minimumReceiveLabel != null) ...[
                    const SizedBox(height: PSpacing.md),
                    _ReviewRow(
                      label: 'Minimum receive'.tr,
                      value: minimumReceiveLabel!,
                    ),
                  ],
                  if (destinationAddress != null &&
                      destinationAddress!.isNotEmpty) ...[
                    const SizedBox(height: PSpacing.md),
                    _ReviewRow(
                      label: 'Receiving address'.tr,
                      value: destinationAddress!,
                    ),
                  ],
                  if (isLimit) ...[
                    const SizedBox(height: PSpacing.md),
                    _ReviewRow(
                      label: 'Order'.tr,
                      value: 'Maker limit order · no taker service fee'.tr,
                    ),
                    const SizedBox(height: PSpacing.md),
                    Text(
                      'Matched proceeds are delivered when the order closes. Cancel the unfilled remainder to settle earlier.'
                          .tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (quoteExpiresAt != null && !requiresFunding) ...[
            const SizedBox(height: PSpacing.md),
            _QuoteValidity(expiresAt: quoteExpiresAt!),
          ],
          if (feeDetails.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Fee breakdown'.tr,
                style: PTypography.bodyMedium(color: AppColors.textPrimary),
              ),
              children: [
                for (final line in feeDetails)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        line,
                        style: PTypography.bodySmall(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: PSpacing.xl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PIcon(
                Icons.shield_outlined,
                color: AppColors.textSecondary,
                size: 20,
              ),
              const SizedBox(width: PSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Non-custodial swap. Your keys stay on this device.'.tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: PSpacing.xs),
                    Text(
                      (requiresFunding
                              ? 'Next: fund your swap balance. You will confirm the final price and costs before a trade starts.'
                              : isLimit
                              ? 'An unfilled order can be cancelled. Matched swaps settle on-chain and may take time to recover if interrupted.'
                              : 'Only this reviewed trade is authorised. Blockchain confirmations and counterparty response determine settlement time.')
                          .tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: PSpacing.xs),
                    Text(
                      'Keep Stashi online while a swap settles. Network fees already spent may not be recoverable if the swap fails.'
                          .tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: PSpacing.sm),
                    Text(
                      'Swaps use public contracts. Swap activity and amounts do not have the same privacy as a normal shielded ARRR payment.'
                          .tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Decimal _parse(String value) {
    if (value.trim().isEmpty) return Decimal.zero;
    return Decimal.parse(value.trim());
  }
}

class _QuoteValidity extends StatefulWidget {
  const _QuoteValidity({required this.expiresAt});
  final DateTime expiresAt;
  @override
  State<_QuoteValidity> createState() => _QuoteValidityState();
}

class _QuoteValidityState extends State<_QuoteValidity> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.expiresAt
        .toUtc()
        .difference(DateTime.now().toUtc())
        .inSeconds;
    return Text(
      seconds <= 0
          ? 'Quote expired. Refresh the quote before confirming.'.tr
          : 'Quote valid for {seconds}s'.trArgs({'seconds': '$seconds'}),
      style: PTypography.bodySmall(
        color: seconds <= 0 ? AppColors.warning : AppColors.textSecondary,
      ),
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.isBold = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool isBold;

  @override
  Widget build(BuildContext context) {
    final resolvedValueColor = valueColor ?? AppColors.textPrimary;

    final labelWidget = Text(
      label,
      style: PTypography.bodyMedium(color: AppColors.textSecondary),
    );
    final valueWidget = Text(
      value,
      style: isBold
          ? PTypography.titleMedium(color: resolvedValueColor)
          : PTypography.bodyMedium(color: resolvedValueColor),
      textAlign: TextAlign.end,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 400 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              labelWidget,
              const SizedBox(height: PSpacing.xs),
              valueWidget,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: labelWidget),
            const SizedBox(width: PSpacing.sm),
            Flexible(flex: 2, child: valueWidget),
          ],
        );
      },
    );
  }
}
