import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../core/swaps/swap_order_progress.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/molecules/p_card.dart';
import 'swap_order_progress_details.dart';

class SwapProgressView extends StatelessWidget {
  const SwapProgressView({
    required this.stage,
    required this.message,
    required this.isError,
    required this.onDone,
    this.onRetry,
    this.onRecoverFunds,
    this.onBack,
    this.side = SwapSide.buyArrr,
    this.pair = SwapPair.arrrLtc,
    this.payAmount,
    this.receiveAmount,
    this.intentStatus,
    this.requestedPayAmount,
    this.limitPrice,
    this.transactionIds = const {},
    this.onCancelUnfilled,
    this.noUnfilledOrders = false,
    this.isCancelling = false,
    this.isCheckingRecovery = false,
    this.isRecoveringFunds = false,
    this.manualRecoveryPending = false,
    this.isRecoveryWithdrawal = false,
    this.keepsReceivedBalance = false,
    this.orderProgress,
    this.backLabel,
    super.key,
  });

  final SwapProgressStage? stage;
  final String? message;
  final bool isError;
  final VoidCallback onDone;
  final VoidCallback? onRetry;
  final VoidCallback? onRecoverFunds;
  final VoidCallback? onBack;
  final SwapSide side;
  final SwapPair pair;
  final String? payAmount;
  final String? receiveAmount;
  final SwapIntentStatus? intentStatus;
  final String? requestedPayAmount;
  final String? limitPrice;
  final Map<String, String> transactionIds;
  final VoidCallback? onCancelUnfilled;
  final bool noUnfilledOrders;
  final bool isCancelling;
  final bool isCheckingRecovery;
  final bool isRecoveringFunds;
  final bool manualRecoveryPending;
  final bool isRecoveryWithdrawal;
  final bool keepsReceivedBalance;
  final SwapOrderProgress? orderProgress;
  final String? backLabel;

  bool get _isBuy => side == SwapSide.buyArrr;

