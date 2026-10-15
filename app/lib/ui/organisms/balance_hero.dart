import 'package:flutter/material.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/typography.dart';
import '../atoms/p_icon.dart';
import '../atoms/p_icon_button.dart';
import '../../core/i18n/arb_text_localizer.dart';

/// A balance is the content, not a decorative dashboard panel. Monetary text
/// stays exact; fractional significance is never rounded away for appearance.
class BalanceHero extends StatelessWidget {
  const BalanceHero({
    required this.balanceText,
    this.label = 'Balance',
    this.secondaryText,
    this.helperText,
    this.compact = false,
    this.isHidden = false,
    this.onToggleVisibility,
    this.onSwapDisplay,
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 44),
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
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
                  onPressed: onToggleVisibility,
                  tooltip: isHidden ? 'Show balance'.tr : 'Hide balance'.tr,
                  size: PIconButtonSize.medium,
                )
              else
                const SizedBox(width: 44),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final fontSize = constraints.maxWidth > 600 ? 64.0 : 46.0;
              final style = PTypography.displaySmall(color: colors.textPrimary)
                  .copyWith(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -1.8,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  );
              final split = number.indexOf('.');
              final isSubUnit =
                  split >= 0 &&
                  number.substring(0, split).replaceAll(',', '') == '0';
              return Semantics(
                label: display,
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text.rich(
                      TextSpan(
                        style: style,
                        children: [
                          if (monetary && split >= 0 && !isSubUnit) ...[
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
                  ),
                ),
              );
            },
          ),
          if (monetary) ...[
            const SizedBox(height: 10),
            Text(
              'ARRR',
              style: PTypography.labelSmall(color: colors.textSecondary)
                  .copyWith(letterSpacing: 2),
            ),
          ],
          if (secondary != null) ...[
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  secondary,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                  textAlign: TextAlign.center,
                ),
                if (onSwapDisplay != null)
                  PIconButton(
                    icon: PIcon(
                      Icons.swap_vert,
                      size: 17,
                      color: colors.textSecondary,
                    ),
                    onPressed: onSwapDisplay,
                    tooltip: 'Swap balance display'.tr,
                    size: PIconButtonSize.medium,
                  ),
              ],
            ),
          ],
          if (helperText != null && !isHidden) ...[
            const SizedBox(height: 10),
            Text(
              helperText!,
              textAlign: TextAlign.center,
              style: PTypography.bodySmall(color: colors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
