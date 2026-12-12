import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_order_progress.dart';
import '../../../design/themes/wallet_palette.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import 'swap_fill_timeline.dart';

class SwapOrderProgressDetails extends StatefulWidget {
  const SwapOrderProgressDetails({
    required this.progress,
    required this.title,
    required this.status,
    required this.receiveTicker,
    required this.message,
    this.recovery,
    super.key,
  });

  final SwapOrderProgress progress;
  final String title;
  final String? status;
  final String receiveTicker;
  final String? message;
  final Widget? recovery;

  @override
  State<SwapOrderProgressDetails> createState() =>
      _SwapOrderProgressDetailsState();
}

class _SwapOrderProgressDetailsState extends State<SwapOrderProgressDetails> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _updateClock();
  }

  @override
  void didUpdateWidget(SwapOrderProgressDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateClock();
  }

  void _updateClock() {
    if (widget.progress.finishedAt == null) {
      _clock ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final now = DateTime.now();
    final colors = AppColors.of(context);
    final locale = MaterialLocalizations.of(context);
    final counts = <SwapFillStage, int>{};
    for (final fill in progress.fills) {
      counts.update(fill.stage, (count) => count + 1, ifAbsent: () => 1);
    }
    // Keep the most recently finished fill on screen so its last update can
    // animate in place. Older fills remain accessible on large orders.
    final finished =
        progress.fills.indexed
            .where(
              (entry) =>
                  !entry.$2.stage.isCurrent && entry.$2.updates.isNotEmpty,
            )
            .toList()
          ..sort((a, b) {
            final byTime = b.$2.updates.last.observedAt.compareTo(
              a.$2.updates.last.observedAt,
            );
            return byTime == 0 ? b.$1.compareTo(a.$1) : byTime;
          });
    final recent = finished.firstOrNull?.$1;
    final visible = progress.fills.indexed.where(
      (entry) => entry.$2.stage.isCurrent || entry.$1 == recent,
    );
    final activity = _activityStage(counts);
    final featured = [
      SwapFillStage.settled,
      activity ?? SwapFillStage.awaitingConfirmation,
      SwapFillStage.queued,
      SwapFillStage.skipped,
    ];
    final shown = [
      ...featured,
      for (final stage in SwapFillStage.values)
        if (!featured.contains(stage) && counts.containsKey(stage)) stage,
    ];
    final status =
        widget.status ??
        (activity == null ? 'Swap in progress'.tr : _label(activity));
    final settled = counts[SwapFillStage.settled] ?? 0;
    final summary = '{settled} of {total} settled'.trArgs({
      'settled': locale.formatDecimal(settled),
      'total': locale.formatDecimal(progress.fills.length),
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: PSpacing.md,
          runSpacing: PSpacing.sm,
          children: [
            Text(
              widget.title,
              style: PTypography.heading5(color: colors.textPrimary),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color:
                    widget.status == null ||
                        counts.containsKey(SwapFillStage.refundPending)
                    ? colors.warningBackground
                    : colors.backgroundElevated,
                border: Border.all(
                  color:
                      widget.status == null ||
                          counts.containsKey(SwapFillStage.refundPending)
                      ? colors.warningBorder
                      : colors.borderSubtle,
                ),
                borderRadius: BorderRadius.circular(PSpacing.radiusFull),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: PSpacing.md,
                  vertical: PSpacing.xs,
                ),
                child: Text(
                  status,
                  style: PTypography.labelSmall(color: colors.textPrimary),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: PSpacing.xs),
        Wrap(
          spacing: PSpacing.md,
          runSpacing: PSpacing.xs,
          children: [
            Text(
              'Started at {time}'.trArgs({
                'time': formatSwapProgressTime(
                  context,
                  progress.startedAt,
                  now,
                ),
              }),
              style: PTypography.bodySmall(color: colors.textSecondary),
            ),
            Text(
              'Elapsed {duration}'.trArgs({
                'duration': formatSwapProgressDuration(
                  (progress.finishedAt ?? now).difference(progress.startedAt),
                ),
              }),
              style: PTypography.bodySmall(color: colors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: PSpacing.md),
        if (widget.recovery case final recovery?) ...[
          recovery,
          const SizedBox(height: PSpacing.lg),
        ],
        Divider(height: 1, color: colors.borderSubtle),
        const SizedBox(height: PSpacing.md),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: PSpacing.md,
          runSpacing: PSpacing.xs,
          children: [
            Text(
              'Order progress'.tr,
              style: PTypography.titleSmall(color: colors.textPrimary),
            ),
            Text(
              summary,
              style: PTypography.bodySmall(color: colors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: PSpacing.sm),
        LinearProgressIndicator(
          value: settled / progress.fills.length,
          semanticsLabel: 'Order progress'.tr,
          minHeight: 6,
          borderRadius: BorderRadius.circular(PSpacing.radiusFull),
          backgroundColor: colors.backgroundElevated,
          color: colors.success,
        ),
        const SizedBox(height: PSpacing.md),
        if (widget.recovery != null)
          Wrap(
            spacing: PSpacing.md,
            runSpacing: PSpacing.xs,
            children: [
              for (final stage in shown)
                if (counts[stage] case final count?)
                  Text(
                    '${locale.formatDecimal(count)} ${_label(stage)}',
                    style: PTypography.bodySmall(color: colors.textSecondary),
                  ),
            ],
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              final columns = constraints.maxWidth >= 640 * scale
                  ? 4
                  : constraints.maxWidth >= 210 * scale
                  ? 2
                  : 1;
              final width =
                  (constraints.maxWidth - (columns - 1) * PSpacing.sm) /
                  columns;
              return Wrap(
                spacing: PSpacing.sm,
                runSpacing: PSpacing.sm,
                children: [
                  for (final stage in shown)
                    SizedBox(
                      width: width,
                      child: DecoratedBox(
                        decoration: _decoration(colors, colors.backgroundBase),
                        child: Padding(
                          padding: const EdgeInsets.all(PSpacing.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                locale.formatDecimal(counts[stage] ?? 0),
                                style: PTypography.heading5(
                                  color: stage == SwapFillStage.settled
                                      ? colors.success
                                      : colors.textPrimary,
                                ),
                              ),
                              Text(
                                _label(stage),
                                style: PTypography.labelSmall(
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        for (final (index, fill) in visible)
          Padding(
            key: ValueKey(index),
            padding: const EdgeInsets.only(top: PSpacing.sm),
            child: _fillDetails(context, index, fill, now, colors),
          ),
        if (finished.length > 1)
          ExpansionTile(
            title: Text(
              'Previous fills'.tr,
              style: PTypography.bodySmall(color: colors.textPrimary),
            ),
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            children: [
              for (final (index, fill) in finished.skip(1))
                Padding(
                  key: ValueKey(index),
                  padding: const EdgeInsets.only(bottom: PSpacing.sm),
                  child: _fillDetails(context, index, fill, now, colors),
                ),
            ],
          ),
        if (visible.any((entry) => entry.$2.updates.isNotEmpty)) ...[
          const SizedBox(height: PSpacing.sm),
          Text(
            'Times reflect when Stashi saw each update.'.tr,
            style: PTypography.labelSmall(color: colors.textSecondary),
          ),
        ],
        if (widget.message != null &&
            (activity == null || widget.status != null)) ...[
          const SizedBox(height: PSpacing.md),
          Text(
            widget.message!,
            style: PTypography.bodySmall(color: colors.textSecondary),
          ),
        ],
      ],
    );
  }

  Widget _fillDetails(
    BuildContext context,
    int index,
    SwapFillProgress fill,
    DateTime now,
    WalletPalette colors,
  ) {
    final deadline = fill.matchDeadline;
    final refund = fill.refundAvailableAt;
    String statusFor(SwapFillStage stage) => switch (stage) {
      SwapFillStage.awaitingConfirmation =>
        'Waiting for {ticker} confirmations'.trArgs({
          'ticker': widget.receiveTicker,
        }),
      SwapFillStage.preparing => 'Match accepted'.tr,
      SwapFillStage.matching when deadline != null && !now.isBefore(deadline) =>
        'Checking match result'.tr,
      SwapFillStage.matching => 'Finding a matching order…'.tr,
      _ => _label(stage),
    };
    return DecoratedBox(
      decoration: _decoration(colors, colors.backgroundElevated),
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PSpacing.md,
              runSpacing: PSpacing.xs,
              children: [
                Text(
                  'Fill {number}'.trArgs({
                    'number': MaterialLocalizations.of(context)
                        .formatDecimal(index + 1),
                  }),
                  style: PTypography.titleSmall(color: colors.textPrimary),
                ),
                if (fill.startedAt case final startedAt?)
                  Text(
                    'Swap started at {time}'.trArgs({
                      'time': formatSwapProgressTime(context, startedAt, now),
                    }),
                    style: PTypography.bodySmall(color: colors.textSecondary),
                  ),
              ],
            ),
            if (fill.updates.isEmpty) ...[
              const SizedBox(height: PSpacing.xs),
              Text(
                statusFor(fill.stage),
                style: PTypography.bodySmall(color: colors.textSecondary),
              ),
            ] else ...[
              const SizedBox(height: PSpacing.sm),
              SwapFillTimeline(
                updates: fill.updates,
                stageLabel: statusFor,
                now: now,
                isRunning: widget.progress.finishedAt == null,
              ),
            ],
            if ((deadline != null && now.isBefore(deadline)) || refund != null)
              Padding(
                padding: const EdgeInsets.only(top: PSpacing.xs),
                child: Text(
                  refund != null
                      ? now.isBefore(refund)
                            ? 'Refund window opens at {time}'.trArgs({
                                'time': formatSwapProgressTime(
                                  context,
                                  refund,
                                  now,
                                ),
                              })
                            : 'Refund window reached. Checking status.'.tr
                      : 'Match window ends in {duration}'.trArgs({
                          'duration': formatSwapProgressDuration(
                            deadline!.difference(now),
                            roundUp: true,
                          ),
                        }),
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static BoxDecoration _decoration(WalletPalette colors, Color background) =>
      BoxDecoration(
        color: background,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
      );

  static SwapFillStage? _activityStage(Map<SwapFillStage, int> counts) {
    for (final stage in [
      SwapFillStage.refundPending,
      SwapFillStage.awaitingConfirmation,
      SwapFillStage.settling,
      SwapFillStage.preparing,
      SwapFillStage.matching,
      SwapFillStage.checking,
    ]) {
      if (counts.containsKey(stage)) return stage;
    }
    return null;
  }

  static String _label(SwapFillStage stage) => switch (stage) {
    SwapFillStage.queued => 'Queued'.tr,
    SwapFillStage.matching => 'Matching'.tr,
    SwapFillStage.preparing => 'Match accepted'.tr,
    SwapFillStage.awaitingConfirmation => 'Awaiting confirmation'.tr,
    SwapFillStage.settling => 'Settling'.tr,
    SwapFillStage.refundPending => 'Refund pending'.tr,
    SwapFillStage.settled => 'Settled'.tr,
    SwapFillStage.skipped => 'Skipped'.tr,
    SwapFillStage.failed => 'Failed'.tr,
    SwapFillStage.refunded => 'Refunded'.tr,
    SwapFillStage.checking => 'Checking status'.tr,
  };
}
