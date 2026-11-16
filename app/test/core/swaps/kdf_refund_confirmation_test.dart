import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';

void main() {
  final refundHash = 'f' * 64;
  Map<String, dynamic> refunded() => {
    'result': {
      'type': 'Taker',
      'data': {
        'uuid': 'swap',
        'events': [
          {
            'event': {
              'type': 'Started',
              'data': {
                'maker_coin': 'LTC',
                'maker_amount': '0.4',
                'taker_coin': 'ARRR',
                'taker_amount': '100',
              },
            },
          },
          {
            'event': {
              'type': 'TakerPaymentRefunded',
              'data': {'tx_hash': refundHash},
            },
          },
          {
            'event': {'type': 'Finished'},
          },
        ],
      },
    },
  };
  Map<String, dynamic> receipt() => {
    'coin': 'ARRR',
    'tx_hash': refundHash,
    'spent_by_me': '0',
    'received_by_me': '99.99999',
    'my_balance_change': '99.99999',
    'block_height': 90,
    'confirmations': 11,
  };

  test(
    'refund is reusable only after exact coherent confirmed history credit',
    () async {
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          if (request['method'] == 'my_swap_status') return refunded();
          return {
            'result': {
              'current_block': 100,
              'transactions': [receipt()],
            },
          };
        },
      );
      final result = await engine.inspectSwap('swap');
      expect(result.phase, KdfSwapPhase.refunded);
      expect(result.refundTxHash, refundHash);
      expect(result.refundConfirmed, isTrue);
      expect(result.receiveConfirmed, isFalse);
    },
  );

  for (final entry in <String, Map<String, dynamic>>{
    'wrong coin': {...receipt(), 'coin': 'LTC'},
    'different transaction': {...receipt(), 'tx_hash': 'a' * 64},
    'unmined': {...receipt(), 'block_height': 0, 'confirmations': 0},
    'inconsistent confirmations': {...receipt(), 'confirmations': 999},
    'inconsistent credit': {...receipt(), 'my_balance_change': '100'},
  }.entries) {
    test('${entry.key} cannot prove a refund reusable', () async {
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          if (request['method'] == 'my_swap_status') return refunded();
          return {
            'result': {
              'current_block': 100,
              'transactions': [entry.value],
            },
          };
        },
      );
      final result = await engine.inspectSwap('swap');
      expect(result.phase, KdfSwapPhase.refunded);
      expect(result.refundConfirmed, isFalse);
    });
  }
}