  @override
  Widget build(BuildContext context) {
    final isRefunded = intentStatus == SwapIntentStatus.refunded;
    final isCancelled = intentStatus == SwapIntentStatus.cancelled;
    final isOpenOrder = intentStatus == SwapIntentStatus.limitOrderPlaced;
    final needsAttention = isError && !isRefunded;
    final isComplete = intentStatus == SwapIntentStatus.completed;
    final steps = _stepsForStage(stage, isError, isComplete);
    final details = orderProgress;
    final fillsSettled = details?.fillsSettled ?? false;
    final showCancel = onCancelUnfilled != null || noUnfilledOrders;
    final title = switch (intentStatus) {
      SwapIntentStatus.refundPending when manualRecoveryPending =>
        'Recovery'.tr,
      SwapIntentStatus.refundPending => 'Refund pending'.tr,
      SwapIntentStatus.refunded => 'Swap refunded'.tr,
      SwapIntentStatus.recoveryRequired =>
        fillsSettled
            ? 'Final settlement pending'.tr
            : 'Funds need attention'.tr,
      SwapIntentStatus.completed => 'Swap complete'.tr,
      SwapIntentStatus.cancelled => 'Cancelled'.tr,
      SwapIntentStatus.limitOrderPlaced => 'Limit order open'.tr,
      _ when isError => 'Swap needs attention'.tr,
      _ => 'Swap in progress'.tr,
    };
    final content = PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (details != null)
            SwapOrderProgressDetails(
              progress: details,
              title:
                  (_isBuy ? 'Buy ARRR with {ticker}' : 'Sell ARRR for {ticker}')
                      .trArgs({'ticker': pair.relTicker}),
              status: stage == SwapProgressStage.withdrawing
                  ? 'Final settlement pending'.tr
                  : isComplete || isCancelled || isError || isOpenOrder
                  ? title
                  : null,
              receiveTicker: _isBuy ? pair.baseTicker : pair.relTicker,
              message: message,
            )
          else
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(PSpacing.sm),
                  decoration: BoxDecoration(
                    color: needsAttention
                        ? AppColors.error.withValues(alpha: 0.1)
                        : isComplete || isRefunded
                        ? AppColors.success.withValues(alpha: 0.1)
                        : AppColors.accentPrimary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: PIcon(
                    needsAttention
                        ? Icons.error_outline
                        : isComplete || isRefunded
                        ? Icons.check_circle_outline
                        : isOpenOrder
                        ? Icons.receipt_long_outlined
                        : isCancelled
                        ? Icons.cancel_outlined
                        : Icons.sync_rounded,
                    color: needsAttention
                        ? AppColors.error
                        : isComplete || isRefunded
                        ? AppColors.success
                        : AppColors.accentPrimary,
                  ),
                ),
                const SizedBox(width: PSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: PTypography.heading5(
                          color: needsAttention
                              ? AppColors.error
                              : isComplete || isRefunded
                              ? AppColors.success
                              : AppColors.textPrimary,
                        ),
                      ),
                      if (message != null) ...[
                        const SizedBox(height: PSpacing.xs),
                        Text(
                          message!,
                          style: PTypography.bodySmall(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          if (isOpenOrder &&
              (requestedPayAmount != null || limitPrice != null)) ...[
            const SizedBox(height: PSpacing.lg),
            Wrap(
              spacing: PSpacing.lg,
              runSpacing: PSpacing.sm,
              children: [
                if (requestedPayAmount != null)
                  Text(
                    '${'Trade amount'.tr} · $requestedPayAmount ${_isBuy ? pair.relTicker : 'ARRR'}',
                    style: PTypography.bodyMedium(
                      color: AppColors.textSecondary,
                    ),
                  ),
                if (limitPrice != null)
                  Text(
                    '${'Limit price'.tr} · $limitPrice ${pair.relTicker} / ARRR',
                    style: PTypography.bodyMedium(
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ],
          if (details == null &&
              !isRecoveryWithdrawal &&
              !isOpenOrder &&
              !isCancelled &&
              !isRefunded &&
              stage != SwapProgressStage.failed) ...[
            const SizedBox(height: PSpacing.xl),
            Container(
              padding: const EdgeInsets.all(PSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.backgroundElevated,
                borderRadius: BorderRadius.circular(PSpacing.radiusLG),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Column(
                children: List.generate(steps.length, (index) {
                  final step = steps[index];
                  final isLast = index == steps.length - 1;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: step.done
                                  ? AppColors.success
                                  : step.active
                                  ? AppColors.accentPrimary
                                  : AppColors.backgroundSurface,
                              border: Border.all(
                                color: step.done
                                    ? AppColors.success
                                    : step.active
                                    ? AppColors.accentPrimary
                                    : AppColors.borderStrong,
                                width: 2,
                              ),
                            ),
                            child: step.done
                                ? const PIcon(
                                    Icons.check,
                                    size: 14,
                                    color: Colors.white,
                                  )
                                : step.active && !isError
                                ? const Center(
                                    child: SizedBox(
                                      width: 8,
                                      height: 8,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          if (!isLast)
                            Container(
                              width: 2,
                              height: 24,
                              color: step.done
                                  ? AppColors.success
                                  : AppColors.borderStrong,
                            ),
                        ],
                      ),
                      const SizedBox(width: PSpacing.md),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            step.label,
                            style:
                                PTypography.bodyMedium(
                                  color: step.active || step.done
                                      ? AppColors.textPrimary
                                      : AppColors.textSecondary,
                                ).copyWith(
                                  fontWeight: step.active
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ],
          if (!isComplete && !isCancelled && !isError) ...[
            const SizedBox(height: PSpacing.lg),
            Container(
              padding: const EdgeInsets.all(PSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(PSpacing.radiusMD),
                border: Border.all(
                  color: AppColors.info.withValues(alpha: 0.2),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PIcon(Icons.info_outline, size: 18, color: AppColors.info),
                  const SizedBox(width: PSpacing.sm),
                  Expanded(
                    child: Text(
                      details == null
                          ? 'You can leave this screen. Keep Stashi open and online until settlement finishes.'
                                .tr
                          : 'Keep Stashi open and online. Follow this order from {section}.'
                                .trArgs({'section': 'Orders & settlement'.tr}),
                      style: PTypography.bodySmall(color: AppColors.info),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (isComplete && _hasSummary) ...[
            const SizedBox(height: PSpacing.lg),
            _SummaryBox(
              payLabel:
                  '${'Trade amount'.tr} '
                  '$payAmount ${_isBuy ? pair.relTicker : 'ARRR'}',
              receiveLabel:
                  '${'You received'.tr} '
                  '$receiveAmount ${_isBuy ? 'ARRR' : pair.relTicker}',
            ),
          ],
          if (transactionIds.isNotEmpty) ...[
            const SizedBox(height: PSpacing.lg),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Transaction receipts'.tr,
                style: PTypography.titleSmall(color: AppColors.textPrimary),
              ),
              children: [
                for (final receipt in transactionIds.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          receipt.key,
                          style: PTypography.bodySmall(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          receipt.value,
                          style: PTypography.bodySmall(
                            color: AppColors.textPrimary,
                          ).copyWith(fontFamily: 'monospace'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (intentStatus == SwapIntentStatus.refundPending ||
              intentStatus == SwapIntentStatus.refunded ||
              (!isRecoveryWithdrawal &&
                  intentStatus == SwapIntentStatus.recoveryRequired &&
                  !fillsSettled)) ...[
            const SizedBox(height: PSpacing.lg),
            Text(
              intentStatus == SwapIntentStatus.refunded
                  ? 'The swap did not complete. Refunded funds are available in your swap balance. Network fees already spent are not returned.'
                        .tr
                  : 'Funds may still be locked on-chain. A timeout does not mean they are lost or that a refund has completed. Check the recovery details before starting another swap.'
                        .tr,
              style: PTypography.bodyMedium(color: AppColors.textSecondary),
            ),
          ],
          if (isComplete ||
              isCancelled ||
              isError ||
              intentStatus == SwapIntentStatus.refunded) ...[
            const SizedBox(height: PSpacing.xl),
            if (needsAttention && onRetry != null) ...[
              if (onRecoverFunds != null || isRecoveringFunds) ...[
                PButton(
                  text: 'Recover funds'.tr,
                  fullWidth: true,
                  loading: isRecoveringFunds,
                  onPressed: isCheckingRecovery || isRecoveringFunds
                      ? null
                      : onRecoverFunds,
                ),
                const SizedBox(height: PSpacing.sm),
              ],
              PButton(
                text: isCheckingRecovery
                    ? 'Checking status'.tr
                    : 'Check recovery'.tr,
                fullWidth: true,
                loading: isCheckingRecovery,
                variant: onRecoverFunds == null && !isRecoveringFunds
                    ? PButtonVariant.primary
                    : PButtonVariant.outline,
                onPressed: isCheckingRecovery || isRecoveringFunds
                    ? null
                    : onRetry,
              ),
              const SizedBox(height: PSpacing.sm),
              PButton(
                text: 'Done'.tr,
                variant: PButtonVariant.ghost,
                fullWidth: true,
                onPressed: onDone,
              ),
            ] else
              PButton(text: 'Done'.tr, fullWidth: true, onPressed: onDone),
          ],
          if (details != null &&
              !isComplete &&
              !isCancelled &&
              !isError &&
              (showCancel || onBack != null)) ...[
            const SizedBox(height: PSpacing.lg),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: PSpacing.sm,
              runSpacing: PSpacing.sm,
              children: [
                if (showCancel) _cancelButton(),
                if (onBack != null)
                  PButton(text: backLabel ?? 'Back'.tr, onPressed: onBack),
              ],
            ),
          ] else if (showCancel) ...[
            const SizedBox(height: PSpacing.lg),
            _cancelButton(fullWidth: true),
          ],
          if (details == null &&
              !isComplete &&
              !isCancelled &&
              !isError &&
              onBack != null) ...[
            const SizedBox(height: PSpacing.sm),
            PButton(
              text: 'Back'.tr,
              variant: PButtonVariant.ghost,
              fullWidth: true,
              onPressed: onBack,
            ),
          ],
        ],
      ),
    );
    return details == null
        ? content
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: content,
            ),
          );
  }

  Widget _cancelButton({bool fullWidth = false}) => PButton(
    text: 'Cancel unfilled order'.tr,
    variant: PButtonVariant.outline,
    fullWidth: fullWidth,
    loading: isCancelling,
    disabledTooltip: noUnfilledOrders
        ? 'No unfilled orders to cancel.'.tr
        : null,
    onPressed: isCancelling || noUnfilledOrders ? null : onCancelUnfilled,
  );

  bool get _hasSummary =>
      (payAmount?.isNotEmpty ?? false) && (receiveAmount?.isNotEmpty ?? false);

  List<_ProgressStep> _stepsForStage(
    SwapProgressStage? stage,
    bool isError,
    bool isComplete,
  ) {
    final labels = [
      'Prepare swap'.tr,
      'Fund swap balance'.tr,
      'Match and settle'.tr,
      if (keepsReceivedBalance)
        'Confirm received funds'.tr
      else
        'Deliver funds'.tr,
    ];
    final index = switch (stage) {
      SwapProgressStage.startingKdf || SwapProgressStage.activatingCoins => 0,
      SwapProgressStage.waitingForDeposit => 1,
      SwapProgressStage.matchingMarketOrder ||
      SwapProgressStage.placingLimitRemainder => 2,
      SwapProgressStage.withdrawing => 3,
      SwapProgressStage.complete => isComplete ? 3 : 2,
      SwapProgressStage.failed || null => isError ? 2 : 0,
    };
    return List.generate(labels.length, (i) {
      return _ProgressStep(
        label: labels[i],
        active: i == index && !isComplete,
        done: i < index || isComplete,
      );
    });
  }
}

class _SummaryBox extends StatelessWidget {
  const _SummaryBox({required this.payLabel, required this.receiveLabel});

  final String payLabel;
  final String receiveLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.backgroundElevated,
        borderRadius: BorderRadius.circular(PSpacing.radiusLG),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            payLabel,
            style: PTypography.bodyMedium(color: AppColors.textSecondary),
          ),
          const SizedBox(height: PSpacing.xs),
          Text(
            receiveLabel,
            style: PTypography.titleMedium(color: AppColors.success),
          ),
        ],
      ),
    );
  }
}

class _ProgressStep {
  const _ProgressStep({
    required this.label,
    required this.active,
    required this.done,
  });

  final String label;
  final bool active;
  final bool done;
}
