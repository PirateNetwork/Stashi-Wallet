// Wallet providers using Riverpod + FFI

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/endpoints.dart' as endpoints;
import '../background/background_sync_handler.dart';
import '../background/background_sync_manager.dart' as bg;
import '../ffi/ffi_bridge.dart';
import '../ffi/generated/models.dart' hide SyncLogEntryFfi;
import '../ffi/generated/api.dart' as api;
import '../ffi/generated/api/diagnostics.dart' as diagnostics;
import 'rust_init_provider.dart';
import '../sync/sync_status_cache.dart';
import '../services/birthday_update_service.dart';
import '../security/app_authentication_session.dart';
import '../security/decoy_data.dart';

abstract class WalletProvisioningApi {
  const WalletProvisioningApi();

  Future<WalletId> createWallet({
    required String name,
    required int entropyLen,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  });

  Future<WalletId> restoreWallet({
    required String name,
    required String mnemonic,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  });

  Future<WalletId> importViewingWallet({
    required String name,
    String? saplingViewingKey,
    String? ironwoodViewingKey,
    required int birthday,
  });
}

class FfiWalletProvisioningApi extends WalletProvisioningApi {
  const FfiWalletProvisioningApi();

  @override
  Future<WalletId> createWallet({
    required String name,
    required int entropyLen,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) => FfiBridge.createWallet(
    name: name,
    entropyLen: entropyLen,
    birthday: birthday,
    mnemonicLanguage: mnemonicLanguage,
  );

  @override
  Future<WalletId> restoreWallet({
    required String name,
    required String mnemonic,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) => FfiBridge.restoreWallet(
    name: name,
    mnemonic: mnemonic,
    birthday: birthday,
    mnemonicLanguage: mnemonicLanguage,
  );

  @override
  Future<WalletId> importViewingWallet({
    required String name,
    String? saplingViewingKey,
    String? ironwoodViewingKey,
    required int birthday,
  }) => FfiBridge.importViewingWallet(
    name: name,
    saplingViewingKey: saplingViewingKey,
    ironwoodViewingKey: ironwoodViewingKey,
    birthday: birthday,
  );
}

final walletProvisioningApiProvider = Provider<WalletProvisioningApi>((ref) {
  return const FfiWalletProvisioningApi();
});

// ============================================================================
// Session & Active Wallet
// ============================================================================

/// Active wallet ID
final activeWalletProvider = NotifierProvider<ActiveWalletNotifier, WalletId?>(
  ActiveWalletNotifier.new,
);

class ActiveWalletNotifier extends Notifier<WalletId?> {
  Future<void> _transitionTail = Future<void>.value();
  WalletId? _sessionWalletId;

  @override
  WalletId? build() {
    unawaited(_enqueueTransition(_loadActiveWallet));
    return null;
  }

  Future<void> _enqueueTransition(Future<void> Function() transition) {
    final next = _transitionTail.then((_) => transition());
    _transitionTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _loadActiveWallet() async {
    try {
      await ref.read(rustInitProvider.future);
    } catch (_) {
      if (!ref.mounted) return;
      state = null;
      return;
    }

    try {
      final walletId = await FfiBridge.getActiveWallet();
      if (!ref.mounted) return;
      state = walletId;
      if (walletId != null) {
        BackgroundSyncHandler().updateActiveWallet(walletId);
        unawaited(
          ref
              .read(bg.backgroundSyncManagerProvider)
              .setActiveWalletId(walletId),
        );
        // Auto-start sync when loading active wallet on app startup
        await _startWalletSessions(walletId);
      }
    } catch (_) {
      if (!ref.mounted) return;
      state = null;
    }
  }

  Future<void> setActiveWallet(WalletId id) {
    return _enqueueTransition(() async {
      final previous = state;
      if (previous == id) {
        await FfiBridge.switchWallet(id);
        _notifyBackgroundHandler(id);
        await _startWalletSessions(id);
        return;
      }

      await FfiBridge.switchWallet(id);
      state = id;
      _notifyBackgroundHandler(id);

      await _startWalletSessions(id);
    });
  }

  Future<void> restartSyncIfActive(WalletId id) {
    // Native wallet switching cancels the outgoing scanner before Dart
    // publishes the new selection. Serialize recovery with that transition
    // so a stale polling tick cannot restart the scanner in the gap.
    return _enqueueTransition(() async {
      if (!ref.mounted ||
          state != id ||
          !FfiBridge.appIsActive ||
          !ref.read(appUnlockedProvider) ||
          ref.read(decoyModeProvider)) {
        return;
      }
      await FfiBridge.startSync(id, SyncMode.compact);
    });
  }

  void clearActiveWallet() {
    state = null;
    _sessionWalletId = null;
    BackgroundSyncHandler().updateActiveWallet(null);
    unawaited(
      ref.read(bg.backgroundSyncManagerProvider).setActiveWalletId(null),
    );
  }

  Future<void> _startWalletSessions(WalletId walletId) async {
    if (_sessionWalletId == walletId) return;
    _sessionWalletId = walletId;
    try {
      await FfiBridge.startSync(walletId, SyncMode.compact);
    } catch (_) {
      _sessionWalletId = null;
      // Sync failures are surfaced via sync providers; swallow here
    }
  }

  void _notifyBackgroundHandler(WalletId walletId) {
    BackgroundSyncHandler().updateActiveWallet(walletId);
    unawaited(
      ref.read(bg.backgroundSyncManagerProvider).setActiveWalletId(walletId),
    );
  }
}

/// All wallets list
final walletsProvider = FutureProvider<List<WalletMeta>>((ref) async {
  await ref.watch(rustInitProvider.future);
  return FfiBridge.listWallets();
});

/// Metadata for a specific wallet resolved from [walletsProvider] by [walletId].
final walletMetaByIdProvider = Provider.family<WalletMeta?, WalletId>((
  ref,
  walletId,
) {
  final walletsAsync = ref.watch(walletsProvider);
  return walletsAsync.maybeWhen(
    data: (wallets) {
      for (final wallet in wallets) {
        if (wallet.id == walletId) {
          return wallet;
        }
      }
      return null;
    },
    orElse: () => null,
  );
});

/// Metadata for the currently active wallet (if available)
final activeWalletMetaProvider = Provider<WalletMeta?>((ref) {
  final activeWalletId = ref.watch(activeWalletProvider);
  if (activeWalletId == null) return null;
  return ref.watch(walletMetaByIdProvider(activeWalletId));
});

/// Key groups for a specific wallet, used to resolve seed vs. imported-key
/// capabilities without mutating the active wallet selection.
///
/// Errors propagate via Riverpod's [AsyncValue.error] so callers never act on
/// guessed defaults when key inventory cannot be verified.
final walletKeyGroupsProvider = FutureProvider.autoDispose
    .family<List<KeyGroupInfo>, WalletId>((ref, walletId) async {
      if (ref.watch(decoyModeProvider)) {
        return DecoyData.keyGroups();
      }
      await ref.watch(rustInitProvider.future);
      return FfiBridge.listKeyGroups(walletId);
    });

/// Refresh wallets list
final refreshWalletsProvider = Provider<void Function()>((ref) {
  return () {
    ref.invalidate(walletsProvider);
  };
});

/// Refresh wallet-derived UI state after operations that mutate wallet storage.
final refreshWalletRuntimeProvider = Provider<void Function()>((ref) {
  return () {
    ref
      ..invalidate(walletsProvider)
      ..invalidate(balanceProvider)
      ..invalidate(balanceStreamProvider)
      ..invalidate(transactionsProvider)
      ..invalidate(activityHistoryProvider)
      ..invalidate(transactionStreamProvider)
      ..invalidate(syncStatusProvider)
      ..invalidate(syncProgressStreamProvider)
      ..invalidate(isSyncRunningProvider)
      ..invalidate(lastCheckpointProvider)
      ..invalidate(syncLogsProvider)
      ..invalidate(addressesProvider)
      ..invalidate(currentAddressProvider)
      ..invalidate(isWatchOnlyProvider)
      ..invalidate(watchOnlyBannerProvider);
  };
});

/// Bounded delays used while freshly committed wallet metadata becomes visible.
final walletProvisioningRefreshDelaysProvider = Provider<List<Duration>>((_) {
  return const <Duration>[
    Duration.zero,
    Duration(milliseconds: 80),
    Duration(milliseconds: 220),
    Duration(milliseconds: 500),
  ];
});

final finalizeWalletProvisioningProvider =
    Provider<Future<void> Function(WalletId)>((ref) {
      return (WalletId walletId) async {
        await ref.read(activeWalletProvider.notifier).setActiveWallet(walletId);

        ref.read(refreshWalletRuntimeProvider)();
        ref.invalidate(walletsExistProvider);

        final retryDelays = ref.read(walletProvisioningRefreshDelaysProvider);
        var registered = false;
        for (var attempt = 0; attempt < retryDelays.length; attempt += 1) {
          final delay = retryDelays[attempt];
          if (attempt > 0) {
            if (delay != Duration.zero) {
              await Future<void>.delayed(delay);
            }
            ref.invalidate(walletsProvider);
          }
          final wallets = await ref.read(walletsProvider.future);
          registered = wallets.any((wallet) => wallet.id == walletId);
          if (registered) break;
        }
        if (!registered) {
          throw StateError(
            'Provisioned wallet is missing from the wallet registry',
          );
        }

        var walletsExist = false;
        for (var attempt = 0; attempt < retryDelays.length; attempt += 1) {
          final delay = retryDelays[attempt];
          if (attempt > 0) {
            if (delay != Duration.zero) {
              await Future<void>.delayed(delay);
            }
            ref.invalidate(walletsExistProvider);
          }
          walletsExist = await ref.read(walletsExistProvider.future);
          if (walletsExist) break;
        }
        if (!walletsExist) {
          throw StateError('Provisioned wallet was not detected');
        }
      };
    });

// ============================================================================
// Wallet Creation & Restore
// ============================================================================

/// Create new wallet
final createWalletProvider =
    Provider<
      Future<WalletId> Function({
        required String name,
        int entropyLen,
        int? birthday,
        MnemonicLanguage? mnemonicLanguage,
      })
    >((ref) {
      return ({
        required String name,
        int entropyLen = 256,
        int? birthday,
        MnemonicLanguage? mnemonicLanguage,
      }) async {
        final walletId = await ref
            .read(walletProvisioningApiProvider)
            .createWallet(
              name: name,
              entropyLen: entropyLen,
              birthday: birthday,
              mnemonicLanguage: mnemonicLanguage,
            );

        await ref.read(finalizeWalletProvisioningProvider)(walletId);

        return walletId;
      };
    });

/// Restore wallet from mnemonic
final restoreWalletProvider =
    Provider<
      Future<WalletId> Function({
        required String name,
        required String mnemonic,
        int? birthday,
        MnemonicLanguage? mnemonicLanguage,
      })
    >((ref) {
      return ({
        required String name,
        required String mnemonic,
        int? birthday,
        MnemonicLanguage? mnemonicLanguage,
      }) async {
        final walletId = await ref
            .read(walletProvisioningApiProvider)
            .restoreWallet(
              name: name,
              mnemonic: mnemonic,
              birthday: birthday,
              mnemonicLanguage: mnemonicLanguage,
            );

        await ref.read(finalizeWalletProvisioningProvider)(walletId);

        return walletId;
      };
    });

/// Import viewing keys for a watch-only wallet
final importViewingWalletProvider =
    Provider<
      Future<WalletId> Function({
        required String name,
        String? saplingViewingKey,
        String? ironwoodViewingKey,
        required int birthday,
      })
    >((ref) {
      return ({
        required String name,
        String? saplingViewingKey,
        String? ironwoodViewingKey,
        required int birthday,
      }) async {
        final walletId = await ref
            .read(walletProvisioningApiProvider)
            .importViewingWallet(
              name: name,
              saplingViewingKey: saplingViewingKey,
              ironwoodViewingKey: ironwoodViewingKey,
              birthday: birthday,
            );

        await ref.read(finalizeWalletProvisioningProvider)(walletId);

        return walletId;
      };
    });

/// Check if active wallet is watch-only
final isWatchOnlyProvider = FutureProvider<bool>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return false;

  final capabilities = await FfiBridge.getWatchOnlyCapabilities(walletId);
  return capabilities.isWatchOnly;
});

/// Watch-only banner info for active wallet
final watchOnlyBannerProvider = FutureProvider<api.WatchOnlyBannerInfo?>((
  ref,
) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return null;

  return FfiBridge.getWatchOnlyBanner(walletId);
});

