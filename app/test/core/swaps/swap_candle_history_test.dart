import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';

List<Object> _row(int closeTime) => [closeTime, 0.1397, 0.1477, 0.1134, 0.1475];

SwapCandleHistoryService _coinGeckoService({
  required SwapCandleTextFetcher fetchText,
  DateTime Function()? clock,
}) => SwapCandleHistoryService(
  fetchText: (uri) => uri.host == 'api.coingecko.com'
      ? fetchText(uri)
      : Future.error(
          StateError('Fallback unavailable in primary-source fixture'),
        ),
  clock: clock,
);

String _gateBody(SwapCandleInterval interval) {
  const start = 1794528000;
  final first = interval == SwapCandleInterval.day4
      ? start ~/
            const Duration(days: 4).inSeconds *
            const Duration(days: 4).inSeconds
      : start;
  return jsonEncode([
    for (
      var index = 0;
      index < (interval == SwapCandleInterval.day4 ? 4 : 1);
      index++
    )
      [
        '${first + index * const Duration(days: 1).inSeconds}',
        '17.5',
        '0.175',
        '0.18',
        '0.16',
        '0.17',
        '100',
        'true',
      ],
  ]);
}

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
    final service = _coinGeckoService(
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
    final service = _coinGeckoService(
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
      final service = _coinGeckoService(fetchText: (_) => response.future);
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
      final service = _coinGeckoService(
        fetchText: (_) async => ++requests == 1
            ? '{"status":{"error_code":429}}'
            : jsonEncode([_row(end)]),
      );
      await expectLater(
        service.fetch(interval),
        throwsA(
          isA<SwapCandleFailure>().having(
            (failure) => failure.kind,
            'kind',
            SwapCandleFailureKind.invalidResponse,
          ),
        ),
      );
      expect(service.cached(interval), isNull);
      expect((await service.fetch(interval)).candles, hasLength(1));
      expect(requests, 2);
    },
  );
  test(
    'source failures have safe categories without exporting their cause',
    () async {
      for (final (cause, kind, status)
          in <(Object, SwapCandleFailureKind, int?)>[
            (
              TimeoutException('private-response-marker'),
              SwapCandleFailureKind.timeout,
              null,
            ),
            (
              StateError('External fetch failed: HTTP request timed out'),
              SwapCandleFailureKind.timeout,
              null,
            ),
            (
              const FormatException('private-response-marker'),
              SwapCandleFailureKind.invalidResponse,
              null,
            ),
            (
              StateError(
                'External fetch failed: HTTP request failed with status 429 Too Many Requests: private-response-marker',
              ),
              SwapCandleFailureKind.rateLimited,
              429,
            ),
            (
              StateError(
                'External fetch failed: HTTP request failed with status 503 Service Unavailable: HTTP request timed out',
              ),
              SwapCandleFailureKind.unavailable,
              503,
            ),
            (
              StateError('429 private-response-marker'),
              SwapCandleFailureKind.unavailable,
              null,
            ),
          ]) {
        final service = _coinGeckoService(
          fetchText: (_) => Future.error(cause),
        );
        try {
          await service.fetch(interval);
          fail('A failed first request cannot become an empty chart.');
        } on SwapCandleFailure catch (failure) {
          expect(failure.kind, kind);
          expect(failure.httpStatus, status);
          expect(failure.cause, same(cause));
          expect(failure.diagnosticFields(interval), {
            'source': 'coinGecko',
            'interval': '4H',
            'phase': kind == SwapCandleFailureKind.invalidResponse
                ? 'response'
                : 'request',
            'category': kind.name,
            'http_status': ?status,
          });
          expect(
            jsonEncode(failure.diagnosticFields(interval)),
            isNot(contains('private-response-marker')),
          );
          expect(
            failure.toString(),
            isNot(contains('private-response-marker')),
          );
        }
      }
    },
  );

  test(
    'failed refresh retains validated candles and their original timestamp',
    () async {
      var requests = 0;
      var now = DateTime.utc(2026, 11, 16);
      final service = _coinGeckoService(
        fetchText: (_) async {
          requests++;
          if (requests == 2) throw TimeoutException('request');
          return jsonEncode([_row(end)]);
        },
        clock: () => now,
      );
      final original = await service.fetch(interval);
      now = now.add(const Duration(minutes: 2));
      service.invalidate(interval);
      final retained = await service.fetch(interval);
      expect(retained.candles, original.candles);
      expect(retained.fetchedAt, original.fetchedAt);
      expect(retained.refreshFailure?.kind, SwapCandleFailureKind.timeout);
      expect(service.cached(interval), same(retained));
      expect(
        service.refreshDelay(interval),
        SwapCandleHistoryService.failureRetryDelay,
      );
      now = now.add(SwapCandleHistoryService.failureRetryDelay);
      expect(service.cached(interval), isNull);
      final recovered = await service.fetch(interval);
      expect(recovered.fetchedAt, now);
      expect(recovered.refreshFailure, isNull);
      expect(requests, 3);
    },
  );

  test(
    'rate limiting pauses all intervals without extending on manual retry',
    () async {
      var requests = 0;
      var now = DateTime.utc(2026, 11, 16);
      final service = _coinGeckoService(
        fetchText: (_) async {
          requests++;
          if (requests == 2) {
            throw StateError(
              'External fetch failed: HTTP request failed with status 429 Too Many Requests',
            );
          }
          return jsonEncode([_row(end)]);
        },
        clock: () => now,
      );
      final original = await service.fetch(interval);
      service.invalidate(interval);
      final limited = await service.fetch(interval);
      expect(limited.refreshFailure?.kind, SwapCandleFailureKind.rateLimited);
      expect(limited.fetchedAt, original.fetchedAt);
      for (final other in [
        SwapCandleInterval.minute30,
        SwapCandleInterval.day4,
      ]) {
        await expectLater(
          service.fetch(other),
          throwsA(
            isA<SwapCandleFailure>().having(
              (failure) => failure.kind,
              'kind',
              SwapCandleFailureKind.rateLimited,
            ),
          ),
        );
      }
      now = now.add(const Duration(seconds: 50));
      service.invalidate(interval);
      expect((await service.fetch(interval)).fetchedAt, original.fetchedAt);
      expect(service.refreshDelay(interval), const Duration(seconds: 10));
      expect(requests, 2);
      now = now.add(const Duration(seconds: 10));
      expect(
        (await service.fetch(SwapCandleInterval.minute30)).refreshFailure,
        isNull,
      );
      expect(requests, 3);
    },
  );

  test(
    'ending a session clears retained history and source cooldown',
    () async {
      var requests = 0;
      final service = _coinGeckoService(
        fetchText: (_) async {
          requests++;
          if (requests == 1) {
            throw StateError(
              'HTTP request failed with status 429 Too Many Requests',
            );
          }
          return jsonEncode([_row(end)]);
        },
      );
      await expectLater(
        service.fetch(interval),
        throwsA(isA<SwapCandleFailure>()),
      );
      service.clear();
      expect((await service.fetch(interval)).refreshFailure, isNull);
      expect(requests, 2);
    },
  );

  test(
    'an expired rate limit does not turn later failures into immediate retries',
    () async {
      var now = DateTime.utc(2026, 11, 16);
      var requests = 0;
      final service = _coinGeckoService(
        fetchText: (_) async {
          requests++;
          throw StateError(
            requests == 1
                ? 'HTTP request failed with status 429: limited'
                : 'HTTP request failed with status 503: unavailable',
          );
        },
        clock: () => now,
      );
      await expectLater(
        service.fetch(interval),
        throwsA(isA<SwapCandleFailure>()),
      );
      now = now.add(const Duration(seconds: 61));
      await expectLater(
        service.fetch(interval),
        throwsA(
          isA<SwapCandleFailure>().having(
            (failure) => failure.kind,
            'kind',
            SwapCandleFailureKind.unavailable,
          ),
        ),
      );
      expect(
        service.refreshDelay(interval),
        SwapCandleHistoryService.failureRetryDelay,
      );
      expect(requests, 2);
    },
  );

  test(
    'rate-limited aggregate history falls back to a complete Gate series',
    () async {
      final requested = <Uri>[];
      final now = DateTime.utc(2026, 11, 16);
      final service = SwapCandleHistoryService(
        fetchText: (uri) async {
          requested.add(uri);
          if (uri.host == 'api.coingecko.com') {
            throw StateError(
              'HTTP request failed with status 429 Too Many Requests',
            );
          }
          return _gateBody(interval);
        },
        clock: () => now,
      );
      final history = await service.fetch(interval);
      expect(requested.map((uri) => uri.host), [
        'api.coingecko.com',
        'api.gateio.ws',
      ]);
      expect(requested.last.queryParameters, {
        'currency_pair': 'ARRR_USDT',
        'interval': '4h',
        'limit': '180',
      });
      expect(history.source, SwapCandleSource.gate);
      expect(history.sourceLabel, 'Gate');
      expect(history.pairLabel, 'ARRR/USDT');
      expect(history.candles.single.close, .175);
      expect(history.candles.single.volume, 100);
      expect(history.candles.single.quoteVolume, 17.5);
      expect(history.refreshFailure, isNull);
      expect(history.fetchedAt, now);
    },
  );

  test(
    'fallback replaces the whole source without stitching USD and USDT',
    () async {
      var now = DateTime.utc(2026, 11, 16);
      var primaryFails = false;
      final service = SwapCandleHistoryService(
        fetchText: (uri) async {
          if (uri.host == 'api.coingecko.com') {
            if (primaryFails) {
              throw StateError(
                'HTTP request failed with status 503: unavailable',
              );
            }
            return jsonEncode([
              _row(end),
              _row(end + interval.duration.inMilliseconds),
            ]);
          }
          return _gateBody(interval);
        },
        clock: () => now,
      );
      final original = await service.fetch(interval);
      expect(original.source, SwapCandleSource.coinGecko);
      expect(original.candles, hasLength(2));
      primaryFails = true;
      now = now.add(const Duration(minutes: 1));
      service.invalidate(interval);
      final fallback = await service.fetch(interval);
      expect(fallback.source, SwapCandleSource.gate);
      expect(fallback.candles, hasLength(1));
      expect(fallback.candles.single.close, .175);
      expect(fallback.fetchedAt, now);
      expect(fallback.fetchedAt, isNot(original.fetchedAt));
      expect(fallback.candles.any(original.candles.contains), isFalse);
    },
  );

  test(
    'both sources failing retain original source, prices and observation time',
    () async {
      var now = DateTime.utc(2026, 11, 16);
      var allFail = false;
      final primaryFailure = StateError(
        'HTTP request failed with status 429: limited',
      );
      final service = SwapCandleHistoryService(
        fetchText: (uri) async {
          if (uri.host == 'api.coingecko.com') {
            if (allFail) throw primaryFailure;
            return jsonEncode([_row(end)]);
          }
          throw const FormatException('Malformed secondary response');
        },
        clock: () => now,
      );
      final original = await service.fetch(interval);
      now = now.add(const Duration(minutes: 2));
      allFail = true;
      service.invalidate(interval);
      final retained = await service.fetch(interval);
      expect(retained.source, original.source);
      expect(retained.candles, original.candles);
      expect(retained.fetchedAt, original.fetchedAt);
      expect(retained.refreshFailure?.kind, SwapCandleFailureKind.rateLimited);
      expect(retained.refreshFailure?.cause, same(primaryFailure));
    },
  );

  test(
    'shared primary cooldown routes other intervals straight to Gate',
    () async {
      final requested = <Uri>[];
      final service = SwapCandleHistoryService(
        fetchText: (uri) async {
          requested.add(uri);
          if (uri.host == 'api.coingecko.com') {
            throw StateError('HTTP request failed with status 429: limited');
          }
          return _gateBody(
            uri.queryParameters['interval'] == '30m'
                ? SwapCandleInterval.minute30
                : uri.queryParameters['interval'] == '1d'
                ? SwapCandleInterval.day4
                : interval,
          );
        },
      );
      for (final next in [
        interval,
        SwapCandleInterval.minute30,
        SwapCandleInterval.day4,
      ]) {
        expect((await service.fetch(next)).source, SwapCandleSource.gate);
      }
      expect(requested.map((uri) => uri.host), [
        'api.coingecko.com',
        'api.gateio.ws',
        'api.gateio.ws',
        'api.gateio.ws',
      ]);
    },
  );

  test('fallback history uses the normal fifteen-minute cache', () async {
    var now = DateTime.utc(2026, 11, 16);
    var requests = 0;
    final service = SwapCandleHistoryService(
      fetchText: (uri) async {
        requests++;
        if (uri.host == 'api.coingecko.com') {
          throw StateError('HTTP request failed with status 503: unavailable');
        }
        return _gateBody(interval);
      },
      clock: () => now,
    );
    final first = await service.fetch(interval);
    now = now.add(
      SwapCandleHistoryService.cacheLifetime - const Duration(seconds: 1),
    );
    expect(await service.fetch(interval), same(first));
    expect(requests, 2);
    now = now.add(const Duration(seconds: 1));
    expect((await service.fetch(interval)).fetchedAt, now);
    expect(requests, 4);
  });

  test(
    'ending a session while primary is pending prevents a fallback request',
    () async {
      final response = Completer<String>();
      final requested = <Uri>[];
      final service = SwapCandleHistoryService(
        fetchText: (uri) {
          requested.add(uri);
          return response.future;
        },
      );
      final pending = service.fetch(interval);
      service.clear();
      final failure = expectLater(pending, throwsA(isA<SwapCandleFailure>()));
      response.completeError(
        StateError('HTTP request failed with status 429: limited'),
      );
      await failure;
      expect(requested.map((uri) => uri.host), ['api.coingecko.com']);
      expect(service.cached(interval), isNull);
    },
  );

  test(
    'malformed fallback cannot become valid empty or invented history',
    () async {
      for (final fallback in ['[]', '{"label":"error"}', '[[1,2,3]]']) {
        final primary = StateError(
          'HTTP request failed with status 503: unavailable',
        );
        final service = SwapCandleHistoryService(
          fetchText: (uri) async {
            if (uri.host == 'api.coingecko.com') throw primary;
            return fallback;
          },
        );
        await expectLater(
          service.fetch(interval),
          throwsA(
            isA<SwapCandleFailure>().having(
              (failure) => failure.cause,
              'primary cause',
              same(primary),
            ),
          ),
        );
        expect(service.cached(interval), isNull);
      }
    },
  );
}
