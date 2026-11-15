import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';

List<Object> _row(int closeTime) => [closeTime, 0.1397, 0.1477, 0.1134, 0.1475];

void main() {
  const end = 1794528000000;
  const interval = SwapCandleInterval.hour4;

  test('preserves OHLC and derives UTC open from the source close time', () {
    final candle = parseCoinGeckoCandles([_row(end)], interval).single;
    expect(candle.openTime, DateTime.utc(2026, 11, 12, 20));
    expect(candle.closeTime, DateTime.utc(2026, 11, 13));
    expect(candle.open, 0.1397);
    expect(candle.high, 0.1477);
    expect(candle.low, 0.1134);
    expect(candle.close, 0.1475);
    expect(candle.volume, isNull);
    expect(candle.quoteVolume, isNull);
  });

  test('missing periods stay missing rather than acquiring invented bars', () {
    final later = end + const Duration(days: 3).inMilliseconds;
    final candles = parseCoinGeckoCandles([_row(end), _row(later)], interval);
    expect(candles, hasLength(2));
    expect(candles.last.closeTime?.millisecondsSinceEpoch, later);
    expect(candles.clear, throwsUnsupportedError);
    expect(parseCoinGeckoCandles([], interval), isEmpty);
  });

  test('rejects duplicates, reversed history and overlapping source bars', () {
    for (final rows in [
      [_row(end), _row(end)],
      [_row(end + interval.duration.inMilliseconds), _row(end)],
      [_row(end), _row(end + const Duration(hours: 2).inMilliseconds)],
    ]) {
      expect(
        () => parseCoinGeckoCandles(rows, interval),
        throwsFormatException,
      );
    }
  });

  test('cannot mistake a malformed response or API error for no data', () {
    for (final response in <Object>[
      {
        'status': {'error_code': 429},
      },
      List.generate(501, (_) => _row(end)),
      [<Object>[]],
      ['unexpected'],
      [null],
      [
        [..._row(end), 100],
      ],
    ]) {
      expect(
        () => parseCoinGeckoCandles(response, interval),
        throwsFormatException,
      );
    }
  });

  test('rejects nonfinite prices, invalid OHLC and invalid timestamps', () {
    for (final (index, value) in <(int, Object)>[
      (0, -1),
      (0, 1),
      (0, '1794528000000'),
      (1, 0),
      (1, 'NaN'),
      (2, double.infinity),
      (2, 0.14),
      (3, 0.15),
      (4, -0.1),
      (4, 0.2),
    ]) {
      final row = _row(end)..[index] = value;
      expect(
        () => parseCoinGeckoCandles([row], interval),
        throwsFormatException,
        reason: 'Field $index must reject $value.',
      );
    }
  });

  test(
    'does not silently omit a malformed candle from otherwise valid data',
    () {
      final bad = _row(end + interval.duration.inMilliseconds)..[2] = 0;
      expect(
        () => parseCoinGeckoCandles([_row(end), bad], interval),
        throwsFormatException,
      );
    },
  );

  test('absent volume, zero volume and dojis have distinct valid meanings', () {
    final row = _row(end)..[4] = 0.1397;
    final candle = parseCoinGeckoCandles([row], interval).single;
    expect(candle.open, candle.close);
    expect(candle.volume, isNull);
    final zeroVolume = SwapCandle(
      openTime: candle.openTime,
      open: candle.open,
      high: candle.high,
      low: candle.low,
      close: candle.close,
      volume: 0,
    );
    expect(zeroVolume.volume, 0);
  });

  test('requests only the explicit public aggregate symbol and supported lookbacks', () async {
    final requested = <Uri>[];
    final fetchedAt = DateTime.utc(2026, 11, 15, 14, 5);
    final service = SwapCandleHistoryService(
      fetchText: (uri) async {
        requested.add(uri);
        return jsonEncode([_row(end)]);
      },
      clock: () => fetchedAt,
    );
    for (final interval in SwapCandleInterval.values) {
      final result = await service.fetch(interval);
      expect(requested.last.scheme, 'https');
      expect(requested.last.host, 'api.coingecko.com');
      expect(requested.last.path, '/api/v3/coins/pirate-chain/ohlc');
      expect(requested.last.queryParameters, {
        'vs_currency': 'usd',
        'days': interval.historyDays.toString(),
      });
      expect(result.fetchedAt, fetchedAt);
      expect(result.sourceLabel, 'CoinGecko');
      expect(result.pairLabel, 'ARRR/USD');
      expect(result.candles, hasLength(1));
    }
    expect(requested, hasLength(3));
  });

  test('caches loaded intervals and shares concurrent requests', () async {
    var requests = 0;
    final response = Completer<String>();
    var now = DateTime.utc(2026, 11, 15);
    final service = SwapCandleHistoryService(
      fetchText: (_) {
        requests += 1;
        return response.future;
      },
      clock: () => now,
    );
    final first = service.fetch(interval);
    final concurrent = service.fetch(interval);
    expect(requests, 1);
    response.complete(jsonEncode([_row(end)]));
    final result = await first;
    expect(await concurrent, same(result));
    expect(await service.fetch(interval), same(result));
    expect(service.cached(interval), same(result));
    now = now.add(SwapCandleHistoryService.cacheLifetime);
    expect(service.cached(interval), isNull);
    expect(await service.fetch(interval), isNot(same(result)));
    expect(requests, 2);
    service.invalidate(interval);
    await service.fetch(interval);
    expect(requests, 3);
  });

  test(
    'clearing the session prevents an old response from refilling its cache',
    () async {
      final response = Completer<String>();
      final service = SwapCandleHistoryService(
        fetchText: (_) => response.future,
      );
      final pending = service.fetch(interval);
      service.clear();
      response.complete(jsonEncode([_row(end)]));
      await pending;
      expect(service.cached(interval), isNull);
    },
  );

  test(
    'a failed download is not cached and does not invent an empty chart',
    () async {
      var requests = 0;
      final service = SwapCandleHistoryService(
        fetchText: (_) async => ++requests == 1
            ? '{"status":{"error_code":429}}'
            : jsonEncode([_row(end)]),
      );
      await expectLater(service.fetch(interval), throwsFormatException);
      expect(service.cached(interval), isNull);
      expect((await service.fetch(interval)).candles, hasLength(1));
      expect(requests, 2);
    },
  );
}
