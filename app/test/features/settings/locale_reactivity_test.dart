import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/i18n/arb_text_localizer.dart';
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/services/address_rotation_service.dart';
import 'package:pirate_wallet/core/swaps/swap_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/app_shell/app_shell.dart';
import 'package:pirate_wallet/features/app_shell/desktop_status_bar.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/settings/screens/language_screen.dart';
import 'package:pirate_wallet/features/settings/settings_screen.dart';
import 'package:pirate_wallet/ui/molecules/p_list_tile.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

class _TestLocalePreferenceNotifier extends LocalePreferenceNotifier {
  @override
  AppLocalePreference build() => AppLocalePreference.english;

  @override
  Future<void> setLocale(AppLocalePreference preference) async {
    final locale = preference.locale;
    await ArbTextLocalizer.instance.setLocale(
      locale.languageCode,
      countryCode: locale.countryCode,
    );
    state = preference;
  }
}

class _DisabledBiometricsNotifier extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;
}

class _TestThemeModeNotifier extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.dark;
}

class _ReadyTorStatus extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
}

ProviderContainer _createContainer({
  bool includeShellOverrides = false,
  bool resolvedBiometricsEnabled = false,
  bool biometricsAvailable = false,
}) {
  return ProviderContainer(
    overrides: [
      localePreferenceProvider.overrideWith(_TestLocalePreferenceNotifier.new),
      biometricsEnabledProvider.overrideWith(_DisabledBiometricsNotifier.new),
      resolvedBiometricsEnabledProvider.overrideWith(
        (ref) async => resolvedBiometricsEnabled,
      ),
      biometricAvailabilityProvider.overrideWith(
        (ref) async => biometricsAvailable,
      ),
      if (includeShellOverrides) ...[
        transactionWatcherProvider.overrideWith((ref) {}),
        syncCompletionWatcherProvider.overrideWith((ref) {}),
        autoRotationWatcherProvider.overrideWith((ref) {}),
        syncCompletionRotationWatcherProvider.overrideWith((ref) {}),
        walletInitRotationWatcherProvider.overrideWith((ref) {}),
        kdfSwapWarmupProvider.overrideWith((ref) {}),
        torStatusProvider.overrideWith(_ReadyTorStatus.new),
        connectionStatusLevelProvider.overrideWithValue(
          ConnectionStatusLevel.secure,
        ),
        appThemeModeProvider.overrideWith(_TestThemeModeNotifier.new),
      ],
    ],
  );
}

Widget _testApp({required ProviderContainer container, required Widget home}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: PTheme.dark(),
      locale: const Locale('en'),
      supportedLocales: AppLocalePreference.values.map(
        (preference) => preference.locale,
      ),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    ),
  );
}

Future<ByteData?> _loadI18nTestAsset(ByteData? message) async {
  if (message == null) {
    return null;
  }
  final key = utf8.decode(
    message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes),
  );
  final source = File(key);
  final generated = File('build/unit_test_assets/$key');
  final asset = source.existsSync() ? source : generated;
  if (!asset.existsSync()) return null;
  final bytes = asset.readAsBytesSync();
  return ByteData.sublistView(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', _loadI18nTestAsset);
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await ArbTextLocalizer.instance.setLocale('en');
  });

  tearDown(() async {
    await ArbTextLocalizer.instance.setLocale('en');
  });

  testWidgets('persistent navigation labels update with the selected locale', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);

    final container = _createContainer(includeShellOverrides: true);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testApp(
        container: container,
        home: const AppShell(location: '/home', child: SizedBox.shrink()),
      ),
    );

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Wallets'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(findMaterialTooltip('Settings'), findsOneWidget);
    expect(find.byKey(DesktopStatusBar.barKey), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-nav-item-3')), findsOneWidget);

    await tester.runAsync(
      () => container
          .read(localePreferenceProvider.notifier)
          .setLocale(AppLocalePreference.indonesian),
    );
    await tester.pump();

    expect(find.text('Beranda'), findsOneWidget);
    expect(find.text('Dompet'), findsOneWidget);
    expect(find.text('Aktivitas'), findsOneWidget);
    expect(findMaterialTooltip('Pengaturan'), findsOneWidget);
    expect(find.text('Home'), findsNothing);
    expect(find.text('Settings'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('settings refreshes while covered before returning to it', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 700);
    addTearDown(tester.view.reset);

    final container = _createContainer();
    addTearDown(container.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      _testApp(
        container: container,
        home: Navigator(
          key: navigatorKey,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const SettingsScreen(useScaffold: false),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Security'), findsOneWidget);

    final languageRoute = navigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const LanguageScreen()),
    );
    await tester.pumpAndSettle();

    await tester.runAsync(
      () => container
          .read(localePreferenceProvider.notifier)
          .setLocale(AppLocalePreference.indonesian),
    );
    await tester.pump();

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    await languageRoute;

    expect(find.text('Keamanan'), findsOneWidget);
    expect(find.text('Security'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('settings renders the resolved biometric preference', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 700);
    addTearDown(tester.view.reset);

    final container = _createContainer(
      resolvedBiometricsEnabled: true,
      biometricsAvailable: true,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testApp(
        container: container,
        home: const SettingsScreen(useScaffold: false),
      ),
    );
    await tester.pumpAndSettle();

    final biometricsTile = find.widgetWithText(PListTile, 'Biometrics');
    expect(biometricsTile, findsOneWidget);
    expect(
      find.descendant(of: biometricsTile, matching: find.text('On')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: biometricsTile, matching: find.text('Off')),
      findsNothing,
    );
    debugDefaultTargetPlatformOverride = null;
  });
}
