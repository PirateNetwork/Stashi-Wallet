import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';

const _body = '[[1794528000000,0.14,0.15,0.13,0.145]]';
const _gateBody =
    '[["1794528000","17.5","0.175","0.18","0.16","0.17","100","true"]]';

final _consentProvider = NotifierProvider<_Consent, bool>(_Consent.new);

class _Consent extends Notifier<bool> {
  @override
  bool build() => true;
  bool get allowed => state;
  set allowed(bool value) => state = value;
}

class _Unlocked extends AppUnlockedNotifier {
  _Unlocked({required this.initial});
  final bool initial;
  @override
  bool build() => initial;
}

class _Decoy extends DecoyModeNotifier {
  _Decoy({required this.initial});
  final bool initial;
  @override
  bool build() => initial;
}

class _Tunnel extends TunnelModeNotifier {
  @override
  TunnelMode build() => const TunnelMode.direct();
  TunnelMode get mode => state;
  set mode(TunnelMode value) => state = value;
}

ProviderContainer _container({
  required SwapCandleTextFetcher fetch,
  bool allowed = true,
  bool unlocked = true,
  bool decoy = false,
  bool allowFallback = false,
}) => ProviderContainer(
  overrides: [
    allowPriceApisProvider.overrideWith(
      (ref) => allowed && ref.watch(_consentProvider),
    ),
    appUnlockedProvider.overrideWith(() => _Unlocked(initial: unlocked)),
    decoyModeProvider.overrideWith(() => _Decoy(initial: decoy)),
    tunnelModeProvider.overrideWith(_Tunnel.new),
    swapCandleTextFetcherProvider.overrideWithValue(
      (uri) => !allowFallback && uri.host == 'api.gateio.ws'
          ? Future.error(
              StateError('Fallback unavailable in primary-source fixture'),
            )
          : fetch(uri),
    ),
  ],
);

