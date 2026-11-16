import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';
import 'package:pirate_wallet/core/swaps/swap_quote_engine.dart';

Decimal d(String value) => Decimal.parse(value);
String offerId(int index) =>
    '00000000-0000-4000-8000-${index.toString().padLeft(12, '0')}';

SwapOrderbookLevel offer(
  int index,
  String amount,
  String price, {
  String minimum = '1',
  bool mine = false,
}) => SwapOrderbookLevel(
  priceLtcPerArrr: d(price),
  arrrAmount: d(amount),
  orderId: offerId(index),
  raw: {'base_min_volume': minimum, 'is_mine': mine},
);

void main() {
  late _Engine engine;
  late InMemorySwapIntentStore store;
  late AtomicSwapService service;
  setUp(() {
    engine = _Engine();
    store = InMemorySwapIntentStore();
    service = AtomicSwapService(engine: engine, intentStore: store);
  });

  Future<SwapQuote> quote({String amount = '80', bool keep = true}) =>
      service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d(amount),
        price: d('0.0043'),
        keepRelInSwapBalance: keep,
      );
  Future<SwapIntent> accept(SwapQuote q) => service.prepareAcceptedQuote(
    quote: q,
    source: 'swapBalance',
    destination: q.plan.keepRelInSwapBalance ? 'funding-LTC' : 'custom-LTC',
  );

  test('crossing sell takes each compatible offer and previews maker remainder honestly', () async {
    final q = await quote();
    expect(q.plan.marketArrrAmount, d('70'));
    expect(q.plan.marketRelAmount, d('0.309'));
    expect(q.plan.remainderArrrAmount, d('10'));
    expect(q.plan.executionLegs.map((leg) => leg.isMaker), [
      false,
      false,
      true,
    ]);
    expect(q.plan.executionLegs.last.arrrAmount, d('80')); // fallback maximum
    expect(q.plan.hasCurrentFeeAssessment, isTrue);
    expect(q.plan.takerPayAmount, d('70'));
    expect(q.plan.feeAssessment!.executedPayAmount, d('80'));
    expect(q.plan.feeAssessment!.totalServiceFee.amount, d('0.35'));
    expect(
      q.plan.feeAssessment!.networkFees.where(
        (fee) => fee.source == 'delivery',
      ),
      isEmpty,
    );
    expect(q.plan.requestedPayAmount, d('80.35001'));
    expect(q.minimumReceiveAmount, d('0.344'));
    expect(q.plan.expectedReceiveAmount, d('0.352'));
  });

  test('one full matching maker produces taker fees rather than a zero-fee maker label', () async {
    engine.bids = [offer(1, '124', '0.0043')];
    final q = await quote();
    expect(q.plan.takerPayAmount, d('80'));
    expect(q.plan.remainderArrrAmount, Decimal.zero);
    expect(q.plan.feeAssessment!.isMaker, isFalse);
    expect(q.plan.feeAssessment!.totalServiceFee.amount, d('0.4'));
  });

  test('own orders, missing minima and too-small partials cannot become taker fills', () {
    const planner = SwapQuoteEngine();
    final plan = planner.planLimit(
      side: SwapSide.sellArrr,
      pair: SwapPair.arrrLtc,
      amount: d('80'),
      price: d('0.0043'),
      offers: [
        offer(1, '100', '0.005', mine: true),
        SwapOrderbookLevel(
          priceLtcPerArrr: d('0.0049'),
          arrrAmount: d('100'),
          orderId: offerId(2),
        ),
        offer(3, '100', '0.0048', minimum: '90'),
        offer(4, '100', '0.0042'),
      ],
    );
    expect(plan.marketArrrAmount, Decimal.zero);
    expect(plan.remainderArrrAmount, d('80'));
    expect(plan.executionLegs, isEmpty); // existing maker path
  });

  test(
    'unbounded fragmented advertisements are refused before fee requests',
    () async {
      engine.bids = List.generate(18, (i) => offer(i + 1, '2', '0.0043'));
      await expectLater(quote(), throwsA(isA<SwapQuoteUnavailableException>()));
      expect(engine.previews, 0);
    },
  );

  test('two taker children settle sequentially then only unsold principal becomes maker', () async {
    var intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    expect(engine.dispatched.map((leg) => leg.arrrAmount), [d('40')]);
    expect((await service.observeExecutionLegs(intent)).closed, isFalse);
    expect(engine.dispatched, hasLength(1));
    engine.complete(0, confirmed: false);
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(1));
    engine.complete(0);
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched.map((leg) => leg.arrrAmount), [d('40'), d('30')]);
    // Closing and reopening the encrypted store is covered by store tests;
    // serialize this persisted record to ensure resume needs no in-memory job.
    intent = SwapIntent.fromJson(
      jsonDecode(jsonEncode((await service.reload(intent)).toJson()))
          as Map<String, dynamic>,
    );
    await store.upsert(intent);
    service = AtomicSwapService(engine: engine, intentStore: store);
    engine.complete(1);
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched.map((leg) => leg.arrrAmount), [
      d('40'),
      d('30'),
      d('10'),
    ]);
    expect(engine.dispatched.last.isMaker, isTrue);
    expect((await service.reload(intent)).limitOrderUuid, 'execution-2');
  });

  test(
    'lost dispatch acknowledgement is never retried after restart',
    () async {
      final intent = await accept(await quote());
      engine.loseAcknowledgement = true;
      await expectLater(
        service.dispatch(intent, maker: false),
        throwsStateError,
      );
      final saved = await service.reload(intent);
      expect((saved.journal['execution-leg-0'] as Map)['dispatch'], isNotNull);
      expect((saved.journal['execution-leg-0'] as Map)['uuid'], isNull);
      service = AtomicSwapService(engine: engine, intentStore: store);
      await expectLater(
        service.dispatch(saved, maker: false),
        throwsStateError,
      );
      expect(engine.dispatched, hasLength(1));
    },
  );

  test(
    'a broadcast failure event cannot release principal for a later leg',
    () async {
      final intent = await accept(await quote());
      await service.dispatch(intent, maker: false);
      engine.orders['execution-0'] = const KdfOrderSnapshot(
        uuid: 'execution-0',
        phase: KdfOrderPhase.filled,
      );
      engine.fills['execution-0'] = const KdfSwapExecution(
        uuid: 'execution-0',
        role: 'taker',
        phase: KdfSwapPhase.failed,
        events: ['Started', 'TakerPaymentTransactionFailed', 'Finished'],
      );
      final result = await service.observeExecutionLegs(intent);
      expect(result.closed, isFalse);
      expect(engine.dispatched, hasLength(1));
    },
  );

  test(
    'refund event without chain confirmation cannot release principal',
    () async {
      final intent = await accept(await quote());
      await service.dispatch(intent, maker: false);
      engine.orders['execution-0'] = const KdfOrderSnapshot(
        uuid: 'execution-0',
        phase: KdfOrderPhase.filled,
      );
      engine.fills['execution-0'] = const KdfSwapExecution(
        uuid: 'execution-0',
        role: 'taker',
        phase: KdfSwapPhase.refunded,
        refundTxHash: 'refund',
      );
      await service.observeExecutionLegs(intent);
      expect(engine.dispatched, hasLength(1));
      engine.fills['execution-0'] = engine.fills['execution-0']!.withSettlement(
        refundConfirmed: true,
      );
      await service.observeExecutionLegs(intent);
      expect(engine.dispatched, hasLength(2));
      engine.complete(1);
      await service.observeExecutionLegs(intent);
      expect(engine.dispatched.last.isMaker, isTrue);
      expect(engine.dispatched.last.arrrAmount, d('50'));
    },
  );

  test('cancel during a fee refresh prevents the pending dispatch', () async {
    final intent = await accept(await quote());
    final barrier = Completer<void>();
    engine.previewBarrier = barrier;
    final pending = service.dispatch(intent, maker: false);
    await engine.previewEntered.future;
    final cancelled = await service.cancelIntent(intent);
    expect(cancelled.status, SwapIntentStatus.cancelled);
    barrier.complete();
    await expectLater(pending, throwsStateError);
    expect(engine.dispatched, isEmpty);
  });

  test('cancel after a partial fill suppresses all undispatched legs and settles only that fill', () async {
    final intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    engine.complete(0);
    await service.cancelIntent(intent);
    final orchestrator = SwapOrchestrator(service: service);
    addTearDown(orchestrator.dispose);
    final settled = await orchestrator.reconcile(intent);
    expect(engine.dispatched, hasLength(1));
    expect(settled.status, SwapIntentStatus.completed);
    expect(settled.actualPayAmount, d('40'));
    expect(settled.actualReceiveAmount, d('0.18'));
    expect(engine.withdrawals, hasLength(1));
    expect(engine.withdrawals.single.coin, 'ARRR'); // service remainder only
    final fees = (settled.journal['fill-settlement'] as Map)['fees'] as Map;
    expect(fees['takerPayAmount'], '40');
    expect((fees['totalServiceFee'] as Map)['amount'], '0.2');
  });

  test(
    'default receive keeps coins in KDF without a self-send or delivery fee',
    () async {
      engine.bids = [offer(1, '124', '0.0043')];
      final intent = await accept(await quote());
      await service.dispatch(intent, maker: false);
      engine.complete(0);
      final orchestrator = SwapOrchestrator(service: service);
      addTearDown(orchestrator.dispose);
      final settled = await orchestrator.reconcile(intent);
      expect(settled.status, SwapIntentStatus.completed);
      expect(settled.actualReceiveAmount, d('0.344'));
      expect(engine.dispatched, hasLength(1)); // fallback skipped
      expect(engine.withdrawals.every((entry) => entry.coin == 'ARRR'), isTrue);
      expect(settled.journal, isNot(contains('payout-settlement')));
    },
  );

  test(
    'default receiving mode rejects a substituted external destination',
    () async {
      final q = await quote();
      await expectLater(
        service.prepareAcceptedQuote(
          quote: q,
          destination: 'another-address',
          source: 'swapBalance',
        ),
        throwsStateError,
      );
    },
  );

  test('all asset fee increases require new consent', () async {
    final intent = await accept(await quote(keep: false));
    engine.receiveFee = d('0.00002');
    await expectLater(
      service.validateForExecution(intent),
      throwsA(isA<SwapQuoteChanged>()),
    );
    expect(engine.dispatched, isEmpty);
  });

  test(
    'buy fallback at a reciprocal price retains a valid atomic-unit minimum',
    () async {
      engine.bids = [offer(1, '0.1', '2', minimum: '0.01')];
      final q = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.buyArrr,
        pair: SwapPair.arrrVarrr,
        amount: d('1'),
        price: d('3'),
      );
      expect(q.plan.hasCurrentFeeAssessment, isTrue);
      expect(q.plan.executionLegs.last.relAmount, d('1'));
      expect(q.plan.executionLegs.last.arrrAmount, d('0.33333333'));
      expect(q.plan.remainderRelAmount, d('0.8'));
    },
  );

  test(
    'malformed persisted leg bounds or fee bases cannot authorize dispatch',
    () async {
      final q = await quote();
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (plan) =>
            ((plan['executionLegs'] as List)[0] as Map)['relAmount'] = '0.001',
        (plan) =>
            ((plan['executionLegs'] as List)[0] as Map)['priceRelPerArrr'] =
                '0.0001',
        (plan) =>
            ((plan['executionLegs'] as List)[1] as Map)['orderId'] = offerId(1),
        (plan) => (plan['feeAssessment'] as Map)['takerPayAmount'] = '1',
        (plan) => ((plan['feeAssessment'] as Map)['networkFees'] as List).add({
          'asset': 'LTC',
          'amount': '0.001',
          'kind': 'network',
          'paidFromTradingVolume': true,
          'source': 'base_coin_fee',
        }),
      ]) {
        final json =
            jsonDecode(jsonEncode(q.plan.toJson())) as Map<String, dynamic>;
        mutate(json);
        final broken = SwapPlan.fromJson(json);
        expect(broken.hasCurrentFeeAssessment, isFalse);
        final accepted = await accept(q);
        await store.upsert(accepted.copyWith(plan: broken));
        await expectLater(
          service.dispatch(accepted, maker: false),
          throwsStateError,
        );
        expect(engine.dispatched, isEmpty);
      }
    },
  );

  test('unapproved receiving deductions stop service-fee collection', () async {
    engine.bids = [offer(1, '124', '0.0043')];
    final intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    engine.complete(0);
    engine.fills['execution-0'] = engine.fills['execution-0']!.withSettlement(
      netReceivedAmount: d('0.34399'),
    );
    final orchestrator = SwapOrchestrator(service: service);
    addTearDown(orchestrator.dispose);
    final result = await orchestrator.reconcile(intent);
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(engine.withdrawals, isEmpty);
  });

  test('targeted requests preserve exact ratios and maker buys preserve reciprocal price', () async {
    final requests = <Map<String, dynamic>>[];
    final rpc = KdfSwapEngine(
      rpcForTesting: (request) async {
        requests.add(request);
        return {
          'result': {'uuid': 'saved-order'},
        };
      },
    );
    await rpc.startExecutionLeg(
      SwapExecutionLeg(
        arrrAmount: d('3'),
        relAmount: d('1'),
        priceRelPerArrr: d('0.3333333333333333'),
        orderId: offerId(1),
      ),
      side: SwapSide.buyArrr,
      pair: SwapPair.arrrLtc,
    );
    expect(requests.last['price'], {'numer': '1', 'denom': '3'});
    expect(requests.last['match_by'], {
      'type': 'Orders',
      'data': [offerId(1)],
    });
    expect(requests.last['order_type'], {'type': 'FillOrKill'});
    await rpc.startExecutionLeg(
      SwapExecutionLeg(
        arrrAmount: d('0.33333333'),
        relAmount: d('1'),
        priceRelPerArrr: d('3'),
        isMaker: true,
      ),
      side: SwapSide.buyArrr,
      pair: SwapPair.arrrLtc,
    );
    expect(requests.last['method'], 'setprice');
    expect(requests.last['price'], {'numer': '1', 'denom': '3'});
  });

  test('HTTP-wrapped minimum volume failures expose only a validated amount and ticker', () async {
    final rpc = KdfSwapEngine(
      rpcForTesting: (_) async => {
        'code': 400,
        'error': 'HTTP Error',
        'message': jsonEncode({
          'error_type': 'VolumeTooLow',
          'error_data': {
            'coin': 'LTC',
            'volume': '0.00001',
            'threshold': '0.0001092',
          },
          'private': 'must-not-be-rendered',
        }),
      },
    );
    await expectLater(
      rpc.tradePreimageForLimit(
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d('0.001'),
        priceRelPerArrr: d('0.0043'),
      ),
      throwsA(
        isA<KdfSwapEngineException>().having(
          (e) => e.toString(),
          'safe minimum message',
          'This trade is too small. Increase the LTC amount to at least 0.0001092.',
        ),
      ),
    );
  });

  test('market sweep creates one targeted request per maker and never posts a remainder', () async {
    engine.bids = [offer(1, '40', '0.0043'), offer(2, '40', '0.0043')];
    final q = await service.quoteSellArrr(
      walletId: 'wallet',
      arrrAmount: d('80'),
      keepRelInSwapBalance: true,
    );
    expect(q.plan.executionLegs, hasLength(2));
    expect(q.plan.executionLegs.any((leg) => leg.isMaker), isFalse);
    final intent = await accept(q);
    await service.dispatch(intent, maker: false);
    engine.complete(0);
    await service.observeExecutionLegs(intent);
    engine.complete(1);
    expect((await service.observeExecutionLegs(intent)).closed, isTrue);
    expect(engine.dispatched, hasLength(2));
  });
}

