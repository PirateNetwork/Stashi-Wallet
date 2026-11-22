import 'package:material_ui/material_ui.dart';

import 'p_icon.dart';
import '../../core/i18n/arb_text_localizer.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

/// Stashi Wallet Tag (Chip)
class PTag extends StatelessWidget {
  const PTag({
    required this.label,
    this.onDelete,
    this.selected = false,
    this.avatar,
    super.key,
  });

  final String label;
  final VoidCallback? onDelete;
  final bool selected;
  final Widget? avatar;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: PSpacing.sm,
        vertical: onDelete == null ? PSpacing.xs : 0,
      ),
      decoration: BoxDecoration(
        color: selected
            ? AppColors.of(context).selectedBackground
            : AppColors.of(context).backgroundSurface,
        borderRadius: BorderRadius.circular(PSpacing.radiusFull),
        border: Border.all(
          color: selected
              ? AppColors.of(context).selectedBorder
              : Colors.transparent,
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatar != null) ...[avatar!, SizedBox(width: PSpacing.xs)],
          Flexible(
            child: Text(
              label,
              style: PTypography.labelSmall(
                color: selected
                    ? AppColors.of(context).focusRing
                    : AppColors.of(context).textPrimary,
              ),
            ),
          ),
          if (onDelete != null) ...[
            SizedBox(width: PSpacing.xs),
            IconButton(
              onPressed: onDelete,
              tooltip: 'Remove'.tr,
              icon: PIcon(
                Icons.close,
                size: PSpacing.iconSM,
                color: AppColors.of(context).textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
