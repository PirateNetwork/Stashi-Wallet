import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ffi/generated/models.dart'
    show
        TunnelMode,
        TunnelMode_Direct,
        TunnelMode_I2p,
        TunnelMode_Socks5,
        TunnelMode_Tor;
import '../providers/wallet_providers.dart';
import '../network/transport_change_barrier.dart';
import '../network/transport_change_provider.dart';
import '../i18n/arb_text_localizer.dart';
import '../../features/settings/providers/preferences_providers.dart';
import 'atomic_swap_service.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_swap_engine.dart';
import 'secure_swap_intent_store.dart';
import 'swap_intent_store.dart';
import 'swap_models.dart';
import 'swap_orchestrator.dart';
import 'swap_quote_engine.dart';

final swapIntentStoreProvider = Provider<SwapIntentStore>(
  (ref) => SecureStorageSwapIntentStore(),
);

final swapQuoteEngineProvider = Provider<SwapQuoteEngine>(
  (ref) => const SwapQuoteEngine(),
);

final kdfSwapEngineProvider = Provider<KdfSwapEngine>((ref) {
  final tunnelMode = ref.watch(tunnelModeProvider);
  final swapApisAllowed = ref.watch(allowKomodoSwapApisProvider);
  final policy = swapApisAllowed
      ? _kdfNetworkPolicyForTunnelMode(tunnelMode)
      : KdfSwapNetworkPolicy.blocked(
          'Komodo Swaps'.tr,
          'Komodo swap outbound API calls are disabled in Settings. Enable Komodo Swaps under Outbound API Calls to use swaps.'
              .tr,
        );
  final engine = KdfSwapEngine(networkPolicyReader: () => policy);
  final unregister = transportChangeBarrier.register(
    engine.stopForTransportChange,
  );
  ref.onDispose(() {
    unawaited(
      engine.shutdown().then(
        (_) => unregister(),
        onError: (Object _, StackTrace _) {
          // Keep failed shutdowns registered so later transport changes also
          // fail closed while an old process may still be running.
        },
      ),
    );
  });
  return engine;
});

KdfSwapNetworkPolicy _kdfNetworkPolicyForTunnelMode(TunnelMode mode) {
  return switch (mode) {
    TunnelMode_Direct() => const KdfSwapNetworkPolicy.direct(),
    TunnelMode_Tor() => const KdfSwapNetworkPolicy.tor(),
    TunnelMode_I2p() => KdfSwapNetworkPolicy.blocked(
      'I2P',
      'Swaps are unavailable with I2P until the swap engine can enforce I2P routing. Your privacy setting has not changed.'
          .tr,
    ),
    TunnelMode_Socks5() => const KdfSwapNetworkPolicy.socks5(),
  };
}

final atomicSwapServiceProvider = Provider<AtomicSwapService>((ref) {
  return AtomicSwapService(
    engine: ref.watch(kdfSwapEngineProvider),
    intentStore: ref.watch(swapIntentStoreProvider),
    quoteEngine: ref.watch(swapQuoteEngineProvider),
  );
});

final swapOrchestratorProvider = Provider<SwapOrchestrator>((ref) {
  ref
    ..watch(appUnlockedProvider)
    ..watch(decoyModeProvider);
  final orchestrator = SwapOrchestrator(
    service: ref.watch(atomicSwapServiceProvider),
  );
  ref.onDispose(orchestrator.dispose);
  return orchestrator;
});

final kdfSwapWarmupServiceProvider = Provider<KdfSwapWarmupService>((ref) {
  return KdfSwapWarmupService(engine: ref.watch(kdfSwapEngineProvider));
});

