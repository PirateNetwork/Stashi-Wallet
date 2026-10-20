import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// Open Settings above the current task, never through a locked/setup screen.
void openDesktopSettings({required GoRouter router, required bool unlocked}) {
  if (!unlocked || router.routerDelegate.currentConfiguration.isEmpty) return;
  // Imperative pushes need not update the platform URL. Inspect the visible
  // route instead, or repeated menu commands can stack Settings over itself.
  final path = router.state.uri.path;
  if (path.startsWith('/settings') ||
      path.startsWith('/onboarding') ||
      path == '/splash' ||
      path == '/unlock') {
    return;
  }
  unawaited(router.push<void>('/settings'));
}

/// Handles the existing macOS Settings menu without replacing native menus.
/// The caller owns navigation and must enforce the current session state.
class DesktopMenuBridge {
  DesktopMenuBridge({
    required this.openSettings,
    this.channel = const MethodChannel('com.pirate.wallet/menu'),
  });

  final VoidCallback openSettings;
  final MethodChannel channel;

  void initialize() {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'openSettings':
          return openSettings();
        default:
          throw MissingPluginException('Unsupported desktop menu action');
      }
    });
  }

  void dispose() => channel.setMethodCallHandler(null);
}
