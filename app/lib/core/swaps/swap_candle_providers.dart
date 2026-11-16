import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/preferences_providers.dart';
import '../ffi/ffi_bridge.dart';
import '../logging/debug_event_log.dart';
import '../network/coingecko_request_budget.dart';
import '../providers/wallet_providers.dart';
import 'swap_candle_history.dart';
import 'swap_gate_candles.dart';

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
  static const failureRetryDelay = Duration(minutes: 1);
  final _histories = <SwapCandleInterval, SwapCandleHistory>{};
  final _pending = <SwapCandleInterval, Future<SwapCandleHistory>>{};
  final _refreshRequired = <SwapCandleInterval>{};
  final _retryAfter = <SwapCandleInterval, DateTime>{};
  DateTime? _rateLimitUntil;
  var _generation = 0;

  /// Only three interval keys exist. Cached results live in memory for the
  /// current permitted transport session, never in a wallet or on disk.
  SwapCandleHistory? cached(SwapCandleInterval interval) {
    final history = _histories[interval];
    if (history == null || _refreshRequired.contains(interval)) return null;
    final now = _clock().toUtc();
    if (history.refreshFailure != null) {
      final retryAfter = _retryAfter[interval];
      return retryAfter != null && now.isBefore(retryAfter) ? history : null;
    }
    final age = now.difference(history.fetchedAt);
    return age >= Duration.zero && age < cacheLifetime ? history : null;
  }

  Duration refreshDelay(SwapCandleInterval interval) {
    final now = _clock().toUtc();
    var next =
        _retryAfter[interval] ??
        _histories[interval]?.fetchedAt.add(cacheLifetime) ??
        now.add(failureRetryDelay);
    if (_rateLimitUntil case final until? when until.isAfter(next)) {
      next = until;
    }
    final remaining = next.difference(now);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// A user-requested refresh bypasses a completed cached result. An existing
  /// request is still shared rather than downloading the same interval twice.
  void invalidate(SwapCandleInterval interval) =>
      _refreshRequired.add(interval);

  void clear() {
    _generation += 1;
    _histories.clear();
    _pending.clear();
    _refreshRequired.clear();
    _retryAfter.clear();
    _rateLimitUntil = null;
  }

  Future<SwapCandleHistory> fetch(SwapCandleInterval interval) {
    final history = cached(interval);
    if (history != null) return Future.value(history);
    return _pending.putIfAbsent(interval, () {
      final generation = _generation;
      return _downloadWithFallback(interval, generation)
          .then((history) {
            if (generation == _generation) {
              _histories[interval] = history;
              _refreshRequired.remove(interval);
              _retryAfter.remove(interval);
            }
            return history;
          })
          .catchError((Object error) {
            final failure = _classifyFailure(error);
            if (generation != _generation) {
              return Future<SwapCandleHistory>.error(failure);
            }
            final now = _clock().toUtc();
            final until = _rateLimitUntil;
            final retryAt = until != null && until.isAfter(now)
                ? until
                : now.add(failureRetryDelay);
            return _retainOrFail(interval, failure, retryAt);
          })
          .whenComplete(() {
            if (generation == _generation) _pending.remove(interval);
          });
    });
  }

  Future<SwapCandleHistory> _retainOrFail(
    SwapCandleInterval interval,
    SwapCandleFailure failure,
    DateTime retryAt,
  ) {
    _retryAfter[interval] = retryAt;
    _refreshRequired.remove(interval);
    final previous = _histories[interval];
    if (previous == null) return Future.error(failure);
    final retained = SwapCandleHistory(
      candles: previous.candles,
      fetchedAt: previous.fetchedAt,
      source: previous.source,
      refreshFailure: failure,
    );
    _histories[interval] = retained;
    return Future.value(retained);
  }

  Future<SwapCandleHistory> _downloadWithFallback(
    SwapCandleInterval interval,
    int generation,
  ) async {
    SwapCandleFailure primaryFailure;
    final until = _rateLimitUntil;
    if (until != null && _clock().toUtc().isBefore(until)) {
      primaryFailure = const SwapCandleFailure(
        SwapCandleFailureKind.rateLimited,
        httpStatus: 429,
      );
    } else {
      try {
        return await _download(interval, SwapCandleSource.coinGecko);
      } catch (error) {
        primaryFailure = _classifyFailure(error);
        if (generation != _generation) throw primaryFailure;
        _logFailure(interval, primaryFailure, SwapCandleSource.coinGecko);
        if (primaryFailure.kind == SwapCandleFailureKind.rateLimited) {
          _rateLimitUntil = error is CoinGeckoBackoff
              ? error.retryAt
              : _clock().toUtc().add(failureRetryDelay);
        }
      }
    }
    try {
      // Each history has one source and quote currency. Never splice a Gate
      // USDT candle into CoinGecko's aggregate USD series.
      return await _download(interval, SwapCandleSource.gate);
    } catch (error) {
      if (generation == _generation) {
        _logFailure(interval, _classifyFailure(error), SwapCandleSource.gate);
      }
      throw primaryFailure;
    }
  }

  void _logFailure(
    SwapCandleInterval interval,
    SwapCandleFailure failure,
    SwapCandleSource source,
  ) {
    unawaited(
      appendDebugEvent(
        id: 'log_swap_candle_failure',
        message: 'Reference chart request failed',
        fields: failure.diagnosticFields(interval, source: source),
      ),
    );
  }

  Future<SwapCandleHistory> _download(
    SwapCandleInterval interval,
    SwapCandleSource source,
  ) async {
    final uri = source == SwapCandleSource.coinGecko
        ? Uri.https('api.coingecko.com', '/api/v3/coins/pirate-chain/ohlc', {
            'vs_currency': 'usd',
            'days': interval.historyDays.toString(),
          })
        : Uri.https('api.gateio.ws', '/api/v4/spot/candlesticks', {
            'currency_pair': 'ARRR_USDT',
            'interval': switch (interval) {
              SwapCandleInterval.minute30 => '30m',
              SwapCandleInterval.hour4 => '4h',
              SwapCandleInterval.day4 => '1d',
            },
            'limit': switch (interval) {
              SwapCandleInterval.minute30 => '48',
              SwapCandleInterval.hour4 => '180',
              SwapCandleInterval.day4 => '368',
            },
          });
    final body = await _fetchText(uri).timeout(const Duration(seconds: 20));
    if (body.length > 512 * 1024) {
      throw const FormatException('Reference-market history is too large.');
    }
    final response = jsonDecode(body);
    final candles = source == SwapCandleSource.coinGecko
        ? parseCoinGeckoCandles(response, interval)
        : parseGateCandles(response, interval);
    if (candles.isEmpty) {
      throw const FormatException('Reference-market history is empty.');
    }
    return SwapCandleHistory(
      candles: candles,
      fetchedAt: _clock(),
      source: source,
    );
  }
}

