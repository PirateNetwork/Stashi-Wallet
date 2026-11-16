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

  test(
    'crossed offers retain an indicative midpoint without a market spread',
    () {
      final crossed = _snapshot(ask: '0.0037', bid: '0.0043');
      expect(crossed.isCrossed, isTrue);
      expect(crossed.bestAsk, Decimal.parse('0.0037'));
      expect(crossed.bestBid, Decimal.parse('0.0043'));
      expect(crossed.spread, isNull);
      expect(crossed.midPrice, Decimal.parse('0.004'));
      expect(_snapshot(ask: '1').midPrice, isNull);
      expect(_snapshot().midPrice, isNull);
    },
  );
}
