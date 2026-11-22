import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

/// Stashi Wallet List Tile
class PListTile extends StatefulWidget {
  const PListTile({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.enabled = true,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  State<PListTile> createState() => _PListTileState();
}

class _PListTileState extends State<PListTile> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: widget.onTap != null && widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        constraints: const BoxConstraints(minHeight: 64),
        decoration: BoxDecoration(
          color: _isHovered && widget.onTap != null && widget.enabled
              ? AppColors.of(context).hoverOverlay
              : Colors.transparent,
          borderRadius: BorderRadius.circular(PSpacing.radiusMD),
          border: _isFocused
              ? Border.all(color: AppColors.of(context).focusRing, width: 2)
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.enabled ? widget.onTap : null,
            onFocusChange: (focused) {
              if (_isFocused != focused) {
                setState(() => _isFocused = focused);
              }
            },
            borderRadius: BorderRadius.circular(PSpacing.radiusMD),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: PSpacing.listItemPaddingHorizontal,
                vertical: PSpacing.listItemPaddingVertical,
              ),
              child: Row(
                children: [
                  if (widget.leading != null) ...[
                    IconTheme(
                      data: IconThemeData(
                        color: widget.enabled
                            ? AppColors.of(context).textSecondary
                            : AppColors.of(context).textDisabled,
                        size: 22,
                      ),
                      child: widget.leading!,
                    ),
                    SizedBox(width: PSpacing.md),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          style: PTypography.titleSmall(
                            color: widget.enabled
                                ? AppColors.of(context).textPrimary
                                : AppColors.of(context).textDisabled,
                          ),
                        ),
                        if (widget.subtitle != null) ...[
                          SizedBox(height: PSpacing.xxs),
                          Text(
                            widget.subtitle!,
                            style: PTypography.bodySmall(
                              color: widget.enabled
                                  ? AppColors.of(context).textSecondary
                                  : AppColors.of(context).textDisabled,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.trailing != null) ...[
                    SizedBox(width: PSpacing.md),
                    IconTheme(
                      data: IconThemeData(
                        color: widget.enabled
                            ? AppColors.of(context).textSecondary
                            : AppColors.of(context).textDisabled,
                        size: PSpacing.iconMD,
                      ),
                      child: widget.trailing!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