class _Engine extends KdfSwapEngine {
  List<SwapOrderbookLevel> bids = [
    offer(1, '40', '0.0045'),
    offer(2, '30', '0.0043'),
  ];
  final List<SwapExecutionLeg> dispatched = [];
  final Map<String, KdfOrderSnapshot> orders = {};
  final Map<String, KdfSwapExecution> fills = {};
  final List<PreparedKdfWithdrawal> withdrawals = [];
  Decimal receiveFee = Decimal.zero;
  int previews = 0;
  bool loseAcknowledgement = false;
  Completer<void>? previewBarrier;
  final previewEntered = Completer<void>();

  @override
  Future<T> withWallet<T>(String walletId, Future<T> Function() action) =>
      action();
  @override
  Future<void Function()> retainWallet(String walletId) async => () {};
  @override
  Future<void> activatePair(SwapPair pair) async {}
  @override
  Future<void> validateAddress(SwapAsset asset, String address) async {}
  @override
  Future<Decimal> coinBalance(SwapAsset asset) async => d('1000');
  @override
  Future<String> getDepositAddress(SwapAsset asset) async =>
      'funding-${asset.ticker}';
  @override
  Future<KdfOrderbook> loadOrderbook(SwapPair pair) async =>
      KdfOrderbook(asks: bids, bids: bids);
  @override
  Future<Decimal> estimateWithdrawalFee(SwapAsset asset) async => d('0.00001');