// ============================================================================
// Balance
// ============================================================================

/// Wallet balance (requires active wallet)
final balanceProvider = FutureProvider<Balance?>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return null;

  return FfiBridge.getBalance(walletId);
});

/// Balance stream
final balanceStreamProvider = StreamProvider<Balance?>((ref) async* {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) {
    yield null;
    return;
  }

  yield* FfiBridge.balanceStream(walletId).distinct();
});

// ============================================================================
// Addresses
// ============================================================================

/// Current receive address
final currentAddressProvider = FutureProvider<String?>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return null;

  return FfiBridge.currentReceiveAddress(walletId);
});

/// All addresses with labels
final addressesProvider = FutureProvider<List<AddressInfo>>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return [];

  return FfiBridge.listAddresses(walletId);
});

/// Generate next address
final generateAddressProvider = Provider<Future<String> Function()>((ref) {
  return () async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) throw Exception('No active wallet');

    final address = await FfiBridge.nextReceiveAddress(walletId);

    // Refresh addresses list
    ref
      ..invalidate(addressesProvider)
      ..invalidate(currentAddressProvider);

    return address;
  };
});

// ============================================================================
// Sync
// ============================================================================

/// Sync status (polling)
final syncStatusProvider = FutureProvider<SyncStatus?>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return null;

  return FfiBridge.syncStatus(walletId);
});

