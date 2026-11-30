import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_error_messages.dart';

void main() {
  test('insufficient market depth gets an order book error', () {
    final message = friendlySwapError(
      StateError('There is not enough liquidity for this amount.'),
    );
    expect(message, startsWith("There aren't enough orders on the book"));
  });

  test('blocked SOCKS5 routing explains the policy', () {
    try {
      const KdfSwapNetworkPolicy.socks5().assertSupported();
      fail('Unsupported routing must not start KDF.');
    } on KdfSwapEngineException catch (error) {
      final message = friendlySwapError(error);
      expect(message, contains('cannot enforce SOCKS5 routing yet'));
      expect(message, contains('stays enabled'));
    }
  });
}