  @override
  Future<Map<String, dynamic>> tradePreimageForLeg(
    SwapExecutionLeg leg, {
    required SwapSide side,
    required SwapPair pair,
  }) async {
    previews++;
    if (previewBarrier != null) {
      if (!previewEntered.isCompleted) previewEntered.complete();
      await previewBarrier!.future;
    }
    final pay = side == SwapSide.buyArrr ? pair.relAsset : SwapAsset.arrr;
    final receive = side == SwapSide.buyArrr ? SwapAsset.arrr : pair.relAsset;
    Map<String, dynamic> fee(
      SwapAsset asset,
      Decimal amount, {
      required bool deducted,
    }) => {
      'coin': asset.ticker,
      'amount': amount.toString(),
      'paid_from_trading_vol': deducted,
    };
    return {
      'result': {
        if (!leg.isMaker)
          'taker_fee': fee(
            pay,
            (leg.payAmount(side) * d('0.001')).floor(scale: 8),
            deducted: false,
          ),
        'base_coin_fee': fee(pay, Decimal.zero, deducted: false),
        'rel_coin_fee': fee(receive, receiveFee, deducted: true),
        if (!leg.isMaker)
          'fee_to_send_taker_fee': fee(pay, Decimal.zero, deducted: false),
      },
    };
  }

