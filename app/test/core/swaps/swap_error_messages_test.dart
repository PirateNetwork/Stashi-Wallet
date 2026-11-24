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

  test(
    'blocked privacy routes explain the policy without exposing RPC data',
    () {
      for (final (policy, route) in [
        (const KdfSwapNetworkPolicy.tor(), 'Tor'),
        (const KdfSwapNetworkPolicy.socks5(), 'SOCKS5'),
      ]) {
        try {
          policy.assertSupported();
          fail('Unsupported routing must not start KDF.');
        } catch (error) {
          final message = friendlySwapError(error);
          expect(message, contains('cannot enforce $route routing yet'));
          expect(message, contains('stays enabled'));
        }
      }
    },
  );
}
