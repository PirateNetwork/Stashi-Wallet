import 'package:material_ui/material_ui.dart';

import 'p_icon.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

/// High-level text button that replaces the default Material TextButton.
///
/// Provides consistent typography, hover/focus states, and accent colors
/// that match the Pirate design system.
class PTextButton extends StatefulWidget {
  const PTextButton({
    String? label,
    String? text,
    this.onPressed,
    this.leadingIcon,
    this.trailingIcon,
    this.variant = PTextButtonVariant.accent,
    this.compact = false,
    this.fullWidth = false,
    this.wrapLabel = false,
    this.labelStyle,
    super.key,
  }) : label = label ?? text ?? '',
       assert(label != null || text != null, 'Provide label or text');

  final String label;
  final VoidCallback? onPressed;
  final IconData? leadingIcon;
  final IconData? trailingIcon;
  final PTextButtonVariant variant;
  final bool compact;
  final bool fullWidth;

  /// Task-critical action names may reflow at enlarged text sizes. Existing
  /// compact utility actions keep their established single-line treatment.
  final bool wrapLabel;

  /// Optional hierarchy for a contextual action; variant colours still apply.
  final TextStyle? labelStyle;

  bool get _isDisabled => onPressed == null;

  @override
  State<PTextButton> createState() => _PTextButtonState();
}

class _PTextButtonState extends State<PTextButton> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget._isDisabled
        ? AppColors.of(context).textDisabled
        : widget.variant.textColor(context);
    final hoverColor = widget.variant.hoverColor(context);
    final focusOutline = widget.variant.focusColor(context);

    final horizontalPadding = widget.compact ? PSpacing.sm : PSpacing.md;
    final verticalPadding = widget.compact ? PSpacing.xs : PSpacing.sm;

    final content = Row(
      mainAxisSize: widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: widget.fullWidth
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      children: [
        if (widget.leadingIcon != null) ...[
          PIcon(widget.leadingIcon, size: PSpacing.iconMD, color: textColor),
          const SizedBox(width: PSpacing.xs),
        ],
        Flexible(
          child: Text(
            widget.label,
            maxLines: widget.wrapLabel ? null : 1,
            overflow: widget.wrapLabel ? null : TextOverflow.ellipsis,
            style: (widget.labelStyle ?? PTypography.labelLarge()).copyWith(
              color: textColor,
            ),
            textAlign: widget.fullWidth ? TextAlign.center : TextAlign.left,
          ),
        ),
        if (widget.trailingIcon != null) ...[
          const SizedBox(width: PSpacing.xs),
          PIcon(widget.trailingIcon, size: PSpacing.iconMD, color: textColor),
        ],
      ],
    );

    final borderRadius = BorderRadius.circular(PSpacing.radiusMD);

    return MouseRegion(
      cursor: widget._isDisabled
          ? SystemMouseCursors.forbidden
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        decoration: BoxDecoration(
          color: _isHovered && !widget._isDisabled
              ? hoverColor
              : Colors.transparent,
          borderRadius: borderRadius,
          border: _isFocused ? Border.all(color: focusOutline, width: 2) : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget._isDisabled ? null : widget.onPressed,
            onFocusChange: (focused) {
              if (_isFocused != focused) {
                setState(() => _isFocused = focused);
              }
            },
            borderRadius: borderRadius,
            splashColor: focusOutline.withValues(alpha: 0.2),
            highlightColor: hoverColor,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: verticalPadding,
              ),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

/// Variants for text buttons that map to brand colors.
enum PTextButtonVariant { accent, neutral, subtle, danger }

extension _VariantColorExtension on PTextButtonVariant {
  Color textColor(BuildContext context) {
    switch (this) {
      case PTextButtonVariant.accent:
        return AppColors.of(context).gradientAStart;
      case PTextButtonVariant.neutral:
        return AppColors.of(context).textPrimary;
      case PTextButtonVariant.subtle:
        return AppColors.of(context).textSecondary;
      case PTextButtonVariant.danger:
        return AppColors.of(context).error;
    }
  }

  Color hoverColor(BuildContext context) {
    switch (this) {
      case PTextButtonVariant.accent:
        return AppColors.of(context).gradientAStart.withValues(alpha: 0.08);
      case PTextButtonVariant.neutral:
        return AppColors.of(context).hoverOverlay;
      case PTextButtonVariant.subtle:
        return AppColors.of(context).hoverOverlay;
      case PTextButtonVariant.danger:
        return AppColors.of(context).error.withValues(alpha: 0.12);
    }
  }

  Color focusColor(BuildContext context) {
    switch (this) {
      case PTextButtonVariant.accent:
        return AppColors.of(context).gradientAEnd;
      case PTextButtonVariant.neutral:
        return AppColors.of(context).focusRing;
      case PTextButtonVariant.subtle:
        return AppColors.of(context).focusRing.withValues(alpha: 0.7);
      case PTextButtonVariant.danger:
        return AppColors.of(context).error;
    }
  }
}
