import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

void main() {
  test('public market loads when a coin cannot activate', () async {
    final requests = <Map<String, dynamic>>[];
    final engine = _ActivationUnavailableEngine(
      requests: requests,
      policy: const KdfSwapNetworkPolicy.direct(),
    );
    final service = AtomicSwapService(
      engine: engine,
      intentStore: InMemorySwapIntentStore(),
    );
    final book = await service.loadOrderbook('active-wallet');
    expect(book.asks.single.priceRelPerArrr, Decimal.parse('0.0025'));
    expect(book.asks.single.arrrAmount, Decimal.fromInt(12));
    expect(engine.activationCalls, 0);
    expect(
      requests.where((request) => request['method'] == 'orderbook'),
      hasLength(1),
    );
  });

  test('public market still enforces the selected privacy transport', () async {
    final requests = <Map<String, dynamic>>[];
    final engine = _ActivationUnavailableEngine(
      requests: requests,
      policy: const KdfSwapNetworkPolicy.tor(),
    );
    final service = AtomicSwapService(
      engine: engine,
      intentStore: InMemorySwapIntentStore(),
    );
    await expectLater(
      service.loadOrderbook('active-wallet'),
      throwsA(isA<KdfSwapEngineException>()),
    );
    expect(requests, isEmpty);
    expect(engine.activationCalls, 0);
  });

  test('a funding quote still requires successful coin activation', () async {
    final requests = <Map<String, dynamic>>[];
    final engine = _ActivationUnavailableEngine(
      requests: requests,
      policy: const KdfSwapNetworkPolicy.direct(),
    );
    final service = AtomicSwapService(
      engine: engine,
      intentStore: InMemorySwapIntentStore(),
    );
    await expectLater(
      service.quoteBuyArrr(walletId: 'active-wallet', ltcAmount: Decimal.one),
      throwsA(isA<KdfSwapEngineException>()),
    );
    expect(engine.activationCalls, 1);
    expect(requests, isEmpty);
  });
}

class _ActivationUnavailableEngine extends KdfSwapEngine {
  _ActivationUnavailableEngine({
    required List<Map<String, dynamic>> requests,
    required KdfSwapNetworkPolicy policy,
  }) : super(
         networkPolicyReader: () => policy,
         startupForTesting: (_, _, _) async {},
         rpcForTesting: (request) async {
           requests.add(request);
           if (request['method'] == 'get_directly_connected_peers') {
             return {
               'result': {'fixture-peer': <Object?>[]},
             };
           }
           return {
             'result': {
               'base': 'ARRR',
               'rel': 'LTC',
               'netid': 8762,
               'asks': [
                 {'price': '0.0025', 'base_max_volume': '12', 'uuid': 'ask'},
               ],
               'bids': <Object?>[],
             },
           };
         },
       );

  int activationCalls = 0;

  @override
  Future<void> activatePair(SwapPair pair) async {
    activationCalls++;
    throw const KdfSwapEngineException('ARRR swap activation failed.');
  }
}
