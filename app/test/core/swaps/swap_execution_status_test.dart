import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_execution_status.dart';
import 'package:pirate_wallet/core/swaps/swap_order_progress.dart';
import 'package:test/test.dart';

Map<String, dynamic> _legacy(List<String> events, {String role = 'Taker'}) => {
  'result': {
    'type': role,
    'data': {
      'uuid': 'swap-1',
      'my_order_uuid': 'order-1',
      'events': [
        {
          'timestamp': 1,
          'event': {
            'type': 'Started',
            'data': {
              'taker_coin': 'LTC',
              'taker_amount': '0.25',
              'maker_coin': 'ARRR',
              'maker_amount': '100',
              'secret': 'must-not-be-retained',
            },
          },
        },
        for (final name in events)
          {
            'timestamp': 2,
            'event': {'type': name},
          },
      ],
    },
  },
};

void main() {
  test('only complete pre-payment failures release a reservation', () {
    bool released(
      String type,
      List<Object?> events, {
      bool finished = true,
      bool recoverable = false,
      String uuid = 'fill',
    }) {
      final execution = KdfSwapExecution.fromResponse({
        'swap_type': type,
        'recoverable': recoverable,
        'swap_data': {'uuid': uuid, 'is_finished': finished, 'events': events},
      }, uuid: 'fill');
      return execution.withSettlement().failedBeforeFunding;
    }

    const failed = ['Started', 'NegotiateFailed', 'Finished'];
    const aborted = [
      {'event_type': 'Initialized'},
      {'event_type': 'Aborted'},
    ];
    for (final role in ['Maker', 'Taker']) {
      expect(released(role, failed), isTrue);
      expect(released('${role}V1', failed), isTrue);
      expect(released(role, failed, recoverable: true), isFalse);
      expect(released(role, failed, uuid: 'other'), isFalse);
      expect(released(role, [null, ...failed]), isFalse);
      expect(released(role, ['Started', 'NegotiateFailed']), isFalse);
      expect(
        released(role, [
          'Started',
          'Negotiated',
          'NegotiateFailed',
          'Finished',
        ]),
        isFalse,
      );
      expect(released('${role}V2', aborted), isTrue);
      expect(released('${role}V2', aborted, finished: false), isFalse);
      expect(
        released('${role}V2', [
          'Initialized',
          'WaitingForTakerFunding',
          'Aborted',
        ]),
        role == 'Maker',
      );
    }
    expect(
      released('TakerV2', ['Initialized', 'Negotiated', 'Aborted']),
      isFalse,
    );
    expect(
      released('MakerV2', [
        'Initialized',
        'WaitingForTakerFunding',
        'TakerFundingReceived',
        'Aborted',
      ]),
      isFalse,
    );
    expect(released('TakerV3', failed), isFalse);
  });

  group('legacy saved swap contract', () {
    test(
      'exact matching volumes are converted to native whole-atom payments',
      () {
        final response = _legacy(['MakerPaymentSpent', 'Finished']);
        final data =
            (((response['result'] as Map)['data'] as Map)['events'] as List)
                    .first
                as Map;
        final start = (data['event'] as Map)['data'] as Map;
        start['taker_coin'] = 'ARRR';
        start['taker_amount'] = '3.29860013333219210556';
        start['maker_coin'] = 'LTC';
        start['maker_amount'] = '0.01440478';
        final status = KdfSwapExecution.fromResponse(response, uuid: 'swap-1');
        expect(status.myAmount, Decimal.parse('3.29860013'));
        expect(status.otherAmount, Decimal.parse('0.01440478'));
        start['taker_amount'] = '-0.000000001';
        expect(
          KdfSwapExecution.fromResponse(response, uuid: 'swap-1').myAmount,
          isNull,
        );
      },
    );

    test('finished requires positive successful spend evidence', () {
      final status = KdfSwapExecution.fromResponse(
        _legacy([
          'Negotiated',
          'TakerPaymentSent',
          'MakerPaymentSpent',
          'Finished',
        ]),
        uuid: 'swap-1',
      );
      expect(status.isSuccessful, isTrue);
      expect(status.myCoin, 'LTC');
      expect(status.myAmount, Decimal.parse('0.25'));
      expect(status.otherCoin, 'ARRR');
      expect(status.otherAmount, Decimal.fromInt(100));
      expect(status.orderUuid, 'order-1');
      expect(status.protocolFee, isNull);
    });

    test('Finished alone and unrecognised event never authorise payout', () {
      expect(
        KdfSwapExecution.fromResponse(
          _legacy(['Finished']),
          uuid: 's',
        ).isSuccessful,
        isFalse,
      );
      expect(
        KdfSwapExecution.fromResponse(
          _legacy(['MakerPaymentSpent', 'UnknownRecoveryState', 'Finished']),
          uuid: 's',
        ).isSuccessful,
        isFalse,
      );
    });

    test('refund and failure are never successful completion', () {
      final refunded = KdfSwapExecution.fromResponse(
        _legacy([
          'TakerPaymentSent',
          'MakerPaymentSpendFailed',
          'TakerPaymentRefunded',
          'Finished',
        ]),
        uuid: 's',
      );
      expect(refunded.phase, KdfSwapPhase.refunded);
      expect(refunded.isSuccessful, isFalse);
      expect(refunded.isTerminal, isTrue);
      final failed = KdfSwapExecution.fromResponse(
        _legacy(['StartFailed', 'Finished']),
        uuid: 's',
      );
      expect(failed.phase, KdfSwapPhase.failed);
    });

    test(
      'Finished after a funded failure retains HTLC recovery responsibility',
      () {
        final failed = KdfSwapExecution.fromResponse(
          _legacy(['TakerPaymentSent', 'TakerPaymentRefundFailed', 'Finished']),
          uuid: 's',
        );
        expect(failed.phase, KdfSwapPhase.refundPending);
        expect(failed.recoverable, isTrue);
        expect(failed.isTerminal, isFalse);
        final refund = KdfSwapExecution.fromResponse(
          _legacy(['TakerPaymentSent', 'TakerPaymentRefunded', 'Finished']),
          uuid: 's',
        );
        expect(refund.phase, KdfSwapPhase.refunded);
        expect(refund.recoverable, isFalse);
      },
    );

    test(
      'unfinished refund and explicit recovery remain recoverable states',
      () {
        final response = _legacy(['TakerPaymentSent']);
        (response['result'] as Map)['recoverable'] = true;
        final status = KdfSwapExecution.fromResponse(response, uuid: 's');
        expect(status.phase, KdfSwapPhase.refundPending);
        expect(status.isTerminal, isFalse);
        expect(status.recoverable, isTrue);
        expect(status.recoveryOffered, isFalse);
        final finished = _legacy([
          'TakerPaymentSent',
          'TakerPaymentRefundFailed',
          'Finished',
        ]);
        expect(
          KdfSwapExecution.fromResponse(finished, uuid: 's').recoveryOffered,
          isFalse,
        );
        (finished['result'] as Map)['recoverable'] = true;
        expect(
          KdfSwapExecution.fromResponse(finished, uuid: 's').recoveryOffered,
          isTrue,
        );
      },
    );

    test('maker success uses taker payment spending, not its own payment', () {
      expect(
        KdfSwapExecution.fromResponse(
          _legacy(['MakerPaymentSent', 'Finished'], role: 'Maker'),
          uuid: 's',
        ).isSuccessful,
        isFalse,
      );
      expect(
        KdfSwapExecution.fromResponse(
          _legacy(['TakerPaymentSpent', 'Finished'], role: 'Maker'),
          uuid: 's',
        ).isSuccessful,
        isTrue,
      );
    });
  });

  group('mmrpc2 swap contract', () {
    Map<String, dynamic> status(Object last) => {
      'result': {
        'swap_type': 'TakerV2',
        'swap_data': {
          'uuid': 'swap-v2',
          'my_coin': 'LTC',
          'other_coin': 'ARRR',
          'taker_volume': {'decimal': '0.25'},
          'maker_volume': {'decimal': '100'},
          'dex_fee': {'decimal': '0.00032175'},
          'is_finished': true,
          'events': [
            {
              'Initialized': {'taker_payment_fee': '0.00001'},
            },
            last,
          ],
        },
      },
    };

    test('Reloaded 0.6 V2 events distinguish completion from a refund', () {
      KdfSwapExecution parse(Map<String, dynamic> event) {
        final response = status(event);
        final data = (response['result'] as Map)['swap_data'] as Map;
        data['events'] = [
          {'event_type': 'Initialized', 'event_data': <String, dynamic>{}},
          event,
        ];
        return KdfSwapExecution.fromResponse(response, uuid: 'swap-v2');
      }

      final completed = parse({'event_type': 'Completed'});
      expect(completed.events, ['Initialized', 'Completed']);
      expect(completed.isSuccessful, isTrue);
      expect(
        parse({
          'event_type': 'TakerFundingRefunded',
          'event_data': <String, dynamic>{},
        }).phase,
        KdfSwapPhase.refunded,
      );
      expect(
        parse({'event_type': 'Aborted', 'event_data': <String, dynamic>{}})
            .isSuccessful,
        isFalse,
      );
    });

    test('externally tagged events and explicit Completed are parsed', () {
      final parsed = KdfSwapExecution.fromResponse(
        status('Completed'),
        uuid: 's',
      );
      expect(parsed.isSuccessful, isTrue);
      expect(parsed.myAmount, Decimal.parse('0.25'));
      expect(parsed.protocolFee, Decimal.parse('0.00032175'));
    });

    test(
      'canonical volume fraction takes precedence over rounded decimal history',
      () {
        final response = status('Completed');
        final data = (response['result'] as Map)['swap_data'] as Map;
        data['taker_volume'] = {
          'decimal': '1',
          'fraction': {
            'numer': '99999999999999999999',
            'denom': '100000000000000000000',
          },
        };
        final parsed = KdfSwapExecution.fromResponse(response, uuid: 'swap-v2');
        expect(parsed.myAmount, Decimal.parse('0.99999999'));
      },
    );

    test('is_finished does not turn abort/refund into success', () {
      final aborted = KdfSwapExecution.fromResponse(
        status({
          'Aborted': {'reason': 'Timeout'},
        }),
        uuid: 's',
      );
      expect(aborted.phase, KdfSwapPhase.failed);
      final refunded = KdfSwapExecution.fromResponse(
        status({
          'TakerFundingRefunded': {'reason': 'Timeout'},
        }),
        uuid: 's',
      );
      expect(refunded.phase, KdfSwapPhase.refunded);
    });

    test('unknown response/status-only data fails closed', () {
      expect(
        KdfSwapExecution.fromResponse({
          'result': {'status': 'success'},
        }, uuid: 's').isSuccessful,
        isFalse,
      );
      expect(
        KdfSwapExecution.fromResponse({
          'result': {
            'swap_type': 'FutureV3',
            'swap_data': {
              'events': ['Completed'],
            },
          },
        }, uuid: 's').isSuccessful,
        isFalse,
      );
    });
  });

  test('only typed no-swap errors may be treated as waiting for match', () {
    expect(
      isKdfSwapNotFound({'error_type': 'NoSwapWithUuid', 'error_data': 's'}),
      isTrue,
    );
    expect(
      isKdfSwapNotFound({
        'error': {'message': '{"error_type":"NoSwapWithUuid"}'},
      }),
      isTrue,
    );
    expect(
      isKdfSwapNotFound('NoSwapWithUuid mentioned in an arbitrary error'),
      isFalse,
    );
    expect(isKdfSwapNotFound({'error_type': 'DbError'}), isFalse);
  });

  group('order lifecycle contract', () {
    test('a pause affects only new matches on the identified open maker order', () {
      KdfOrderSnapshot read({
        Object? reason,
        bool paused = true,
        String type = 'Maker',
        String? closed,
        String id = 'order',
      }) => KdfOrderSnapshot.fromResponse({
        'type': type,
        'order': {
          'uuid': id,
          'paused': paused,
          'paused_reason': reason,
          'cancellable': true,
          'started_swaps': ['partial'],
        },
        'cancellation_reason': ?closed,
      }, uuid: 'order');

      const scan =
          'ARRR: swap evidence not available (the wallet scan is 7 blocks behind the chain tip)';
      final order = read(
        reason:
            "$scan; LTC: swap evidence not available (the nodes disagree); LTC: too many of this wallet's transactions are waiting for a block (25 of 25)",
      );
      expect(order.pauses, [
        MakerPause.sync,
        MakerPause.servers,
        MakerPause.confirmations,
      ]);
      expect(order.startedSwaps, ['partial']);
      expect(order.cancellable, isTrue);
      expect(
        read(
          reason: 'ARRR: the change of an own transaction is not confirmed yet',
        ).pauses,
        [MakerPause.confirmations],
      );
      expect(
        read(
          reason:
              'ARRR: swap evidence not available (the last wallet sync failed)',
        ).pauses,
        [MakerPause.sync],
      );
      expect(read(reason: 'the claim fee is not known yet').pauses, [
        MakerPause.feeEstimate,
      ]);
      expect(read(reason: 'below the least one for the claim fee').pauses, [
        MakerPause.minimumVolume,
      ]);
      expect(read(reason: 'its volume could not be read').pauses, [
        MakerPause.volumeRead,
      ]);
      expect(read(reason: 'sensitive diagnostic').pauseNames, ['unknown']);
      expect(read().pauses, [MakerPause.unknown]);
      expect(read(paused: false, reason: scan).pauses, isEmpty);
      expect(read(type: 'Taker').pauses, isEmpty);
      expect(read(closed: 'Cancelled').pauses, isEmpty);
      expect(read(id: 'other').pauses, isEmpty);
    });

    test(
      'projects native match and refund timing without assuming settlement',
      () {
        final started = DateTime.utc(2026, 11, 18, 15, 21);
        final refund = started.add(const Duration(hours: 2));
        final order = KdfOrderSnapshot.fromResponse({
          'type': 'Taker',
          'order': {
            'uuid': 'order-1',
            'created_at': started.millisecondsSinceEpoch,
          },
        }, uuid: 'order-1');
        final response = _legacy([]);
        final data = (response['result'] as Map)['data'] as Map;
        final events = data['events'] as List;
        (events.first as Map)['timestamp'] = started.millisecondsSinceEpoch;
        events.add({
          'event': {
            'type': 'TakerPaymentWaitRefundStarted',
            'data': {'wait_until': refund.millisecondsSinceEpoch ~/ 1000},
          },
        });
        final fill = KdfSwapExecution.fromResponse(response, uuid: 'swap-1');
        final progress = SwapFillProgress.observed(
          order: order,
          fill: fill,
          receiptVerified: false,
          preFundingFailure: false,
        );
        expect(order.createdAt, started);
        expect(progress.startedAt, started);
        expect(progress.refundAvailableAt, refund);
        expect(progress.matchDeadline, isNull);
        expect(progress.stage, SwapFillStage.refundPending);
        final unverifiedRefund = SwapFillProgress.observed(
          order: order,
          fill: KdfSwapExecution.fromResponse(
            _legacy(['TakerPaymentRefunded', 'Finished']),
            uuid: 'swap-1',
          ),
          receiptVerified: false,
          preFundingFailure: false,
        );
        expect(unverifiedRefund.stage, SwapFillStage.refundPending);
      },
    );

    test('a timeout without a reported order UUID does not prove closure', () {
      final parsed = KdfOrderSnapshot.fromResponse({
        'type': 'Taker',
        'order': {
          'request': {'base': 'ARRR', 'rel': 'LTC'},
        },
        'cancellation_reason': 'TimedOut',
      }, uuid: 'order');
      expect(parsed.phase, KdfOrderPhase.unknown);
    });

    test(
      'maker partial fills expose child swap IDs and available quantity',
      () {
        final parsed = KdfOrderSnapshot.fromResponse({
          'type': 'Maker',
          'order': {
            'uuid': 'o',
            'base': 'ARRR',
            'rel': 'LTC',
            'price': '0.0025',
            'max_base_vol': '100',
            'available_amount': '40',
            'cancellable': false,
            'started_swaps': ['s-1'],
            'matches': {
              's-2': {
                'request': {'uuid': 's-2'},
                'connected': <String, dynamic>{},
              },
            },
          },
        }, uuid: 'o');
        expect(parsed.phase, KdfOrderPhase.matching);
        expect(parsed.startedSwaps, ['s-1', 's-2']);
        expect(parsed.remainingVolume, Decimal.fromInt(40));
        expect(parsed.cancellable, isFalse);
      },
    );

    test('historical filled/cancelled orders remain distinct', () {
      for (final entry in {
        'Fulfilled': KdfOrderPhase.filled,
        'Cancelled': KdfOrderPhase.cancelled,
        'InsufficientBalance': KdfOrderPhase.cancelled,
      }.entries) {
        final parsed = KdfOrderSnapshot.fromResponse({
          'type': 'Maker',
          'order': {'uuid': 'o'},
          'cancellation_reason': entry.key,
        }, uuid: 'o');
        expect(parsed.phase, entry.value);
        expect(parsed.cancellable, isFalse);
      }
    });
  });

  group('signed withdrawal contract', () {
    final hash = 'ab' * 32;
    Map<String, dynamic> response() => {
      'result': {
        'coin': 'ARRR',
        'to': ['destination'],
        'total_amount': '150',
        'tx_hex': '01020304',
        'tx_hash': hash,
        'my_balance_change': '-2.5001',
        'fee_details': {'coin': 'ARRR', 'amount': '0.0001'},
      },
    };
    test(
      'retains approved output amount rather than full spent-note value',
      () {
        final prepared = PreparedKdfWithdrawal.fromResponse(
          response(),
          coin: 'ARRR',
          address: 'destination',
          requestedAmount: Decimal.parse('2.5'),
        );
        expect(prepared.amount, Decimal.parse('2.5'));
        expect(prepared.txHash, hash);
        expect(
          PreparedKdfWithdrawal.fromJson(prepared.toJson()).txHex,
          '01020304',
        );
        expect(prepared.toString(), isNot(contains('01020304')));
        expect(prepared.toString(), isNot(contains('destination')));
      },
    );
    test('max amount requires unambiguous net debit and miner fee', () {
      final prepared = PreparedKdfWithdrawal.fromResponse(
        response(),
        coin: 'ARRR',
        address: 'destination',
      );
      expect(prepared.amount, Decimal.parse('2.5'));
      final missing = response();
      (missing['result'] as Map).remove('my_balance_change');
      expect(
        () => PreparedKdfWithdrawal.fromResponse(
          missing,
          coin: 'ARRR',
          address: 'destination',
        ),
        throwsFormatException,
      );
    });
    test('rejects missing bytes, wrong coin/destination or unready result', () {
      for (final field in ['tx_hex', 'tx_hash', 'coin', 'to']) {
        final invalid = response();
        (invalid['result'] as Map).remove(field);
        expect(
          () => PreparedKdfWithdrawal.fromResponse(
            invalid,
            coin: 'ARRR',
            address: 'destination',
            requestedAmount: Decimal.one,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => PreparedKdfWithdrawal.fromResponse(
          {
            'result': {'status': 'InProgress'},
          },
          coin: 'ARRR',
          address: 'destination',
        ),
        throwsFormatException,
      );
    });
  });
}
