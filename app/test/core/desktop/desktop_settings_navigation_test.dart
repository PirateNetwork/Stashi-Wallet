import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/background/background_sync_handler.dart';
import 'package:pirate_wallet/core/desktop/desktop_menu_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/rust_init_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/providers/theme_preferences.dart';
import 'package:pirate_wallet/features/settings/screens/theme_screen.dart';
import 'package:pirate_wallet/features/settings/settings_screen.dart';
import 'package:pirate_wallet/main.dart';
import 'package:pirate_wallet/routes/app_router.dart';
import 'package:pirate_wallet/ui/organisms/p_app_bar.dart';

import '../../support/tooltip_finder.dart';

Future<void> _resumeFromBackground(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

void main() {
  testWidgets('desktop hidden resume renews sync, ordinary focus does not', (
    tester,
  ) async {
    final api = _ForegroundSyncApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);
    final fixture = await _pumpApp(tester);
    fixture.container.read(appUnlockedProvider.notifier).unlocked = true;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.starts, 0);

    await _resumeFromBackground(tester);
    expect(api.starts, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.starts, 1);
  });

  testWidgets('resuming a locked or decoy session leaves wallet sync alone', (
    tester,
  ) async {
    final api = _ForegroundSyncApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);
    final fixture = await _pumpApp(tester);

    await _resumeFromBackground(tester);
    expect(api.starts, 0);

    fixture.container.read(decoyModeProvider.notifier).enabled = true;
    fixture.container.read(appUnlockedProvider.notifier).unlocked = true;
    await _resumeFromBackground(tester);
    expect(api.starts, 0);
    expect(api.walletLookups, 0);
  });

  testWidgets('phone Settings returns home after changing the wallet theme', (
    tester,
  ) async {
    final fixture = await _pumpApp(tester, handset: true);
    fixture.router.go('/settings');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pirate Gold'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pirate Gold'));
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(ThemeScreen), findsNothing);
    expect(find.text('Pirate Gold · Dark'), findsOneWidget);
    await tester.tap(findMaterialTooltip('Back'));
    await tester.pumpAndSettle();

    expect(fixture.router.state.uri.path, '/home');
    expect(find.text('Home page'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'native Settings returns through its shell to the existing draft',
    (tester) async {
      final fixture = await _pumpApp(tester);
      await tester.enterText(
        find.byKey(const Key('draft-input')),
        'unfinished payment',
      );
      final originalState = tester.state(find.byType(_DraftPage));

      await fixture.nativeSettings();
      await tester.pumpAndSettle();

      expect(find.text('Settings page'), findsOneWidget);
      final settingsContext = tester.element(find.text('Settings page'));
      expect(Navigator.of(settingsContext).canPop(), isFalse);
      expect(fixture.router.canPop(), isTrue);
      expect(findMaterialTooltip('Back'), findsOneWidget);
      await tester.tap(findMaterialTooltip('Back'));
      await tester.pumpAndSettle();

      expect(fixture.router.routeInformationProvider.value.uri.path, '/send');
      expect(tester.state(find.byType(_DraftPage)), same(originalState));
      expect(find.text('unfinished payment'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'appearance changes preserve a retained draft and update its colors',
    (tester) async {
      final fixture = await _pumpApp(tester);
      await tester.enterText(
        find.byKey(const Key('draft-input')),
        'keep my draft',
      );
      final originalState = tester.state(find.byType(_DraftPage));
      await fixture.nativeSettings();
      await tester.pumpAndSettle();

      await fixture.container
          .read(appThemeModeProvider.notifier)
          .setThemeMode(AppThemeMode.light);
      await fixture.container
          .read(walletThemeProvider.notifier)
          .select(WalletThemes.pirateGoldTheme.id);
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Settings page'))).brightness,
        Brightness.light,
      );

      await tester.tap(findMaterialTooltip('Back'));
      await tester.pumpAndSettle();

      expect(tester.state(find.byType(_DraftPage)), same(originalState));
      expect(find.text('keep my draft'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('Legacy palette sample')).style!.color,
        WalletThemes.pirateGoldTheme.light.textPrimary,
      );
      expect(
        Theme.of(tester.element(find.byKey(const Key('draft-input'))))
            .scaffoldBackgroundColor,
        WalletThemes.pirateGoldTheme.light.backgroundBase,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a locked native command cannot open Settings', (tester) async {
    final fixture = await _pumpApp(tester);
    fixture.unlocked = false;
    fixture.router.go('/unlock');
    await tester.pumpAndSettle();

    await fixture.nativeSettings();
    await tester.pumpAndSettle();

    expect(fixture.router.routeInformationProvider.value.uri.path, '/unlock');
    expect(find.text('Unlock page'), findsOneWidget);
    expect(find.text('Settings page'), findsNothing);
    expect(fixture.router.canPop(), isFalse);
  });

  testWidgets('root back fallback respects the nested page pop guard', (
    tester,
  ) async {
    final fixture = await _pumpApp(tester, settingsCanPop: false);
    await fixture.nativeSettings();
    await tester.pumpAndSettle();

    await tester.tap(findMaterialTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.text('Settings page'), findsOneWidget);
    expect(fixture.router.canPop(), isTrue);
  });

  testWidgets(
    'repeated native Settings commands do not stack duplicate pages',
    (tester) async {
      final fixture = await _pumpApp(tester);
      await fixture.nativeSettings();
      await tester.pumpAndSettle();
      await fixture.nativeSettings();
      await tester.pumpAndSettle();
      await tester.tap(findMaterialTooltip('Back'));
      await tester.pumpAndSettle();
      expect(fixture.router.routeInformationProvider.value.uri.path, '/send');
      expect(fixture.router.canPop(), isFalse);
    },
  );
}

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => 'wallet';
}

class _ForegroundSyncApi extends Fake implements RustLibApi {
  int starts = 0;
  int walletLookups = 0;

  @override
  Future<String?> crateApiGetActiveWallet() async {
    walletLookups++;
    return 'wallet';
  }

  @override
  Future<void> crateApiStartSync({
    required String walletId,
    required SyncMode mode,
  }) async {
    starts += 1;
  }
}

Future<_Fixture> _pumpApp(
  WidgetTester tester, {
  bool settingsCanPop = true,
  bool handset = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = handset
      ? const Size(390, 844)
      : const Size(1180, 900);
  addTearDown(tester.view.reset);
  const windowChannel = MethodChannel('window_manager');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    windowChannel,
    (_) async => null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      null,
    ),
  );

  final router = GoRouter(
    initialLocation: handset ? '/home' : '/send',
    routes: [
      GoRoute(path: '/send', builder: (_, _) => const _DraftPage()),
      ShellRoute(
        builder: (_, _, child) => child,
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const Scaffold(body: Text('Home page')),
          ),
          GoRoute(
            path: '/settings',
            builder: (_, _) => handset
                ? const SettingsScreen(useScaffold: false)
                : PopScope(
                    canPop: settingsCanPop,
                    child: const Scaffold(
                      appBar: PAppBar(title: 'Settings'),
                      body: Text('Settings page'),
                    ),
                  ),
          ),
        ],
      ),
      GoRoute(path: '/settings/theme', builder: (_, _) => const ThemeScreen()),
      GoRoute(
        path: '/unlock',
        builder: (_, _) => const Scaffold(body: Text('Unlock page')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appRouterProvider.overrideWithValue(router),
        activeWalletProvider.overrideWith(_ActiveWallet.new),
        appThemeModeProvider.overrideWith(_MemoryMode.new),
        walletThemeProvider.overrideWith(_MemoryTheme.new),
        localeProvider.overrideWithValue(const Locale('en')),
        appVersionProvider.overrideWith((ref) async => 'v2.0.0'),
        allowDesktopUpdateApisProvider.overrideWithValue(false),
        rustInitProvider.overrideWith((ref) => Completer<void>().future),
      ],
      child: const StashiWalletApp(),
    ),
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(StashiWalletApp)),
    listen: false,
  );
  final fixture = _Fixture(router, container, tester);
  fixture.bridge.initialize();
  addTearDown(fixture.bridge.dispose);
  addTearDown(disposeBackgroundSyncHandler);
  // Unmount the app and its providers before disposing the test router.
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpAndSettle();
  return fixture;
}

