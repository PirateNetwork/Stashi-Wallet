import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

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

  group('legacy recovery status', () {
    const fill = KdfSwapExecution(
      uuid: 'swap',
      role: 'taker',
      myCoin: 'ARRR',
      otherCoin: 'LTC',
      phase: KdfSwapPhase.refundPending,
    );
    final refund = {
      'action': 'RefundedMyPayment',
      'coin': 'ARRR',
      'tx_hash': refundHash,
    };
    final claim = {
      'action': 'SpentOtherPayment',
      'coin': 'LTC',
      'tx_hash': 'c' * 64,
    };
    final status = <String, dynamic>{
      'uuid': 'swap',
      'role': 'taker',
      'version': 'legacy',
      'recoverable': true,
      'finished': true,
      'recovery_running': false,
      'attempts': <Object>[],
      'recorded_by_swap': <Object>[],
    };

    test(
      'a preview binds the action and asset to the requested fill',
      () async {
        final engine = KdfSwapEngine(
          rpcForTesting: (request) async {
            expect(request['method'], 'my_swap_recovery_status');
            expect(request['mmrpc'], '2.0');
            expect(request['params'], {
              'uuid': 'swap',
              'include_recovery_preview': true,
            });
            return {
              'result': {
                ...status,
                'refund_not_before': 1700003700,
                'recovery_preview': {'outcome': 'would_send', ...claim},
              },
            };
          },
        );
        addTearDown(engine.dispose);
        final preview = await engine.recoveryStatus(fill, preview: true);
        expect(preview.preview, KdfRecoveryAction.spentOtherPayment);
        expect(preview.refundNotBefore?.millisecondsSinceEpoch, 1700003700000);
        expect(preview.receipts, isEmpty);
      },
    );

    test('watcher, swap, and replaced transactions remain observable', () {
      final record = KdfRecoveryStatus.fromJson({
        ...status,
        'attempts': [
          {
            ...refund,
            'origin': 'swap',
            'broadcast': 'unknown',
            'refused_before': [
              {'tx_hash': 'a' * 64, 'error': 'discard', 'tx_hex': 'discard'},
            ],
          },
        ],
        'recorded_by_swap': [
          {...claim, 'source': 'watcher'},
        ],
      }, fill);
      expect(record.receipts.map((r) => r.txHash), [
        refundHash,
        'a' * 64,
        'c' * 64,
      ]);
      expect(record.hasAttempt, isFalse);
      expect(record.accepted, isNull);
    });

    test('missing broadcast evidence cannot authorize a replay', () {
      final record = KdfRecoveryStatus.fromJson({
        ...status,
        'attempts': [
          {'broadcast': 'unknown'},
        ],
      }, fill);
      expect(record.canRecover, isFalse);
      expect(record.receipts, isEmpty);
    });

    test('rejects unrelated, inconsistent and unknown evidence', () {
      for (final change in <Map<String, dynamic>>[
        {'uuid': 'another'},
        {'version': 'v2'},
        {'role': 'maker'},
        {'refund_not_before': -1},
        {
          'attempts': [
            {'broadcast': 'unexpected'},
          ],
        },
        {
          'attempts': [
            {'broadcast': 'accepted'},
          ],
        },
        {
          'recorded_by_swap': [
            {...refund, 'coin': 'LTC'},
          ],
        },
        {
          'recovery_preview': {
            ...claim,
            'outcome': 'would_send',
            'coin': 'ARRR',
          },
        },
      ]) {
        expect(
          () => KdfRecoveryStatus.fromJson({...status, ...change}, fill),
          throwsFormatException,
        );
      }
    });
  });

  test('recovery uses the legacy RPC and discards the signed bytes', () async {
    final engine = KdfSwapEngine(
      rpcForTesting: (request) async {
        expect(request['method'], 'recover_funds_of_swap');
        expect(request.containsKey('mmrpc'), isFalse);
        expect(request['params'], {'uuid': 'swap', 'use_recorded_tx': true});
        return {
          'result': {
            'action': 'RefundedMyPayment',
            'coin': 'ARRR',
            'tx_hash': refundHash.toUpperCase(),
            'tx_hex': '0123456789abcdef',
          },
        };
      },
    );
    addTearDown(engine.dispose);
    expect((await engine.recoverFunds('swap')).toJson(), {
      'action': 'RefundedMyPayment',
      'coin': 'ARRR',
      'tx_hash': refundHash,
    });
  });

  test('a legacy error has no trustworthy recovery receipt', () async {
    final engine = KdfSwapEngine(
      rpcForTesting: (_) async => {
        'error':
            'Too early to refund, wait until 1796415181 (matched the swap key)',
      },
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine.recoverFunds('swap'),
      throwsA(isA<KdfSwapEngineException>()),
    );
  });

  test(
    'a recovered claim uses the confirmed receive asset and amount',
    () async {
      final claim = KdfRecoveryReceipt(
        action: KdfRecoveryAction.spentOtherPayment,
        coin: 'LTC',
        txHash: refundHash,
      );
      var amount = '0.41';
      final engine = KdfSwapEngine(
        rpcForTesting: (_) async => {
          'result': {
            'current_block': 100,
            'transactions': [
              {
                ...receipt(),
                'coin': 'LTC',
                'received_by_me': amount,
                'my_balance_change': amount,
              },
            ],
          },
        },
      );
      addTearDown(engine.dispose);
      final fill = KdfSwapExecution.fromResponse(
        refunded(),
        uuid: 'swap',
      ).withSettlement(phase: KdfSwapPhase.refundPending);
      expect(
        (await engine.observeRecoveredFill(fill, claim)).receiveConfirmed,
        isFalse,
      );
      amount = '0.39';
      final result = await engine.observeRecoveredFill(fill, claim);
      expect(result.phase, KdfSwapPhase.succeeded);
      expect(result.receiveConfirmed, isTrue);
      expect(result.netReceivedAmount, Decimal.parse('0.39'));
      expect(result.receiveTxHash, refundHash);
    },
  );

  test('a recovery receipt needs an exact confirmed wallet credit', () async {
    final fill = KdfSwapExecution.fromResponse(
      refunded(),
      uuid: 'swap',
    ).withSettlement(phase: KdfSwapPhase.refundPending);
    final refund = KdfRecoveryReceipt(
      action: KdfRecoveryAction.refundedMyPayment,
      coin: 'ARRR',
      txHash: refundHash,
    );
    var row = {...receipt(), 'tx_hash': 'a' * 64};
    final engine = KdfSwapEngine(
      rpcForTesting: (_) async => {
        'result': {
          'current_block': 100,
          'transactions': [row],
        },
      },
    );
    addTearDown(engine.dispose);
    expect(
      (await engine.observeRecoveredFill(fill, refund)).refundConfirmed,
      isFalse,
    );
    row = {...receipt(), 'block_height': 0, 'confirmations': 0};
    expect(
      (await engine.observeRecoveredFill(fill, refund)).refundConfirmed,
      isFalse,
    );
    row = receipt();
    expect(
      (await engine.observeRecoveredFill(fill, refund)).refundConfirmed,
      isTrue,
    );
  });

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

  group('confirmed taker funding', () {
    final principalHash = 'a' * 64;
    final protocolFeeHash = 'b' * 64;
    final approved = const SwapFeePolicy().assessExecuted(
      pair: SwapPair.arrrLtc,
      payAsset: SwapAsset.arrr,
      executedPayAmount: Decimal.fromInt(100),
      protocolFee: SwapFeeAmount(
        asset: SwapAsset.arrr,
        amount: Decimal.parse('0.1'),
        kind: SwapFeeKind.protocol,
      ),
      networkFees: [
        SwapFeeAmount(asset: SwapAsset.arrr, amount: Decimal.parse('0.00002')),
      ],
    );

    Map<String, dynamic> debit(String hash, String amount) => {
      'coin': 'ARRR',
      'tx_hash': hash,
      'spent_by_me': amount,
      'received_by_me': '0',
      'my_balance_change': '-$amount',
      'block_height': 90,
      'confirmations': 11,
    };
    final payment = debit(principalHash, '100.00001');
    final fee = debit(protocolFeeHash, '0.10001');

    Future<bool> fundingConfirmed(
      List<Map<String, dynamic>> rows, {
      String? paymentHash,
    }) async {
      final engine = KdfSwapEngine(
        rpcForTesting: (request) async {
          if (request['method'] == 'my_swap_status') {
            return {
              'result': {
                'type': 'Taker',
                'data': {
                  'uuid': 'swap',
                  'events': [
                    {
                      'event': {
                        'type': 'Started',
                        'data': {'taker_coin': 'ARRR', 'taker_amount': '100'},
                      },
                    },
                    {
                      'event': {
                        'type': 'TakerFeeSent',
                        'data': {'tx_hash': protocolFeeHash},
                      },
                    },
                    {
                      'event': {
                        'type': 'TakerPaymentSent',
                        'data': {'tx_hash': paymentHash ?? principalHash},
                      },
                    },
                  ],
                },
              },
            };
          }
          expect(request['method'], 'z_coin_tx_history');
          return {
            'result': {'current_block': 100, 'transactions': rows},
          };
        },
      );
      final fill = await engine.inspectSwap('swap');
      expect(fill.receiveConfirmed, isFalse);
      return engine.hasConfirmedTakerFunding(fill, approved);
    }

    test('refund evidence does not authorize overlapping execution', () async {
      final engine = KdfSwapEngine(
        rpcForTesting: (_) async => {
          'result': {
            'current_block': 100,
            'transactions': [payment, fee],
          },
        },
      );
      final refund = KdfSwapExecution(
        uuid: 'swap',
        role: 'taker',
        phase: KdfSwapPhase.refundPending,
        myCoin: 'ARRR',
        myAmount: Decimal.fromInt(100),
        takerPaymentTxHash: principalHash,
        protocolFeeTxHash: protocolFeeHash,
      );
      expect(
        await engine.confirmedTakerDebits(refund, SwapAsset.arrr),
        isNotNull,
      );
      expect(await engine.hasConfirmedTakerFunding(refund, approved), isFalse);
    });

    test('exact confirmed debits permit overlap before receipt', () async {
      expect(await fundingConfirmed([payment, fee]), isTrue);
    });

    for (final entry in {
      'fee missing': [payment],
      'unconfirmed payment': [
        {...payment, 'block_height': 0, 'confirmations': 0},
        fee,
      ],
      'unconfirmed fee': [
        payment,
        {...fee, 'block_height': 0, 'confirmations': 0},
      ],
      'incorrect payment coin': [
        {...payment, 'coin': 'LTC'},
        fee,
      ],
      'amount outside the approved budget': [
        payment,
        debit(protocolFeeHash, '0.10002'),
      ],
      'payment includes only change': [debit(principalHash, '0.00001'), fee],
      'duplicate payment record': [payment, payment, fee],
    }.entries) {
      test('${entry.key} queues the next fill', () async {
        expect(await fundingConfirmed(entry.value), isFalse);
      });
    }
    test('a single hash cannot prove both debits', () async {
      expect(
        await fundingConfirmed([payment, fee], paymentHash: protocolFeeHash),
        isFalse,
      );
    });
  });

  test(
    'funding balance reads KDF again and excludes unspendable change',
    () async {
      var reportedCoin = 'ARRR';
      var spendable = '351.2516';
      final engine = KdfSwapEngine(
        assetActivationForTesting: (ticker) {
          expect(ticker, 'ARRR');
          return Stream.value(kdf_types.ActivationProgress.success());
        },
        rpcForTesting: (request) async {
          if (request['method'] == 'version') {
            return {'result': 'R0.6.2-beta.1-41b6617'};
          }
          if (request['method'] == 'orderbook') {
            return {
              'net_id': 8762,
              'base': 'ARRR',
              'rel': 'LTC',
              'asks': <Object>[],
              'bids': <Object>[],
            };
          }
          expect(request['method'], 'my_balance');
          expect(request['coin'], 'ARRR');
          return {
            'coin': reportedCoin,
            'balance': spendable,
            'unspendable_balance': '250',
          };
        },
      );
      addTearDown(engine.dispose);
      expect(
        await engine.coinBalance(SwapAsset.arrr),
        Decimal.parse('351.2516'),
      );
      spendable = '100.125';
      expect(
        await engine.coinBalance(SwapAsset.arrr),
        Decimal.parse('100.125'),
      );
      reportedCoin = 'LTC';
      await expectLater(
        engine.coinBalance(SwapAsset.arrr),
        throwsA(isA<KdfSwapEngineException>()),
      );
    },
  );
}
