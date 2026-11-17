import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/preferences_providers.dart';
import '../ffi/generated/models.dart' show TunnelMode_Direct;
import '../providers/wallet_providers.dart';
import '../network/transport_change_barrier.dart';
import '../network/transport_change_provider.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_reloaded_rpc.dart';
import 'kdf_reloaded_session.dart';
import 'swap_models.dart';

final kdfReloadedBlockReasonProvider = Provider.autoDispose<String?>((ref) {
  final unlocked = ref.watch(appUnlockedProvider);
  final decoy = ref.watch(decoyModeProvider);
  final allowSwapApis = ref.watch(allowKomodoSwapApisProvider);
  final tunnel = ref.watch(tunnelModeProvider);
  final networkSessionsReady = ref.watch(externalNetworkSessionsReadyProvider);
  if (!networkSessionsReady) {
    return 'Swaps are paused while the network connection changes.';
  }
  if (!unlocked || decoy) {
    return 'The swap preview is unavailable in this session.';
  }
  if (!allowSwapApis) {
    return 'Enable Komodo Swaps in Outbound API Calls to view orders.';
  }
  if (tunnel is! TunnelMode_Direct) {
    return 'KDF Reloaded requires Direct networking.';
  }
  return null;
}, retry: (_, _) => null);

final kdfReloadedSessionProvider = Provider.autoDispose<KdfReloadedSession>((
  ref,
) {
  final blocked = ref.watch(kdfReloadedBlockReasonProvider);
  if (blocked != null) throw KdfReloadedException(blocked);
  final session = KdfReloadedSession.fromEnvironment(enforceTransport: true);
  final unregister = transportChangeBarrier.register(session.close);
  ref.onDispose(() {
    unawaited(
      session.close().then(
        (_) => unregister(),
        onError: (Object _, StackTrace _) {
          // Keep a session with an unverified process exit registered.
        },
      ),
    );
  });
  return session;
}, retry: (_, _) => null);

typedef KdfMarketSnapshot = ({KdfOrderbook book, DateTime updatedAt});

final kdfReloadedMarketProvider = FutureProvider.autoDispose
    .family<KdfMarketSnapshot, SwapPair>((ref, pair) async {
      final session = ref.watch(kdfReloadedSessionProvider);
      final book = await session.loadOrderbook(pair);
      return (book: book, updatedAt: DateTime.now());
    }, retry: (_, _) => null);