/// Sync progress stream
final syncProgressStreamProvider = StreamProvider<SyncStatus?>((ref) {
  if (!ref.watch(appUnlockedProvider) || ref.watch(decoyModeProvider)) {
    return Stream.value(null);
  }
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) {
    return Stream.value(null);
  }
  final wallet = ref.read(activeWalletProvider.notifier);

  Stream<SyncStatus?> observations() async* {
    // A new wallet or unlock must not inherit the previous stream's completion
    // while its first live observation is still pending.
    yield null;
    SyncStatus? lastStatus;
    await for (final status in FfiBridge.syncProgressStream(
      walletId,
      restart: () => wallet.restartSyncIfActive(walletId),
    )) {
      if (lastStatus != null && status == lastStatus) {
        continue;
      }
      lastStatus = status;
      if (status != null && status.targetHeight > BigInt.zero) {
        unawaited(SyncStatusCache.update(status.targetHeight.toInt()));
      }
      yield status;
    }
  }

  return observations();
});

final decoySyncHeightProvider = FutureProvider<int>((ref) async {
  return SyncStatusCache.read();
});

/// Start sync
final startSyncProvider = Provider<Future<void> Function(SyncMode mode)>((ref) {
  return (SyncMode mode) async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) throw Exception('No active wallet');

    await FfiBridge.startSync(walletId, mode);

    // Refresh sync status
    ref.invalidate(syncStatusProvider);
  };
});

/// Underlying native rescan invocation, exposed as a provider so tests can
/// exercise the real activation/invalidation logic with substituted backend ops.
final walletRescanBackendProvider =
    Provider<Future<void> Function(WalletId walletId, int fromHeight)>((ref) {
      return FfiBridge.rescan;
    });

