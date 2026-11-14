import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';

List<Object> _row(int openTime) => [
  openTime,
  '0.1397',
  '0.1477',
  '0.1134',
  '0.1475',
  '496310.79',
  openTime + const Duration(days: 1).inMilliseconds,
  '65689.9903',
];

void main() {
  const start = 1794528000000;

  test('preserves real OHLC, both volumes and UTC source timestamps', () {
    final candle = parseMexcCandles([_row(start)]).single;
    expect(candle.openTime, DateTime.utc(2026, 11, 13));
    expect(candle.closeTime, DateTime.utc(2026, 11, 14));
    expect(candle.open, 0.1397);
    expect(candle.high, 0.1477);
    expect(candle.low, 0.1134);
    expect(candle.close, 0.1475);
    expect(candle.volume, 496310.79);
    expect(candle.quoteVolume, 65689.9903);
  });

  test('missing periods stay missing rather than acquiring invented bars', () {
    final later = start + const Duration(days: 3).inMilliseconds;
    final candles = parseMexcCandles([_row(start), _row(later)]);
    expect(candles, hasLength(2));
    expect(candles.last.openTime.millisecondsSinceEpoch, later);
    expect(candles.clear, throwsUnsupportedError);
    expect(parseMexcCandles([]), isEmpty);
  });

  test('rejects duplicates, reversed history and overlapping source bars', () {
    for (final rows in [
      [_row(start), _row(start)],
      [_row(start + const Duration(days: 1).inMilliseconds), _row(start)],
      [_row(start), _row(start + const Duration(hours: 12).inMilliseconds)],
    ]) {
      expect(() => parseMexcCandles(rows), throwsFormatException);
    }
  });

  test(
    'rejects malformed shapes and cannot mistake an API error for no data',
    () {
      for (final response in <Object>[
        {'code': 429, 'msg': 'Too many requests'},
        List.generate(501, (_) => _row(start)),
        [<Object>[]],
        ['unexpected'],
        [null],
      ]) {
        expect(() => parseMexcCandles(response), throwsFormatException);
      }
    },
  );

  test('rejects nonfinite prices, invalid OHLC and negative volume', () {
    for (final (index, value) in <(int, Object)>[
      (0, -1),
      (0, '1794528000000'),
      (1, 0),
      (1, 'NaN'),
      (2, 'Infinity'),
      (2, '0.14'),
      (3, '0.15'),
      (4, '-0.1'),
      (4, '0.2'),
      (5, '-1'),
      (5, double.infinity),
      (6, start),
      (7, '-1'),
    ]) {
      final row = _row(start)..[index] = value;
      expect(
        () => parseMexcCandles([row]),
        throwsFormatException,
        reason: 'Field $index must reject $value.',
      );
    }
  });

  test(
    'does not silently omit a malformed candle from otherwise valid data',
    () {
      final bad = _row(start + const Duration(days: 1).inMilliseconds)
        ..[2] = '0';
      expect(() => parseMexcCandles([_row(start), bad]), throwsFormatException);
    },
  );

  test('zero trade volume and dojis are valid', () {
    final row = _row(start)
      ..[4] = '0.1397'
      ..[5] = '0'
      ..[7] = '0';
    final candle = parseMexcCandles([row]).single;
    expect(candle.open, candle.close);
    expect(candle.volume, 0);
    expect(candle.quoteVolume, 0);
  });

  test(
    'service requests only the explicit public reference symbol and interval',
    () async {
      final requested = <Uri>[];
      final fetchedAt = DateTime.utc(2026, 11, 15, 14, 5);
      final service = SwapCandleHistoryService(
        fetchText: (uri) async {
          requested.add(uri);
          return jsonEncode([_row(start)]);
        },
        clock: () => fetchedAt,
      );
      final result = await service.fetch(SwapCandleInterval.hour1);
      expect(requested.single.scheme, 'https');
      expect(requested.single.host, 'api.mexc.com');
      expect(requested.single.path, '/api/v3/klines');
      expect(requested.single.queryParameters, {
        'symbol': 'ARRRUSDT',
        'interval': '60m',
        'limit': '240',
      });
      expect(result.fetchedAt, fetchedAt);
      expect(result.sourceLabel, 'MEXC');
      expect(result.pairLabel, 'ARRR/USDT');
      expect(result.candles, hasLength(1));
    },
  );

  test(
    'service preserves failure instead of returning an invented empty chart',
    () async {
      final service = SwapCandleHistoryService(
        fetchText: (_) async => '{"code":429,"msg":"rate limited"}',
      );
      await expectLater(
        service.fetch(SwapCandleInterval.day1),
        throwsFormatException,
      );
    },
  );
}
