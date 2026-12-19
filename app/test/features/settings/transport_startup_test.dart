import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' show TunnelMode;
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/security/app_preference_storage.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';

class _Wallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => null;

  void activate() => state = 'test-wallet';
}

class _Tunnel extends TunnelModeNotifier {
  final applied = <TunnelMode>[];
  bool failSelection = false;

  @override
  TunnelMode build() => const TunnelMode.tor();

  @override
  Future<void> setTunnelMode(TunnelMode mode, {String? socksUrl}) async {
    if (failSelection) throw StateError('transport unavailable');
    applied.add(mode);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('macOS skips repeat prompts only for complete basic profiles', (
    tester,
  ) async {
    const preferences = MethodChannel('com.pirate.wallet/keystore');
    String? marker;
    String? record;
    var reads = 0;
    messenger.setMockMethodCallHandler(preferences, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (args['key'] != 'ui_transport_profile_v1') return null;
      if (call.method == 'readPreference') return marker;
      marker = args['value'] as String?;
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (args['key'] != 'transport_config_v1') return null;
      if (call.method == 'read') {
        reads++;
        return record;
      }
      expect(marker, 'protected');
      record = args['value'] as String?;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(preferences, null);
    });

    ProviderContainer start() {
      final container = ProviderContainer(
        overrides: [
          activeWalletProvider.overrideWith(_Wallet.new),
          transportConfigProvider.overrideWith(
            () => TransportConfigNotifier(
              profilesStore: const AppPreferenceStorage(isMacOS: true),
              savedTunnel: () async => const TunnelMode.tor(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(transportConfigProvider);
      return container;
    }

    final first = start();
    final defaults = first.read(transportConfigProvider);
    record = jsonEncode(
      defaults
          .copyWith(
            torBridge: defaults.torBridge.copyWith(fallbackToBridges: false),
          )
          .toJson(),
    );
    await tester.pump();
    expect(marker, 'tor_false');
    final second = start();
    await tester.pump();
    expect(
      second.read(transportConfigProvider).torBridge.fallbackToBridges,
      isFalse,
    );
    expect(reads, 1);

    marker = 'direct_false';
    final third = start();
    await tester.pump();
    expect(third.read(transportConfigProvider).mode, 'tor');
    expect(reads, 2);
    await third.read(transportConfigProvider.notifier).setSocks5Config({
      'host': 'localhost',
      'port': '1080',
      'password': 'test-only',
    });
    expect(marker, 'protected');
    final fourth = start();
    await tester.pump();
    expect(reads, 3);
    expect(
      fourth.read(transportConfigProvider).socks5Config['password'],
      'test-only',
    );
    expect(marker, 'protected');
  });

  testWidgets('select Tor before publishing automatic onion endpoints', (
    tester,
  ) async {
    final tunnel = _Tunnel();
    final wallet = _Wallet();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'read' ? '{"mode":"direct"}' : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final routes = <TunnelMode>[];
    final container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(() => wallet),
        tunnelModeProvider.overrideWith(() => tunnel),
        lightdEndpointConfigProvider.overrideWith(
          (_) async => const LightdEndpointConfig(
            url: 'https://lightd1.pirate.black:443',
            automaticFailover: true,
          ),
        ),
        setLightdEndpointSelectionProvider.overrideWithValue((endpoint) async {
          if (endpoint.url.contains('.onion')) routes.add(tunnel.applied.last);
        }),
      ],
    );
    addTearDown(container.dispose);
    container.read(activeWalletProvider);
    wallet.activate();
    container.read(transportConfigProvider);
    await tester.pump();
    expect(tunnel.applied, [const TunnelMode.direct()]);
    tunnel.failSelection = true;
    await container.read(transportConfigProvider.notifier).setMode('tor');
    expect(routes, isEmpty);

    tunnel.failSelection = false;
    await container.read(transportConfigProvider.notifier).setMode('tor');
    expect(tunnel.applied.last, const TunnelMode.tor());
    expect(routes, [const TunnelMode.tor()]);
  });

  for (final scenario in ['saved', 'missing', 'denied', 'malformed']) {
    testWidgets('startup leaves $scenario transport settings untouched', (
      tester,
    ) async {
      final operations = <String>[];
      final read = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        operations.add('${call.method} ${args['key']}');
        if (call.method != 'read') return null;
        await read.future;
        return switch (scenario) {
          'saved' => '{"mode":"direct"}',
          'denied' => throw PlatformException(code: 'denied'),
          'malformed' => '{',
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final tunnel = _Tunnel();
      final wallet = _Wallet();
      final container = ProviderContainer(
        overrides: [
          activeWalletProvider.overrideWith(() => wallet),
          tunnelModeProvider.overrideWith(() => tunnel),
          lightdEndpointConfigProvider.overrideWith(
            (_) async => const LightdEndpointConfig(
              url: 'https://lightd1.pirate.black:443',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(transportConfigProvider);
      await tester.pump();
      wallet.activate();
      await tester.pump();
      expect(tunnel.applied, isEmpty);
      read.complete();
      await tester.pump();
      expect(operations, ['read transport_config_v1']);
      expect(tunnel.applied, [
        if (scenario == 'saved')
          const TunnelMode.direct()
        else
          const TunnelMode.tor(),
      ]);
    });
  }
}
