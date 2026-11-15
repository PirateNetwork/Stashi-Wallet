import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/preferences_providers.dart';
import '../ffi/ffi_bridge.dart';
import '../providers/wallet_providers.dart';
import 'swap_candle_history.dart';

typedef SwapCandleTextFetcher = Future<String> Function(Uri uri);

/// Downloads public aggregate-market history. The supplied fetcher owns transport;
/// the production implementation uses the same Rust privacy path as prices.
class SwapCandleHistoryService {
  SwapCandleHistoryService({
    required this._fetchText,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SwapCandleTextFetcher _fetchText;
  final DateTime Function() _clock;
  static const cacheLifetime = Duration(minutes: 15);
  final _histories = <SwapCandleInterval, SwapCandleHistory>{};
  final _pending = <SwapCandleInterval, Future<SwapCandleHistory>>{};
  var _generation = 0;

  /// Only three interval keys exist. Cached results live in memory for the
  /// current permitted transport session, never in a wallet or on disk.
  SwapCandleHistory? cached(SwapCandleInterval interval) {
    final history = _histories[interval];
    if (history == null) return null;
    final age = _clock().toUtc().difference(history.fetchedAt);
    return age >= Duration.zero && age < cacheLifetime ? history : null;
  }

  Duration refreshDelay(SwapCandleInterval interval) {
    final history = cached(interval);
    return history == null
        ? cacheLifetime
        : cacheLifetime - _clock().toUtc().difference(history.fetchedAt);
  }

  /// A user-requested refresh bypasses a completed cached result. An existing
  /// request is still shared rather than downloading the same interval twice.
  void invalidate(SwapCandleInterval interval) => _histories.remove(interval);

  void clear() {
    _generation += 1;
    _histories.clear();
    _pending.clear();
  }

  Future<SwapCandleHistory> fetch(SwapCandleInterval interval) {
    final history = cached(interval);
    if (history != null) return Future.value(history);
    return _pending.putIfAbsent(interval, () {
      final generation = _generation;
      return _download(interval)
          .then((history) {
            if (generation == _generation) _histories[interval] = history;
            return history;
          })
          .whenComplete(() {
            if (generation == _generation) _pending.remove(interval);
          });
    });
  }

  Future<SwapCandleHistory> _download(SwapCandleInterval interval) async {
    final uri = Uri.https(
      'api.coingecko.com',
      '/api/v3/coins/pirate-chain/ohlc',
      {'vs_currency': 'usd', 'days': interval.historyDays.toString()},
    );
    final body = await _fetchText(uri).timeout(const Duration(seconds: 20));
    if (body.length > 512 * 1024) {
      throw const FormatException('Reference-market history is too large.');
    }
    return SwapCandleHistory(
      candles: parseCoinGeckoCandles(jsonDecode(body), interval),
      fetchedAt: _clock(),
    );
  }
}

final swapCandleTextFetcherProvider = Provider<SwapCandleTextFetcher>((ref) {
  return (uri) => FfiBridge.fetchExternalText(
    url: uri.toString(),
    accept: 'application/json',
    userAgent: 'StashiWallet',
  );
});

final swapCandleHistoryServiceProvider = Provider<SwapCandleHistoryService>((
  ref,
) {
  // Permission revocation, locking, decoy entry and transport changes all end
  // this cache lifetime. An old in-flight response cannot refill the new cache.
  ref
    ..watch(swapCandleAccessProvider)
    ..watch(tunnelModeProvider);
  final service = SwapCandleHistoryService(
    fetchText: ref.watch(swapCandleTextFetcherProvider),
  );
  ref.onDispose(service.clear);
  return service;
});

final swapCandleAccessProvider = Provider<bool>((ref) {
  return !kIsWeb &&
      ref.watch(allowPriceApisProvider) &&
      ref.watch(appUnlockedProvider) &&
      !ref.watch(decoyModeProvider);
});

/// One refresh timer per visible interval, discarded on tab/interval changes.
/// Consent and transport changes invalidate the previous asynchronous request;
/// its eventual result cannot be published into the new provider lifetime.
final swapCandleHistoryProvider = FutureProvider.autoDispose
    .family<SwapCandleHistory?, SwapCandleInterval>((ref, interval) {
      if (!ref.watch(swapCandleAccessProvider)) return null;
      ref.watch(tunnelModeProvider);
      final service = ref.watch(swapCandleHistoryServiceProvider);
      Timer? refresh;
      ref.onDispose(() => refresh?.cancel());
      void scheduleRefresh() {
        if (ref.mounted) {
          refresh = Timer(service.refreshDelay(interval), () {
            service.invalidate(interval);
            ref.invalidateSelf();
          });
        }
      }

      // Return a value synchronously so revisiting a loaded tab or interval
      // does not flash a loading state while creating an already-cached Future.
      final history = service.cached(interval);
      if (history != null) {
        scheduleRefresh();
        return history;
      }
      return service.fetch(interval).whenComplete(scheduleRefresh);
    }, retry: (_, _) => null);
