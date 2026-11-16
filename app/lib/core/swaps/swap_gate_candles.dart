import 'dart:math' as math;

import 'swap_candle_history.dart';

/// Parses Gate's ARRR/USDT spot candles, retaining the source's traded volumes.
/// Direct intervals may include a forming final candle. Four-day bars contain
/// exactly four closed UTC days, aligned to the Unix epoch; gaps stay absent.
/// https://www.gate.com/docs/developers/apiv4/en/#market-candlesticks
List<SwapCandle> parseGateCandles(
  Object? response,
  SwapCandleInterval interval,
) {
  if (response is! List || response.length > 1000) {
    throw const FormatException('Invalid Gate candle history.');
  }
  final duration = interval == SwapCandleInterval.day4
      ? const Duration(days: 1)
      : interval.duration;
  final rows = <(SwapCandle, bool)>[];
  DateTime? previous;
  for (var index = 0; index < response.length; index++) {
    final row = response[index];
    if (row is! List ||
        row.length != 8 ||
        (row[7] != 'true' && row[7] != 'false') ||
        (row[7] == 'false' && index != response.length - 1)) {
      throw const FormatException('Invalid Gate candle row.');
    }
    final seconds = row[0] is int
        ? row[0] as int
        : row[0] is String &&
              RegExp(r'^[1-9][0-9]*$').hasMatch(row[0] as String)
        ? int.tryParse(row[0] as String)
        : null;
    if (seconds == null ||
        seconds <= 0 ||
        seconds > 8640000000000 - duration.inSeconds ||
        seconds % duration.inSeconds != 0) {
      throw const FormatException('Invalid Gate candle timestamp.');
    }
    final openTime = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    );
    if (previous != null && !openTime.isAfter(previous)) {
      throw const FormatException('Gate candles are not strictly ordered.');
    }
    rows.add((
      SwapCandle(
        openTime: openTime,
        closeTime: openTime.add(duration),
        open: _number(row[5]),
        high: _number(row[3]),
        low: _number(row[4]),
        close: _number(row[2]),
        volume: _number(row[6]),
        quoteVolume: _number(row[1]),
      ),
      row[7] == 'true',
    ));
    previous = openTime;
  }
  if (interval != SwapCandleInterval.day4) {
    return List.unmodifiable(rows.map((row) => row.$1));
  }
  final result = <SwapCandle>[];
  for (var index = 0; index + 3 < rows.length; index++) {
    final first = rows[index].$1;
    if (first.openTime.millisecondsSinceEpoch %
            interval.duration.inMilliseconds !=
        0) {
      continue;
    }
    final group = rows.sublist(index, index + 4);
    if (group.indexed.any(
      (entry) =>
          !entry.$2.$2 ||
          entry.$2.$1.openTime != first.openTime.add(Duration(days: entry.$1)),
    )) {
      continue;
    }
    result.add(
      SwapCandle(
        openTime: first.openTime,
        closeTime: group.last.$1.closeTime,
        open: first.open,
        high: group.map((row) => row.$1.high).reduce(math.max),
        low: group.map((row) => row.$1.low).reduce(math.min),
        close: group.last.$1.close,
        volume: group.fold<double>(0, (sum, row) => sum + row.$1.volume!),
        quoteVolume: group.fold<double>(
          0,
          (sum, row) => sum + row.$1.quoteVolume!,
        ),
      ),
    );
    index += 3;
  }
  return List.unmodifiable(result);
}

double _number(Object? value) {
  final number = value is num
      ? value.toDouble()
      : value is String &&
            RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)
      ? double.tryParse(value)
      : null;
  if (number == null || !number.isFinite) {
    throw const FormatException('Invalid Gate candle number.');
  }
  return number;
}