class _Fixture {
  _Fixture(this.router, this.container, this.tester) {
    bridge = DesktopMenuBridge(
      openSettings: () =>
          openDesktopSettings(router: router, unlocked: unlocked),
    );
  }
  final GoRouter router;
  final ProviderContainer container;
  final WidgetTester tester;
  bool unlocked = true;
  late final DesktopMenuBridge bridge;

  Future<void> nativeSettings() =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        bridge.channel.name,
        bridge.channel.codec.encodeMethodCall(const MethodCall('openSettings')),
        null,
      );
}

class _MemoryMode extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.dark;
  @override
  Future<void> setThemeMode(AppThemeMode mode) async => state = mode;
}

class _MemoryTheme extends WalletThemeNotifier {
  @override
  WalletTheme build() => WalletThemes.onyxTheme;
  @override
  Future<void> select(String id) async => state = WalletThemes.resolve(id);
}

class _DraftPage extends StatefulWidget {
  const _DraftPage();
  @override
  State<_DraftPage> createState() => _DraftPageState();
}

class _DraftPageState extends State<_DraftPage> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const PAppBar(title: 'Send'),
    body: Column(
      children: [
        TextField(key: const Key('draft-input'), controller: controller),
        // Deliberately uses the legacy palette, as existing forms still do.
        Text(
          'Legacy palette sample',
          style: TextStyle(color: AppColors.textPrimary),
        ),
      ],
    ),
  );
}
