/// A rejected or rate-limited request can be tried again at [retryAt].
/// The original local cause is retained for inspection, never for display.
class CoinGeckoBackoff implements Exception {
  const CoinGeckoBackoff({required this.retryAt, this.cause});

  final DateTime retryAt;
  final Object? cause;

  @override
  String toString() => 'CoinGecko request deferred until its retry window.';
}

/// One budget for the keyless CoinGecko host, shared by spot prices and charts.
/// This only admits requests; callers own transport, caching and retry timers.
class CoinGeckoRequestBudget {
  CoinGeckoRequestBudget({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final shared = CoinGeckoRequestBudget();
  static const _window = Duration(minutes: 1);
  static const _maximumStarts = 4;
  static const _backoffSeconds = [60, 120, 240, 300];

  final DateTime Function() _clock;
  final _starts = <DateTime>[];
  DateTime? _cooldownUntil;
  int _rateLimitCount = 0;
  int _requestSequence = 0;
  int _lastRateLimitedRequest = 0;

  DateTime get nextAllowedAt {
    final now = _clock().toUtc();
    _starts.removeWhere((start) => !start.isAfter(now.subtract(_window)));
    var next = now;
    if (_starts.length >= _maximumStarts) next = _starts.first.add(_window);
    if (_cooldownUntil case final until? when until.isAfter(next)) next = until;
    return next;
  }

  Future<String> fetch(Future<String> Function() request) async {
    final next = nextAllowedAt;
    final now = _clock().toUtc();
    if (now.isBefore(next)) throw CoinGeckoBackoff(retryAt: next);
    _starts.add(now);
    final sequence = ++_requestSequence;
    try {
      final response = await request();
      // A late success from before a 429 cannot clear the newer backoff state.
      if (sequence > _lastRateLimitedRequest) _rateLimitCount = 0;
      return response;
    } catch (error) {
      if (!RegExp(r'(?:^|: )HTTP request failed with status 429(?:\s|:)')
          .hasMatch(error.toString())) {
        rethrow;
      }
      final delay = _backoffSeconds[_rateLimitCount.clamp(0, 3)];
      _rateLimitCount += 1;
      if (sequence > _lastRateLimitedRequest) {
        _lastRateLimitedRequest = sequence;
      }
      final retryAt = _clock().toUtc().add(Duration(seconds: delay));
      if (_cooldownUntil == null || retryAt.isAfter(_cooldownUntil!)) {
        _cooldownUntil = retryAt;
      }
      throw CoinGeckoBackoff(retryAt: _cooldownUntil!, cause: error);
    }
  }
}