/// Single unified rescan implementation for an explicit [walletId].
///
/// Activates an inactive target wallet as a separate step, preserves [walletId]
/// across async boundaries, and owns runtime invalidation and rescan generation
/// updates.
final rescanWalletProvider =
    Provider<Future<void> Function(WalletId walletId, int fromHeight)>((ref) {
      return (WalletId walletId, int fromHeight) async {
        final isInitiallyActive = ref.read(activeWalletProvider) == walletId;
        if (!isInitiallyActive) {
          await ref.read(activeWalletProvider.notifier).setActiveWallet(walletId);
          if (!ref.mounted) return;
        }

        // Kick sync status/progress listeners immediately when the target
        // wallet is currently active so UI reflects rescan start.
        if (ref.read(activeWalletProvider) == walletId) {
          ref.read(refreshWalletRuntimeProvider)();
        }

        await ref.read(walletRescanBackendProvider)(walletId, fromHeight);
        if (!ref.mounted) return;

        // End the old observation lifetime before resetting Home only when this
        // wallet is still the active wallet being observed.
        if (ref.read(activeWalletProvider) == walletId) {
          ref.read(refreshWalletRuntimeProvider)();
          ref.read(walletRescanGenerationProvider.notifier).started();
        }
      };
    });

/// Active-wallet rescan convenience wrapper delegating to [rescanWalletProvider].
final rescanProvider = Provider<Future<void> Function(int fromHeight)>((ref) {
  return (int fromHeight) async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) throw Exception('No active wallet');
    await ref.read(rescanWalletProvider)(walletId, fromHeight);
  };
});

/// Accepted session-local rescans, distinct from ordinary chain-following work.
/// Presentation can reset its initial-catchup state without changing the
/// backend's completion or spending eligibility decisions.
final walletRescanGenerationProvider =
    NotifierProvider<WalletRescanGeneration, int>(WalletRescanGeneration.new);

class WalletRescanGeneration extends Notifier<int> {
  @override
  int build() {
    ref.watch(activeWalletProvider);
    return 0;
  }

  void started() => state += 1;
}

/// Cancel ongoing sync
final cancelSyncProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) throw Exception('No active wallet');

    await FfiBridge.cancelSync(walletId);

    // Refresh sync status
    ref.invalidate(syncStatusProvider);
  };
});

/// Check if sync is running for the active wallet
final isSyncRunningProvider = FutureProvider<bool>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return false;

  return FfiBridge.isSyncRunning(walletId);
});

/// Whether a specific [walletId] currently has a sync or rescan in progress.
///
/// Tracks [syncProgressStreamProvider] when [walletId] is active (falling back
/// to [FfiBridge.isSyncRunning]) and queries [FfiBridge.isSyncRunning] directly
/// when [walletId] is inactive so active-wallet sync state never leaks across
/// wallets.
final walletIsSyncingProvider = FutureProvider.autoDispose
    .family<bool, WalletId>((ref, walletId) async {
      if (ref.watch(decoyModeProvider)) {
        return false;
      }
      final activeWalletId = ref.watch(activeWalletProvider);
      if (activeWalletId == walletId) {
        final live = ref.watch(syncProgressStreamProvider).asData?.value;
        if (live != null) {
          return live.isSyncing;
        }
      }
      await ref.watch(rustInitProvider.future);
      return FfiBridge.isSyncRunning(walletId);
    });

/// Get last checkpoint info for diagnostics
final lastCheckpointProvider = FutureProvider<diagnostics.CheckpointInfo?>((
  ref,
) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return null;

  return FfiBridge.getLastCheckpoint(walletId);
});

/// Get sync logs for diagnostics (last 200 entries)
final syncLogsProvider = FutureProvider<List<SyncLogEntryFfi>>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return [];

  return FfiBridge.getSyncLogs(walletId, limit: 200);
});

/// Refresh sync logs
final refreshSyncLogsProvider = Provider<void Function()>((ref) {
  return () {
    ref.invalidate(syncLogsProvider);
  };
});

// ============================================================================
// Transactions
// ============================================================================

const int _recentTransactionLimit = 100;
const int activityTransactionPageSize = 50;

typedef TransactionPageLoader = Future<TransactionPage> Function(
  WalletId walletId, {
  TransactionCursor? cursor,
  required int pageSize,
});

final transactionPageLoaderProvider = Provider<TransactionPageLoader>((ref) {
  return FfiBridge.listTransactionsPage;
});

class ActivityHistoryState {
  const ActivityHistoryState({
    required this.transactions,
    required this.nextCursor,
    this.isLoadingMore = false,
    this.loadMoreError,
  });

  const ActivityHistoryState.empty()
    : transactions = const [],
      nextCursor = null,
      isLoadingMore = false,
      loadMoreError = null;

  final List<TxInfo> transactions;
  final TransactionCursor? nextCursor;
  final bool isLoadingMore;
  final Object? loadMoreError;

  bool get hasMore => nextCursor != null;
}

final activityHistoryProvider =
    AsyncNotifierProvider<ActivityHistoryNotifier, ActivityHistoryState>(
      ActivityHistoryNotifier.new,
    );

