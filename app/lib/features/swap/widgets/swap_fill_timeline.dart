import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_order_progress.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';

class SwapFillTimeline extends StatefulWidget {
  const SwapFillTimeline({
    required this.updates,
    required this.stageLabel,
    required this.now,
    required this.isRunning,
    super.key,
  });

  final List<SwapFillUpdate> updates;
  final String Function(SwapFillStage) stageLabel;
  final DateTime now;
  final bool isRunning;

  @override
  State<SwapFillTimeline> createState() => _SwapFillTimelineState();
}

class _SwapFillTimelineState extends State<SwapFillTimeline>
    with SingleTickerProviderStateMixin {
  late final _insertion = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 300),
  );
  late final _reveal = _insertion.drive(CurveTween(curve: Curves.easeOutCubic));
  late final _slide = _reveal.drive(
    Tween(begin: const Offset(0, -0.16), end: Offset.zero),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _insertion.value = 1;
  }

  @override
  void didUpdateWidget(SwapFillTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.updates.length > oldWidget.updates.length &&
        !MediaQuery.disableAnimationsOf(context)) {
      _insertion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _insertion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final caption = PTypography.labelSmall(color: colors.textSecondary);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 510 * textScale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: PSpacing.xs),
                child: Row(
                  children: [
                    SizedBox(
                      width: 116,
                      child: Text('Observed at'.tr, style: caption),
                    ),
                    Expanded(child: Text('Step'.tr, style: caption)),
                    SizedBox(
                      width: 124,
                      child: Text(
                        'Time in step'.tr,
                        style: caption,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
            Divider(height: 1, color: colors.borderSubtle),
            for (var index = widget.updates.length - 1; index >= 0; index--)
              _row(context, index, wide),
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, int index, bool wide) {
    final colors = AppColors.of(context);
    final update = widget.updates[index];
    final latest = index == widget.updates.length - 1;
    final current = latest && widget.isRunning && update.stage.isCurrent;
    final end = !latest
        ? widget.updates[index + 1].observedAt
        : current
        ? widget.now
        : null;
    final elapsed = end?.difference(update.observedAt);
    final timing = elapsed != null && !elapsed.isNegative
        ? formatSwapProgressDuration(elapsed)
        : null;
    final timestamp = Text(
      formatSwapProgressTime(context, update.observedAt, widget.now),
      style: PTypography.labelSmall(color: colors.textSecondary),
    );
    final duration = timing == null
        ? null
        : Text(
            current
                ? 'Elapsed {duration}'.trArgs({'duration': timing})
                : timing,
            style: PTypography.labelSmall(
              color: current ? colors.warning : colors.textSecondary,
            ),
            textAlign: wide ? TextAlign.end : TextAlign.start,
          );
    final marker = current
        ? colors.warning
        : update.stage == SwapFillStage.settled
        ? colors.success
        : colors.textSecondary;
    final description = Stack(
      children: [
        if (!latest || index > 0)
          PositionedDirectional(
            start: 4,
            top: latest ? 17 : 0,
            bottom: index == 0 ? null : 0,
            height: index == 0 ? 17 : null,
            child: ColoredBox(
              color: colors.textSecondary.withValues(alpha: 0.30),
              child: const SizedBox(width: 1),
            ),
          ),
        PositionedDirectional(
          start: 0,
          top: 12,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: current ? colors.backgroundElevated : marker,
              border: current ? Border.all(color: marker, width: 2) : null,
            ),
            child: const SizedBox.square(dimension: 9),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            20,
            PSpacing.sm,
            0,
            PSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: latest,
                child: Text(
                  widget.stageLabel(update.stage),
                  style: latest
                      ? PTypography.titleSmall(color: colors.textPrimary)
                      : PTypography.bodySmall(color: colors.textPrimary),
                ),
              ),
              if (!wide)
                Wrap(
                  spacing: PSpacing.md,
                  runSpacing: PSpacing.xs,
                  children: [timestamp, ?duration],
                ),
            ],
          ),
        ),
      ],
    );
    final row = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 116,
                child: Padding(
                  padding: const EdgeInsets.only(top: PSpacing.sm),
                  child: timestamp,
                ),
              ),
              Expanded(child: description),
              SizedBox(
                width: 124,
                child: Padding(
                  padding: const EdgeInsets.only(top: PSpacing.sm),
                  child: duration,
                ),
              ),
            ],
          )
        : description;
    return latest
        ? SizeTransition(
            sizeFactor: _reveal,
            alignment: Alignment.topCenter,
            child: ClipRect(
              child: SlideTransition(
                position: _slide,
                child: FadeTransition(
                  opacity: _reveal,
                  child: SizedBox(width: double.infinity, child: row),
                ),
              ),
            ),
          )
        : row;
  }
}

String formatSwapProgressTime(
  BuildContext context,
  DateTime date,
  DateTime now,
) {
  final local = date.toLocal();
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return DateUtils.isSameDay(local, now.toLocal())
      ? time
      : '${material.formatShortDate(local)} · $time';
}

String formatSwapProgressDuration(Duration elapsed, {bool roundUp = false}) {
  final millis = elapsed.isNegative ? 0 : elapsed.inMilliseconds;
  final seconds = (millis + (roundUp ? 999 : 0)) ~/ 1000;
  final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final remainder = (seconds % 60).toString().padLeft(2, '0');
  return '${seconds ~/ 3600}:$minutes:$remainder';
}
