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
    bool? isClosed,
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
      isClosed: isClosed,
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
    required this.isClosed,
    required this.volume,
    required this.quoteVolume,
  });

  final DateTime openTime;
  final DateTime? closeTime;
  final double open;
  final double high;
  final double low;
  final double close;

  /// Whether the source explicitly reports this period complete. A source
  /// without a completion flag leaves this unknown; a scheduled close time
  /// alone does not establish that the period has finished.
  final bool? isClosed;

  /// Traded base-asset volume, when supplied by the source. Absence is not zero.
  final double? volume;

  /// Traded quote-asset volume, when supplied by the source.
  final double? quoteVolume;
}

enum SwapCandleInterval {
  minute30('30m', 1, Duration(minutes: 30)),
  hour4('4H', 30, Duration(hours: 4)),
  day4('4D', 365, Duration(days: 4));

  const SwapCandleInterval(this.label, this.historyDays, this.duration);

  final String label;

  /// CoinGecko's public OHLC endpoint selects candle duration from lookback.
  final int historyDays;
  final Duration duration;
}

enum SwapCandleFailureKind {
  rateLimited,
  timeout,
  invalidResponse,
  unavailable,
}

enum SwapCandleSource {
  coinGecko('CoinGecko', 'ARRR/USD'),
  gate('Gate', 'ARRR/USDT');

  const SwapCandleSource(this.label, this.pairLabel);

  final String label;
  final String pairLabel;
}

/// Safe failure metadata for presentation. The original local cause must not
/// be included in diagnostics, serialized data or user-facing text.
class SwapCandleFailure implements Exception {
  const SwapCandleFailure(this.kind, {this.httpStatus, this.cause});

  final SwapCandleFailureKind kind;
  final int? httpStatus;
  final Object? cause;

  Map<String, Object?> diagnosticFields(
    SwapCandleInterval interval, {
    SwapCandleSource source = SwapCandleSource.coinGecko,
  }) => {
    'source': source.name,
    'interval': interval.label,
    'phase': kind == SwapCandleFailureKind.invalidResponse
        ? 'response'
        : 'request',
    'category': kind.name,
    'http_status': ?httpStatus,
  };

  @override
  String toString() => 'Reference-market history failed (${kind.name}).';
}

class SwapCandleHistory {
  SwapCandleHistory({
    required Iterable<SwapCandle> candles,
    required DateTime fetchedAt,
    this.source = SwapCandleSource.coinGecko,
    this.refreshFailure,
  }) : candles = List.unmodifiable(candles),
       fetchedAt = fetchedAt.toUtc();

  final List<SwapCandle> candles;
  final DateTime fetchedAt;
  final SwapCandleSource source;
  final SwapCandleFailure? refreshFailure;

  String get sourceLabel => source.label;
  String get pairLabel => source.pairLabel;
}

/// CoinGecko timestamps mark candle close, not open. The public OHLC endpoint
/// supplies no per-candle volume. Keep it absent and preserve missing periods.
/// https://docs.coingecko.com/demo/reference/coins-id-ohlc
List<SwapCandle> parseCoinGeckoCandles(
  Object? response,
  SwapCandleInterval interval,
) {
  if (response is! List || response.length > 500) {
    throw const FormatException('Invalid reference-market history.');
  }
  final candles = <SwapCandle>[];
  DateTime? previousOpen;
  DateTime? previousClose;
  for (final row in response) {
    if (row is! List || row.length != 5) {
      throw const FormatException('Invalid reference-market candle row.');
    }
    final closeTime = _timestamp(row[0]);
    final openTime = closeTime.subtract(interval.duration);
    if (openTime.millisecondsSinceEpoch < 0) {
      throw const FormatException('Invalid reference-market timestamp.');
    }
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
  final number = value is num ? value.toDouble() : null;
  if (number == null || !number.isFinite) {
    throw const FormatException('Invalid reference-market value.');
  }
  return number;
}