class ActivityHistoryNotifier extends AsyncNotifier<ActivityHistoryState> {
  @override
  Future<ActivityHistoryState> build() async {
    final walletId = ref.watch(activeWalletProvider);
    if (walletId == null) {
      return const ActivityHistoryState.empty();
    }

    final page = await ref.watch(transactionPageLoaderProvider)(
      walletId,
      pageSize: activityTransactionPageSize,
    );
    return ActivityHistoryState(
      transactions: List.unmodifiable(page.transactions),
      nextCursor: page.nextCursor,
    );
  }

  Future<void> loadMore() => _loadMore(retry: false);

  Future<void> retryLoadMore() => _loadMore(retry: true);

  Future<void> _loadMore({required bool retry}) async {
    final current = state.asData?.value;
    final walletId = ref.read(activeWalletProvider);
    if (current == null ||
        walletId == null ||
        current.isLoadingMore ||
        current.nextCursor == null ||
        (!retry && current.loadMoreError != null)) {
      return;
    }

    state = AsyncData(
      ActivityHistoryState(
        transactions: current.transactions,
        nextCursor: current.nextCursor,
        isLoadingMore: true,
      ),
    );

    try {
      final page = await ref.read(transactionPageLoaderProvider)(
        walletId,
        cursor: current.nextCursor,
        pageSize: activityTransactionPageSize,
      );
      if (!ref.mounted || ref.read(activeWalletProvider) != walletId) {
        return;
      }

      final merged = current.transactions.toList(growable: true);
      final seen = merged
          .map((tx) => '${tx.height}:${tx.txid}:${tx.amount}')
          .toSet();
      for (final tx in page.transactions) {
        final key = '${tx.height}:${tx.txid}:${tx.amount}';
        if (seen.add(key)) {
          merged.add(tx);
        }
      }
      state = AsyncData(
        ActivityHistoryState(
          transactions: List.unmodifiable(merged),
          nextCursor: page.nextCursor,
        ),
      );
    } catch (error) {
      if (!ref.mounted || ref.read(activeWalletProvider) != walletId) {
        return;
      }
      state = AsyncData(
        ActivityHistoryState(
          transactions: current.transactions,
          nextCursor: current.nextCursor,
          loadMoreError: error,
        ),
      );
    }
  }
}

/// Recent transactions used by compact surfaces such as Home.
final transactionsProvider = FutureProvider<List<TxInfo>>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null || !ref.watch(appUnlockedProvider)) return [];

  final memoWallet = ref.watch(_memoWalletProvider);
  ref.watch(walletRescanGenerationProvider);
  final transactions = await FfiBridge.listTransactions(
    walletId,
    limit: _recentTransactionLimit,
  );
  if (ref.mounted && memoWallet == walletId) {
    ref
        .read(transactionMemosProvider.notifier)
        .prefetch(walletId, transactions);
  }
  return transactions;
});

typedef MemoRequest = ({String txid, int? height});

extension TransactionMemo on TxInfo {
  MemoRequest get memoRequest => (txid: txid, height: height);

  String? displayMemo(Map<MemoRequest, String> results) =>
      memo?.isNotEmpty == true ? memo : results[memoRequest];
}

typedef MemoLoader = Future<String?> Function(WalletId walletId, String txid);

final memoLoaderProvider = Provider<MemoLoader>(
  (ref) =>
      (walletId, txid) =>
          FfiBridge.fetchTransactionMemo(walletId: walletId, txid: txid),
);

final _memoWalletProvider = Provider<WalletId?>((ref) {
  if (!ref.watch(appUnlockedProvider) || ref.watch(decoyModeProvider)) {
    return null;
  }
  return ref.watch(activeWalletProvider);
});

final transactionMemosProvider =
    NotifierProvider<TransactionMemos, Map<MemoRequest, String>>(
      TransactionMemos.new,
    );

/// Publish only displayable text. Remember successful empty lookups separately
/// so that they do not cause the activity list to be filtered again.
class TransactionMemos extends Notifier<Map<MemoRequest, String>> {
  final _pending = <MemoRequest, Future<String?>>{};
  final _queued = <MemoRequest>{};
  final _empty = <MemoRequest>{};
  int _workers = 0;
  WalletId? _wallet;

  @override
  Map<MemoRequest, String> build() {
    _wallet = ref.watch(_memoWalletProvider);
    ref.watch(walletRescanGenerationProvider);
    ref.onDispose(() {
      _pending.clear();
      _queued.clear();
      _empty.clear();
      _workers = 0;
    });
    return const {};
  }

  Future<String?> lookup(MemoRequest request) {
    _queued.remove(request);
    final wallet = _wallet;
    if (wallet == null || _empty.contains(request)) return Future.value();
    if (state.containsKey(request)) return Future.value(state[request]);
    final session = ref;
    return _pending.putIfAbsent(request, () async {
      try {
        final memo = await Future.sync(
          () => session.read(memoLoaderProvider)(wallet, request.txid),
        );
        if (!session.mounted) return null;
        if (memo == null || memo.isEmpty) {
          _empty.add(request);
          if (_empty.length > _recentTransactionLimit) {
            _empty.remove(_empty.first);
          }
          return null;
        }
        final results = {...state, request: memo};
        if (results.length > _recentTransactionLimit) {
          results.remove(results.keys.first);
        }
        state = Map.unmodifiable(results);
        return memo;
      } finally {
        if (session.mounted) unawaited(_pending.remove(request));
      }
    });
  }

