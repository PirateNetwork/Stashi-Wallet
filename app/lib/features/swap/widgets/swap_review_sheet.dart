import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/molecules/p_card.dart';
import '../swap_viewmodel.dart' show SwapReviewField;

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
    this.isRefreshingQuote = false,
    this.quoteRefreshError,
    this.updatedFields = const {},
    this.onQuoteExpired,
    this.onRetryQuote,
    this.isLimit = false,
    this.requiresFunding = false,
    this.feeDetails = const [],
    this.costRows = const [],
    this.executionSummary,
    this.keepsReceivedBalance = false,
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
  final bool isRefreshingQuote;
  final String? quoteRefreshError;
  final Set<SwapReviewField> updatedFields;
  final VoidCallback? onQuoteExpired;
  final VoidCallback? onRetryQuote;
  final bool isLimit;
  final bool requiresFunding;
  final List<String> feeDetails;
  final List<({String label, String amount})> costRows;
  final Widget? executionSummary;
  final bool keepsReceivedBalance;

  bool get isBuy => side == SwapSide.buyArrr;

  @override
  Widget build(BuildContext context) {
    final payTicker = isBuy ? pair.relTicker : 'ARRR';
    final receiveTicker = isBuy ? 'ARRR' : pair.relTicker;
    Widget amount(String label, String value, Color color) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: PTypography.bodySmall(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: PTypography.heading4(color: color).copyWith(
            fontSize: value.length > 19 ? 24 : 30,
            letterSpacing: -0.8,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    return PCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isLimit
                ? 'Review order'.tr
                : requiresFunding
                ? 'Add funds'.tr
                : 'Review swap'.tr,
            style: PTypography.titleMedium(color: AppColors.textPrimary),
          ),
          const SizedBox(height: 28),
          amount(
            requiresFunding ? 'Swap amount'.tr : 'Total you pay'.tr,
            '${formatSwapAmount(_parse(payAmount))} $payTicker',
            updatedFields.contains(SwapReviewField.pay)
                ? AppColors.warning
                : AppColors.textPrimary,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Divider(height: 1, color: AppColors.borderSubtle),
          ),
          amount(
            'Estimated receive'.tr,
            '${formatSwapAmount(_parse(receiveAmount))} $receiveTicker',
            updatedFields.contains(SwapReviewField.receive)
                ? AppColors.warning
                : AppColors.accentPrimary,
          ),
          const SizedBox(height: 24),
          if (executionSummary != null) ...[
            executionSummary!,
            const SizedBox(height: 24),
          ],
          if (keepsReceivedBalance) ...[
            Text(
              'Received funds stay in your swap balance.'.tr,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
          ],
          if (destinationAddress != null && destinationAddress!.isNotEmpty) ...[
            Text(
              'Receiving address'.tr,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            SelectableText(
              destinationAddress!,
              style: PTypography.bodySmall(
                color: AppColors.textPrimary,
              ).copyWith(fontFamily: PTypography.fontFamilyMono, height: 1.6),
            ),
            const SizedBox(height: 24),
          ],
          if (rateLabel != null)
            _ReviewRow(
              label: 'Rate'.tr,
              value: rateLabel!,
              updated: updatedFields.contains(SwapReviewField.rate),
            ),
          if (minimumReceiveLabel != null) ...[
            const SizedBox(height: 12),
            _ReviewRow(
              label: 'Minimum'.tr,
              value: minimumReceiveLabel!,
              updated: updatedFields.contains(SwapReviewField.minimum),
            ),
          ],
          if (costRows.isNotEmpty)
            for (final row in costRows) ...[
              const SizedBox(height: 12),
              _ReviewRow(
                label: row.label,
                value: row.amount,
                updated: updatedFields.contains(SwapReviewField.fees),
              ),
            ]
          else if (feeLabel != null) ...[
            const SizedBox(height: 12),
            _ReviewRow(
              label: 'Fees'.tr,
              value: feeLabel!,
              updated: updatedFields.contains(SwapReviewField.fees),
            ),
          ],
          if (updatedFields.isNotEmpty) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                'Quote updated. Review the highlighted changes.'.tr,
                style: PTypography.bodySmall(color: AppColors.warning),
              ),
            ),
          ],
          if (isRefreshingQuote ||
              quoteRefreshError != null ||
              quoteExpiresAt != null) ...[
            const SizedBox(height: 16),
            if (isRefreshingQuote)
              Semantics(
                liveRegion: true,
                child: Text(
                  'Refreshing quote…'.tr,
                  style: PTypography.bodySmall(color: AppColors.textSecondary),
                ),
              )
            else if (quoteRefreshError case final error?) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: PTypography.bodySmall(color: AppColors.warning),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: onRetryQuote,
                  child: Text('Retry'.tr),
                ),
              ),
            ] else
              _QuoteValidity(
                expiresAt: quoteExpiresAt!,
                onExpired: onQuoteExpired,
              ),
          ],
          if (feeDetails.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(
                'Fee breakdown'.tr,
                style: PTypography.bodySmall(color: AppColors.textSecondary),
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
          if (isLimit) ...[
            const SizedBox(height: 16),
            Text(
              'Proceeds arrive when the order closes. Cancel the unfilled amount to settle sooner.'
                  .tr,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PIcon(
                Icons.shield_outlined,
                size: 16,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  requiresFunding
                      ? 'After your deposit confirms, review the final price.'
                            .tr
                      : 'Keep Stashi open until settlement finishes.'.tr,
                  style: PTypography.bodySmall(color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Spent network fees are not refundable.'.tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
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
  const _QuoteValidity({required this.expiresAt, this.onExpired});
  final DateTime expiresAt;
  final VoidCallback? onExpired;
  @override
  State<_QuoteValidity> createState() => _QuoteValidityState();
}

class _QuoteValidityState extends State<_QuoteValidity> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!DateTime.now().toUtc().isBefore(widget.expiresAt)) {
        widget.onExpired?.call();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.expiresAt.difference(DateTime.now().toUtc());
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    return Text(
      seconds <= 0
          ? 'Refreshing quote…'.tr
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
    this.updated = false,
  });

  final String label;
  final String value;
  final bool updated;

  @override
  Widget build(BuildContext context) {
    final labelWidget = Text(
      label,
      style: PTypography.bodySmall(color: AppColors.textSecondary),
    );
    final valueWidget = Text(
      value,
      style: PTypography.bodySmall(
        color: updated ? AppColors.warning : AppColors.textPrimary,
      ).copyWith(fontWeight: updated ? FontWeight.w600 : null),
      textAlign: TextAlign.end,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 300 ||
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
            Expanded(flex: 2, child: valueWidget),
          ],
        );
      },
    );
  }
}
