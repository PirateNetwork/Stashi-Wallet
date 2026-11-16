import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_gate_candles.dart';

List<Object> _row(int seconds, {bool closed = true}) => [
  seconds.toString(),
  '20.5',
  '0.15',
  '0.16',
  '0.13',
  '0.14',
  '100.5',
  if (closed) 'true' else 'false',
];

void main() {
  const daySeconds = 86400;
  const aligned = 1794700800; // A UTC four-day boundary from the public feed.

  test('Gate open timestamps and both traded volumes retain their units', () {
    for (final interval in [
      SwapCandleInterval.minute30,
      SwapCandleInterval.hour4,
    ]) {
      final candles = parseGateCandles([
        _row(aligned),
        _row(aligned + interval.duration.inSeconds, closed: false),
      ], interval);
      expect(candles, hasLength(2));
      final first = candles.first;
      expect(first.openTime, DateTime.utc(2026, 11, 15));
      expect(first.closeTime, first.openTime.add(interval.duration));
      expect(first.isClosed, isTrue);
      expect(first.open, .14);
      expect(first.high, .16);
      expect(first.low, .13);
      expect(first.close, .15);
      expect(first.volume, 100.5);
      expect(first.quoteVolume, 20.5);
      expect(candles.last.openTime, first.closeTime);
      expect(candles.last.isClosed, isFalse);
      expect(candles.clear, throwsUnsupportedError);
    }
  });

  test('four UTC daily candles aggregate OHLC and actual volumes in order', () {
    final rows = [
      for (var day = 0; day < 4; day++) _row(aligned + day * daySeconds),
    ];
    rows[0][5] = '0.131';
    rows[1][3] = '0.19';
    rows[2][4] = '0.1';
    rows[3][2] = '0.159';
    for (var day = 0; day < 4; day++) {
      rows[day][1] = '${day + 1}';
      rows[day][6] = '${day + 10}';
    }
    final candle = parseGateCandles(rows, SwapCandleInterval.day4).single;
    expect(candle.openTime, DateTime.utc(2026, 11, 15));
    expect(candle.closeTime, DateTime.utc(2026, 11, 19));
    expect(candle.isClosed, isTrue);
    expect(candle.open, .131);
    expect(candle.high, .19);
    expect(candle.low, .1);
    expect(candle.close, .159);
    expect(candle.volume, 46);
    expect(candle.quoteVolume, 10);
  });

  test('partial edges, missing days and forming daily bars cannot invent four-day coverage', () {
    final candles = parseGateCandles([
      _row(aligned - daySeconds),
      for (var day = 0; day < 12; day++)
        if (day != 5) _row(aligned + day * daySeconds, closed: day != 11),
    ], SwapCandleInterval.day4);
    expect(candles, hasLength(1));
    expect(candles.single.openTime.millisecondsSinceEpoch ~/ 1000, aligned);
    expect(parseGateCandles([_row(aligned)], SwapCandleInterval.day4), isEmpty);
  });

  test(
    'missing direct candles remain absent and zero volumes remain valid',
    () {
      final candles = parseGateCandles([
        _row(aligned)
          ..[1] = '0.0'
          ..[6] = '0',
        _row(aligned + 3 * 1800),
      ], SwapCandleInterval.minute30);
      expect(candles, hasLength(2));
      expect(candles.first.volume, 0);
      expect(candles.first.quoteVolume, 0);
      expect(
        candles.last.openTime.difference(candles.first.openTime),
        const Duration(minutes: 90),
      );
    },
  );

  test('every row is validated, including incomplete daily edges', () {
    final bad = _row(aligned - daySeconds)..[3] = '0';
    expect(
      () => parseGateCandles([
        bad,
        for (var day = 0; day < 4; day++) _row(aligned + day * daySeconds),
      ], SwapCandleInterval.day4),
      throwsFormatException,
    );
  });

  test(
    'rejects malformed shape, API objects, duplicate and reversed history',
    () {
      for (final response in <Object?>[
        null,
        {'label': 'RATE_LIMIT_EXCEEDED'},
        List.generate(1001, (_) => _row(aligned)),
        [<Object>[]],
        [
          [..._row(aligned), 'unexpected'],
        ],
        [_row(aligned), _row(aligned)],
        [_row(aligned + 1800), _row(aligned)],
        [_row(aligned, closed: false), _row(aligned + 1800)],
      ]) {
        expect(
          () => parseGateCandles(response, SwapCandleInterval.minute30),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'rejects invalid prices, volumes, closure flags and timestamp encodings',
    () {
      for (final (field, value) in <(int, Object)>[
        (0, -1),
        (0, 1),
        (0, '1.5'),
        (0, '01794700800'),
        (0, 1794700800.0),
        (0, '8640000000000'),
        (0, '999999999999999999999999'),
        (1, '-1'),
        (1, double.infinity),
        (2, '0'),
        (2, '0.2'),
        (3, '0.14'),
        (4, '0.15'),
        (5, 'NaN'),
        (5, ' 0.14'),
        (5, '0.14 '),
        (5, '1e-1'),
        (6, -1),
        (6, 'Infinity'),
        (7, true),
        (7, 'True'),
      ]) {
        expect(
          () => parseGateCandles([
            _row(aligned)..[field] = value,
          ], SwapCandleInterval.minute30),
          throwsFormatException,
          reason: 'Reject field $field: $value',
        );
      }
    },
  );

  test(
    'older and newer aligned timestamps parse without local-time shifts',
    () {
      for (final seconds in [daySeconds, aligned, aligned + 366 * daySeconds]) {
        final candle = parseGateCandles([
          _row(seconds),
        ], SwapCandleInterval.hour4).single;
        expect(candle.openTime.isUtc, isTrue);
        expect(candle.openTime.millisecondsSinceEpoch, seconds * 1000);
      }
    },
  );
}