  void prefetch(WalletId wallet, List<TxInfo> transactions) {
    if (_wallet != wallet) return;
    final session = ref;
    // Refreshes replace queued work. A detail request can take its item
    // out of the queue or join an already running lookup.
    _queued.clear();
    for (final tx in transactions.take(_recentTransactionLimit)) {
      final key = tx.memoRequest;
      if (tx.displayMemo(state) == null &&
          !_empty.contains(key) &&
          !_pending.containsKey(key)) {
        _queued.add(key);
      }
    }

    Future<void> worker() async {
      _workers++;
      try {
        while (session.mounted && _queued.isNotEmpty) {
          try {
            await lookup(_queued.first);
          } catch (_) {
            // A failed request may be retried when the transaction is opened.
          }
        }
      } finally {
        if (session.mounted) _workers--;
      }
    }

    while (_workers < 3 && _queued.isNotEmpty) {
      unawaited(worker());
    }
  }
}

final transactionMemoProvider = FutureProvider.autoDispose
    .family<String?, ({WalletId walletId, MemoRequest key})>((ref, request) {
      if (ref.watch(_memoWalletProvider) != request.walletId) return null;
      ref.watch(walletRescanGenerationProvider);
      return ref.read(transactionMemosProvider.notifier).lookup(request.key);
    }, retry: (_, _) => null);

/// Transaction stream (new transactions)
final transactionStreamProvider = StreamProvider<TxInfo?>((ref) async* {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) {
    yield null;
    return;
  }

  yield* FfiBridge.transactionStream(walletId)
      .distinct((prev, next) => prev.txid == next.txid);
});

/// Watch for new transactions and refresh dependent providers.
final transactionWatcherProvider = Provider<void>((ref) {
  ref.listen<AsyncValue<TxInfo?>>(transactionStreamProvider, (_, next) {
    final tx = next.asData?.value;
    if (tx != null) {
      ref
        ..invalidate(transactionsProvider)
        ..invalidate(activityHistoryProvider)
        ..invalidate(balanceProvider);
    }
  });
});

/// Refresh transactions/balance when a sync run completes (e.g., after rescan).
final syncCompletionWatcherProvider = Provider<void>((ref) {
  ref.watch(activeWalletProvider);
  var wasComplete = false;
  ref.listen<AsyncValue<SyncStatus?>>(syncProgressStreamProvider, (_, next) {
    next.whenData((status) {
      final isComplete = status?.isComplete ?? false;
      if (!wasComplete && isComplete) {
        ref
          ..invalidate(transactionsProvider)
          ..invalidate(activityHistoryProvider)
          ..invalidate(balanceProvider);
      }
      wasComplete = isComplete;
    });
  });
});

/// Build transaction
final buildTransactionProvider =
    Provider<
      Future<PendingTx> Function({required List<Output> outputs, int? fee})
    >((ref) {
      return ({required List<Output> outputs, int? fee}) async {
        final walletId = ref.read(activeWalletProvider);
        if (walletId == null) throw Exception('No active wallet');

        return FfiBridge.buildTx(
          walletId: walletId,
          outputs: outputs,
          fee: fee,
        );
      };
    });

/// Sign and broadcast transaction
final sendTransactionProvider = Provider<Future<String> Function(PendingTx)>((
  ref,
) {
  return (PendingTx pending) async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) throw Exception('No active wallet');

    final signed = await FfiBridge.signTx(walletId, pending);
    final txid = await FfiBridge.broadcastTx(signed);

    // Refresh transactions and balance
    ref
      ..invalidate(transactionsProvider)
      ..invalidate(activityHistoryProvider)
      ..invalidate(balanceProvider);

    return txid;
  };
});

// ============================================================================
// Network & Settings
// ============================================================================

/// Network tunnel mode
final tunnelModeProvider = NotifierProvider<TunnelModeNotifier, TunnelMode>(
  TunnelModeNotifier.new,
);

class TunnelModeNotifier extends Notifier<TunnelMode> {
  int _selectionGeneration = 0;

  @override
  TunnelMode build() {
    unawaited(_loadTunnelMode());
    return const TunnelMode.tor();
  }

  Future<void> _loadTunnelMode() async {
    final generation = _selectionGeneration;
    try {
      await ref.read(rustInitProvider.future);
      if (!ref.mounted) return;
      final loaded = await FfiBridge.getTunnel();
      if (!ref.mounted || generation != _selectionGeneration) return;
      state = loaded;
    } catch (_) {
      if (!ref.mounted || generation != _selectionGeneration) return;
      state = const TunnelMode.tor();
    }
  }

  Future<void> setTunnelMode(TunnelMode mode, {String? socksUrl}) async {
    final generation = ++_selectionGeneration;
    await FfiBridge.setTunnel(mode, socksUrl: socksUrl, ensureReady: false);
    if (!ref.mounted || generation != _selectionGeneration) return;
    state = mode;
  }

  Future<void> setTor() => setTunnelMode(const TunnelMode.tor());

  Future<void> setI2p() => setTunnelMode(const TunnelMode.i2P());

  Future<void> setDirect() => setTunnelMode(const TunnelMode.direct());

  Future<void> setSocks5(String url) =>
      setTunnelMode(TunnelMode.socks5(url: url), socksUrl: url);
}

