import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/preferences_providers.dart';
import '../ffi/ffi_bridge.dart';
import '../providers/wallet_providers.dart';
import 'swap_candle_history.dart';

typedef SwapCandleTextFetcher = Future<String> Function(Uri uri);

/// Downloads public exchange history only. The supplied fetcher owns transport;
/// the production implementation uses the same Rust privacy path as prices.
class SwapCandleHistoryService {
  SwapCandleHistoryService({
    required this._fetchText,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SwapCandleTextFetcher _fetchText;
  final DateTime Function() _clock;

  Future<SwapCandleHistory> fetch(SwapCandleInterval interval) async {
    final uri = Uri.https('api.mexc.com', '/api/v3/klines', {
      'symbol': 'ARRRUSDT',
      'interval': interval.apiValue,
      'limit': '240',
    });
    final body = await _fetchText(uri).timeout(const Duration(seconds: 20));
    if (body.length > 512 * 1024) {
      throw const FormatException('Reference-market history is too large.');
    }
    return SwapCandleHistory(
      candles: parseMexcCandles(jsonDecode(body)),
      fetchedAt: _clock(),
    );
  }
}

final swapCandleHistoryServiceProvider = Provider<SwapCandleHistoryService>((
  ref,
) {
  return SwapCandleHistoryService(
    fetchText: (uri) => FfiBridge.fetchExternalText(
      url: uri.toString(),
      accept: 'application/json',
      userAgent: 'StashiWallet',
    ),
  );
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
    .family<SwapCandleHistory?, SwapCandleInterval>((ref, interval) async {
      if (!ref.watch(swapCandleAccessProvider)) return null;
      ref.watch(tunnelModeProvider);
      final service = ref.watch(swapCandleHistoryServiceProvider);
      Timer? refresh;
      ref.onDispose(() => refresh?.cancel());
      try {
        return await service.fetch(interval);
      } finally {
        if (ref.mounted) {
          refresh = Timer(const Duration(seconds: 30), ref.invalidateSelf);
        }
      }
    }, retry: (_, _) => null);
