import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/settings/providers/endpoint_health_provider.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/settings/screens/privacy_shield_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_text_button.dart';

const _endpoint = 'https://lightwalletd1.cryptoforge.cc:443';

class _TorExitApi extends Fake implements RustLibApi {
  _TorExitApi(this.rotate);

  final Future<void> Function() rotate;

  @override
  Future<void> crateApiRotateTorExit() => rotate();
}

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => 'tor-recovery-wallet';

  @override
  Future<void> setActiveWallet(WalletId id) async => state = id;
}

class _TorTransport extends TransportConfigNotifier {
  @override
  TransportConfig build() => const TransportConfig(
    mode: 'tor',
    dnsProvider: 'system',
    socks5Config: {},
    i2pEndpoint: '',
    tlsPins: [],
    torBridge: TorBridgeConfig(
      useBridges: false,
      fallbackToBridges: false,
      transport: 'snowflake',
      bridgeLines: [],
      transportPath: null,
    ),
  );

  @override
  Future<void> setMode(String mode) async => state = state.copyWith(mode: mode);
}

class _ReadyTor extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
}

NodeTestResult _result({required bool success}) => NodeTestResult(
  success: success,
  latestBlockHeight: success ? 4200000 : null,
  transportMode: 'tor',
  tlsEnabled: true,
  responseTimeMs: 100,
  errorMessage: success ? null : 'The server is still unreachable',
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required Future<void> Function() rotate,
  required LightdEndpointProbe probe,
  LightdEndpointConfig Function()? readConfig,
  Future<LightdEndpointConfig> Function()? loadConfig,
}) async {
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  RustLib.initMock(api: _TorExitApi(rotate));
  addTearDown(RustLib.dispose);
  final container = ProviderContainer(
    overrides: [
      activeWalletProvider.overrideWith(_ActiveWallet.new),
      transportConfigProvider.overrideWith(_TorTransport.new),
      torStatusProvider.overrideWith(_ReadyTor.new),
      connectionStatusLevelProvider.overrideWithValue(
        ConnectionStatusLevel.secure,
      ),
      lightdEndpointConfigProvider.overrideWith(
        (ref) async => loadConfig != null
            ? await loadConfig()
            : readConfig?.call() ?? const LightdEndpointConfig(url: _endpoint),
      ),
      lightdEndpointProbeProvider.overrideWithValue(probe),
    ],
  );
  addTearDown(container.dispose);
  final healthSubscription = container.listen(
    endpointHealthProvider,
    (_, _) {},
  );
  addTearDown(healthSubscription.close);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PrivacyShieldScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('exit rotation verifies the server before reporting success', (
    tester,
  ) async {
    final rotation = Completer<void>();
    final connection = Completer<NodeTestResult>();
    var rotations = 0;
    final probed = <String>[];
    final container = await _pump(
      tester,
      rotate: () {
        rotations++;
        return rotation.future;
      },
      probe: ({required url, tlsPin}) {
        probed.add(url);
        return connection.future;
      },
    );

    await tester.tap(find.text('Switch exit node'));
    await tester.pump();
    expect(rotations, 1);
    expect(probed, isEmpty);
    final switchButton = tester.widget<PTextButton>(
      find.ancestor(
        of: find.text('Switch exit node'),
        matching: find.byType(PTextButton),
      ),
    );
    expect(switchButton.onPressed, isNull);
    expect(find.text('Connection Successful'), findsNothing);

    rotation.complete();
    await tester.pump();
    await tester.pump();
    expect(probed, [_endpoint]);
    expect(find.text('Connection Successful'), findsNothing);

    connection.complete(_result(success: true));
    await tester.pumpAndSettle();
    expect(find.text('Connection Successful'), findsOneWidget);
    expect(
      container.read(endpointHealthProvider).phase,
      EndpointHealthPhase.healthy,
    );
    expect(
      container.read(endpointHealthProvider).recordFor(_endpoint)?.healthy,
      isTrue,
    );
    expect(find.text('Switched Tor exit node. Reconnecting...'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('a rotated circuit does not conceal a failed connection', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      rotate: () async {},
      probe: ({required url, tlsPin}) async => _result(success: false),
    );
    await tester.tap(find.text('Switch exit node'));
    await tester.pumpAndSettle();
    expect(find.text('Connection Successful'), findsNothing);
    expect(find.text('Connection Failed'), findsOneWidget);
    expect(find.text('The server is still unreachable'), findsOneWidget);
    expect(
      container.read(endpointHealthProvider).phase,
      EndpointHealthPhase.offline,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets(
    'changing transport during rotation does not probe the new mode',
    (tester) async {
      final rotation = Completer<void>();
      var probes = 0;
      final container = await _pump(
        tester,
        rotate: () => rotation.future,
        probe: ({required url, tlsPin}) async {
          probes++;
          return _result(success: true);
        },
      );
      await tester.tap(find.text('Switch exit node'));
      await tester.pump();
      await container.read(transportConfigProvider.notifier).setMode('direct');
      rotation.complete();
      await tester.pumpAndSettle();
      expect(probes, 0);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    'an old recovery result cannot mark a newly selected server offline',
    (tester) async {
      var config = const LightdEndpointConfig(url: _endpoint);
      final connection = Completer<NodeTestResult>();
      final container = await _pump(
        tester,
        rotate: () async {},
        probe: ({required url, tlsPin}) => connection.future,
        readConfig: () => config,
      );
      await tester.tap(find.text('Switch exit node'));
      await tester.pump();
      await tester.pump();
      config = const LightdEndpointConfig(url: 'https://another.example:443');
      container.invalidate(lightdEndpointConfigProvider);
      await tester.pump();
      connection.complete(_result(success: false));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        container.read(endpointHealthProvider).recordFor(_endpoint),
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    'a config failure from an old wallet does not show a stale error',
    (tester) async {
      final config = Completer<LightdEndpointConfig>();
      var probes = 0;
      final container = await _pump(
        tester,
        rotate: () async {},
        probe: ({required url, tlsPin}) async {
          probes++;
          return _result(success: true);
        },
        loadConfig: () => config.future,
      );
      await tester.ensureVisible(find.text('Test Node Connection'));
      await tester.tap(find.text('Test Node Connection'));
      await tester.pump();
      await container
          .read(activeWalletProvider.notifier)
          .setActiveWallet('another-wallet');
      config.completeError(StateError('Old wallet configuration unavailable'));
      await tester.pumpAndSettle();
      expect(probes, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Testing...'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets('a transport change while loading config cancels the old probe', (
    tester,
  ) async {
    final config = Completer<LightdEndpointConfig>();
    var probes = 0;
    final container = await _pump(
      tester,
      rotate: () async {},
      probe: ({required url, tlsPin}) async {
        probes++;
        return _result(success: true);
      },
      loadConfig: () => config.future,
    );
    await tester.ensureVisible(find.text('Test Node Connection'));
    await tester.tap(find.text('Test Node Connection'));
    await tester.pump();
    await container.read(transportConfigProvider.notifier).setMode('direct');
    config.complete(const LightdEndpointConfig(url: _endpoint));
    await tester.pumpAndSettle();
    expect(probes, 0);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });
}
