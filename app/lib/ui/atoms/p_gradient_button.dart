import 'package:material_ui/material_ui.dart';

import '../../design/deep_space_theme.dart';
import '../../design/tokens/colors.dart' as palette;
import '../../design/tokens/typography.dart';
import 'p_button.dart';
import 'p_icon.dart';

/// Compatibility name retained for callers. Primary actions now share Stashi's
/// flat pill treatment and the same tested keyboard/focus behaviour as PButton.
class PGradientButton extends StatelessWidget {
  const PGradientButton({
    required this.text,
    required this.onPressed,
    this.icon,
    this.size = PGradientButtonSize.large,
    this.fullWidth = false,
    this.isLoading = false,
    this.enabled = true,
    this.semanticLabel,
    this.autofocus = false,
    super.key,
  });
  final String text;
  final VoidCallback? onPressed;
  final IconData? icon;
  final PGradientButtonSize size;
  final bool fullWidth;
  final bool isLoading;
  final bool enabled;
  final bool autofocus;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    void activate() {
      DeepSpaceHaptics.lightImpact();
      onPressed?.call();
    }

    final button = PButton(
      text: text,
      onPressed: enabled && onPressed != null ? activate : null,
      icon: icon == null ? null : PIcon(icon),
      size: switch (size) {
        PGradientButtonSize.small => PButtonSize.small,
        PGradientButtonSize.medium => PButtonSize.medium,
        PGradientButtonSize.large => PButtonSize.large,
      },
      fullWidth: fullWidth,
      loading: isLoading,
      autofocus: autofocus,
    );
    return semanticLabel == null
        ? button
        : Semantics(
            label: semanticLabel,
            excludeSemantics: true,
            button: true,
            enabled: enabled && onPressed != null && !isLoading,
            onTap: enabled && !isLoading && onPressed != null ? activate : null,
            child: button,
          );
  }
}

enum PGradientButtonSize {
  small,
  medium,
  large;

  double get height => switch (this) {
    small => 48,
    medium => 52,
    large => 56,
  };
  EdgeInsets get padding => switch (this) {
    small => const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    medium => const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    large => const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
  };
  double get borderRadius => 999;
  double get iconSize => switch (this) {
    small => 18,
    medium => 20,
    large => 24,
  };
  TextStyle get textStyle => PTypography.labelLarge();
}

/// A quiet page introduction. Legacy names/parameters remain source-compatible.
class PGradientHeroHeader extends StatelessWidget {
  const PGradientHeroHeader({
    required this.title,
    this.subtitle,
    this.actions,
    this.showGlow = true,
    this.height,
    super.key,
  });
  final String title;
  final String? subtitle;
  final List<Widget>? actions;
  final bool showGlow;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colors = palette.AppColors.of(context);
    return Container(
      height: height,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: PTypography.heading2(color: colors.textPrimary)),
          if (subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              subtitle!,
              style: PTypography.bodyMedium(color: colors.textSecondary),
            ),
          ],
          if (actions != null && actions!.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: actions!),
          ],
        ],
      ),
    );
  }
}

/// Paint focus outside the child without moving the child's layout.
class PFocusRing extends StatefulWidget {
  const PFocusRing({
    required this.child,
    this.borderRadius = 16,
    this.color,
    this.width = DeepSpaceA11y.focusRingWidth,
    this.offset = DeepSpaceA11y.focusRingOffset,
    super.key,
  });
  final Widget child;
  final double borderRadius;
  final double width;
  final double offset;
  final Color? color;
  @override
  State<PFocusRing> createState() => _PFocusRingState();
}

class _PFocusRingState extends State<PFocusRing> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onFocusChange: (value) => setState(() => _focused = value),
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(
          width: widget.width,
          color: _focused
              ? widget.color ?? palette.AppColors.of(context).focusRing
              : Colors.transparent,
        ),
      ),
      child: widget.child,
    ),
  );
}
