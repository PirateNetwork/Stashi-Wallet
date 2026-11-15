/// Public reference-market data for drawing charts. These floating-point
/// values never participate in order planning, fees or transaction amounts.
class SwapCandle {
  factory SwapCandle({
    required DateTime openTime,
    DateTime? closeTime,
    required double open,
    required double high,
    required double low,
    required double close,
    double? volume,
    double? quoteVolume,
  }) {
    final prices = [open, high, low, close];
    if (prices.any((value) => !value.isFinite || value <= 0) ||
        low > high ||
        open < low ||
        open > high ||
        close < low ||
        close > high ||
        (volume != null && (!volume.isFinite || volume < 0)) ||
        (quoteVolume != null && (!quoteVolume.isFinite || quoteVolume < 0)) ||
        (closeTime != null && !closeTime.isAfter(openTime))) {
      throw const FormatException('Invalid reference-market candle.');
    }
    return SwapCandle._(
      openTime: openTime.toUtc(),
      closeTime: closeTime?.toUtc(),
      open: open,
      high: high,
      low: low,
      close: close,
      volume: volume,
      quoteVolume: quoteVolume,
    );
  }

  const SwapCandle._({
    required this.openTime,
    required this.closeTime,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
    required this.quoteVolume,
  });

  final DateTime openTime;
  final DateTime? closeTime;
  final double open;
  final double high;
  final double low;
  final double close;

  /// Traded base-asset volume, when supplied by the source. Absence is not zero.
  final double? volume;

  /// Traded quote-asset volume, when supplied by the source.
  final double? quoteVolume;
}

enum SwapCandleInterval {
  minute1('1m', '1m', Duration(minutes: 1)),
  minute5('5m', '5m', Duration(minutes: 5)),
  minute15('15m', '15m', Duration(minutes: 15)),
  minute30('30m', '30m', Duration(minutes: 30)),
  hour1('1H', '60m', Duration(hours: 1)),
  hour4('4H', '4h', Duration(hours: 4)),
  day1('1D', '1d', Duration(days: 1));

  const SwapCandleInterval(this.label, this.apiValue, this.duration);

  final String label;
  final String apiValue;
  final Duration duration;
}

class SwapCandleHistory {
  SwapCandleHistory({
    required Iterable<SwapCandle> candles,
    required DateTime fetchedAt,
  }) : candles = List.unmodifiable(candles),
       fetchedAt = fetchedAt.toUtc();

  final List<SwapCandle> candles;
  final DateTime fetchedAt;

  String get sourceLabel => 'MEXC';
  String get pairLabel => 'ARRR/USDT';
}

/// Parses MEXC's documented eight-field kline rows without deriving trades
/// from quotes, filling missing periods or replacing a malformed candle.
List<SwapCandle> parseMexcCandles(Object? response) {
  if (response is! List || response.length > 500) {
    throw const FormatException('Invalid reference-market history.');
  }
  final candles = <SwapCandle>[];
  DateTime? previousOpen;
  DateTime? previousClose;
  for (final row in response) {
    if (row is! List || row.length < 8) {
      throw const FormatException('Invalid reference-market candle row.');
    }
    final openTime = _timestamp(row[0]);
    final closeTime = _timestamp(row[6]);
    if ((previousOpen != null && !openTime.isAfter(previousOpen)) ||
        (previousClose != null && openTime.isBefore(previousClose))) {
      throw const FormatException('Reference-market candles overlap.');
    }
    final candle = SwapCandle(
      openTime: openTime,
      closeTime: closeTime,
      open: _number(row[1]),
      high: _number(row[2]),
      low: _number(row[3]),
      close: _number(row[4]),
      volume: _number(row[5]),
      quoteVolume: _number(row[7]),
    );
    candles.add(candle);
    previousOpen = candle.openTime;
    previousClose = candle.closeTime;
  }
  return List.unmodifiable(candles);
}

DateTime _timestamp(Object? value) {
  if (value is! int || value <= 0 || value > 8640000000000000) {
    throw const FormatException('Invalid reference-market timestamp.');
  }
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

double _number(Object? value) {
  final number = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value)
      : null;
  if (number == null || !number.isFinite) {
    throw const FormatException('Invalid reference-market value.');
  }
  return number;
}