/// Lightwalletd endpoint URL
final lightdEndpointProvider = FutureProvider<String?>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return FfiBridge.defaultLightdUrl;

  return FfiBridge.getLightdEndpoint(walletId);
});

/// Lightwalletd endpoint configuration (full config with TLS pin)
final lightdEndpointConfigProvider = FutureProvider<LightdEndpointConfig>((
  ref,
) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) {
    return LightdEndpointConfig(url: FfiBridge.defaultLightdUrl);
  }

  return FfiBridge.getLightdEndpointConfig(walletId);
});

/// Set lightwalletd endpoint
final setLightdEndpointProvider =
    Provider<Future<void> Function({required String url, String? tlsPin})>((
      ref,
    ) {
      return ({required String url, String? tlsPin}) async {
        final walletId = ref.read(activeWalletProvider);
        if (walletId == null) throw Exception('No active wallet');

        await FfiBridge.setLightdEndpoint(
          walletId: walletId,
          url: url,
          tlsPin: tlsPin,
        );

        ref
          ..invalidate(lightdEndpointProvider)
          ..invalidate(lightdEndpointConfigProvider);
      };
    });

/// Apply a curated endpoint selection, including Flutter's opt-in Auto pool.
final setLightdEndpointSelectionProvider =
    Provider<Future<void> Function(endpoints.LightdEndpoint)>((ref) {
      return (selection) async {
        final walletId = ref.read(activeWalletProvider);
        if (walletId == null) throw Exception('No active wallet');

        if (selection.automaticFailover) {
          await FfiBridge.setLightdEndpointPool(
            walletId: walletId,
            url: selection.url,
            failoverEndpoints: selection.failoverUrls,
          );
        } else {
          await FfiBridge.setLightdEndpoint(
            walletId: walletId,
            url: selection.url,
            tlsPin: selection.tlsPin,
          );
        }

        ref
          ..invalidate(lightdEndpointProvider)
          ..invalidate(lightdEndpointConfigProvider);
      };
    });

/// Network info
final networkInfoProvider = FutureProvider<NetworkInfo>((ref) async {
  await ref.watch(rustInitProvider.future);
  return FfiBridge.getNetworkInfo();
});

// ============================================================================
// Auto Consolidation
// ============================================================================

/// Auto-consolidation enabled flag for active wallet
final autoConsolidationEnabledProvider = FutureProvider<bool>((ref) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return false;

  return FfiBridge.getAutoConsolidationEnabled(walletId);
});

/// Number of eligible notes for auto-consolidation
final autoConsolidationCandidateCountProvider = FutureProvider<int>((
  ref,
) async {
  final walletId = ref.watch(activeWalletProvider);
  if (walletId == null) return 0;

  return FfiBridge.getAutoConsolidationCandidateCount(walletId);
});

/// Auto-consolidation threshold
final autoConsolidationThresholdProvider = FutureProvider<int>((ref) async {
  return FfiBridge.getAutoConsolidationThreshold();
});

// ============================================================================
// Utilities
// ============================================================================

/// Generate mnemonic
final generateMnemonicProvider =
    Provider<
      Future<String> Function({
        int wordCount,
        MnemonicLanguage? mnemonicLanguage,
      })
    >((ref) {
      return ({int wordCount = 24, MnemonicLanguage? mnemonicLanguage}) async {
        return FfiBridge.generateMnemonic(
          wordCount: wordCount,
          mnemonicLanguage: mnemonicLanguage,
        );
      };
    });

/// Validate mnemonic
final validateMnemonicProvider =
    Provider<
      Future<bool> Function(String, {MnemonicLanguage? mnemonicLanguage})
    >((ref) {
      return (String mnemonic, {MnemonicLanguage? mnemonicLanguage}) async {
        return FfiBridge.validateMnemonic(
          mnemonic,
          mnemonicLanguage: mnemonicLanguage,
        );
      };
    });

/// Format amount (arrrtoshis to ARRR string)
final formatAmountProvider = Provider<Future<String> Function(int)>((ref) {
  return (int arrrtoshis) async {
    return FfiBridge.formatAmount(arrrtoshis);
  };
});

/// Parse amount (ARRR string to arrrtoshis)
final parseAmountProvider = Provider<Future<int> Function(String)>((ref) {
  return (String arrr) async {
    return FfiBridge.parseAmount(arrr);
  };
});

// ============================================================================
// App Unlock & Wallet Existence
// ============================================================================

/// Check if any wallets exist
///
/// First checks if the wallet registry database file exists without opening it.
/// Only tries to list wallets if the file exists (to avoid creating the database).
/// This allows checking wallet existence before the app is unlocked.
final walletsExistProvider = FutureProvider<bool>((ref) async {
  await ref.watch(rustInitProvider.future);
  try {
    // First, check if the database file exists (doesn't create it)
    final fileExists = await FfiBridge.walletRegistryExists();

    if (!fileExists) {
      // File doesn't exist - no wallets created yet
      return false;
    }

    // File exists - try to list wallets (will work if app is unlocked)
    try {
      final wallets = await FfiBridge.listWallets();
      return wallets.isNotEmpty;
    } catch (e) {
      // File exists but can't be opened - likely wrong passphrase or locked
      // Since file exists, wallets were likely created
      return true;
    }
  } catch (e) {
    // If file existence check fails, assume no wallets
    return false;
  }
});