SwapCandleFailure _classifyFailure(Object error) {
  if (error is SwapCandleFailure) return error;
  if (error is CoinGeckoBackoff) {
    return SwapCandleFailure(
      SwapCandleFailureKind.rateLimited,
      httpStatus: error.cause == null ? null : 429,
      cause: error,
    );
  }
  final statusMatch = RegExp(
    r'HTTP request failed with status ([1-5][0-9]{2})(?:\s|:)',
  ).firstMatch(error.toString());
  final status = statusMatch == null ? null : int.parse(statusMatch.group(1)!);
  final timedOut =
      error is TimeoutException ||
      (status == null &&
          RegExp(
            r'HTTP (?:request|connection|handshake|response|body) timed out\b',
          ).hasMatch(error.toString()));
  final kind = status == 429
      ? SwapCandleFailureKind.rateLimited
      : timedOut
      ? SwapCandleFailureKind.timeout
      : error is FormatException
      ? SwapCandleFailureKind.invalidResponse
      : SwapCandleFailureKind.unavailable;
  return SwapCandleFailure(kind, httpStatus: status, cause: error);
}

final swapCandleTextFetcherProvider = Provider<SwapCandleTextFetcher>((ref) {
  return (uri) {
    Future<String> request() => FfiBridge.fetchExternalText(
      url: uri.toString(),
      accept: 'application/json',
      userAgent: 'StashiWallet',
    );
    return uri.host == 'api.coingecko.com'
        ? CoinGeckoRequestBudget.shared.fetch(request)
        : request();
  };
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

/// Warm the three bounded histories only while a permitted trading screen is
/// present. Selected requests share these futures and always get their cache.
/// No repeating background job survives navigation, locking or decoy entry.
final swapCandleWarmupProvider = Provider.autoDispose<void>((ref) {
  if (!ref.watch(swapCandleAccessProvider)) return;
  final service = ref.watch(swapCandleHistoryServiceProvider);
  final remaining = [
    SwapCandleInterval.hour4,
    SwapCandleInterval.day4,
    SwapCandleInterval.minute30,
  ].iterator;
  Timer? next;
  ref.onDispose(() => next?.cancel());
  Future<void> warmNext() async {
    if (!ref.mounted || !remaining.moveNext()) return;
    try {
      await service.fetch(remaining.current);
    } catch (_) {
      // The service records safe failure diagnostics. A prefetch failure is
      // not an unhandled UI error; the selected chart can retry explicitly.
    }
    if (ref.mounted) {
      final budgetDelay = CoinGeckoRequestBudget.shared.nextAllowedAt
          .difference(DateTime.now());
      next = Timer(
        budgetDelay > const Duration(seconds: 20)
            ? budgetDelay
            : const Duration(seconds: 20),
        () => unawaited(warmNext()),
      );
    }
  }

  next = Timer(Duration.zero, () => unawaited(warmNext()));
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
