import 'package:material_ui/material_ui.dart';

import 'package:timeago/timeago.dart' as timeago;

import '../atoms/p_icon.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../design/themes/wallet_palette.dart';
import 'p_card.dart';
import '../../core/i18n/arb_text_localizer.dart';

class TransactionRowV2 extends StatelessWidget {
  const TransactionRowV2({
    required this.isReceived,
    required this.isConfirmed,
    this.isExpired = false,
    required this.amountText,
    required this.timestamp,
    this.memo,
    this.addressLabel,
    this.onTap,
    this.compactHistory = false,
    this.amountHidden = false,
    this.groupedByDay = false,
    super.key,
  });

  final bool isReceived;
  final bool isConfirmed;
  final bool isExpired;
  final String amountText;
  final DateTime timestamp;
  final String? memo;
  final String? addressLabel;
  final VoidCallback? onTap;
  final bool compactHistory;
  final bool amountHidden;
  final bool groupedByDay;

  static const Key semanticsKey = Key('transaction-row-semantics');
  static const Key directionKey = Key('transaction-row-direction');
  static const Key amountKey = Key('transaction-row-amount');
  static const Key amountSurfaceKey = Key('transaction-row-amount-surface');
  static const Key directionIconKey = Key('transaction-row-direction-icon');
  static const Key metadataKey = Key('transaction-row-metadata');

  static const double _compactContentBreakpoint = 460;

