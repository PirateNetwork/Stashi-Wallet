import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

/// Purpose-designed pill action with native focus, keyboard and tap behaviour.
class PButton extends StatefulWidget {
  const PButton({
    required this.onPressed,
    this.child,
    this.text,
    this.variant = PButtonVariant.primary,
    this.size = PButtonSize.medium,
    this.fullWidth = false,
    bool? loading,
    bool? isLoading,
    this.icon,
    this.autofocus = false,
    this.disabledTooltip,
    super.key,
  }) : loading = isLoading ?? loading ?? false,
       assert(child != null || text != null, 'Provide child or text');

  final VoidCallback? onPressed;
  final Widget? child;
  final String? text;
  final PButtonVariant variant;
  final PButtonSize size;
  final bool fullWidth;
  final bool loading;
  final Widget? icon;
  final bool autofocus;
  final String? disabledTooltip;

  @override
  State<PButton> createState() => _PButtonState();
}

class _PButtonState extends State<PButton> {
  bool _isPressed = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final disabled = widget.onPressed == null || widget.loading;
    final unavailable = widget.onPressed == null && !widget.loading;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final foreground = widget.variant.textColor(
      context,
      isDisabled: unavailable,
    );
    final background = unavailable
        ? colors.backgroundSurface
        : switch (widget.variant) {
            PButtonVariant.primary => colors.gradientAStart,
            PButtonVariant.secondary => colors.backgroundElevated,
            PButtonVariant.soft => colors.selectedBackground,
            PButtonVariant.danger => colors.errorBackground,
            PButtonVariant.outline ||
            PButtonVariant.ghost => Colors.transparent,
          };
    const radius = BorderRadius.all(Radius.circular(PSpacing.radiusFull));
    final button = AnimatedScale(
      scale: _isPressed && !disabled ? 0.985 : 1,
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 140),
        width: widget.fullWidth ? double.infinity : null,
        constraints: BoxConstraints(
          minHeight: widget.size.height,
          minWidth: 48,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: radius,
          border: Border.all(
            color: _isFocused && !disabled
                ? widget.variant == PButtonVariant.primary
                      ? colors.textOnAccent
                      : colors.focusRing
                : widget.variant == PButtonVariant.outline
                ? colors.borderDefault
                : Colors.transparent,
            width: 2,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: disabled ? null : widget.onPressed,
            autofocus: widget.autofocus,
            onFocusChange: (value) => setState(() => _isFocused = value),
            onHighlightChanged: (value) => setState(() => _isPressed = value),
            borderRadius: radius,
            mouseCursor: disabled
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            splashFactory: NoSplash.splashFactory,
            hoverColor: colors.hoverOverlay,
            highlightColor: colors.pressedOverlay,
            child: Padding(
              padding: widget.size.padding,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.loading) ...[
                    SizedBox.square(
                      dimension: widget.size.iconSize,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: foreground,
                      ),
                    ),
                    const SizedBox(width: PSpacing.iconTextGap),
                  ] else if (widget.icon != null) ...[
                    IconTheme(
                      data: IconThemeData(
                        color: foreground,
                        size: widget.size.iconSize,
                      ),
                      child: widget.icon!,
                    ),
                    const SizedBox(width: PSpacing.iconTextGap),
                  ],
                  Flexible(
                    child: DefaultTextStyle(
                      textAlign: TextAlign.center,
                      style: widget.size.textStyle.copyWith(color: foreground),
                      child:
                          widget.child ??
                          Text(widget.text ?? '', textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final tooltip = widget.disabledTooltip;
    if (!unavailable || tooltip == null) return button;
    return Semantics(
      button: true,
      enabled: false,
      tooltip: tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        triggerMode: TooltipTriggerMode.longPress,
        preferBelow: false,
        child: button,
      ),
    );
  }
}

/// Button variants
enum PButtonVariant {
  primary,
  secondary,
  outline,
  soft,
  ghost,
  danger;

  Gradient? gradient(
    BuildContext context, {
    required bool isDisabled,
    required bool isHovered,
    required bool isPressed,
  }) {
    if (isDisabled) return null;

    switch (this) {
      case PButtonVariant.primary:
        return LinearGradient(
          colors: [
            AppColors.of(context).gradientAStart,
            AppColors.of(context).gradientAEnd,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case PButtonVariant.secondary:
        return LinearGradient(
          colors: [
            AppColors.of(context).gradientBStart,
            AppColors.of(context).gradientBEnd,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );
      case PButtonVariant.outline:
      case PButtonVariant.soft:
      case PButtonVariant.ghost:
      case PButtonVariant.danger:
        return null;
    }
  }

  BoxBorder? border(BuildContext context, {required bool isDisabled}) {
    if (this == PButtonVariant.soft) {
      return Border.all(
        color: isDisabled
            ? AppColors.of(context).borderSubtle
            : AppColors.of(context).gradientAStart.withValues(alpha: 0.45),
      );
    }
    if (this == PButtonVariant.outline) {
      return Border.all(
        color: isDisabled
            ? AppColors.of(context).borderSubtle
            : AppColors.of(context).borderDefault,
        width: 1.5,
      );
    }
    return null;
  }

  Color textColor(BuildContext context, {required bool isDisabled}) {
    if (isDisabled) return AppColors.of(context).textDisabled;

    switch (this) {
      case PButtonVariant.primary:
        return AppColors.of(context).textOnAccent;
      case PButtonVariant.secondary:
        return AppColors.of(context).textPrimary;
      case PButtonVariant.danger:
        return AppColors.of(context).error;
      case PButtonVariant.outline:
      case PButtonVariant.soft:
      case PButtonVariant.ghost:
        return AppColors.of(context).textPrimary;
    }
  }
}

/// Button sizes
enum PButtonSize {
  small,
  medium,
  large;

  double get height {
    switch (this) {
      case PButtonSize.small:
        return 48.0;
      case PButtonSize.medium:
        return 52.0;
      case PButtonSize.large:
        return 56.0;
    }
  }

  EdgeInsets get padding {
    switch (this) {
      case PButtonSize.small:
        return const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0);
      case PButtonSize.medium:
        return const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0);
      case PButtonSize.large:
        return const EdgeInsets.symmetric(horizontal: 32.0, vertical: 16.0);
    }
  }

  TextStyle get textStyle {
    switch (this) {
      case PButtonSize.small:
        return PTypography.labelSmall();
      case PButtonSize.medium:
        return PTypography.labelLarge();
      case PButtonSize.large:
        return PTypography.labelLarge();
    }
  }

  double get iconSize {
    switch (this) {
      case PButtonSize.small:
        return PSpacing.iconSM;
      case PButtonSize.medium:
        return PSpacing.iconMD;
      case PButtonSize.large:
        return PSpacing.iconLG;
    }
  }
}

/// Icon button component
class PIconButton extends StatefulWidget {
  const PIconButton({
    required this.icon,
    required this.onPressed,
    this.size = PIconButtonSize.medium,
    this.shape = PIconButtonShape.rounded,
    this.tooltip,
    super.key,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final PIconButtonSize size;
  final PIconButtonShape shape;
  final String? tooltip;

  @override
  State<PIconButton> createState() => _PIconButtonState();
}

class _PIconButtonState extends State<PIconButton> {
  bool _isHovered = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isCircular = widget.shape == PIconButtonShape.circle;
    final button = MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: widget.onPressed == null
          ? SystemMouseCursors.forbidden
          : SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        width: widget.size.size,
        height: widget.size.size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _isHovered && widget.onPressed != null
              ? AppColors.of(context).hoverOverlay
              : Colors.transparent,
          shape: isCircular ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircular
              ? null
              : BorderRadius.circular(PSpacing.radiusSM),
          border: _focusNode.hasFocus
              ? Border.all(color: AppColors.of(context).focusRing, width: 2)
              : null,
        ),
        child: IconButton(
          icon: widget.icon,
          onPressed: widget.onPressed,
          focusNode: _focusNode,
          iconSize: widget.size.iconSize,
          color: widget.onPressed == null
              ? AppColors.of(context).textDisabled
              : AppColors.of(context).textPrimary,
          padding: EdgeInsets.zero,
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null || tooltip.isEmpty) {
      return button;
    }
    return Semantics(
      container: true,
      label: tooltip,
      button: true,
      enabled: widget.onPressed != null,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: button,
        ),
      ),
    );
  }
}

enum PIconButtonShape { rounded, circle }

/// Icon button sizes
enum PIconButtonSize {
  compact,
  small,
  medium,
  large;

  double get size {
    switch (this) {
      case PIconButtonSize.compact:
        return 36.0;
      case PIconButtonSize.small:
        return 48.0;
      case PIconButtonSize.medium:
        return 48.0;
      case PIconButtonSize.large:
        return 56.0;
    }
  }

  double get iconSize {
    switch (this) {
      case PIconButtonSize.compact:
        return PSpacing.iconSM;
      case PIconButtonSize.small:
        return PSpacing.iconSM;
      case PIconButtonSize.medium:
        return PSpacing.iconMD;
      case PIconButtonSize.large:
        return PSpacing.iconLG;
    }
  }
}
