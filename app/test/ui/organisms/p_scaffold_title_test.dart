import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pirate_wallet/core/providers/app_version_provider.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/settings_screen.dart'
    show SettingsScreen;
import 'package:pirate_wallet/ui/molecules/p_list_tile.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';

import '../../support/tooltip_finder.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  setUp(() {
    PScaffold.debugShowDesktopTitleBar = true;
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() {
    PScaffold.debugShowDesktopTitleBar = false;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> pumpScaffold(
    WidgetTester tester, {
    required AsyncValue<String> version,
    Size size = const Size(900, 600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appVersionProvider.overrideWithValue(version)],
        child: MaterialApp(
          theme: PTheme.dark(),
          home: const PScaffold(body: Text('Wallet content')),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('desktop scaffold displays its resolved release version', (
    tester,
  ) async {
    await pumpScaffold(tester, version: const AsyncData('v1.2.6'));

    expect(find.text('Stashi Wallet v1.2.6'), findsOneWidget);
    expect(find.text('Wallet content'), findsOneWidget);
    expect(findMaterialTooltip('Minimise'), findsOneWidget);
    expect(findMaterialTooltip('Maximize'), findsOneWidget);
    expect(findMaterialTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop title updates after package version resolves', (
    tester,
  ) async {
    final version = Completer<String>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appVersionProvider.overrideWith((ref) => version.future)],
        child: MaterialApp(
          theme: PTheme.dark(),
          home: const PScaffold(body: Text('Wallet content')),
        ),
      ),
    );

    expect(find.text('Stashi Wallet'), findsOneWidget);
    version.complete('v1.2.7');
    await tester.pumpAndSettle();

    expect(find.text('Stashi Wallet v1.2.7'), findsOneWidget);
    expect(find.text('Stashi Wallet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (state, version) in <(String, AsyncValue<String>)>[
    ('loading', const AsyncLoading()),
    ('error', AsyncError(StateError('metadata unavailable'), StackTrace.empty)),
    ('unknown', const AsyncData('Unknown')),
  ]) {
    testWidgets('desktop title remains usable when version is $state', (
      tester,
    ) async {
      await pumpScaffold(tester, version: version);

      expect(find.text('Stashi Wallet'), findsOneWidget);
      expect(find.text('Unknown'), findsNothing);
      expect(find.text('Wallet content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('${platform.name} scaffold has no desktop version title', (
      tester,
    ) async {
      PScaffold.debugShowDesktopTitleBar = false;
      debugDefaultTargetPlatformOverride = platform;
      await pumpScaffold(
        tester,
        version: const AsyncData('v1.2.7'),
        size: const Size(390, 844),
      );

      expect(find.byType(PWindowTitleBar), findsNothing);
      expect(find.text('Stashi Wallet v1.2.7'), findsNothing);
      expect(find.text('Wallet content'), findsOneWidget);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('narrow desktop title truncates without crowding controls', (
    tester,
  ) async {
    await pumpScaffold(
      tester,
      version: const AsyncData('v1.2.7-release-candidate.123456789'),
      size: const Size(320, 240),
    );

    final title = find.text('Stashi Wallet v1.2.7-release-candidate.123456789');
    final text = tester.widget<Text>(title);
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(
      tester.getRect(title).right,
      lessThanOrEqualTo(tester.getRect(findMaterialTooltip('Minimise')).left),
    );
    for (final label in ['Minimise', 'Maximize', 'Close']) {
      expect(findMaterialTooltip(label).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings and desktop title share the package release version', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Stashi Wallet',
      packageName: 'com.stashi.wallet',
      version: '1.2.7',
      buildNumber: '9876',
      buildSignature: '',
    );
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          resolvedBiometricsEnabledProvider.overrideWith((ref) async => false),
          biometricAvailabilityProvider.overrideWith((ref) async => false),
        ],
        child: MaterialApp(theme: PTheme.dark(), home: const SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Version'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    final settingsVersion = tester.widget<PListTile>(
      find.widgetWithText(PListTile, 'Version'),
    );
    expect(settingsVersion.subtitle, 'v1.2.7');
    expect(
      find.text('Stashi Wallet ${settingsVersion.subtitle}'),
      findsOneWidget,
    );
    expect(find.textContaining('9876'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
