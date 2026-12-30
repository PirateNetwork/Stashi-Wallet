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

enum _OrderAction { back, cancelUnfilled, stopSettlement }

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
    this.isOrderPaused = false,
    this.requestedPayAmount,
    this.limitPrice,
    this.transactionIds = const {},
    this.isPrepared = false,
    this.onResumePrepared,
    this.onCancelUnfilled,
    this.onStopSettlement,
    this.settlementStopped = false,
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
  final bool isOrderPaused;
  final String? requestedPayAmount;
  final String? limitPrice;
  final Map<String, String> transactionIds;
  final bool isPrepared;
  final VoidCallback? onResumePrepared;
  final VoidCallback? onCancelUnfilled;
  final VoidCallback? onStopSettlement;
  final bool settlementStopped;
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
    final colors = AppColors.of(context);
    final isRefunded = intentStatus == SwapIntentStatus.refunded;
    final isCancelled = intentStatus == SwapIntentStatus.cancelled;
    final isOpenOrder = intentStatus == SwapIntentStatus.limitOrderPlaced;
    final needsAttention = isError && !isRefunded;
    final isComplete = intentStatus == SwapIntentStatus.completed;
    final steps = _stepsForStage(stage, isError, isComplete);
    final details = orderProgress;
    final fillsSettled = details?.fillsSettled ?? false;
    final canRetry = needsAttention && onRetry != null;
    final canReview = canRetry && (onRecoverFunds != null || isRecoveringFunds);
    final showCancel = onCancelUnfilled != null || noUnfilledOrders;
    final recovery = canReview ? _reviewRecovery(context) : null;
    final title = switch (intentStatus) {
      _ when isRecoveryWithdrawal => 'Withdrawal'.tr,
      _ when settlementStopped => 'Automatic settlement stopped'.tr,
      SwapIntentStatus.refundPending
          when manualRecoveryPending || onRecoverFunds != null =>
        'Recovery'.tr,
      SwapIntentStatus.refundPending => 'Refund pending'.tr,
      SwapIntentStatus.refunded => 'Swap refunded'.tr,
      SwapIntentStatus.recoveryRequired =>
        fillsSettled
            ? 'Final settlement pending'.tr
            : 'Funds need attention'.tr,
      SwapIntentStatus.completed => 'Swap complete'.tr,
      SwapIntentStatus.cancelled => 'Cancelled'.tr,
      _ when isPrepared => 'Prepared'.tr,
      SwapIntentStatus.limitOrderPlaced when isOrderPaused => 'Order paused'.tr,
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
              status: settlementStopped
                  ? title
                  : stage == SwapProgressStage.withdrawing
                  ? 'Final settlement pending'.tr
                  : isComplete ||
                        isCancelled ||
                        isError ||
                        isPrepared ||
                        isOpenOrder
                  ? title
                  : null,
              receiveTicker: _isBuy ? pair.baseTicker : pair.relTicker,
              message: canReview ? null : message,
              recovery: recovery,
            )
          else
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(PSpacing.sm),
                  decoration: BoxDecoration(
                    color: needsAttention
                        ? colors.error.withValues(alpha: 0.1)
                        : isComplete || isRefunded
                        ? colors.success.withValues(alpha: 0.1)
                        : colors.gradientAStart.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: PIcon(
                    needsAttention
                        ? Icons.error_outline
                        : isComplete || isRefunded
                        ? Icons.check_circle_outline
                        : isOrderPaused
                        ? Icons.pause_circle_outline
                        : isPrepared || isOpenOrder
                        ? Icons.receipt_long_outlined
                        : isCancelled
                        ? Icons.cancel_outlined
                        : Icons.sync_rounded,
                    color: needsAttention
                        ? colors.error
                        : isComplete || isRefunded
                        ? colors.success
                        : colors.gradientAStart,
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
                              ? colors.error
                              : isComplete || isRefunded
                              ? colors.success
                              : colors.textPrimary,
                        ),
                      ),
                      if (!canReview && message != null) ...[
                        const SizedBox(height: PSpacing.xs),
                        Text(
                          message!,
                          style: PTypography.bodySmall(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          if (details == null && recovery != null) ...[
            const SizedBox(height: PSpacing.lg),
            recovery,
          ],
          if ((isPrepared || isOpenOrder) &&
              (requestedPayAmount != null || limitPrice != null)) ...[
            const SizedBox(height: PSpacing.lg),
            Wrap(
              spacing: PSpacing.lg,
              runSpacing: PSpacing.sm,
              children: [
                if (requestedPayAmount != null)
                  Text(
                    '${'Trade amount'.tr} · $requestedPayAmount ${_isBuy ? pair.relTicker : 'ARRR'}',
                    style: PTypography.bodyMedium(color: colors.textSecondary),
                  ),
                if (limitPrice != null)
                  Text(
                    '${'Limit price'.tr} · $limitPrice ${pair.relTicker} / ARRR',
                    style: PTypography.bodyMedium(color: colors.textSecondary),
                  ),
              ],
            ),
          ],
          if (details == null &&
              !isRecoveryWithdrawal &&
              !isPrepared &&
              !isOpenOrder &&
              !isCancelled &&
              !isRefunded &&
              stage != SwapProgressStage.failed) ...[
            const SizedBox(height: PSpacing.xl),
            Container(
              padding: const EdgeInsets.all(PSpacing.lg),
              decoration: BoxDecoration(
                color: colors.backgroundElevated,
                borderRadius: BorderRadius.circular(PSpacing.radiusLG),
                border: Border.all(color: colors.borderSubtle),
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
                                  ? colors.success
                                  : step.active
                                  ? colors.gradientAStart
                                  : colors.backgroundSurface,
                              border: Border.all(
                                color: step.done
                                    ? colors.success
                                    : step.active
                                    ? colors.gradientAStart
                                    : colors.borderStrong,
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
                                  ? colors.success
                                  : colors.borderStrong,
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
                                      ? colors.textPrimary
                                      : colors.textSecondary,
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
          if (!isPrepared && !isComplete && !isCancelled && !isError) ...[
            const SizedBox(height: PSpacing.lg),
            Container(
              padding: const EdgeInsets.all(PSpacing.md),
              decoration: BoxDecoration(
                color: colors.info.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(PSpacing.radiusMD),
                border: Border.all(color: colors.info.withValues(alpha: 0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PIcon(Icons.info_outline, size: 18, color: colors.info),
                  const SizedBox(width: PSpacing.sm),
                  Expanded(
                    child: Text(
                      details == null
                          ? 'You can leave this screen. Keep Stashi open and online until settlement finishes.'
                                .tr
                          : 'Keep Stashi open and online. Follow this order from {section}.'
                                .trArgs({'section': 'Orders & settlement'.tr}),
                      style: PTypography.bodySmall(color: colors.info),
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
                style: PTypography.titleSmall(color: colors.textPrimary),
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
                            color: colors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          receipt.value,
                          style: PTypography.bodySmall(
                            color: colors.textPrimary,
                          ).copyWith(fontFamily: 'monospace'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (isRefunded ||
              (!canReview &&
                  (intentStatus == SwapIntentStatus.refundPending ||
                      (!isRecoveryWithdrawal &&
                          intentStatus == SwapIntentStatus.recoveryRequired &&
                          !fillsSettled)))) ...[
            const SizedBox(height: PSpacing.lg),
            Text(
              isRefunded
                  ? 'The swap did not complete. Refunded funds are available in your swap balance. Network fees already spent are not returned.'
                        .tr
                  : 'Funds may still be locked. A timeout does not confirm a refund.'
                        .tr,
              style: PTypography.bodyMedium(color: colors.textSecondary),
            ),
          ],
          if (canRetry && !canReview) ...[
            const SizedBox(height: PSpacing.lg),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PSpacing.sm,
              runSpacing: PSpacing.sm,
              children: [
                if (intentStatus == null) ...[
                  PButton(
                    text: backLabel ?? 'Back'.tr,
                    variant: PButtonVariant.ghost,
                    onPressed: onDone,
                  ),
                  PButton(text: 'Retry'.tr, onPressed: onRetry),
                ] else ...[
                  _help(
                    'Check for updates and continue previously approved transfers.'
                        .tr,
                    PButton(
                      text: isCheckingRecovery
                          ? 'Checking status'.tr
                          : 'Check recovery'.tr,
                      icon: const PIcon(Icons.refresh),
                      loading: isCheckingRecovery,
                      onPressed: _busy ? null : onRetry,
                    ),
                  ),
                  _orderMenu(context),
                ],
              ],
            ),
          ] else if (!canRetry &&
              (isComplete || isCancelled || isError || isRefunded)) ...[
            const SizedBox(height: PSpacing.xl),
            PButton(text: 'Done'.tr, fullWidth: true, onPressed: onDone),
          ],
          if (onResumePrepared != null) ...[
            const SizedBox(height: PSpacing.lg),
            PButton(
              text: 'Resume'.tr,
              fullWidth: true,
              onPressed: _busy ? null : onResumePrepared,
            ),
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
          ] else if (showCancel && !canRetry) ...[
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

  bool get _busy => isCancelling || isCheckingRecovery || isRecoveringFunds;

  Widget _help(String message, Widget child) => Tooltip(
    message: message,
    preferBelow: false,
    triggerMode: TooltipTriggerMode.longPress,
    waitDuration: const Duration(milliseconds: 400),
    showDuration: const Duration(seconds: 4),
    constraints: const BoxConstraints(maxWidth: 300),
    child: child,
  );

  Widget _reviewRecovery(BuildContext context) {
    final colors = AppColors.of(context);
    final review = _help(
      'Review the claim or refund before you decide. Nothing is sent yet.'.tr,
      PButton(
        text: 'Review recovery'.tr,
        loading: isRecoveringFunds,
        onPressed: _busy ? null : onRecoverFunds,
      ),
    );
    final tools = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _help(
          isCheckingRecovery
              ? 'Checking status'.tr
              : 'Check for updates and continue previously approved transfers.'
                    .tr,
          PIconButton(
            shape: PIconButtonShape.circle,
            icon: isCheckingRecovery
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const PIcon(Icons.refresh),
            onPressed: _busy ? null : onRetry,
          ),
        ),
        const SizedBox(width: PSpacing.xs),
        _orderMenu(context),
      ],
    );
    final description = Text(
      message ??
          'Stashi will ask before sending a claim or refund. Network fees may apply.'
              .tr,
      style: PTypography.bodyMedium(color: colors.textPrimary),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context);
        if (width >= scale.scale(680)) {
          return Row(
            children: [
              Expanded(child: description),
              const SizedBox(width: PSpacing.xl),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width * 0.38),
                child: review,
              ),
              const SizedBox(width: PSpacing.sm),
              tools,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            description,
            const SizedBox(height: PSpacing.md),
            if (width >= scale.scale(290))
              Row(
                children: [
                  Expanded(child: review),
                  const SizedBox(width: PSpacing.sm),
                  tools,
                ],
              )
            else ...[
              review,
              const SizedBox(height: PSpacing.xs),
              Align(alignment: AlignmentDirectional.centerEnd, child: tools),
            ],
          ],
        );
      },
    );
  }

  Widget _orderMenu(BuildContext context) {
    final colors = AppColors.of(context);
    return PopupMenuButton<_OrderAction>(
      tooltip: 'More actions'.tr,
      icon: isCancelling
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const PIcon(Icons.more_horiz),
      enabled: !isCancelling,
      style: IconButton.styleFrom(minimumSize: const Size.square(48)),
      color: colors.backgroundElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        side: BorderSide(color: colors.borderSubtle),
      ),
      onSelected: (action) {
        switch (action) {
          case _OrderAction.back:
            onDone();
          case _OrderAction.cancelUnfilled:
            if (!_busy && !noUnfilledOrders) onCancelUnfilled?.call();
          case _OrderAction.stopSettlement:
            if (!_busy) onStopSettlement?.call();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _OrderAction.back,
          child: Text(backLabel ?? 'Back'.tr),
        ),
        if (onStopSettlement != null)
          PopupMenuItem(
            value: _OrderAction.stopSettlement,
            enabled: !_busy,
            child: Text('Stop automatic settlement'.tr),
          ),
        if (onCancelUnfilled != null || noUnfilledOrders)
          PopupMenuItem(
            value: _OrderAction.cancelUnfilled,
            enabled: !_busy && !noUnfilledOrders,
            child: Text(
              noUnfilledOrders
                  ? 'No unfilled orders to cancel.'.tr
                  : 'Cancel unfilled order'.tr,
            ),
          ),
      ],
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
    onPressed: _busy || noUnfilledOrders ? null : onCancelUnfilled,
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
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: colors.backgroundElevated,
        borderRadius: BorderRadius.circular(PSpacing.radiusLG),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            payLabel,
            style: PTypography.bodyMedium(color: colors.textSecondary),
          ),
          const SizedBox(height: PSpacing.xs),
          Text(
            receiveLabel,
            style: PTypography.titleMedium(color: colors.success),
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
