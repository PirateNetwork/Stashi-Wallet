import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_market_snapshot.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

SwapOrderbookLevel _level(String price, [String amount = '1']) =>
    SwapOrderbookLevel(
      priceLtcPerArrr: Decimal.parse(price),
      arrrAmount: Decimal.parse(amount),
    );

SwapMarketSnapshot _snapshot({String? ask, String? bid}) =>
    SwapMarketSnapshot.fromLevels(
      asks: [if (ask != null) _level(ask)],
      bids: [if (bid != null) _level(bid)],
    );

void main() {
  test('normal and locked books have exact nonnegative spread', () {
    final market = SwapMarketSnapshot.fromLevels(
      asks: [_level('0.004'), _level('0.003'), _level('0.001', '0')],
      bids: [_level('0.002'), _level('0.001'), _level('10', '-1')],
    );
    expect(market.bestAsk, Decimal.parse('0.003'));
    expect(market.bestBid, Decimal.parse('0.002'));
    expect(market.spread, Decimal.parse('0.001'));
    expect(market.midPrice, Decimal.parse('0.0025'));
    expect(market.isCrossed, isFalse);
    expect(_snapshot(ask: '1', bid: '1').spread, Decimal.zero);
  });

  test('crossed and one-sided offers do not invent a market midpoint', () {
    final crossed = _snapshot(ask: '0.0037', bid: '0.0043');
    expect(crossed.isCrossed, isTrue);
    expect(crossed.bestAsk, Decimal.parse('0.0037'));
    expect(crossed.bestBid, Decimal.parse('0.0043'));
    expect(crossed.spread, isNull);
    expect(crossed.midPrice, isNull);
    expect(_snapshot(ask: '1').midPrice, isNull);
    expect(_snapshot().midPrice, isNull);
  });

  test(
    'observations preserve both quotes including crossed or missing sides',
    () {
      final first = DateTime.utc(2026, 11, 10);
      var history = recordSwapQuoteObservation(
        const [],
        snapshot: _snapshot(ask: '1', bid: '2'),
        observedAt: first,
      );
      expect(history.single.bestAsk, Decimal.one);
      expect(history.single.bestBid, Decimal.fromInt(2));
      final original = history;
      history = recordSwapQuoteObservation(
        history,
        snapshot: _snapshot(ask: '3'),
        observedAt: first,
      );
      expect(identical(history, original), isTrue);
      history = recordSwapQuoteObservation(
        history,
        snapshot: _snapshot(ask: '3'),
        observedAt: first.add(const Duration(seconds: 20)),
        connectsToPrevious: false,
      );
      expect(history.last.bestBid, isNull);
      expect(history.last.connectsToPrevious, isFalse);
      history = recordSwapQuoteObservation(
        history,
        snapshot: _snapshot(),
        observedAt: first.add(const Duration(seconds: 40)),
      );
      expect(history.last.bestBid, isNull);
      expect(history.last.bestAsk, isNull);
    },
  );

  test(
    'session observations are bounded without manufacturing older prices',
    () {
      final start = DateTime.utc(2026, 11, 10);
      var history = <SwapQuoteObservation>[];
      for (var i = 0; i < 121; i++) {
        history = recordSwapQuoteObservation(
          history,
          snapshot: _snapshot(ask: (i + 1).toString()),
          observedAt: start.add(Duration(seconds: i)),
        );
      }
      expect(history, hasLength(120));
      expect(history.first.observedAt, start.add(const Duration(seconds: 1)));
      expect(history.first.bestAsk, Decimal.fromInt(2));
      expect(history.last.bestAsk, Decimal.fromInt(121));
    },
  );
}
