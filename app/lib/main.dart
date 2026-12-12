import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'core/background/background_sync_handler.dart';
import 'core/background/background_sync_manager.dart';
import 'core/desktop/adaptive_window.dart';
import 'core/desktop/desktop_shutdown.dart';
import 'core/desktop/desktop_menu_bridge.dart';
import 'core/ffi/ffi_bridge.dart';
import 'core/desktop/single_instance.dart';
import 'core/desktop/desktop_update_prompt_host.dart';
import 'core/desktop/windows_version.dart';
import 'core/i18n/arb_text_localizer.dart';
import 'core/logging/debug_event_log.dart';
import 'core/logging/debug_log_controller.dart';
import 'core/logging/debug_log_writer.dart';
import 'core/providers/price_providers.dart';
import 'core/providers/app_version_provider.dart';
import 'core/platform/platform_utils.dart';
import 'core/security/clipboard_manager.dart';
import 'core/security/mobile_app_lock.dart';
import 'core/security/screenshot_protection.dart';
import 'core/providers/wallet_providers.dart';
import 'core/swaps/swap_availability.dart';
import 'core/swaps/kdf_reloaded_market_providers.dart';
import 'core/swaps/swap_providers.dart';
import 'design/theme.dart';
import 'design/tokens/colors.dart';
import 'features/settings/providers/preferences_providers.dart';
import 'features/settings/providers/theme_preferences.dart';
import 'features/settings/providers/transport_providers.dart';
import 'routes/app_router.dart';
import 'core/providers/rust_init_provider.dart';
import 'ui/molecules/p_overlay_toast.dart';
import 'ui/organisms/linux_window_resize_frame.dart';

SingleInstanceLock? _singleInstanceLock;

bool _appInitialized = false;

void main() async {
  if (_appInitialized) {
    runApp(const ProviderScope(child: StashiWalletApp()));
    return;
  }
  _appInitialized = true;

  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    // Keep Flutter's overlay updates in edge-to-edge mode after resuming.
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  await DebugLogController.initialize();
  _installFlutterErrorLogging();
  // Restore the device's capture choice before showing any sensitive screens.
  // Missing or unreadable preferences retain protection.
  await ScreenshotProtection.initialize();

  final isTest = Platform.environment.containsKey('FLUTTER_TEST');

  if (!isTest && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    _singleInstanceLock = await SingleInstanceLock.acquire();
    if (_singleInstanceLock == null) {
      stderr.writeln('Stashi Wallet is already running.');
      exit(0);
    }
  }

  // Desktop window setup
  if (!isTest && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await windowManager.ensureInitialized();
    final useCustomTitleBar = shouldUseCustomTitleBar();
    final windowSpec = await resolveDesktopWindowSpecForCurrentDisplay();

    final windowOptions = WindowOptions(
      size: windowSpec.initialSize,
      minimumSize: windowSpec.minimumSize,
      center: true,
      title: appWindowTitle(await readAppVersion()),
      backgroundColor: Color(0xFF0B0F14),
      titleBarStyle: useCustomTitleBar
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
    );

    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  runApp(const ProviderScope(child: StashiWalletApp()));
}

@pragma('vm:entry-point')
Future<void> backgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  initializeBackgroundSyncHandler();
}

void _installFlutterErrorLogging() {
  Future<void> writeLog(String message, StackTrace? stack) async {
    try {
      final payload = jsonEncode({
        'id': 'log_flutter_error',
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'message': message,
        'stack': stack?.toString(),
      });
      await appendDebugLogLine(payload);
    } catch (_) {
      // Ignore logging failures.
    }
  }

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(writeLog(details.exceptionAsString(), details.stack));
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(writeLog(error.toString(), stack));
    return true;
  };
}

/// Disable Android stretch/glow overscroll so mobile scrolling feels stable
/// and consistent across screens.
class PirateScrollBehavior extends MaterialScrollBehavior {
  const PirateScrollBehavior();

  bool _usesDesktopScrollbar(TargetPlatform platform) {
    return platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;
  }

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (axisDirectionToAxis(details.direction) == Axis.horizontal) {
      return child;
    }
    final platform = getPlatform(context);
    if (!_usesDesktopScrollbar(platform)) {
      return super.buildScrollbar(context, child, details);
    }

    final controller = details.controller;
    if (controller == null) {
      return child;
    }

    return Scrollbar(
      controller: controller,
      thumbVisibility: true,
      trackVisibility: false,
      interactive: true,
      child: child,
    );
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

class StashiWalletApp extends ConsumerStatefulWidget {
  const StashiWalletApp({super.key});

  @override
  ConsumerState<StashiWalletApp> createState() => _StashiWalletAppState();
}

class _StashiWalletAppState extends ConsumerState<StashiWalletApp>
    with WindowListener, WidgetsBindingObserver {
  bool _closing = false;
  Color? _lastWindowBackground;
  DesktopShutdownCoordinator? _desktopShutdown;
  ProviderSubscription<AsyncValue<void>>? _rustInitSubscription;
  String? _lastArbLocale;
  MobileAppLock? _mobileAppLock;
  DesktopMenuBridge? _desktopMenu;
  bool _wasBackgrounded = false;

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(() {});
  }

