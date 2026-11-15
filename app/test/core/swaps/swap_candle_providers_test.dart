import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';

const _body = '[[1794528000000,0.14,0.15,0.13,0.145]]';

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
}) => ProviderContainer(
  overrides: [
    allowPriceApisProvider.overrideWith(
      (ref) => allowed && ref.watch(_consentProvider),
    ),
    appUnlockedProvider.overrideWith(() => _Unlocked(initial: unlocked)),
    decoyModeProvider.overrideWith(() => _Decoy(initial: decoy)),
    tunnelModeProvider.overrideWith(_Tunnel.new),
    swapCandleTextFetcherProvider.overrideWithValue(fetch),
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
}