final kdfSwapWarmupProvider = Provider<void>((ref) {
  final walletId = ref.watch(activeWalletProvider);
  final walletMeta = ref.watch(activeWalletMetaProvider);
  final isUnlocked = ref.watch(appUnlockedProvider);
  final isDecoy = ref.watch(decoyModeProvider);
  final swapApisAllowed = ref.watch(allowKomodoSwapApisProvider);
  final tunnelMode = ref.watch(tunnelModeProvider);
  final networkSessionsReady = ref.watch(externalNetworkSessionsReadyProvider);
  final warmup = ref.watch(kdfSwapWarmupServiceProvider);
  Timer? retryTimer;
  var disposed = false;

  ref.onDispose(() {
    disposed = true;
    retryTimer?.cancel();
    warmup.clearSnapshots();
  });

  // The barrier owns and awaits shutdown while a policy change is in flight.
  // Do not race that shutdown with a new startup or a second disposal here.
  if (!networkSessionsReady) return;

  if (walletId == null ||
      (walletMeta?.watchOnly ?? false) ||
      !isUnlocked ||
      isDecoy ||
      !swapApisAllowed ||
      !_kdfNetworkPolicyForTunnelMode(tunnelMode).isSupported) {
    unawaited(warmup.dispose());
    return;
  }

  if (walletMeta == null) {
    return;
  }

  var retryAttempt = 0;
  void scheduleWarmup(Duration delay) {
    retryTimer?.cancel();
    retryTimer = Timer(delay, () {
      unawaited(() async {
        try {
          await warmup.warmAll(walletId, isCurrent: () => !disposed);
        } catch (_) {
          if (disposed) return;
          scheduleWarmup(_kdfWarmupRetryDelay(retryAttempt++));
        }
      }());
    });
  }

  scheduleWarmup(Duration.zero);
});

class KdfSwapWarmupService {
  KdfSwapWarmupService({required this._engine});

  final KdfSwapEngine _engine;
  String? _snapshotWalletId;
  final _books = <SwapPair, ({KdfOrderbook book, DateTime updatedAt})>{};
  final _balances = <SwapAsset, ({Decimal balance, DateTime updatedAt})>{};

  /// A short-lived display snapshot. Quotes and execution read the live book.
  ({KdfOrderbook book, DateTime updatedAt})? recentOrderbook(
    String walletId,
    SwapPair pair,
  ) {
    final snapshot = _books[pair];
    if (walletId != _snapshotWalletId ||
        snapshot == null ||
        !_engine.isRunningForWallet(walletId) ||
        !_isRecent(snapshot.updatedAt, const Duration(seconds: 15))) {
      return null;
    }
    return snapshot;
  }

  /// Used to populate the initial UI while its live balance read runs.
  Decimal? recentBalance(String walletId, SwapAsset asset) {
    final snapshot = _balances[asset];
    if (walletId != _snapshotWalletId ||
        snapshot == null ||
        !_engine.isRunningForWallet(walletId) ||
        !_isRecent(snapshot.updatedAt, const Duration(seconds: 30))) {
      return null;
    }
    return snapshot.balance;
  }

  bool _isRecent(DateTime updatedAt, Duration maxAge) {
    final age = DateTime.now().toUtc().difference(updatedAt);
    return !age.isNegative && age < maxAge;
  }

  void clearSnapshots() {
    _snapshotWalletId = null;
    _books.clear();
    _balances.clear();
  }

  Future<void> warm(String walletId, {SwapPair? pair}) async {
    await _engine.ensureStarted(walletId);
    if (pair != null) {
      await _engine.activatePair(pair);
    }
  }

  Future<void> warmAll(
    String walletId, {
    required bool Function() isCurrent,
  }) async {
    await _engine.ensureStarted(walletId);
    if (!isCurrent()) return;
    if (!_engine.isRunningForWallet(walletId)) {
      throw const KdfSwapEngineException(
        'The swap engine changed during warmup.',
      );
    }
    _snapshotWalletId = walletId;
    // Order-book subscriptions can settle while the coins activate and sync.
    // Keep successful reads when the provider retries a slow or failed asset.
    await Future.wait([
      for (final pair in SwapPair.values)
        if (!_books.containsKey(pair))
          () async {
            final book = await _engine.loadOrderbook(pair);
            if (isCurrent() && _engine.isRunningForWallet(walletId)) {
              _books[pair] = (book: book, updatedAt: DateTime.now().toUtc());
            }
          }(),
      for (final asset in SwapAsset.values)
        if (!_balances.containsKey(asset))
          () async {
            final balance = await _engine.coinBalance(asset);
            if (isCurrent() && _engine.isRunningForWallet(walletId)) {
              _balances[asset] = (
                balance: balance,
                updatedAt: DateTime.now().toUtc(),
              );
            }
          }(),
    ]);
  }

  Future<void> dispose() => _engine.dispose();
}

Duration _kdfWarmupRetryDelay(int attempt) {
  if (attempt < 2) return const Duration(seconds: 2);
  if (attempt < 5) return const Duration(seconds: 5);
  return const Duration(seconds: 15);
}