void main() {
  const interval = SwapCandleInterval.hour4;
  final history = swapCandleHistoryProvider(interval);

  for (final (description, allowed, unlocked, decoy) in [
    ('price APIs disabled', false, true, false),
    ('wallet locked', true, false, false),
    ('decoy session', true, true, true),
  ]) {
    test('$description makes no chart network request', () async {
      var requests = 0;
      final container = _container(
        fetch: (_) async {
          requests += 1;
          return _body;
        },
        allowed: allowed,
        unlocked: unlocked,
        decoy: decoy,
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      addTearDown(listener.close);
      expect(await container.read(history.future), isNull);
      expect(requests, 0);
    });
  }

  test(
    'revoking consent prevents an in-flight response from becoming visible',
    () async {
      final response = Completer<String>();
      var requests = 0;
      final container = _container(
        fetch: (_) {
          requests += 1;
          return response.future;
        },
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      addTearDown(listener.close);
      await container.pump();
      expect(requests, 1);
      container.read(_consentProvider.notifier).allowed = false;
      expect(await container.read(history.future), isNull);
      response.complete(_body);
      await container.pump();
      expect(listener.read().value, isNull);
      expect(requests, 1);
    },
  );

  test(
    'transport change discards the prior request and starts a new lifetime',
    () async {
      final oldResponse = Completer<String>();
      final newResponse = Completer<String>();
      var requests = 0;
      final container = _container(
        fetch: (_) => (++requests == 1 ? oldResponse : newResponse).future,
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      addTearDown(listener.close);
      await container.pump();
      expect(requests, 1);
      (container.read(tunnelModeProvider.notifier) as _Tunnel).mode =
          const TunnelMode.tor();
      await container.pump();
      expect(requests, 2);
      newResponse.complete(_body);
      final current = await container.read(history.future);
      expect(current?.candles, hasLength(1));
      oldResponse.complete('invalid old-transport body');
      await container.pump();
      expect(listener.read().value, same(current));
    },
  );

  test(
    'returning to a loaded interval publishes cached data synchronously',
    () async {
      var requests = 0;
      final container = _container(
        fetch: (_) async {
          requests += 1;
          return _body;
        },
      );
      addTearDown(container.dispose);
      final firstListener = container.listen(history, (_, _) {});
      final first = await container.read(history.future);
      firstListener.close();
      await container.pump();

      final other = swapCandleHistoryProvider(SwapCandleInterval.minute30);
      final otherListener = container.listen(other, (_, _) {});
      await container.read(other.future);
      otherListener.close();
      await container.pump();

      final returned = container.listen(history, (_, _) {});
      addTearDown(returned.close);
      expect(returned.read().isLoading, isFalse);
      expect(returned.read().value, same(first));
      expect(requests, 2);
    },
  );

  test('cached history cannot survive a consent-session change', () async {
    var requests = 0;
    final container = _container(
      fetch: (_) async {
        requests += 1;
        return _body;
      },
    );
    addTearDown(container.dispose);
    final listener = container.listen(history, (_, _) {});
    addTearDown(listener.close);
    final first = await container.read(history.future);
    container.read(_consentProvider.notifier).allowed = false;
    expect(await container.read(history.future), isNull);
    container.read(_consentProvider.notifier).allowed = true;
    expect(await container.read(history.future), isNot(same(first)));
    expect(requests, 2);
  });

  test('manual refresh bypasses completed cached history', () async {
    var requests = 0;
    final container = _container(
      fetch: (_) async {
        requests += 1;
        return _body;
      },
    );
    addTearDown(container.dispose);
    final listener = container.listen(history, (_, _) {});
    addTearDown(listener.close);
    final first = await container.read(history.future);
    container.read(swapCandleHistoryServiceProvider).invalidate(interval);
    container.invalidate(history);
    expect(await container.read(history.future), isNot(same(first)));
    expect(requests, 2);
  });

  test(
    'failed refresh remains available after disposing and revisiting the chart',
    () async {
      var requests = 0;
      final container = _container(
        fetch: (_) async {
          requests++;
          if (requests == 2) {
            throw StateError(
              'HTTP request failed with status 503 Service Unavailable',
            );
          }
          return _body;
        },
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      final first = await container.read(history.future);
      container.read(swapCandleHistoryServiceProvider).invalidate(interval);
      container.invalidate(history);
      final retained = await container.read(history.future);
      expect(retained?.fetchedAt, first?.fetchedAt);
      expect(retained?.candles, first?.candles);
      expect(retained?.refreshFailure?.kind, SwapCandleFailureKind.unavailable);
      listener.close();
      await container.pump();
      final returned = container.listen(history, (_, _) {});
      addTearDown(returned.close);
      expect(returned.read().isLoading, isFalse);
      expect(returned.read().value, same(retained));
      expect(requests, 2);
      container.read(_consentProvider.notifier).allowed = false;
      expect(await container.read(history.future), isNull);
      container.read(_consentProvider.notifier).allowed = true;
      final permitted = await container.read(history.future);
      expect(permitted?.refreshFailure, isNull);
      expect(requests, 3);
    },
  );

  test(
    'source cooldown covers other intervals and ends with its privacy session',
    () async {
      var requests = 0;
      final container = _container(
        fetch: (_) async {
          requests++;
          if (requests == 1) {
            throw StateError(
              'HTTP request failed with status 429 Too Many Requests',
            );
          }
          return _body;
        },
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      addTearDown(listener.close);
      await expectLater(
        container.read(history.future),
        throwsA(isA<SwapCandleFailure>()),
      );
      final other = swapCandleHistoryProvider(SwapCandleInterval.minute30);
      final otherListener = container.listen(other, (_, _) {});
      addTearDown(otherListener.close);
      await expectLater(
        container.read(other.future),
        throwsA(isA<SwapCandleFailure>()),
      );
      expect(requests, 1);
      otherListener.close();
      container.read(_consentProvider.notifier).allowed = false;
      expect(await container.read(history.future), isNull);
      container.read(_consentProvider.notifier).allowed = true;
      expect((await container.read(history.future))?.refreshFailure, isNull);
      expect(requests, 2);
    },
  );

  testWidgets('hidden history stops polling while keeping its session cache', (
    tester,
  ) async {
    var requests = 0;
    final container = _container(
      fetch: (_) async {
        requests += 1;
        return _body;
      },
    );
    final listener = container.listen(history, (_, _) {});
    await tester.pump();
    expect(requests, 1);
    listener.close();
    await tester.pump();
    await tester.pump(SwapCandleHistoryService.cacheLifetime * 2);
    expect(requests, 1);
    container.dispose();
  });

  testWidgets('refreshes visible history and stops after disposal', (
    tester,
  ) async {
    var requests = 0;
    final container = _container(
      fetch: (_) async {
        requests += 1;
        return _body;
      },
    );
    final listener = container.listen(history, (_, _) {});
    await tester.pump();
    expect(requests, 1);
    expect(listener.read().value?.candles, hasLength(1));
    await tester.pump(SwapCandleHistoryService.cacheLifetime);
    await tester.pump();
    expect(requests, 2);
    listener.close();
    container.dispose();
    await tester.pump(SwapCandleHistoryService.cacheLifetime * 2);
    expect(requests, 2);
  });

  test(
    'a validated fallback remains labelled and synchronous on chart revisit',
    () async {
      final requested = <String>[];
      final container = _container(
        allowFallback: true,
        fetch: (uri) async {
          requested.add(uri.host);
          if (uri.host == 'api.coingecko.com') {
            throw StateError('HTTP request failed with status 429: limited');
          }
          return _gateBody;
        },
      );
      addTearDown(container.dispose);
      final listener = container.listen(history, (_, _) {});
      final first = await container.read(history.future);
      expect(first?.source, SwapCandleSource.gate);
      expect(first?.pairLabel, 'ARRR/USDT');
      expect(first?.candles.single.volume, 100);
      listener.close();
      await container.pump();
      final returned = container.listen(history, (_, _) {});
      addTearDown(returned.close);
      expect(returned.read().isLoading, isFalse);
      expect(returned.read().value, same(first));
      expect(requested, ['api.coingecko.com', 'api.gateio.ws']);
    },
  );

  testWidgets(
    'warmup fills intervals sequentially and charts reuse them immediately',
    (tester) async {
      final firstResponse = Completer<String>();
      final requested = <String>[];
      final container = _container(
        fetch: (uri) {
          requested.add(uri.queryParameters['days']!);
          return requested.length == 1
              ? firstResponse.future
              : Future.value(_body);
        },
      );
      final listener = container.listen(swapCandleWarmupProvider, (_, _) {});
      // Flush the zero-delay warmup timer, not only frame microtasks.
      await tester.pump(Duration.zero);
      expect(requested, ['30']);
      // An incomplete first request cannot overlap the next interval download.
      await tester.pump(const Duration(seconds: 15));
      expect(requested, ['30']);
      firstResponse.complete(_body);
      await tester.pump();
      await tester.pump(const Duration(seconds: 19));
      expect(requested, ['30']);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(requested, ['30', '365']);
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(requested, ['30', '365', '1']);
      for (final interval in SwapCandleInterval.values) {
        final chart = container.listen(
          swapCandleHistoryProvider(interval),
          (_, _) {},
        );
        expect(chart.read().isLoading, isFalse);
        expect(chart.read().value?.candles, hasLength(1));
        chart.close();
      }
      listener.close();
      await tester.pump();
      await tester.pump(const Duration(minutes: 2));
      expect(requested, ['30', '365', '1']);
      container.dispose();
    },
  );

  for (final revokeConsent in [false, true]) {
    testWidgets(
      'warmup stops pending interval work after ${revokeConsent ? 'consent revocation' : 'navigation'}',
      (tester) async {
        final requested = <String>[];
        final container = _container(
          fetch: (uri) async {
            requested.add(uri.queryParameters['days']!);
            return _body;
          },
        );
        final listener = container.listen(swapCandleWarmupProvider, (_, _) {});
        await tester.pump(Duration.zero);
        expect(requested, ['30']);
        if (revokeConsent) {
          container.read(_consentProvider.notifier).allowed = false;
        } else {
          listener.close();
        }
        await tester.pump();
        await tester.pump(const Duration(minutes: 2));
        expect(requested, ['30']);
        if (revokeConsent) listener.close();
        container.dispose();
      },
    );
  }
}