  void _syncWindowBackground(Color color) {
    if (!_isDesktop) {
      return;
    }
    final lastColor = _lastWindowBackground;
    if (lastColor != null && lastColor.toARGB32() == color.toARGB32()) {
      return;
    }
    _lastWindowBackground = color;
    unawaited(windowManager.setBackgroundColor(color));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isMacOS) {
      _desktopMenu = DesktopMenuBridge(
        openSettings: () {
          // A native menu command must never bypass onboarding or app lock.
          if (!mounted) return;
          // Keep an unfinished payment underneath Settings rather than replacing
          // its route and discarding the draft.
          openDesktopSettings(
            router: ref.read(appRouterProvider),
            unlocked: ref.read(appUnlockedProvider),
          );
        },
      )..initialize();
    }
    if (Platform.isAndroid || Platform.isIOS) {
      final session = ref.read(appUnlockedProvider.notifier);
      final appLock = MobileAppLock(
        lockApp: (reason) {
          final cleanup = session.lock();
          unawaited(
            appendDebugEvent(
              id: 'log_mobile_lock',
              message: 'Mobile app lock requested',
              fields: {'reason': reason.name},
            ),
          );
          // Also refresh if a native lock arrives while already on a locked
          // state (for example, onboarding or a pending authentication).
          ref.read(appRouterProvider).refresh();
          return cleanup;
        },
        setForeground: (foreground) => session.foreground = foreground,
      );
      _mobileAppLock = appLock;
      // The lock starts covered. Its first lifecycle check updates a provider,
      // so start it after Riverpod has finished mounting the widget tree.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          appLock.initialize(WidgetsBinding.instance.lifecycleState);
        }
      });
    }
    initializeBackgroundSyncHandler();
    FfiBridge.setAppActive(true);
    unawaited(ArbTextLocalizer.instance.bootstrap());
    if (Platform.isIOS) {
      unawaited(ref.read(backgroundSyncInitProvider.future));
    }
    if (_isDesktop) {
      _desktopShutdown = DesktopShutdownCoordinator(
        hideWindow: windowManager.hide,
        cleanUp: _cleanUpDesktopRuntime,
        releaseInstanceLock: _releaseSingleInstanceLock,
        allowWindowClose: () => windowManager.setPreventClose(false),
        closeWindow: windowManager.close,
        forceDestroyWindow: windowManager.destroy,
      );
      windowManager
        ..addListener(this)
        ..setPreventClose(true);
    }

    _rustInitSubscription = ref.listenManual<AsyncValue<void>>(
      rustInitProvider,
      (_, next) {
        if (next.hasValue) {
          unawaited(ref.read(transportConfigProvider.notifier).refresh());
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mobileAppLock?.dispose();
    _desktopMenu?.dispose();
    if (_isDesktop) {
      windowManager.removeListener(this);
    }
    _rustInitSubscription?.close();
    unawaited(_releaseSingleInstanceLock());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _mobileAppLock?.handleLifecycle(state);
    final inactiveIsBackground = !Platform.isAndroid;
    unawaited(
      ClipboardManager.handleAppLifecycleState(
        state,
        inactiveIsBackground: inactiveIsBackground,
      ),
    );

    if (_isDesktop) {
      // Desktop stays effectively "active" while the window exists.
      // We only mark inactive when fully detached/closing.
      FfiBridge.setAppActive(state != AppLifecycleState.detached);
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        _wasBackgrounded = true;
      } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
        _wasBackgrounded = false;
        unawaited(_ensureForegroundSyncRunning());
      }
      return;
    }

    // Mobile: pause UI polling while backgrounded. Android may emit inactive
    // while an IME owns focus, so only paused/hidden/detached count as a real
    // background transition there.
    switch (state) {
      case AppLifecycleState.resumed:
        FfiBridge.setAppActive(true);
        ref.read(priceFeedRefreshProvider.notifier).requestRefresh();
        if (_wasBackgrounded) {
          _wasBackgrounded = false;
          unawaited(_ensureForegroundSyncRunning());
        }
        break;
      case AppLifecycleState.inactive:
        FfiBridge.setAppActive(!inactiveIsBackground);
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _wasBackgrounded = true;
        FfiBridge.setAppActive(false);
        break;
    }
  }

  Future<void> _ensureForegroundSyncRunning() async {
    // A mobile resume can precede authentication. Unlocking reloads the
    // active wallet and starts its session without a second lifecycle event.
    if (!ref.read(appUnlockedProvider) || ref.read(decoyModeProvider)) return;
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;

    try {
      await ref
          .read(activeWalletProvider.notifier)
          .restartSyncIfActive(walletId);
    } catch (_) {
      // The sync status poller retries a stopped scanner with backoff.
    }
  }

  @override
  void onWindowFocus() {
    FfiBridge.setAppActive(true);
    ref.read(priceFeedRefreshProvider.notifier).requestRefresh();
  }

  @override
  void onWindowBlur() {
    // Keep polling active while the app is open.
  }

  @override
  void onWindowMinimize() {
    FfiBridge.setAppActive(true);
  }

  @override
  void onWindowRestore() {
    FfiBridge.setAppActive(true);
    ref.read(priceFeedRefreshProvider.notifier).requestRefresh();
  }

  Future<void> _shutdownTransports() async {
    try {
      await FfiBridge.shutdownTransport().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> _cleanUpDesktopRuntime() async {
    disposeBackgroundSyncHandler();
    try {
      if (ref.exists(swapOrchestratorProvider)) {
        ref.read(swapOrchestratorProvider).dispose();
      }
      await Future.wait([
        if (ref.exists(kdfSwapEngineProvider))
          ref.read(kdfSwapEngineProvider).shutdown(),
        if (kKdfReloadedPreviewEnabled &&
            ref.exists(kdfReloadedSessionProvider))
          ref.read(kdfReloadedSessionProvider).close(),
      ]);
    } finally {
      await _shutdownTransports();
    }
  }

  Future<void> _releaseSingleInstanceLock() async {
    final lock = _singleInstanceLock;
    _singleInstanceLock = null;
    if (lock != null) {
      await lock.release();
    }
  }

  Future<void> _closeDesktop() async {
    if (_closing) return;
    _closing = true;
    FfiBridge.setAppActive(false);
    await _desktopShutdown?.close();
  }

  @override
  void onWindowClose() {
    unawaited(_closeDesktop());
  }

  @override
  Widget build(BuildContext context) {
    if (kAtomicSwapsEnabled) {
      ref.watch(kdfSwapWarmupProvider);
    }
    final router = ref.watch(appRouterProvider);
    final themeModeSetting = ref.watch(appThemeModeProvider);
    final walletTheme = ref.watch(walletThemeProvider);
    final locale = ref.watch(localeProvider);
    final arbLocale = locale.countryCode == null || locale.countryCode!.isEmpty
        ? locale.languageCode
        : '${locale.languageCode}_${locale.countryCode!}';
    if (_lastArbLocale != arbLocale) {
      _lastArbLocale = arbLocale;
      unawaited(
        ArbTextLocalizer.instance.setLocale(
          locale.languageCode,
          countryCode: locale.countryCode,
        ),
      );
    }

    // Resolve once before any legacy color consumers build. Never temporarily
    // install a dark palette while Material resolves a light system appearance.
    final brightness = themeModeSetting.themeMode == ThemeMode.dark
        ? Brightness.dark
        : themeModeSetting.themeMode == ThemeMode.light
        ? Brightness.light
        : WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final highContrast = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .highContrast;
    AppColors.syncWithTheme(
      brightness,
      light: highContrast
          ? walletTheme.light.withIncreasedContrast()
          : walletTheme.light,
      dark: highContrast
          ? walletTheme.dark.withIncreasedContrast()
          : walletTheme.dark,
    );

    return MaterialApp.router(
      key: ValueKey((brightness, walletTheme.id)),
      title: isDesktopPlatform
          ? appWindowTitle(ref.watch(appVersionProvider).asData?.value)
          : 'Stashi Wallet',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const PirateScrollBehavior(),

      // Theme
      theme: PTheme.light(palette: walletTheme.light),
      darkTheme: PTheme.dark(palette: walletTheme.dark),
      highContrastTheme: PTheme.light(
        palette: walletTheme.light,
        highContrast: true,
      ),
      highContrastDarkTheme: PTheme.dark(
        palette: walletTheme.dark,
        highContrast: true,
      ),
      themeAnimationDuration: Duration.zero,
      themeMode: themeModeSetting.themeMode,

      builder: (context, child) {
        if (Platform.isWindows) {
          _syncWindowBackground(AppColors.backgroundBase);
        }

        // Localized chrome follows catalog updates. Color consumers subscribe
        // to Theme independently, including retained router children.
        final content = AnimatedBuilder(
          animation: ArbTextLocalizer.instance,
          builder: (context, _) {
            final content = LinuxWindowResizeFrame(
              child: POverlayToastHost(
                key: rootOverlayToastHostKey,
                child: DesktopUpdatePromptHost(
                  navigatorKey: router.routerDelegate.navigatorKey,
                  closeForUpdate: _closeDesktop,
                  child: Theme(
                    data: Theme.of(context),
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              ),
            );
            final appLock = _mobileAppLock;
            if (appLock == null) return content;
            return AnimatedBuilder(
              animation: appLock,
              child: content,
              builder: (context, child) => Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  if (appLock.obscured)
                    const Positioned.fill(
                      child: BlockSemantics(
                        child: AbsorbPointer(
                          child: ColoredBox(color: Color(0xFF0B0F14)),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
          child: child,
        );
        if (!Platform.isAndroid) return content;

        final barIcons = brightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarIconBrightness: barIcons,
            systemNavigationBarIconBrightness: barIcons,
            systemNavigationBarContrastEnforced: true,
          ),
          child: content,
        );
      },

      // Routing
      routerConfig: router,

      // Locale
      locale: locale,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: AppLocalePreference.values.map(
        (preference) => preference.locale,
      ),
    );
  }
}