  @override
  Widget build(BuildContext context) {
    // Build only the masked value: the original must not remain in semantics or
    // an outgoing animated child when the shared privacy control is enabled.
    final visibleAmount = amountHidden ? '•••• ARRR' : amountText;
    final statusText = isExpired
        ? 'Expired'.tr
        : isConfirmed
        ? 'Confirmed'.tr
        : 'Pending'.tr;
    final statusColor = isExpired
        ? AppColors.error
        : isConfirmed
        ? AppColors.success
        : AppColors.warning;
    final directionLabel = isReceived ? 'Received'.tr : 'Sent'.tr;
    final timeLabel = timeago.format(timestamp);

    if (compactHistory) {
      final localizations = MaterialLocalizations.of(context);
      final clock = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(timestamp),
      );
      final timestampLabel =
          groupedByDay || DateUtils.isSameDay(timestamp, DateTime.now())
          ? clock
          : localizations.formatShortDate(timestamp);
      return Semantics(
        key: semanticsKey,
        container: true,
        button: onTap != null,
        label: [
          directionLabel,
          visibleAmount,
          statusText,
          localizations.formatFullDate(timestamp),
          clock,
          if (addressLabel?.isNotEmpty ?? false) addressLabel!,
          if (memo?.isNotEmpty ?? false) 'Has memo'.tr,
        ].join(', '),
        excludeSemantics: true,
        onTap: onTap,
        child: _HistoryRowSurface(
          onTap: onTap,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >= 600 &&
                  MediaQuery.textScalerOf(context).scale(1) <= 1.3;
              final identity = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    addressLabel ?? directionLabel,
                    key: directionKey,
                    style: PTypography.bodyMedium().copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: PSpacing.xs),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          timestampLabel,
                          style: PTypography.bodySmall(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (memo?.isNotEmpty ?? false) ...[
                        const SizedBox(width: PSpacing.xs),
                        const _CompactMemoIndicator(),
                      ],
                    ],
                  ),
                ],
              );
              final amount = _TransactionAmount(
                amountText: visibleAmount,
                color: isReceived ? AppColors.success : AppColors.textPrimary,
                compact: !wide,
              );
              final status = Text(
                statusText,
                key: metadataKey,
                style: PTypography.bodySmall(color: statusColor),
              );
              if (!wide) {
                final largeText =
                    MediaQuery.textScalerOf(context).scale(1) > 1.3;
                final heading = Text(
                  addressLabel ?? directionLabel,
                  key: directionKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (largeText
                              ? PTypography.caption
                              : PTypography.bodyMedium)(
                            color: largeText
                                ? AppColors.textSecondary
                                : AppColors.textPrimary,
                          )
                          .copyWith(fontWeight: FontWeight.w500),
                );
                final value = Text(
                  visibleAmount,
                  key: amountKey,
                  maxLines: 1,
                  softWrap: false,
                  style: PTypography.bodyMedium(color: AppColors.textPrimary)
                      .copyWith(
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                );
                if (largeText) {
                  // The direction icon belongs to the identity, not a permanent
                  // side rail that takes width away from enlarged exact values.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          PIcon(
                            key: directionIconKey,
                            isReceived ? Icons.south_west : Icons.north_east,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: heading),
                        ],
                      ),
                      const SizedBox(height: 6),
                      FittedBox(
                        key: amountSurfaceKey,
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: value,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        key: metadataKey,
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            timestampLabel,
                            style: PTypography.caption(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          if (memo?.isNotEmpty ?? false)
                            const _CompactMemoIndicator(),
                          Text(
                            statusText,
                            style: PTypography.caption(
                              color: isConfirmed
                                  ? AppColors.textSecondary
                                  : statusColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.backgroundSurface,
                      ),
                      child: PIcon(
                        isReceived ? Icons.south_west : Icons.north_east,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(flex: 2, child: heading),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 3,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: value,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            key: metadataKey,
                            children: [
                              Expanded(
                                child: Text(
                                  timestampLabel,
                                  style: PTypography.caption(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              if (memo?.isNotEmpty ?? false) ...[
                                const _CompactMemoIndicator(),
                                const SizedBox(width: 8),
                              ],
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  statusText,
                                  textAlign: TextAlign.end,
                                  style: PTypography.caption(
                                    color: isConfirmed
                                        ? AppColors.textSecondary
                                        : statusColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _TransactionDirectionIcon(isReceived: isReceived),
                  const SizedBox(width: PSpacing.md),
                  Expanded(flex: 3, child: identity),
                  Expanded(flex: 2, child: status),
                  Expanded(flex: 3, child: amount),
                  const SizedBox(width: PSpacing.md),
                  PIcon(
                    Icons.chevron_right,
                    size: 18,
                    color: AppColors.textTertiary,
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    final semanticLabel = <String>[
      directionLabel,
      visibleAmount,
      statusText,
      timeLabel,
      if (addressLabel != null && addressLabel!.isNotEmpty) addressLabel!,
      if (memo != null && memo!.isNotEmpty) 'Has memo'.tr,
    ].join(', ');

    return Semantics(
      key: semanticsKey,
      button: onTap != null,
      container: true,
      excludeSemantics: true,
      label: semanticLabel,
      onTap: onTap,
      child: PCard(
        onTap: onTap,
        padding: const EdgeInsets.all(PSpacing.md),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final useCompactLayout =
                constraints.maxWidth < _compactContentBreakpoint ||
                textScale > 1.3;

            final direction = _TransactionDirection(
              directionLabel: directionLabel,
              addressLabel: addressLabel,
            );
            final metadata = _TransactionMetadata(
              statusText: statusText,
              statusColor: statusColor,
              timeLabel: timeLabel,
              hasMemo: memo != null && memo!.isNotEmpty,
            );
            final amount = _TransactionAmount(
              amountText: visibleAmount,
              color: isReceived ? AppColors.success : AppColors.textPrimary,
              compact: useCompactLayout,
            );

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TransactionDirectionIcon(isReceived: isReceived),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: useCompactLayout
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            direction,
                            const SizedBox(height: PSpacing.xs),
                            amount,
                            const SizedBox(height: PSpacing.xs),
                            metadata,
                          ],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  direction,
                                  const SizedBox(height: PSpacing.xxs),
                                  metadata,
                                ],
                              ),
                            ),
                            const SizedBox(width: PSpacing.lg),
                            Flexible(child: amount),
                          ],
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CompactMemoIndicator extends StatelessWidget {
  const _CompactMemoIndicator();

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Has memo'.tr,
    child: PIcon(Icons.note_outlined, size: 14, color: AppColors.textTertiary),
  );
}

/// History is a continuous list, not a stack of separately outlined cards.
/// InkWell retains keyboard activation and a visible focus/hover treatment.
class _HistoryRowSurface extends StatelessWidget {
  const _HistoryRowSurface({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        focusColor: AppColors.focusRing.withValues(alpha: 0.14),
        hoverColor: AppColors.hoverOverlay,
        highlightColor: AppColors.pressedOverlay,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
          child: child,
        ),
      ),
    );
  }
}

class _TransactionDirectionIcon extends StatelessWidget {
  const _TransactionDirectionIcon({required this.isReceived});

  final bool isReceived;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.textSecondary;

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.backgroundSurface,
        shape: BoxShape.circle,
      ),
      child: PIcon(
        isReceived ? Icons.south_west : Icons.north_east,
        color: color,
        size: PSpacing.iconMD,
      ),
    );
  }
}

class _TransactionDirection extends StatelessWidget {
  const _TransactionDirection({
    required this.directionLabel,
    required this.addressLabel,
  });

  final String directionLabel;
  final String? addressLabel;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: PSpacing.xs,
      runSpacing: PSpacing.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          directionLabel,
          key: TransactionRowV2.directionKey,
          style: PTypography.titleMedium(color: AppColors.textPrimary),
        ),
        if (addressLabel != null && addressLabel!.isNotEmpty)
          _AddressLabel(text: addressLabel!),
      ],
    );
  }
}

