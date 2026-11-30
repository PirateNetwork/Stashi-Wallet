import 'dart:async';

import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

Map<String, dynamic> _peers({bool connected = true}) => {
  'result': {if (connected) 'fixture-peer': <String>[]},
};

Map<String, dynamic> _book({bool empty = false}) => {
  'result': {
    'base': 'ARRR',
    'rel': 'LTC',
    'netid': 8762,
    'asks': [
      if (!empty) {'price': '0.0025', 'base_max_volume': '12'},
    ],
    'bids': <Object>[],
  },
};

void main() {
  test(
    'a different trading pair cannot replace the displayed market',
    () async {
      final wrongBook = _book();
      (wrongBook['result'] as Map)['rel'] = 'vARRR';
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async =>
            request['method'] == 'get_directly_connected_peers'
            ? _peers()
            : wrongBook,
      );
      addTearDown(engine.dispose);
      await expectLater(
        engine.loadOrderbook(SwapPair.arrrLtc),
        throwsA(
          isA<KdfSwapEngineException>().having(
            (error) => error.message,
            'message',
            contains('different market'),
          ),
        ),
      );
    },
  );

  test('a malformed side is not reported as an empty market', () async {
    final wrongBook = _book();
    (wrongBook['result'] as Map)['bids'] = 'unavailable';
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async =>
          request['method'] == 'get_directly_connected_peers'
          ? _peers()
          : wrongBook,
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
  });

  test('conflicting runtime network fields are rejected', () async {
    final wrongBook = _book();
    (wrongBook['result'] as Map)['net_id'] = 6133;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async =>
          request['method'] == 'get_directly_connected_peers'
          ? _peers()
          : wrongBook,
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
  });

  test('an orderbook from the 2% network is rejected', () async {
    final wrongBook = _book();
    (wrongBook['result'] as Map)['netid'] = 6133;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async =>
          request['method'] == 'get_directly_connected_peers'
          ? _peers()
          : wrongBook,
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(
        isA<KdfSwapEngineException>().having(
          (error) => error.message,
          'message',
          contains('only supports network 8762'),
        ),
      ),
    );
  });

  test('waits for a peer and the first subscription snapshot', () async {
    var peerCalls = 0;
    var bookCalls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async => switch (request['method']) {
        'get_directly_connected_peers' => _peers(connected: ++peerCalls > 1),
        'orderbook' => _book(empty: ++bookCalls == 1),
        _ => throw StateError('Unexpected market RPC'),
      },
    );
    addTearDown(engine.dispose);

    final book = await engine.loadOrderbook(SwapPair.arrrLtc);
    expect(book.asks.single.priceRelPerArrr.toString(), '0.0025');
    expect(book.asks.single.arrrAmount.toString(), '12');
    expect(peerCalls, 4);
    expect(bookCalls, 2);
  });

  test(
    'a connected empty market is retried only on first subscription',
    () async {
      var bookCalls = 0;
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          if (request['method'] == 'get_directly_connected_peers') {
            return _peers();
          }
          expect(request['method'], 'orderbook');
          bookCalls += 1;
          return _book(empty: true);
        },
      );
      addTearDown(engine.dispose);

      expect((await engine.loadOrderbook(SwapPair.arrrLtc)).isEmpty, isTrue);
      expect(bookCalls, 4);
      expect((await engine.loadOrderbook(SwapPair.arrrLtc)).isEmpty, isTrue);
      expect(bookCalls, 5);
    },
  );

  test('a disconnected engine never reports an empty market', () async {
    var peerCalls = 0;
    var bookCalls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async {
        if (request['method'] == 'get_directly_connected_peers') {
          peerCalls += 1;
          return _peers(connected: false);
        }
        bookCalls += 1;
        return _book(empty: true);
      },
    );
    addTearDown(engine.dispose);

    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(
        isA<KdfSwapEngineException>().having(
          (error) => error.message,
          'message',
          contains('still connecting'),
        ),
      ),
    );
    expect(peerCalls, 16);
    expect(bookCalls, 0);
  });

  test('losing the peer invalidates even a populated cached book', () async {
    var peerCalls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async => switch (request['method']) {
        'get_directly_connected_peers' => _peers(connected: ++peerCalls == 1),
        'orderbook' => _book(),
        _ => throw StateError('Unexpected market RPC'),
      },
    );
    addTearDown(engine.dispose);

    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(
        isA<KdfSwapEngineException>().having(
          (error) => error.message,
          'message',
          contains('disconnected'),
        ),
      ),
    );
  });

  test('an unresponsive local RPC has a bounded wait', () async {
    var calls = 0;
    final engine = KdfSwapEngine(
      rpcForTesting: (_) {
        calls += 1;
        return Completer<Map<String, dynamic>>().future;
      },
    );
    addTearDown(engine.dispose);

    await expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(
        isA<KdfSwapEngineException>().having(
          (error) => error.message,
          'message',
          contains('did not respond'),
        ),
      ),
    );
    expect(calls, 1);
  });

  test('a replaced engine cannot publish an old snapshot', () async {
    final response = Completer<Map<String, dynamic>>();
    var bookCalled = false;
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async {
        if (request['method'] == 'get_directly_connected_peers') {
          return _peers();
        }
        bookCalled = true;
        return response.future;
      },
    );
    addTearDown(engine.dispose);
    final complete = expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(bookCalled, isTrue);
    await engine.dispose();
    response.complete(_book());
    await complete;
  });

  test('changing privacy mode prevents another market request', () async {
    var policy = const KdfSwapNetworkPolicy.direct();
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    final engine = KdfSwapEngine(
      networkPolicyReader: () => policy,
      rpcForTesting: (_) {
        calls += 1;
        return response.future;
      },
    );
    addTearDown(engine.dispose);
    final complete = expectLater(
      engine.loadOrderbook(SwapPair.arrrLtc),
      throwsA(isA<KdfSwapEngineException>()),
    );
    await Future<void>.delayed(Duration.zero);
    policy = const KdfSwapNetworkPolicy.socks5();
    response.complete(_peers());
    await complete;
    expect(calls, 1);
  });
}