  @override
  Future<String> startExecutionLeg(
    SwapExecutionLeg leg, {
    required SwapSide side,
    required SwapPair pair,
  }) async {
    final index = dispatched.length;
    dispatched.add(leg);
    if (loseAcknowledgement) throw StateError('acknowledgement lost');
    final uuid = 'execution-$index';
    orders[uuid] = KdfOrderSnapshot(
      uuid: uuid,
      phase: KdfOrderPhase.active,
      role: leg.isMaker ? 'maker' : 'taker',
      cancellable: true,
    );
    return uuid;
  }

  void complete(int index, {bool confirmed = true}) {
    final leg = dispatched[index];
    final uuid = 'execution-$index';
    orders[uuid] = KdfOrderSnapshot(
      uuid: uuid,
      phase: KdfOrderPhase.filled,
      startedSwaps: [uuid],
      role: leg.isMaker ? 'maker' : 'taker',
    );
    fills[uuid] = KdfSwapExecution(
      uuid: uuid,
      phase: KdfSwapPhase.succeeded,
      role: leg.isMaker ? 'maker' : 'taker',
      myCoin: 'ARRR',
      myAmount: leg.arrrAmount,
      otherCoin: 'LTC',
      otherAmount: leg.relAmount,
      protocolFee: leg.isMaker
          ? Decimal.zero
          : (leg.arrrAmount * d('0.001')).floor(scale: 8),
      netReceivedAmount: leg.relAmount,
      receiveConfirmed: confirmed,
    );
  }

