import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' show TunnelMode;
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';

class _Wallet extends ActiveWalletNotifier {
  @override
  WalletId? build() => null;

  void activate() => state = 'test-wallet';
}

class _Tunnel extends TunnelModeNotifier {
  final applied = <TunnelMode>[];

  @override
  TunnelMode build() => const TunnelMode.tor();

  @override
  Future<void> setTunnelMode(TunnelMode mode, {String? socksUrl}) async {
    applied.add(mode);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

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
