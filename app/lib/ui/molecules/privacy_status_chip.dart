import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

enum PrivacyStatus { private, limited, connecting, offline }

class PrivacyStatusChip extends StatelessWidget {
  const PrivacyStatusChip({
    required this.status,
    this.onTap,
    this.compact = false,
    this.dotOnly = false,
    super.key,
  });

  final PrivacyStatus status;
  final VoidCallback? onTap;
  final bool compact;
  final bool dotOnly;

  String get _label {
    switch (status) {
      case PrivacyStatus.private:
        return 'Connected - Secure'.tr;
      case PrivacyStatus.limited:
        return 'Connected - Limited'.tr;
      case PrivacyStatus.connecting:
        return 'Connecting'.tr;
      case PrivacyStatus.offline:
        return 'Offline'.tr;
    }
  }

  Color _dotColor(BuildContext context) {
    final colors = AppColors.of(context);
    switch (status) {
      case PrivacyStatus.private:
        return colors.success;
      case PrivacyStatus.limited:
        return colors.highlight;
      case PrivacyStatus.connecting:
        return colors.info;
      case PrivacyStatus.offline:
        return colors.error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = dotOnly
        ? const EdgeInsets.all(PSpacing.xs)
        : compact
        ? const EdgeInsets.symmetric(
            horizontal: PSpacing.sm,
            vertical: PSpacing.xs,
          )
        : const EdgeInsets.symmetric(
            horizontal: PSpacing.md,
            vertical: PSpacing.xs,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        const maxLabelWidth = 220.0;
        final horizontalPadding = padding.horizontal;
        final availableLabelWidth = constraints.hasBoundedWidth
            ? math.max(
                0.0,
                constraints.maxWidth - horizontalPadding - 8 - PSpacing.xs,
              )
            : maxLabelWidth;
        final labelWidth = math.min(maxLabelWidth, availableLabelWidth);

        final colors = AppColors.of(context);
        return Semantics(
          container: true,
          label: _label,
          button: onTap != null,
          onTap: onTap,
          excludeSemantics: true,
          child: Tooltip(
            message: _label,
            excludeFromSemantics: true,
            child: InkWell(
              onTap: onTap,
              excludeFromSemantics: true,
              borderRadius: BorderRadius.circular(PSpacing.radiusFull),
              child: Container(
                constraints: onTap == null
                    ? null
                    : const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: padding,
                decoration: dotOnly
                    ? null
                    : BoxDecoration(
                        color: colors.backgroundSurface,
                        borderRadius: BorderRadius.circular(
                          PSpacing.radiusFull,
                        ),
                        border: Border.all(color: colors.borderSubtle),
                      ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: dotOnly
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _dotColor(context),
                        shape: BoxShape.circle,
                      ),
                    ),
                    if (!dotOnly) ...[
                      const SizedBox(width: PSpacing.xs),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: labelWidth),
                        child: Text(
                          _label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PTypography.labelSmall(
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