  @override
  Future<KdfOrderSnapshot> inspectOrder(String uuid) async => orders[uuid]!;
  @override
  Future<KdfSwapExecution> inspectSwap(String uuid) async =>
      fills[uuid] ??
      KdfSwapExecution(uuid: uuid, phase: KdfSwapPhase.matching, role: 'taker');
  @override
  Future<void> cancelOrder(String uuid) async {
    final old = orders[uuid]!;
    orders[uuid] = KdfOrderSnapshot(
      uuid: uuid,
      phase: KdfOrderPhase.cancelled,
      role: old.role,
      startedSwaps: old.startedSwaps,
    );
  }

  @override
  Future<PreparedKdfWithdrawal> prepareWithdrawal({
    required SwapAsset asset,
    required String address,
    Decimal? amount,
    bool max = false,
  }) async => PreparedKdfWithdrawal(
    coin: asset.ticker,
    address: address,
    amount: amount!,
    txHex: '00',
    txHash: withdrawals.length.toRadixString(16).padLeft(64, '0'),
    networkFee: d('0.00001'),
  );
  @override
  Future<String> broadcastWithdrawal(PreparedKdfWithdrawal transaction) async {
    withdrawals.add(transaction);
    return transaction.txHash;
  }

  @override
  Future<KdfWithdrawalObservation> withdrawalStatus(
    PreparedKdfWithdrawal transaction,
  ) async => withdrawals.any((entry) => entry.txHash == transaction.txHash)
      ? KdfWithdrawalObservation.confirmed
      : KdfWithdrawalObservation.unknown;
}
