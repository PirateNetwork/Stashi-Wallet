import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_icon.dart';

/// A shared, keyboard-accessible selector for the swap desk's small menus.
class SwapDropdown<T> extends StatelessWidget {
  const SwapDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    required this.label,
    super.key,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final selected = items.firstWhere((item) => item.value == value);
    return PopupMenuButton<T>(
      tooltip: label,
      enabled: onChanged != null,
      borderRadius: BorderRadius.circular(12),
      position: PopupMenuPosition.under,
      color: colors.backgroundElevated,
      surfaceTintColor: Colors.transparent,
      shadowColor: colors.shadow,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.borderSubtle),
      ),
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            child: DefaultTextStyle(
              style: PTypography.bodySmall(color: colors.textPrimary),
              child: Row(
                children: [
                  Expanded(child: item.child),
                  const SizedBox(width: 16),
                  if (item.value == value)
                    PIcon(Icons.check, size: 16, color: colors.textPrimary)
                  else
                    const SizedBox(width: 16),
                ],
              ),
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.backgroundPanel,
          border: Border.all(color: colors.borderSubtle),
          borderRadius: BorderRadius.circular(12),
        ),
        child: DefaultTextStyle(
          style: PTypography.labelMedium(color: colors.textPrimary),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: selected.child),
              const SizedBox(width: 10),
              PIcon(Icons.expand_more, size: 16, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
