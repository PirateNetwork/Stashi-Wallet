import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

/// Mouse resize handles for Linux's custom window frame.
///
/// This belongs outside the Navigator so dialogs cannot cover the window rim.
/// Native window managers still perform the resize and enforce size limits.
class LinuxWindowResizeFrame extends StatefulWidget {
  const LinuxWindowResizeFrame({required this.child, super.key});

  final Widget child;

  @override
  State<LinuxWindowResizeFrame> createState() => _LinuxWindowResizeFrameState();
}

class _LinuxWindowResizeFrameState extends State<LinuxWindowResizeFrame>
    with WindowListener {
  static const double _edgeWidth = 8;

  bool _listening = false;
  bool _canResize = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return;
    _listening = true;
    windowManager.addListener(this);
    unawaited(_refreshWindowState());
  }

  Future<void> _refreshWindowState() async {
    final revision = ++_revision;
    try {
      final state = await Future.wait([
        windowManager.isResizable(),
        windowManager.isMaximized(),
        windowManager.isFullScreen(),
      ]);
      if (!mounted || revision != _revision) return;
      _setCanResize(state[0] && !state[1] && !state[2]);
    } catch (_) {
      if (mounted && revision == _revision) _setCanResize(false);
    }
  }

  void _setCanResize(bool value) {
    if (_canResize == value) return;
    setState(() => _canResize = value);
  }

  void _blockResize() {
    ++_revision;
    _setCanResize(false);
  }

  @override
  void onWindowMaximize() => _blockResize();

  @override
  void onWindowEnterFullScreen() => _blockResize();

  @override
  void onWindowUnmaximize() => unawaited(_refreshWindowState());

  @override
  void onWindowLeaveFullScreen() => unawaited(_refreshWindowState());

  @override
  void onWindowRestore() => unawaited(_refreshWindowState());

  @override
  void onWindowFocus() => unawaited(_refreshWindowState());

  @override
  void dispose() {
    if (_listening) windowManager.removeListener(this);
    super.dispose();
  }

  Widget _handle(ResizeEdge edge, MouseCursor cursor) => MouseRegion(
    cursor: cursor,
    opaque: false,
    hitTestBehavior: HitTestBehavior.translucent,
    child: GestureDetector(
      // Let touch reach content behind the rim; only mouse drags join the
      // resize gesture arena. Mouse regions still supply the resize cursor.
      behavior: HitTestBehavior.translucent,
      supportedDevices: const {PointerDeviceKind.mouse},
      onPanStart: (_) {
        if (_canResize) unawaited(windowManager.startResizing(edge));
      },
      excludeFromSemantics: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!_listening) return widget.child;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Keep the Navigator mounted in the same position across state changes.
          // Reserve the resize rim instead of covering controls or scrollbars.
          Padding(
            padding: EdgeInsets.all(_canResize ? _edgeWidth : 0),
            child: widget.child,
          ),
          if (_canResize) ...[
            Positioned(
              left: _edgeWidth,
              right: _edgeWidth,
              top: 0,
              height: _edgeWidth,
              child: _handle(ResizeEdge.top, SystemMouseCursors.resizeUp),
            ),
            Positioned(
              left: _edgeWidth,
              right: _edgeWidth,
              bottom: 0,
              height: _edgeWidth,
              child: _handle(ResizeEdge.bottom, SystemMouseCursors.resizeDown),
            ),
            Positioned(
              top: _edgeWidth,
              bottom: _edgeWidth,
              left: 0,
              width: _edgeWidth,
              child: _handle(ResizeEdge.left, SystemMouseCursors.resizeLeft),
            ),
            Positioned(
              top: _edgeWidth,
              bottom: _edgeWidth,
              right: 0,
              width: _edgeWidth,
              child: _handle(ResizeEdge.right, SystemMouseCursors.resizeRight),
            ),
            Positioned(
              left: 0,
              top: 0,
              width: _edgeWidth,
              height: _edgeWidth,
              child: _handle(
                ResizeEdge.topLeft,
                SystemMouseCursors.resizeUpLeft,
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              width: _edgeWidth,
              height: _edgeWidth,
              child: _handle(
                ResizeEdge.topRight,
                SystemMouseCursors.resizeUpRight,
              ),
            ),
            Positioned(
              left: 0,
              bottom: 0,
              width: _edgeWidth,
              height: _edgeWidth,
              child: _handle(
                ResizeEdge.bottomLeft,
                SystemMouseCursors.resizeDownLeft,
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              width: _edgeWidth,
              height: _edgeWidth,
              child: _handle(
                ResizeEdge.bottomRight,
                SystemMouseCursors.resizeDownRight,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