/// Check if app passphrase is configured
final hasAppPassphraseProvider = FutureProvider<bool>((ref) async {
  try {
    await ref.watch(rustInitProvider.future);
    return await FfiBridge.hasAppPassphrase();
  } catch (e) {
    return false;
  }
});

/// App unlock state (true if unlocked, false if locked)
final appUnlockedProvider = NotifierProvider<AppUnlockedNotifier, bool>(
  AppUnlockedNotifier.new,
);

/// Authentication can begin only after the native foreground lock check.
final appAuthenticationReadyProvider =
    NotifierProvider<AppAuthenticationReadyNotifier, bool>(
      AppAuthenticationReadyNotifier.new,
    );

class AppAuthenticationReadyNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  bool get ready => state;
  set ready(bool value) => state = value;
}

class AppUnlockedNotifier extends Notifier<bool> {
  final _session = AppAuthenticationSession();
  bool _requiresUnlock = false;
  bool _setupPassphraseEstablished = false;

  // The initial registry lookup can still say "no passphrase" when Android
  // backgrounds the app immediately after the first passphrase is saved.
  void passphraseEstablished() {
    _setupPassphraseEstablished = true;
    ref.invalidate(hasAppPassphraseProvider);
  }

  @override
  bool build() => false;

  bool get unlocked => state;
  bool get requiresUnlock => _requiresUnlock;
  set unlocked(bool value) {
    if (!value) _session.invalidate();
    state = value && _session.isCurrent(_session.generation);
    if (state) _requiresUnlock = false;
  }

  int beginAuthentication() => _session.beginAuthentication();
  bool isCurrentAuthentication(int generation) =>
      _session.isCurrent(generation);
  bool get foreground => _session.foreground;
  set foreground(bool value) {
    _session.foreground = value;
    ref.read(appAuthenticationReadyProvider.notifier).ready = value;
  }

  Future<T> authenticate<T>(int generation, Future<T> Function() action) =>
      _session.authenticate(generation, action);

  Future<void> lock() {
    // Revoke visible access before waiting for native work or Rust startup.
    _requiresUnlock =
        _requiresUnlock ||
        _setupPassphraseEstablished ||
        state ||
        ref.read(walletsExistProvider).value == true ||
        ref.read(hasAppPassphraseProvider).value == true;
    state = false;
    ref.invalidate(walletKeyGroupsProvider);
    final lockBackend = ref.read(lockAppProvider);
    return _session.lock(lockBackend);
  }
}

final lockAppProvider = Provider<Future<void> Function()>((ref) {
  final initialized = ref.read(rustInitProvider.future);
  return () async {
    await initialized;
    await FfiBridge.lockApp();
  };
});

final decoyModeProvider = NotifierProvider<DecoyModeNotifier, bool>(
  DecoyModeNotifier.new,
);

class DecoyModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  bool get enabled => state;
  set enabled(bool value) => state = value;
}

/// Verify and unlock app with passphrase
typedef AppUnlock = Future<void> Function(
  String passphrase, {
  int? sessionGeneration,
});

final unlockAppProvider = Provider<AppUnlock>((ref) {
  return (String passphrase, {int? sessionGeneration}) async {
    final session = ref.read(appUnlockedProvider.notifier);
    final generation = sessionGeneration ?? session.beginAuthentication();
    await session.authenticate(generation, () async {
      await ref.read(rustInitProvider.future);
      try {
        await FfiBridge.unlockApp(passphrase);
        if (!ref.mounted || !session.isCurrentAuthentication(generation)) {
          throw const AppAuthenticationInterrupted();
        }
        ref.read(decoyModeProvider.notifier).enabled = false;
        ref.read(appUnlockedProvider.notifier).unlocked = true;
        // Refresh wallet list after unlock
        ref
          ..invalidate(activeWalletProvider)
          ..invalidate(walletsProvider)
          ..invalidate(walletsExistProvider)
          ..invalidate(walletKeyGroupsProvider);
        unawaited(
          BirthdayUpdateService.resumePendingUpdates(
            onWalletsUpdated: ref.read(refreshWalletsProvider),
          ),
        );
        return;
      } catch (_) {
        if (!ref.mounted || !session.isCurrentAuthentication(generation)) {
          throw const AppAuthenticationInterrupted();
        }
        // unlockApp() already verifies passphrase internally. On failure, only
        // attempt duress fallback if the passphrase is actually invalid.
        final isValid = await FfiBridge.verifyAppPassphrase(passphrase);
        if (isValid) {
          rethrow;
        }

        final hasDuress = await FfiBridge.hasDuressPassphrase();
        if (hasDuress) {
          final isDuress = await FfiBridge.verifyDuressPassphrase(
            passphrase: passphrase,
          );
          if (isDuress) {
            if (!ref.mounted || !session.isCurrentAuthentication(generation)) {
              throw const AppAuthenticationInterrupted();
            }
            ref.read(decoyModeProvider.notifier).enabled = true;
            ref.read(appUnlockedProvider.notifier).unlocked = true;
            ref
              ..invalidate(activeWalletProvider)
              ..invalidate(walletsProvider)
              ..invalidate(walletsExistProvider)
              ..invalidate(walletKeyGroupsProvider);
            return;
          }
        }

        throw Exception('Invalid passphrase');
      }
    });
  };
});
