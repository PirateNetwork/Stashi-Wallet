import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/desktop/windows_version.dart';
import '../../core/providers/app_version_provider.dart';
import '../../core/i18n/arb_text_localizer.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../design/themes/wallet_palette.dart';
import 'p_app_bar.dart';

/// Stashi Wallet Scaffold with custom titlebar for desktop
class PScaffold extends StatelessWidget {
  @visibleForTesting
  static bool debugShowDesktopTitleBar = false;

  const PScaffold({
    required this.body,
    this.title,
    this.appBar,
    this.drawer,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.useSafeArea = true,
    this.bodyMaxWidth,
    super.key,
  });

  final Widget body;
  final String? title;
  final PreferredSizeWidget? appBar;
  final Widget? drawer;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final bool useSafeArea;

  /// Bounds static or independently laid-out task bodies.
  ///
  /// Scrolling pages should use PPageBody inside [body] instead so their
  /// viewport and scrollbar occupy the complete available pane.
  final double? bodyMaxWidth;

  bool get _isTest => Platform.environment.containsKey('FLUTTER_TEST');

  bool get _isDesktop =>
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux) && !_isTest;

  double _appBarHeight(BuildContext context) {
    final candidate = appBar;
    if (candidate == null) return 0;
    return candidate is PAppBar
        ? candidate.preferredHeightFor(context)
        : candidate.preferredSize.height;
  }

  @override
  Widget build(BuildContext context) {
    final boundedBody = bodyMaxWidth == null
        ? body
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: bodyMaxWidth!),
              child: SizedBox(width: double.infinity, child: body),
            ),
          );
    final content = useSafeArea ? SafeArea(child: boundedBody) : boundedBody;
    final dismissibleContent = _KeyboardDismissArea(child: content);
    final useCustomTitleBar =
        debugShowDesktopTitleBar || (_isDesktop && shouldUseCustomTitleBar());

    if (useCustomTitleBar) {
      return Scaffold(
        backgroundColor: AppColors.of(context).backgroundBase,
        body: Column(
          children: [
            // Custom titlebar for desktop
            Consumer(
              builder: (context, ref, _) => SelectionContainer.disabled(
                child: PWindowTitleBar(
                  title: appWindowTitle(
                    ref.watch(appVersionProvider).asData?.value,
                  ),
                ),
              ),
            ),

            if (appBar != null)
              SizedBox(height: _appBarHeight(context), child: appBar),
            // Main content
            Expanded(child: dismissibleContent),
          ],
        ),
        drawer: drawer,
        floatingActionButton: floatingActionButton,
        bottomNavigationBar: bottomNavigationBar,
      );
    }

    PreferredSizeWidget? resolvedAppBar = appBar;
    if (appBar != null) {
      final candidate = appBar!;
      final topPadding = MediaQuery.of(context).padding.top;
      final appBarHeight = candidate is PAppBar
          ? candidate.preferredHeightFor(context)
          : candidate.preferredSize.height;
      final height = appBarHeight + topPadding;
      resolvedAppBar = PreferredSize(
        preferredSize: Size.fromHeight(height),
        child: candidate,
      );
    }

    return Scaffold(
      backgroundColor: AppColors.of(context).backgroundBase,
      appBar: resolvedAppBar,
      body: dismissibleContent,
      drawer: drawer,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: bottomNavigationBar,
    );
  }
}

class _KeyboardDismissArea extends StatelessWidget {
  const _KeyboardDismissArea({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: child,
    );
  }
}

/// Custom titlebar for desktop with window controls
class PWindowTitleBar extends StatelessWidget {
  const PWindowTitleBar({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.extension<WalletPalette>();
    return SizedBox(
      height: PSpacing.desktopTitlebarHeight,
      child: Container(
        height: PSpacing.desktopTitlebarHeight,
        decoration: BoxDecoration(
          color: palette?.backgroundBase ?? theme.scaffoldBackgroundColor,
          border: Border(
            bottom: BorderSide(
              color: palette?.borderSubtle ?? theme.dividerColor,
              width: 1.0,
            ),
          ),
        ),
        child: Row(
          children: [
            // Draggable area
            Expanded(
              child: DragToMoveArea(
                child: Padding(
                  padding: EdgeInsets.only(left: PSpacing.md),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PTypography.labelLarge(
                        color:
                            palette?.textPrimary ?? theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Window controls
            _WindowControls(),
          ],
        ),
      ),
    );
  }
}

/// Window control buttons (minimize, maximize, close)
class _WindowControls extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _WindowButton(
          icon: Icons.remove,
          label: 'Minimise'.tr,
          onPressed: () => unawaited(windowManager.minimize()),
        ),
        _WindowButton(
          icon: Icons.crop_square,
          label: 'Maximise or restore'.tr,
          onPressed: () async {
            if (await windowManager.isMaximized()) {
              await windowManager.unmaximize();
            } else {
              await windowManager.maximize();
            }
          },
        ),
        _WindowButton(
          icon: Icons.close,
          label: 'Close'.tr,
          onPressed: () => unawaited(windowManager.close()),
          isClose: true,
        ),
      ],
    );
  }
}

/// Individual window button
class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.icon,
    required this.onPressed,
    required this.label,
    this.isClose = false,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String label;
  final bool isClose;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.extension<WalletPalette>();
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: SizedBox(
        width: PSpacing.desktopTitlebarHeight,
        height: PSpacing.desktopTitlebarHeight,
        child: IconButton(
          tooltip: widget.label,
          onPressed: widget.onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            shape: const RoundedRectangleBorder(),
            backgroundColor: _isHovered
                ? (widget.isClose
                      ? palette?.error ?? theme.colorScheme.error
                      : palette?.hoverOverlay ?? theme.hoverColor)
                : Colors.transparent,
          ),
          icon: PIcon(
            widget.icon,
            size: PSpacing.iconSM,
            color: _isHovered && widget.isClose
                ? palette?.textOnAccent ?? theme.colorScheme.onError
                : palette?.textPrimary ?? theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}