class _TransactionAmount extends StatelessWidget {
  const _TransactionAmount({
    required this.amountText,
    required this.color,
    required this.compact,
  });

  final String amountText;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final alignment = compact ? Alignment.centerLeft : Alignment.centerRight;

    return Align(
      alignment: alignment,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: Text(
          amountText,
          key: TransactionRowV2.amountKey,
          maxLines: 1,
          softWrap: false,
          textAlign: compact ? TextAlign.start : TextAlign.end,
          style: PTypography.numberMedium(
            color: color,
          ).copyWith(fontSize: compact ? 15 : 16, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}

class _TransactionMetadata extends StatelessWidget {
  const _TransactionMetadata({
    required this.statusText,
    required this.statusColor,
    required this.timeLabel,
    required this.hasMemo,
  });

  final String statusText;
  final Color statusColor;
  final String timeLabel;
  final bool hasMemo;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: TransactionRowV2.metadataKey,
      spacing: PSpacing.sm,
      runSpacing: PSpacing.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: PSpacing.xs),
            Flexible(
              child: Text(
                statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PTypography.bodySmall(color: statusColor),
              ),
            ),
          ],
        ),
        Text(
          timeLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PTypography.bodySmall(color: AppColors.textSecondary),
        ),
        if (hasMemo) const _MemoIndicator(),
      ],
    );
  }
}

class _MemoIndicator extends StatelessWidget {
  const _MemoIndicator();

  @override
  Widget build(BuildContext context) {
    final palette = WalletPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: PSpacing.xs,
        vertical: PSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: palette.selectedBackground,
        borderRadius: BorderRadius.circular(PSpacing.radiusSM),
        border: Border.all(color: palette.selectedBorder),
      ),
      child: Text(
        'Has memo'.tr,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: PTypography.labelSmall(color: palette.textSecondary),
      ),
    );
  }
}

class _AddressLabel extends StatelessWidget {
  const _AddressLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: PSpacing.xs,
        vertical: PSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: AppColors.selectedBackground,
        borderRadius: BorderRadius.circular(PSpacing.radiusSM),
        border: Border.all(color: AppColors.selectedBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 140),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PTypography.labelSmall(color: AppColors.focusRing),
        ),
      ),
    );
  }
}
