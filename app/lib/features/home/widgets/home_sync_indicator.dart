import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/atoms/p_icon.dart';

class HomeSyncIndicator extends StatelessWidget {
  const HomeSyncIndicator({
    required this.progress,
    required this.currentHeight,
    required this.targetHeight,
    required this.stage,
    required this.blocksPerSecond,
    required this.isSyncing,
    required this.isComplete,
    required this.reduceMotion,
    this.eta,
    this.onOpenSettings,
    super.key,
  });

  final double progress;
  final int currentHeight;
  final int targetHeight;
  final String stage;
  final String? eta;
  final double blocksPerSecond;
  final bool isSyncing;
  final bool isComplete;
  final bool reduceMotion;
  final VoidCallback? onOpenSettings;

  static const Key currentHeightKey = Key('sync-current-height');
  static const Key targetHeightKey = Key('sync-target-height');
  static const Key etaKey = Key('sync-eta');
  static const Key speedKey = Key('sync-speed');

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final showProgress = isSyncing && targetHeight > currentHeight;
    final repairPaused = onOpenSettings != null;
    final icon = repairPaused
        ? Icons.info_outline
        : isSyncing
        ? Icons.sync
        : Icons.sync_disabled;
    final iconColor = repairPaused
        ? colors.highlight
        : isSyncing
        ? colors.gradientAStart
        : colors.textSecondary;
    final blockProgressText = (targetHeight > 0 && currentHeight > 0)
        ? 'Block {currentHeight} / {targetHeight}'.trArgs({
            'currentHeight': currentHeight,
            'targetHeight': targetHeight,
          })
        : (currentHeight > 0)
        ? 'Block {currentHeight}'.trArgs({'currentHeight': currentHeight})
        : (targetHeight > 0)
        ? 'Block 0 / {targetHeight}'.trArgs({'targetHeight': targetHeight})
        : 'Block 0'.tr;
    if (isComplete) {
      return ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        leading: PIcon(
          Icons.check,
          size: 15,
          color: AppColors.of(context).textSecondary,
        ),
        title: Text(
          'Up to date'.tr,
          style: PTypography.bodySmall(
            color: AppColors.of(context).textSecondary,
          ),
        ),
        trailing: PIcon(
          Icons.expand_more,
          size: 14,
          color: AppColors.of(context).textSecondary,
        ),
        children: [
          _SyncMetrics(
            currentHeight: currentHeight,
            targetHeight: targetHeight,
            statusText: null,
            blocksPerSecond: 0,
          ),
        ],
      );
    }
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Wallet sync status'.tr,
      value: blockProgressText,
      child: PCard(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (isSyncing)
                  RepeatingAnimationBuilder<double>(
                    animatable: Tween<double>(begin: 0, end: 1),
                    duration: const Duration(seconds: 2),
                    paused: reduceMotion || !isSyncing,
                    builder: (context, value, child) {
                      return Transform.rotate(
                        angle: value * 2 * math.pi,
                        child: child,
                      );
                    },
                    child: PIcon(icon, size: 16, color: iconColor),
                  )
                else
                  PIcon(icon, size: 16, color: iconColor),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: Text(
                    stage,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: PTypography.caption().copyWith(
                      color: AppColors.of(context).textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (showProgress) ...[
                  const SizedBox(width: PSpacing.sm),
                  Text(
                    '${(progress * 100).toStringAsFixed(1)}%',
                    style: PTypography.caption().copyWith(
                      color: AppColors.of(context).gradientAStart,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ],
            ),
            if (showProgress) ...[
              const SizedBox(height: PSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress.clamp(0.0, 1.0),
                  backgroundColor: AppColors.of(context).backgroundElevated,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    AppColors.of(context).gradientAStart,
                  ),
                  minHeight: 4,
                  semanticsLabel: 'Sync progress'.tr,
                ),
              ),
            ],
            const SizedBox(height: PSpacing.sm),
            if (repairPaused) ...[
              Text(
                'In Settings, go to Advanced and choose Rescan blockchain.'.tr,
                style: PTypography.bodySmall(color: colors.textSecondary),
              ),
              const SizedBox(height: PSpacing.sm),
              PButton(
                onPressed: onOpenSettings,
                variant: PButtonVariant.outline,
                size: PButtonSize.small,
                text: 'Open settings'.tr,
              ),
            ] else
              _SyncMetrics(
                currentHeight: currentHeight,
                targetHeight: targetHeight,
                statusText: showProgress ? eta ?? 'Calculating...'.tr : null,
                blocksPerSecond: showProgress ? blocksPerSecond : 0,
              ),
          ],
        ),
      ),
    );
  }
}

class _SyncMetrics extends StatelessWidget {
  const _SyncMetrics({
    required this.currentHeight,
    required this.targetHeight,
    required this.statusText,
    required this.blocksPerSecond,
  });

  final int currentHeight;
  final int targetHeight;
  final String? statusText;
  final double blocksPerSecond;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final metrics = <_SyncMetric>[
      _SyncMetric(
        label: 'Height'.tr,
        tooltip: 'Current wallet block height'.tr,
        value: localizations.formatDecimal(currentHeight),
        valueKey: HomeSyncIndicator.currentHeightKey,
      ),
      if (targetHeight > 0)
        _SyncMetric(
          label: 'Target'.tr,
          tooltip: 'Current chain tip'.tr,
          value: localizations.formatDecimal(targetHeight),
          valueKey: HomeSyncIndicator.targetHeightKey,
        ),
      if (statusText != null)
        _SyncMetric(
          label: 'ETA'.tr,
          tooltip: 'Estimated time remaining'.tr,
          value: statusText!,
          valueKey: HomeSyncIndicator.etaKey,
        ),
      if (blocksPerSecond > 0)
        _SyncMetric(
          label: 'blk/s',
          tooltip: 'Current sync speed'.tr,
          value: blocksPerSecond.toStringAsFixed(1),
          valueKey: HomeSyncIndicator.speedKey,
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = PSpacing.md;
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final minimumMetricWidth = 120.0 * textScale.clamp(1.0, 2.0);
        final allMetricsWidth =
            (minimumMetricWidth * metrics.length) +
            (gap * math.max(0, metrics.length - 1));
        final columns = constraints.maxWidth >= allMetricsWidth
            ? metrics.length
            : constraints.maxWidth >= (minimumMetricWidth * 2) + gap
            ? math.min(2, metrics.length)
            : 1;
        final itemWidth = columns == 0
            ? constraints.maxWidth
            : (constraints.maxWidth - (gap * (columns - 1))) / columns;
        final orphanedLastMetric = columns > 1 && metrics.length % columns == 1;

        return Wrap(
          spacing: gap,
          runSpacing: PSpacing.sm,
          children: [
            for (var index = 0; index < metrics.length; index++)
              SizedBox(
                width: orphanedLastMetric && index == metrics.length - 1
                    ? constraints.maxWidth
                    : itemWidth,
                child: metrics[index],
              ),
          ],
        );
      },
    );
  }
}

class _SyncMetric extends StatelessWidget {
  const _SyncMetric({
    required this.label,
    required this.tooltip,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String tooltip;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: PTypography.labelSmall(
              color: AppColors.of(context).textTertiary,
            ),
          ),
          const SizedBox(height: PSpacing.xxs),
          Text(
            value,
            key: valueKey,
            style: PTypography.codeSmall(
              color: AppColors.of(context).textSecondary,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }
}
