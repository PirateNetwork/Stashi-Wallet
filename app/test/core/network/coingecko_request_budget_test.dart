import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/network/coingecko_request_budget.dart';

void main() {
  final start = DateTime.utc(2026, 11, 16);

  test('at most four requests start in a rolling minute', () async {
    var now = start;
    final budget = CoinGeckoRequestBudget(clock: () => now);
    var requests = 0;
    Future<String> request() async => '${++requests}';
    for (var index = 0; index < 4; index++) {
      now = start.add(Duration(seconds: index * 10));
      expect(await budget.fetch(request), '${index + 1}');
    }
    expect(budget.nextAllowedAt, start.add(const Duration(minutes: 1)));
    await expectLater(budget.fetch(request), throwsA(isA<CoinGeckoBackoff>()));
    expect(requests, 4);
    now = start.add(const Duration(seconds: 60));
    expect(await budget.fetch(request), '5');
    expect(budget.nextAllowedAt, start.add(const Duration(seconds: 70)));
  });

  test('concurrent reservations share one host budget', () async {
    final budget = CoinGeckoRequestBudget(clock: () => start);
    final response = Completer<String>();
    var requests = 0;
    Future<String> request() {
      requests++;
      return response.future;
    }

    final pending = [
      for (var index = 0; index < 4; index++) budget.fetch(request),
    ];
    await expectLater(budget.fetch(request), throwsA(isA<CoinGeckoBackoff>()));
    expect(requests, 4);
    response.complete('ok');
    expect(await Future.wait(pending), everyElement('ok'));
  });

  test('transport failures still consume a request start', () async {
    final budget = CoinGeckoRequestBudget(clock: () => start);
    final cause = StateError('network failed');
    for (var index = 0; index < 4; index++) {
      await expectLater(
        budget.fetch(() async => throw cause),
        throwsA(same(cause)),
      );
    }
    await expectLater(
      budget.fetch(() async => 'not started'),
      throwsA(isA<CoinGeckoBackoff>()),
    );
  });

  test(
    '429 backs off across callers without extending rejected retries',
    () async {
      var now = start;
      final budget = CoinGeckoRequestBudget(clock: () => now);
      final cause = StateError(
        'External fetch failed: Network error: HTTP request failed with status 429 Too Many Requests: private response',
      );
      await expectLater(
        budget.fetch(() async => throw cause),
        throwsA(
          isA<CoinGeckoBackoff>()
              .having(
                (failure) => failure.retryAt,
                'retryAt',
                start.add(const Duration(minutes: 1)),
              )
              .having((failure) => failure.cause, 'cause', same(cause))
              .having(
                (failure) => failure.toString(),
                'safe display',
                isNot(contains('private response')),
              ),
        ),
      );
      now = start.add(const Duration(seconds: 50));
      var secondSourceStarts = 0;
      await expectLater(
        budget.fetch(() async {
          secondSourceStarts++;
          return 'chart';
        }),
        throwsA(isA<CoinGeckoBackoff>()),
      );
      expect(secondSourceStarts, 0);
      expect(budget.nextAllowedAt, start.add(const Duration(minutes: 1)));
      now = start.add(const Duration(seconds: 60));
      expect(await budget.fetch(() async => 'recovered'), 'recovered');
    },
  );

  test('consecutive 429 responses back off with a bounded delay', () async {
    var now = start;
    final budget = CoinGeckoRequestBudget(clock: () => now);
    for (final seconds in [60, 120, 240, 300, 300]) {
      final attemptedAt = now;
      await expectLater(
        budget.fetch(
          () async =>
              throw StateError('HTTP request failed with status 429: limited'),
        ),
        throwsA(isA<CoinGeckoBackoff>()),
      );
      expect(budget.nextAllowedAt, attemptedAt.add(Duration(seconds: seconds)));
      now = budget.nextAllowedAt;
    }
    await budget.fetch(() async => 'recovered');
    final recoveredAt = now;
    await expectLater(
      budget.fetch(
        () async =>
            throw StateError('HTTP request failed with status 429: limited'),
      ),
      throwsA(isA<CoinGeckoBackoff>()),
    );
    expect(budget.nextAllowedAt, recoveredAt.add(const Duration(seconds: 60)));
  });

  test('an older in-flight success cannot reset a newer rate limit', () async {
    var now = start;
    final budget = CoinGeckoRequestBudget(clock: () => now);
    final oldResponse = Completer<String>();
    final pending = budget.fetch(() => oldResponse.future);
    await expectLater(
      budget.fetch(
        () async =>
            throw StateError('HTTP request failed with status 429: limited'),
      ),
      throwsA(isA<CoinGeckoBackoff>()),
    );
    oldResponse.complete('old success');
    await pending;
    now = budget.nextAllowedAt;
    final attemptedAt = now;
    await expectLater(
      budget.fetch(
        () async =>
            throw StateError('HTTP request failed with status 429: limited'),
      ),
      throwsA(isA<CoinGeckoBackoff>()),
    );
    expect(budget.nextAllowedAt, attemptedAt.add(const Duration(seconds: 120)));
  });

  test(
    'unrelated response text and non-429 errors are not rate limits',
    () async {
      final budget = CoinGeckoRequestBudget(clock: () => start);
      for (final message in [
        'Order 429 failed',
        'HTTP request failed with status 503: unavailable',
        'bad payload mentions HTTP request failed with status 429',
      ]) {
        final cause = StateError(message);
        await expectLater(
          budget.fetch(() async => throw cause),
          throwsA(same(cause)),
        );
        expect(budget.nextAllowedAt, start);
      }
    },
  );
}
