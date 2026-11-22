import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/typography.dart';
import '../atoms/p_icon.dart';
import '../atoms/p_icon_button.dart';
import '../../core/i18n/arb_text_localizer.dart';

/// A balance is the content, not a decorative dashboard panel. Monetary text
/// stays exact; fractional significance is never rounded away for appearance.
class BalanceHero extends StatelessWidget {
  static const Key labelKey = Key('balance-hero-label');
  static const Key amountKey = Key('balance-hero-amount');
  const BalanceHero({
    required this.balanceText,
    this.label = 'Balance',
    this.secondaryText,
    this.helperText,
    this.compact = false,
    this.isHidden = false,
    this.onToggleVisibility,
    this.onSwapDisplay,
    this.onCopy,
    super.key,
  });
  final String balanceText;
  final String label;
  final String? secondaryText;
  final String? helperText;
  final bool compact;
  final bool isHidden;
  final VoidCallback? onToggleVisibility;
  final VoidCallback? onSwapDisplay;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final display = isHidden ? '*******' : balanceText;
    final secondary = secondaryText == null
        ? null
        : isHidden
        ? '*******'
        : secondaryText!;
    final monetary = display.endsWith(' ARRR');
    final number = monetary
        ? display.substring(0, display.length - 5)
        : display;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Large text needs a reading layout, not a scaled-down poster. Remove
        // the centring spacers and keep the full amount in one coherent style.
        final readingLayout =
            constraints.maxWidth < 480 &&
            MediaQuery.textScalerOf(context).scale(1) > 1.3;
        final secondaryLabel = secondary == null
            ? null
            : Text(
                secondary,
                style: (readingLayout
                    ? PTypography.caption
                    : PTypography.bodySmall)(color: colors.textSecondary),
                textAlign: readingLayout ? TextAlign.start : TextAlign.center,
              );
        final swapControl = secondary == null || onSwapDisplay == null
            ? null
            : PIconButton(
                icon: PIcon(
                  Icons.swap_vert,
                  size: 17,
                  color: colors.textSecondary,
                ),
                onPressed: onSwapDisplay,
                tooltip: 'Swap balance display'.tr,
                size: PIconButtonSize.medium,
              );
        return Padding(
          padding: EdgeInsets.symmetric(
            vertical: compact || readingLayout ? 6 : 14,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: readingLayout
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Row(
                children: [
                  if (!readingLayout) const SizedBox(width: 44),
                  Expanded(
                    child: Text(
                      key: labelKey,
                      label,
                      textAlign: readingLayout
                          ? TextAlign.start
                          : TextAlign.center,
                      style: PTypography.bodySmall(color: colors.textSecondary),
                    ),
                  ),
                  if (onToggleVisibility != null)
                    PIconButton(
                      icon: PIcon(
                        isHidden
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        color: colors.textSecondary,
                        size: 20,
                      ),
                      onPressed: () {
                        // A previously selected amount must not remain in the
                        // page's copy selection after the balance is hidden.
                        context
                            .findAncestorStateOfType<SelectableRegionState>()
                            ?.clearSelection();
                        onToggleVisibility!();
                      },
                      tooltip: isHidden ? 'Show balance'.tr : 'Hide balance'.tr,
                      size: PIconButtonSize.medium,
                    )
                  else if (!readingLayout)
                    const SizedBox(width: 44),
                ],
              ),
              SizedBox(height: compact || readingLayout ? 4 : 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final fontSize = constraints.maxWidth > 600
                      ? (compact ? 52.0 : 64.0)
                      : (compact ? 40.0 : 46.0);
                  final style =
                      PTypography.displaySmall(color: colors.textPrimary)
                          .copyWith(
                            fontSize: fontSize,
                            fontWeight: FontWeight.w500,
                            letterSpacing: readingLayout ? -.5 : -1.8,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          );
                  final split = number.indexOf('.');
                  final isSubUnit =
                      split >= 0 &&
                      number.substring(0, split).replaceAll(',', '') == '0';
                  final amount = FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: readingLayout
                        ? AlignmentDirectional.centerStart
                        : Alignment.center,
                    child: Text.rich(
                      key: amountKey,
                      TextSpan(
                        style: style,
                        children: [
                          if (monetary &&
                              split >= 0 &&
                              !isSubUnit &&
                              !readingLayout) ...[
                            TextSpan(text: number.substring(0, split)),
                            TextSpan(
                              text: number.substring(split),
                              style: style.copyWith(fontSize: fontSize * .78),
                            ),
                          ] else
                            TextSpan(text: number),
                        ],
                      ),
                    ),
                  );
                  final canCopy = !isHidden && onCopy != null;
                  return Semantics(
                    label: display,
                    button: canCopy,
                    hint: canCopy ? 'Copy balance'.tr : null,
                    onTap: canCopy ? onCopy : null,
                    child: ExcludeSemantics(
                      child: canCopy
                          ? Tooltip(
                              message: 'Copy balance'.tr,
                              child: InkWell(
                                onTap: onCopy,
                                borderRadius: BorderRadius.circular(12),
                                child: amount,
                              ),
                            )
                          : amount,
                    ),
                  );
                },
              ),
              if (monetary && !readingLayout) ...[
                SizedBox(
                  height: readingLayout
                      ? 4
                      : compact
                      ? 6
                      : 10,
                ),
                Text(
                  'ARRR',
                  style: PTypography.labelSmall(color: colors.textSecondary)
                      .copyWith(letterSpacing: 2),
                ),
              ],
              if (secondary != null || (readingLayout && monetary)) ...[
                SizedBox(
                  height: readingLayout
                      ? 4
                      : compact
                      ? 6
                      : 10,
                ),
                Wrap(
                  spacing: readingLayout ? 8 : 0,
                  runSpacing: 4,
                  alignment: readingLayout
                      ? WrapAlignment.start
                      : WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (readingLayout && monetary)
                      Text(
                        'ARRR',
                        style: PTypography.labelSmall(
                          color: colors.textSecondary,
                        ),
                      ),
                    if (readingLayout && secondaryLabel != null)
                      // Keep the conversion control attached to its value;
                      // it must never wrap into a lonely icon-only line.
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: secondaryLabel),
                          ?swapControl,
                        ],
                      )
                    else ...[
                      ?secondaryLabel,
                      ?swapControl,
                    ],
                  ],
                ),
              ],
              if (helperText != null && !isHidden) ...[
                SizedBox(
                  height: readingLayout
                      ? 4
                      : compact
                      ? 6
                      : 10,
                ),
                Text(
                  helperText!,
                  textAlign: readingLayout ? TextAlign.start : TextAlign.center,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
