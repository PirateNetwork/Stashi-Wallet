import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../design/themes/wallet_palette.dart';
import '../../design/tokens/spacing.dart';

/// Caption actions for the custom desktop frame. macOS keeps its native frame.
class PWindowControls extends StatefulWidget {
  const PWindowControls({super.key});

  @override
  State<PWindowControls> createState() => _PWindowControlsState();
}

class _PWindowControlsState extends State<PWindowControls> with WindowListener {
  bool _maximized = false;
  bool _focused = true;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(_refreshMaximized());
  }

  Future<void> _refreshMaximized() async {
    final revision = ++_revision;
    try {
      final maximized = await windowManager.isMaximized();
      if (!mounted || revision != _revision) return;
      _setMaximized(maximized);
    } on MissingPluginException {
      // Widget previews have no native window. Keep the last observed state.
      return;
    } on PlatformException {
      // A failed cosmetic query must not remove the window's usable controls.
      return;
    }
  }

  void _setMaximized(bool maximized) {
    if (_maximized == maximized) return;
    setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() {
    ++_revision;
    _setMaximized(true);
  }

  @override
  void onWindowUnmaximize() {
    ++_revision;
    _setMaximized(false);
  }

  @override
  void onWindowRestore() => unawaited(_refreshMaximized());

  @override
  void onWindowFocus() {
    setState(() => _focused = true);
    unawaited(_refreshMaximized());
  }

  @override
  void onWindowBlur() => setState(() => _focused = false);

  Future<void> _toggleMaximized() async {
    // Read the native state at activation: snapping, double-clicks and OS
    // shortcuts can change it independently of this button.
    final revision = ++_revision;
    final maximized = await windowManager.isMaximized();
    if (maximized) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
    if (!mounted || revision != _revision) return;
    _setMaximized(!maximized);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    // Caption order is physical window chrome, independent of content locale.
    textDirection: TextDirection.ltr,
    children: [
      _CaptionButton(
        glyph: _CaptionGlyph.minimize,
        label: 'Minimise'.tr,
        focused: _focused,
        onPressed: () => unawaited(windowManager.minimize()),
      ),
      _CaptionButton(
        glyph: _maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
        label: _maximized ? 'Restore'.tr : 'Maximize'.tr,
        focused: _focused,
        onPressed: () => unawaited(_toggleMaximized()),
      ),
      _CaptionButton(
        glyph: _CaptionGlyph.close,
        label: 'Close'.tr,
        focused: _focused,
        onPressed: () => unawaited(windowManager.close()),
      ),
    ],
  );
}

enum _CaptionGlyph { minimize, maximize, restore, close }

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.glyph,
    required this.label,
    required this.focused,
    required this.onPressed,
  });

  final _CaptionGlyph glyph;
  final String label;
  final bool focused;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.extension<WalletPalette>();
    final foreground = focused
        ? palette?.textPrimary ?? theme.colorScheme.onSurface
        : palette?.textTertiary ?? theme.disabledColor;
    final isClose = glyph == _CaptionGlyph.close;
    return SizedBox(
      width: 46,
      height: PSpacing.desktopTitlebarHeight,
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.zero),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
          mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.basic),
          animationDuration: Duration.zero,
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return isClose
                  ? const Color(0xFF9D2216)
                  : palette?.pressedOverlay ?? theme.highlightColor;
            }
            if (states.contains(WidgetState.hovered)) {
              return isClose
                  ? const Color(0xFFC42B1C)
                  : palette?.hoverOverlay ?? theme.hoverColor;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (isClose &&
                (states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.pressed))) {
              return Colors.white;
            }
            return foreground;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.focused)
                ? BorderSide(color: palette?.focusRing ?? theme.focusColor)
                : BorderSide.none;
          }),
        ),
        icon: Builder(
          builder: (context) => CustomPaint(
            key: ValueKey('caption-${glyph.name}-glyph'),
            size: const Size.square(16),
            painter: _CaptionPainter(glyph, IconTheme.of(context).color!),
          ),
        ),
      ),
    );
  }
}

/// Compact caption glyphs use their own geometry, rather than wallet UI icons.
/// Coordinates put one-unit strokes on pixel centers at the base display scale.
class _CaptionPainter extends CustomPainter {
  const _CaptionPainter(this.glyph, this.color);

  final _CaptionGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    switch (glyph) {
      case _CaptionGlyph.minimize:
        canvas.drawLine(const Offset(3, 8.5), const Offset(13, 8.5), paint);
      case _CaptionGlyph.maximize:
        canvas.drawRect(const Rect.fromLTWH(3.5, 3.5, 9, 9), paint);
      case _CaptionGlyph.restore:
        canvas
          ..drawPath(
            Path()
              ..moveTo(5.5, 5.5)
              ..lineTo(5.5, 3.5)
              ..lineTo(12.5, 3.5)
              ..lineTo(12.5, 10.5)
              ..lineTo(10.5, 10.5),
            paint,
          )
          ..drawRect(const Rect.fromLTWH(3.5, 5.5, 7, 7), paint);
      case _CaptionGlyph.close:
        canvas
          ..drawLine(const Offset(3.5, 3.5), const Offset(12.5, 12.5), paint)
          ..drawLine(const Offset(12.5, 3.5), const Offset(3.5, 12.5), paint);
    }
  }

  @override
  bool shouldRepaint(_CaptionPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}
