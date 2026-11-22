import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/spacing.dart';
import 'package:pirate_wallet/features/app_shell/desktop_status_bar.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/atoms/theme_toggle_button.dart';
import 'package:pirate_wallet/ui/molecules/wallet_sync_status.dart';

final _syncStatus = SyncStatus(
  localHeight: BigInt.from(500),
  targetHeight: BigInt.from(1000),
  percent: 50,
  stage: SyncStage.notes,
  blocksPerSecond: 1200,
  notesDecrypted: BigInt.zero,
  lastBatchMs: BigInt.zero,
);

class _TestTransportConfigNotifier extends TransportConfigNotifier {
  @override
  TransportConfig build() => const TransportConfig(
    mode: 'tor',
    dnsProvider: 'cloudflare_doh',
    socks5Config: {},
    i2pEndpoint: '',
    tlsPins: [],
    torBridge: TorBridgeConfig(
      useBridges: false,
      fallbackToBridges: true,
      transport: 'snowflake',
      bridgeLines: [],
      transportPath: null,
    ),
  );
}

class _TestThemeModeNotifier extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.dark;
}

Widget _testApp({
  required VoidCallback onSettingsTap,
  required VoidCallback onConnectionTap,
  double textScale = 1,
  SyncStatus? syncStatus,
}) {
  return ProviderScope(
    overrides: [
      connectionStatusLevelProvider.overrideWithValue(
        ConnectionStatusLevel.secure,
      ),
      walletSyncPresentationProvider.overrideWithValue(
        WalletSyncPresentation(status: syncStatus ?? _syncStatus),
      ),
      transportConfigProvider.overrideWith(_TestTransportConfigNotifier.new),
      appThemeModeProvider.overrideWith(_TestThemeModeNotifier.new),
    ],
    child: MaterialApp(
      theme: PTheme.dark().copyWith(splashFactory: InkRipple.splashFactory),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: DesktopStatusBar(
              settingsSelected: true,
              onSettingsTap: onSettingsTap,
              onConnectionTap: onConnectionTap,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('caught-up desktop keeps the height action at the right edge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _testApp(
        onSettingsTap: () {},
        onConnectionTap: () {},
        syncStatus: SyncStatus(
          localHeight: BigInt.from(4200123),
          targetHeight: BigInt.from(4200123),
          percent: 100,
          stage: SyncStage.complete,
          blocksPerSecond: 0,
          notesDecrypted: BigInt.zero,
          lastBatchMs: BigInt.zero,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Synced'), findsOneWidget);
    expect(find.byKey(DesktopStatusBar.progressKey), findsNothing);
    final action = find.byKey(WalletSyncStatusAction.actionKey);
    final bounds = tester.getRect(action);
    expect(bounds.width, lessThan(200));
    expect(bounds.right, greaterThan(950));
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows repair status without a misleading progress bar', (
    tester,
  ) async {
    final status = SyncStatus(
      localHeight: BigInt.from(1000),
      targetHeight: BigInt.from(1000),
      percent: 100,
      stage: SyncStage.repairBlocked,
      blocksPerSecond: 0,
      notesDecrypted: BigInt.zero,
      lastBatchMs: BigInt.zero,
    );
    await tester.pumpWidget(
      _testApp(
        onSettingsTap: () {},
        onConnectionTap: () {},
        syncStatus: status,
      ),
    );
    await tester.pump();

    expect(find.text('Repair paused'), findsOneWidget);
    expect(find.text('Synced'), findsNothing);
    expect(find.byKey(DesktopStatusBar.progressKey), findsNothing);
  });

  testWidgets('shows live desktop state without crowding the header', (
    tester,
  ) async {
    var settingsTaps = 0;
    var connectionTaps = 0;
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _testApp(
        onSettingsTap: () => settingsTaps++,
        onConnectionTap: () => connectionTaps++,
      ),
    );
    await tester.pump();

    expect(
      tester.getSize(find.byKey(DesktopStatusBar.barKey)).height,
      PSpacing.desktopStatusBarHeight,
    );
    expect(find.text('Connected - Secure'), findsOneWidget);
    expect(find.text('Tor'), findsOneWidget);
    expect(find.text('Scanning notes'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(
      tester.widget<ThemeToggleButton>(find.byType(ThemeToggleButton)).size,
      PIconButtonSize.compact,
    );

    await tester.tap(find.byKey(DesktopStatusBar.settingsKey));
    await tester.tap(find.byKey(DesktopStatusBar.connectionKey));
    expect(settingsTaps, 1);
    expect(connectionTaps, 1);
  });

  testWidgets('keeps footer telemetry contained at large text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _testApp(onSettingsTap: () {}, onConnectionTap: () {}, textScale: 2),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(DesktopStatusBar.progressKey), findsOneWidget);
  });
}
