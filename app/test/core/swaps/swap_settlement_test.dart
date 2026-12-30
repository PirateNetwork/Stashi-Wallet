import 'dart:async';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_order_progress.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';

Decimal d(String value) => Decimal.parse(value);

void main() {
  late _Engine engine;
  late InMemorySwapIntentStore store;
  late AtomicSwapService service;
  late SwapOrchestrator orchestrator;
  setUp(() {
    engine = _Engine();
    store = InMemorySwapIntentStore();
    service = AtomicSwapService(
      engine: engine,
      intentStore: store,
      receivingAddress: (_) async => 'approved-arrr-destination',
    );
    orchestrator = SwapOrchestrator(service: service);
  });
  tearDown(() => orchestrator.dispose());

  Future<SwapIntent> started({bool maker = false, String amount = '1'}) async {
    final quote = maker
        ? await service.quoteLimit(
            walletId: 'wallet',
            side: SwapSide.buyArrr,
            pair: SwapPair.arrrLtc,
            amount: d(amount),
            price: d('0.01'),
          )
        : await service.quoteBuyArrr(walletId: 'wallet', ltcAmount: d(amount));
    final intent = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'swapBalance',
    );
    final active = intent.copyWith(
      status: maker
          ? SwapIntentStatus.limitOrderPlaced
          : SwapIntentStatus.marketSwapStarted,
      marketSwapUuid: maker ? null : 'order',
      limitOrderUuid: maker ? 'maker' : null,
    );
    await store.upsert(active);
    engine.maker = maker;
    engine.orderPhase = maker ? KdfOrderPhase.active : KdfOrderPhase.filled;
    return active;
  }

  test(
    'a partial market quote describes price depth without authorizing a fill',
    () async {
      engine.book = KdfOrderbook(
        asks: [
          for (final (id, price) in [(1, '0.01'), (2, '0.01024')])
            SwapOrderbookLevel(
              orderId: '00000000-0000-0000-0000-00000000000$id',
              priceLtcPerArrr: d(price),
              arrrAmount: d('50'),
              raw: const {'base_min_volume': '1'},
            ),
        ],
        bids: const [],
      );
      final quote = await service.quoteBuyArrr(
        walletId: 'wallet',
        ltcAmount: d('0.8'),
        slippageCap: d('0.01'),
      );
      expect(quote.fullAmountLimitPercent, d('2.4'));
      expect(quote.plan.slippageCap, d('0.01'));
      expect(quote.plan.marketPayAmount, d('0.5'));
      expect(quote.plan.plannedPayAmount, d('0.8'));
      expect(quote.plan.hasCurrentFeeAssessment, isFalse);
      await expectLater(
        service.prepareAcceptedQuote(quote: quote, source: 'swapBalance'),
        throwsStateError,
      );
      expect(engine.broadcasts, isEmpty);
    },
  );

  const recoverableFill = KdfSwapExecution(
    uuid: 'fill',
    role: 'taker',
    orderUuid: 'order',
    phase: KdfSwapPhase.refundPending,
    myCoin: 'LTC',
    otherCoin: 'ARRR',
    recoverable: true,
    recoveryOffered: true,
  );

  test(
    'manual recovery is persisted before sending and confirmed after restart',
    () async {
      final intent = await started();
      engine.fills['fill'] = recoverableFill;
      final pending = await orchestrator.reconcile(intent);
      final key = SwapIntent.kdfRecoveryKey('fill');
      expect(pending.recoverableFillUuids, ['fill']);
      expect(engine.recoveryCalls, 0);
      engine.onRecover = (uuid) async {
        expect(uuid, 'fill');
        expect((await store.find('wallet', intent.id))!.journal[key], isEmpty);
        return KdfRecoveryReceipt(
          action: KdfRecoveryAction.refundedMyPayment,
          coin: 'LTC',
          txHash: 'f' * 64,
        );
      };
      final sent = await orchestrator.recoverFill(
        pending,
        'fill',
        isAuthorized: () => true,
      );
      expect(sent.status, SwapIntentStatus.refundPending);
      expect(sent.recoverableFillUuids, isEmpty);
      expect((sent.journal[key] as Map)['tx_hash'], 'f' * 64);
      final free = engine.balance - intent.requestedPayAmount;
      expect(await service.currentLtcDepositBalance('wallet'), free);
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.ltc,
          address: 'destination',
          amount: free + d('0.00000001'),
        ),
        throwsA(isA<SwapFundsReserved>()),
      );

      final reopened = InMemorySwapIntentStore();
      await reopened.upsert(SwapIntent.fromJson(sent.toJson()));
      final restarted = SwapOrchestrator(
        service: AtomicSwapService(engine: engine, intentStore: reopened),
      );
      addTearDown(restarted.dispose);
      expect(
        (await restarted.reconcile(sent)).status,
        SwapIntentStatus.refundPending,
      );
      engine.recoveryCreditConfirmed = true;
      expect(
        (await restarted.reconcile(sent)).status,
        SwapIntentStatus.refunded,
      );
      expect(engine.recoveryCalls, 1);
      expect(engine.broadcasts, isEmpty);
    },
  );

  test('lost recovery reply cannot cause another send, even after reopening', () async {
    final intent = await started();
    engine.fills['fill'] = recoverableFill;
    final pending = await orchestrator.reconcile(intent);
    engine.onRecover = (_) async => throw TimeoutException('lost reply');
    final unknown = await orchestrator.recoverFill(
      pending,
      'fill',
      isAuthorized: () => true,
    );
    expect(unknown.status, SwapIntentStatus.refundPending);
    expect(unknown.lastError, contains('result is unknown'));
    final reopened = InMemorySwapIntentStore();
    await reopened.upsert(SwapIntent.fromJson(unknown.toJson()));
    final restarted = SwapOrchestrator(
      service: AtomicSwapService(engine: engine, intentStore: reopened),
    );
    addTearDown(restarted.dispose);
    final stillUnknown = await restarted.recoverFill(
      pending,
      'fill',
      isAuthorized: () => true,
    );
    expect(stillUnknown.status, SwapIntentStatus.refundPending);
    expect(stillUnknown.recoverableFillUuids, isEmpty);
    expect(engine.recoveryCalls, 1);

    // A later confirmed outcome already tied to this fill resolves the attempt.
    engine.fills['fill'] = const KdfSwapExecution(
      uuid: 'fill',
      role: 'taker',
      orderUuid: 'order',
      myCoin: 'LTC',
      otherCoin: 'ARRR',
      phase: KdfSwapPhase.refunded,
      refundConfirmed: true,
    );
    expect(
      (await restarted.reconcile(unknown)).status,
      SwapIntentStatus.refunded,
    );
    expect(engine.recoveryCalls, 1);
  });

  for (final broadcast in [
    'accepted',
    'found',
    'unknown',
    'sending',
    'refused',
  ]) {
    test(
      'a lost $broadcast receipt requires a confirmed credit after restart',
      () async {
        final intent = await started();
        engine.fills['fill'] = recoverableFill;
        final pending = await orchestrator.reconcile(intent);
        engine.onRecover = (_) async => throw TimeoutException('no reply');
        final saved = await orchestrator.recoverFill(
          pending,
          'fill',
          isAuthorized: () => true,
        );
        engine.attempts = [
          {
            'broadcast': broadcast,
            'coin': 'LTC',
            'action': 'RefundedMyPayment',
            'tx_hash': 'a' * 64,
            'tx_hex': 'private transaction',
            'error': 'private server text',
          },
        ];
        final reopened = InMemorySwapIntentStore();
        await reopened.upsert(SwapIntent.fromJson(saved.toJson()));
        final restarted = SwapOrchestrator(
          service: AtomicSwapService(engine: engine, intentStore: reopened),
        );
        addTearDown(restarted.dispose);
        final waiting = await restarted.reconcile(saved);
        expect(waiting.status, SwapIntentStatus.refundPending);
        if (broadcast == 'accepted' || broadcast == 'found') {
          expect(waiting.recoverableFillUuids, isEmpty);
          expect(waiting.lastError, contains('Recovery sent'));
        }
        engine.confirmedHash = 'a' * 64;
        final settled = await restarted.reconcile(saved);
        expect(settled.status, SwapIntentStatus.refunded);
        expect(settled.journal.toString(), isNot(contains('private')));
        expect(engine.recoveryCalls, 1);
        expect(engine.previews, 1);
        expect(engine.broadcasts, isEmpty);
      },
    );
  }

  test(
    'a finished V1 fill obtains its recovery hint from the separate RPC',
    () async {
      final intent = await started();
      engine.fills['fill'] = KdfSwapExecution.fromResponse({
        'result': {
          'swap_type': 'TakerV1',
          'swap_data': {
            'uuid': 'fill',
            'my_order_uuid': 'order',
            'maker_coin': 'ARRR',
            'taker_coin': 'LTC',
            'events': [
              for (final event in [
                'Started',
                'TakerPaymentSent',
                'TakerPaymentRefundFailed',
                'Finished',
              ])
                {
                  'event': {'type': event},
                },
            ],
          },
        },
      }, uuid: 'fill');
      expect(engine.fills['fill']!.recoveryOffered, isFalse);
      final pending = await orchestrator.reconcile(intent);
      expect(pending.recoverableFillUuids, ['fill']);
      expect(engine.recoveryCalls, 0);
      engine.onRecover = (_) async => KdfRecoveryReceipt(
        action: KdfRecoveryAction.refundedMyPayment,
        coin: 'LTC',
        txHash: 'a' * 64,
      );
      final sent = await orchestrator.recoverFill(
        pending,
        'fill',
        isAuthorized: () => true,
      );
      expect(sent.recoverableFillUuids, isEmpty);
      expect(engine.recoveryCalls, 1);
    },
  );

  test('a running recovery or a refused preview cannot dispatch', () async {
    final intent = await started();
    engine.fills['fill'] = recoverableFill;
    engine.running = true;
    expect(
      (await orchestrator.reconcile(intent)).recoverableFillUuids,
      isEmpty,
    );
    engine.running = false;
    engine.wouldRefuse = true;
    final pending = await orchestrator.reconcile(intent);
    await expectLater(
      orchestrator.recoverFill(pending, 'fill', isAuthorized: () => true),
      throwsStateError,
    );
    expect(engine.recoveryCalls, 0);
    expect(
      (await orchestrator.reload(intent)).journal,
      isNot(contains(SwapIntent.kdfRecoveryKey('fill'))),
    );
  });

  test(
    'a refund deadline does not block a claim of the other payment',
    () async {
      final intent = await started();
      engine.fills['fill'] = recoverableFill.withSettlement(
        refundAvailableAt: DateTime.utc(2100),
      );
      engine.claim = true;
      engine.onRecover = (_) async => KdfRecoveryReceipt(
        action: KdfRecoveryAction.spentOtherPayment,
        coin: 'ARRR',
        txHash: 'd' * 64,
      );
      final pending = await orchestrator.reconcile(intent);
      final sent = await orchestrator.recoverFill(
        pending,
        'fill',
        isAuthorized: () => true,
      );
      expect(engine.recoveryCalls, 1);
      expect(sent.status, SwapIntentStatus.refundPending);
      expect(sent.recoverableFillUuids, isEmpty);
    },
  );

  test(
    'a legacy taker claim needs a matching record and a fresh chain preview',
    () async {
      final intent = await started();
      final hash = 'a' * 64;
      KdfSwapExecution fill({bool confirmed = false}) =>
          KdfSwapExecution.fromResponse({
            'result': {
              'swap_type': 'TakerV1',
              'swap_data': {
                'uuid': 'fill',
                'my_order_uuid': 'order',
                'maker_coin': 'ARRR',
                'taker_coin': 'LTC',
                'events': [
                  'Started',
                  'TakerPaymentSent',
                  'TakerPaymentSpent',
                  {
                    'type': 'MakerPaymentSpent',
                    'data': {'tx_hash': hash},
                  },
                  if (confirmed) 'MakerPaymentSpendConfirmed',
                  'Finished',
                ],
              },
            },
          }, uuid: 'fill');

      engine.recoverable = false;
      engine.claim = true;
      engine.fills['fill'] = fill(confirmed: true);
      expect(
        (await orchestrator.reconcile(intent)).recoverableFillUuids,
        isEmpty,
      );
      expect(engine.previews, 0);

      engine.fills['fill'] = fill();
      expect(engine.fills['fill']!.isSuccessful, isTrue);
      engine.recordedBySwap = [
        {'action': 'SpentOtherPayment', 'coin': 'ARRR', 'tx_hash': 'b' * 64},
      ];
      expect(
        (await orchestrator.reconcile(intent)).recoverableFillUuids,
        isEmpty,
      );
      engine.recordedBySwap.single['tx_hash'] = hash;
      engine.wouldRefuse = true;
      expect(
        (await orchestrator.reconcile(intent)).recoverableFillUuids,
        isEmpty,
      );
      engine.wouldRefuse = false;
      final pending = await orchestrator.reconcile(intent);
      expect(pending.recoverableFillUuids, ['fill']);
      expect(engine.recoveryCalls, 0);
      expect(pending.lastError, contains('claim or refund'));

      // The preview changed after the user opened the confirmation dialog.
      engine.claim = false;
      await orchestrator.recoverFill(pending, 'fill', isAuthorized: () => true);
      expect(engine.recoveryCalls, 0);
      engine.claim = true;
      engine.onRecover = (_) async => KdfRecoveryReceipt(
        action: KdfRecoveryAction.spentOtherPayment,
        coin: 'ARRR',
        txHash: 'c' * 64,
      );
      final retry = await orchestrator.reconcile(intent);
      final sent = await orchestrator.recoverFill(
        retry,
        'fill',
        isAuthorized: () => true,
      );
      expect(engine.recoveryCalls, 1);
      expect(sent.recoverableFillUuids, isEmpty);
      expect(sent.lastError, contains('Recovery sent'));
    },
  );

  test('a recorded non-send permits a new explicit request only', () async {
    final intent = await started();
    engine.fills['fill'] = recoverableFill;
    engine.onRecover = (_) async {
      engine.attempts = [
        {'broadcast': 'none'},
      ];
      throw TimeoutException('no reply');
    };
    final pending = await orchestrator.reconcile(intent);
    final retry = await orchestrator.recoverFill(
      pending,
      'fill',
      isAuthorized: () => true,
    );
    expect((await orchestrator.reconcile(retry)).recoverableFillUuids, [
      'fill',
    ]);
    expect(engine.recoveryCalls, 1);
    engine.onRecover = (_) async => KdfRecoveryReceipt(
      action: KdfRecoveryAction.refundedMyPayment,
      coin: 'LTC',
      txHash: 'a' * 64,
    );
    final sent = await orchestrator.recoverFill(
      retry,
      'fill',
      isAuthorized: () => true,
    );
    expect(sent.recoverableFillUuids, isEmpty);
    expect(engine.recoveryCalls, 2);
    expect(engine.previews, 2);
  });

  test(
    'a future refund deadline and an unauthorized request never send',
    () async {
      final intent = await started();
      engine.fills['fill'] = KdfSwapExecution(
        uuid: 'fill',
        role: 'taker',
        orderUuid: 'order',
        phase: KdfSwapPhase.refundPending,
        myCoin: 'LTC',
        otherCoin: 'ARRR',
        recoveryOffered: true,
        refundAvailableAt: DateTime.now().add(const Duration(hours: 1)),
      );
      final pending = await orchestrator.reconcile(intent);

      await orchestrator.recoverFill(
        pending,
        'different-fill',
        isAuthorized: () => true,
      );
      await orchestrator.recoverFill(
        pending,
        'fill',
        isAuthorized: () => false,
      );
      expect(engine.recoveryCalls, 0);
      await expectLater(
        orchestrator.recoverFill(pending, 'fill', isAuthorized: () => true),
        throwsA(isA<SwapRecoveryNotReady>()),
      );
      expect((await orchestrator.reload(pending)).recoverableFillUuids, [
        'fill',
      ]);
      expect(engine.recoveryCalls, 0);
    },
  );

  for (final legacy in [false, true]) {
    test(
      'an unmatched market order closes after expiry (legacy: $legacy)',
      () async {
        final intent = await started();
        engine.children = [];
        engine.orderPhase = KdfOrderPhase.active;
        engine.fills['order'] = const KdfSwapExecution(
          uuid: 'order',
          phase: KdfSwapPhase.notFound,
        );
        final matching = await orchestrator.reconcile(intent);
        if (!legacy) expect(matching.childSwapUuids, isEmpty);

        // v1.3.0 saved the taker UUID as a child before KDF reported a match.
        final saved = legacy
            ? matching.copyWith(childSwapUuids: ['order'])
            : matching;
        final reopened = InMemorySwapIntentStore();
        await reopened.upsert(SwapIntent.fromJson(saved.toJson()));
        final restarted = SwapOrchestrator(
          service: AtomicSwapService(engine: engine, intentStore: reopened),
        );
        addTearDown(restarted.dispose);
        engine.orderPhase = KdfOrderPhase.expired;
        expect(await restarted.resumeIncomplete('wallet'), isEmpty);
        final closed = await restarted.reload(intent);
        expect(closed.status, SwapIntentStatus.cancelled);
        expect(closed.childSwapUuids, isEmpty);
        expect(
          SwapOrderProgress.fromIntent(closed).fills.single.stage,
          SwapFillStage.skipped,
        );
        expect(engine.broadcasts, isEmpty);
        expect(engine.recoveryCalls, 0);
      },
    );
  }

  test('missing swap status does not discard evidence of a match', () async {
    final intent = await started();
    engine.children = ['order'];
    engine.orderPhase = KdfOrderPhase.expired;
    engine.fills['order'] = const KdfSwapExecution(
      uuid: 'order',
      phase: KdfSwapPhase.notFound,
    );
    final current = await orchestrator.reconcile(intent);
    expect(current.status, SwapIntentStatus.settling);
    expect(current.childSwapUuids, ['order']);
    expect(
      SwapOrderProgress.fromIntent(current).fills.single.stage,
      SwapFillStage.checking,
    );
    expect(engine.broadcasts, isEmpty);
  });

  test('unknown order status cannot close a saved taker probe', () async {
    final intent = (await started()).copyWith(childSwapUuids: ['order']);
    await store.upsert(intent);
    engine.children = [];
    engine.orderPhase = KdfOrderPhase.unknown;
    engine.fills['order'] = const KdfSwapExecution(
      uuid: 'order',
      phase: KdfSwapPhase.notFound,
    );
    final current = await orchestrator.reconcile(intent);
    expect(current.status, SwapIntentStatus.settling);
    expect(current.childSwapUuids, ['order']);
    expect(engine.broadcasts, isEmpty);
  });

  test('unmatched expiry preserves any signed settlement', () async {
    final intent = (await started()).copyWith(
      childSwapUuids: ['order'],
      journal: {
        'payout-settlement': {'broadcast': false},
      },
    );
    await store.upsert(intent);
    engine.children = [];
    engine.orderPhase = KdfOrderPhase.expired;
    engine.fills['order'] = const KdfSwapExecution(
      uuid: 'order',
      phase: KdfSwapPhase.notFound,
    );
    final current = await orchestrator.reconcile(intent);
    expect(current.status, SwapIntentStatus.settling);
    expect(current.childSwapUuids, ['order']);
    expect(
      current.journal['payout-settlement'],
      intent.journal['payout-settlement'],
    );
    expect(engine.broadcasts, isEmpty);
  });

  test('a second order can use the uncommitted pay balance', () async {
    final first = await started(maker: true);
    final quote = await service.quoteBuyArrr(
      walletId: 'wallet',
      ltcAmount: d('1'),
    );
    final second = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'swapBalance',
    );
    engine.balance = first.requestedPayAmount + second.requestedPayAmount;
    engine.maker = false;
    engine.orderPhase = KdfOrderPhase.expired;
    engine.children = [];
    await orchestrator.executeBuyFlow(intent: second, requiredLtc: d('1'));
    expect(engine.dispatches, 1);
    expect(
      (await service.reload(first)).status,
      SwapIntentStatus.limitOrderPlaced,
    );
    expect((await service.reload(second)).status, SwapIntentStatus.cancelled);
  });

  test(
    'independent orders reserve their combined budgets including fees',
    () async {
      final first = await started(maker: true);
      final second = await started();
      final free =
          engine.balance - first.requestedPayAmount - second.requestedPayAmount;
      expect(await service.currentLtcDepositBalance('wallet'), free);
      final restarted = AtomicSwapService(engine: engine, intentStore: store);
      await restarted.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: free - d('0.0001'),
      );
      expect(engine.broadcasts.single.amount, free - d('0.0001'));
      expect((await service.reload(first)).status, first.status);
      expect((await service.reload(second)).status, second.status);
    },
  );

  test(
    'max withdrawal preserves the open order and pays its own fee',
    () async {
      final order = await started(maker: true);
      await service.withdrawAllLtc(walletId: 'wallet', address: 'recipient');
      expect(
        engine.broadcasts.single.amount,
        engine.balance - order.requestedPayAmount - d('0.0001'),
      );
      expect((await service.reload(order)).status, order.status);
    },
  );

  test('concurrent submissions cannot use the same last atom', () async {
    Future<SwapIntent> prepare() async {
      final quote = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.buyArrr,
        pair: SwapPair.arrrLtc,
        amount: d('1'),
        price: d('0.01'),
      );
      return service.prepareAcceptedQuote(quote: quote, source: 'swapBalance');
    }

    final first = await prepare();
    final second = await prepare();
    engine.balance =
        first.requestedPayAmount + second.requestedPayAmount - d('0.00000001');
    await expectLater(
      Future.wait([
        for (final order in [first, second])
          orchestrator.executeBuyLimitFlow(
            intent: order,
            requiredLtc: order.requestedPayAmount,
          ),
      ]),
      throwsA(isA<SwapOrchestratorException>()),
    );
    expect(engine.dispatches, 1);
    expect((await service.reload(first)).limitOrderUuid, 'maker-1');
    expect((await service.reload(second)).hasDispatchedOrder, isFalse);
  });

  test('an increased signed fee cannot consume a reserved atom', () async {
    await started(maker: true);
    engine.ltcWithdrawalFee = d('0.00010001');
    await expectLater(
      service.withdrawAllLtc(walletId: 'wallet', address: 'recipient'),
      throwsA(isA<SwapFundsReserved>()),
    );
    expect(engine.preparations, 1);
    expect(engine.broadcasts, isEmpty);
    expect(await store.load('wallet'), hasLength(1));
  });

  test(
    'a second match waits only for the first delivery before signing',
    () async {
      final first = await started();
      final pending = await orchestrator.reconcile(first);
      expect(pending.status, SwapIntentStatus.settling);
      final fee = engine.broadcasts.singleWhere((tx) => tx.coin == 'LTC');
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance - fee.amount - fee.networkFee!,
      );
      final second = (await started()).copyWith(marketSwapUuid: 'other');
      await store.upsert(second);
      engine.children = ['other-fill'];
      final waiting = await orchestrator.reconcile(second);
      expect(waiting.status, SwapIntentStatus.settling);
      expect(waiting.childSwapUuids, ['other-fill']);
      expect(waiting.hasSignedSettlement, isFalse);
      expect(engine.preparations, 2);
      engine.confirmed = true;
      engine.children = ['fill'];
      expect(
        (await orchestrator.reconcile(pending)).status,
        SwapIntentStatus.completed,
      );
      engine.children = ['other-fill'];
      expect(
        (await orchestrator.reconcile(waiting)).status,
        SwapIntentStatus.completed,
      );
      expect(engine.broadcasts.map((e) => e.txHash).toSet(), hasLength(4));
      expect(await service.currentLtcDepositBalance('wallet'), engine.balance);
    },
  );

  test(
    'a released reservation cannot increase the reviewed Max budget',
    () async {
      final order = await started(maker: true);
      final reviewed = await service.currentLtcDepositBalance('wallet');
      await store.upsert(order.copyWith(status: SwapIntentStatus.cancelled));
      await orchestrator.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: null,
        maxBudget: reviewed,
      );
      final sent = engine.broadcasts.single;
      expect(sent.amount + sent.networkFee!, reviewed);
    },
  );

  test(
    'an open partial fill holds the remaining budget and actual credit',
    () async {
      final order = await started(maker: true);
      engine.balance = d('200');
      engine.fills['fill'] = engine.fill(
        'fill',
        principal: '0.5',
        gross: '51',
        net: '50.9999',
      );
      engine.orderFields = {'available_amount': '0.5'};
      final partial = await orchestrator.reconcile(order);
      final reopened = InMemorySwapIntentStore();
      await reopened.upsert(SwapIntent.fromJson(partial.toJson()));
      final restarted = AtomicSwapService(
        engine: engine,
        intentStore: reopened,
      );
      expect(
        await restarted.currentLtcDepositBalance('wallet'),
        engine.balance - order.requestedPayAmount + d('0.5'),
      );
      final claim = order.plan.feeAssessment!.additionalBalanceRequired(
        SwapAsset.arrr,
      );
      expect(
        await restarted.currentArrrBalance('wallet'),
        engine.balance - d('50.9999') - claim,
      );

      // The next match and its proceeds can arrive between monitor polls.
      engine.children.add('second');
      expect(await restarted.currentArrrBalance('wallet'), Decimal.zero);
      await expectLater(
        restarted.withdrawAllArrrToWallet(
          walletId: 'wallet',
          address: 'recipient',
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(engine.preparations, 0);
      engine.fills['second'] = engine.fill(
        'second',
        principal: '0.2',
        gross: '20',
        net: '19.9999',
      );
      engine.orderFields = {'available_amount': '0.3'};
      await orchestrator.reconcile(partial);
      expect(
        await service.currentArrrBalance('wallet'),
        engine.balance - d('70.9998') - claim,
      );
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance - order.requestedPayAmount + d('0.7'),
      );
    },
  );

  test(
    'an unresolved taker holds the gross proceeds until the credit is verified',
    () async {
      final order = await started();
      engine.balance = d('200');
      engine.fills['fill'] = engine.fill(
        'fill',
        gross: '103',
        receiveConfirmed: false,
      );
      final pending = await orchestrator.reconcile(order);
      final claim = order.plan.feeAssessment!.additionalBalanceRequired(
        SwapAsset.arrr,
      );
      expect(
        await service.currentArrrBalance('wallet'),
        engine.balance - d('103') - claim,
      );
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance - order.requestedPayAmount,
      );
      engine.fills['fill'] = const KdfSwapExecution(
        uuid: 'fill',
        role: 'taker',
        phase: KdfSwapPhase.unknown,
      );
      await orchestrator.reconcile(pending);
      expect(await service.currentArrrBalance('wallet'), Decimal.zero);
    },
  );

  test(
    'a confirmed payment is not charged twice while its refund is pending',
    () async {
      final order = await started();
      engine.fills['fill'] = KdfSwapExecution(
        uuid: 'fill',
        role: 'taker',
        phase: KdfSwapPhase.refundPending,
        myCoin: 'LTC',
        otherCoin: 'ARRR',
        myAmount: Decimal.one,
        otherAmount: d('100'),
        takerPaymentTxHash: 'a' * 64,
        protocolFeeTxHash: 'b' * 64,
      );
      engine.takerDebits = (payment: d('1.0001'), protocol: d('0.001287'));
      final pending = await orchestrator.reconcile(order);
      expect(pending.status, SwapIntentStatus.refundPending);
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance - order.requestedPayAmount + Decimal.one,
      );
      engine.takerDebits = null;
      await orchestrator.reconcile(pending);
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance - order.requestedPayAmount,
      );
      expect(engine.broadcasts, isEmpty);
    },
  );

  test('a stale or shared fill cannot offset another payment', () async {
    final order = await started(maker: true);
    engine.balance = d('200');
    engine.fills['fill'] = engine.fill(
      'fill',
      principal: '0.5',
      gross: '50',
      net: '49.9999',
    );
    engine.orderFields = {
      'available_amount': '0.5',
      'matches': {
        'fill': {
          'connected': {'taker_order_uuid': 'fill'},
          'request': {'uuid': 'fill'},
        },
      },
    };
    final partial = await orchestrator.reconcile(order);
    expect(
      await service.currentArrrBalance('wallet'),
      greaterThan(Decimal.zero),
    );
    final changed = partial.copyWith(limitOrderUuid: 'another');
    await store.upsert(changed);
    expect(
      await service.currentLtcDepositBalance('wallet'),
      engine.balance - order.requestedPayAmount,
    );
    expect(await service.currentArrrBalance('wallet'), Decimal.zero);
    await store.upsert(partial);
    final previous = (await started()).copyWith(
      status: SwapIntentStatus.completed,
      childSwapUuids: ['fill'],
    );
    await store.upsert(previous);
    expect(
      await service.currentLtcDepositBalance('wallet'),
      engine.balance - order.requestedPayAmount,
    );
    expect(await service.currentArrrBalance('wallet'), Decimal.zero);
  });

  test('an unmatched LTC bid leaves existing ARRR available', () async {
    final bid = await started(maker: true);
    engine.children = [];
    final claim = bid.plan.feeAssessment!.additionalBalanceRequired(
      SwapAsset.arrr,
    );
    final restarted = AtomicSwapService(engine: engine, intentStore: store);
    expect(
      await restarted.currentArrrBalance('wallet'),
      engine.balance - claim,
    );
    expect(
      await restarted.currentLtcDepositBalance('wallet'),
      engine.balance - bid.requestedPayAmount,
    );
    engine.balance += Decimal.one;
    expect(
      await restarted.currentArrrBalance('wallet'),
      engine.balance - claim,
    );
    await restarted.withdrawFundingAsset(
      walletId: 'wallet',
      asset: SwapAsset.arrr,
      address: 'recipient',
      amount: Decimal.one,
    );
    expect(engine.broadcasts.single.amount, Decimal.one);
  });

  test(
    'an open bid permits an independent sell and reserves its cost',
    () async {
      await started(maker: true);
      engine.children = [];
      final quote = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d('2'),
        price: d('0.02'),
        keepRelInSwapBalance: true,
      );
      final sell = await service.prepareAcceptedQuote(
        quote: quote,
        source: 'swapBalance',
        destination: 'funding-LTC',
      );
      await orchestrator.executeSellFlow(
        intent: sell,
        arrrAmount: d('2'),
        signPending: (_) async => fail('Unexpected native signature'),
      );
      expect(engine.dispatches, 1);
      expect(
        await service.currentArrrBalance('wallet'),
        engine.balance - sell.requestedPayAmount,
      );
    },
  );

  test('Max cannot sweep a credit arriving after the bid check', () async {
    await started(maker: true);
    engine.children = [];
    engine.creditBeforeSigning = Decimal.one;
    await expectLater(
      service.withdrawAllArrrToWallet(walletId: 'wallet', address: 'recipient'),
      throwsA(isA<SwapFundsReserved>()),
    );
    expect(engine.preparations, 1);
    expect(engine.broadcasts, isEmpty);
  });

  test('unverified bids cannot release potential delivery funds', () async {
    final bid = await started(maker: true);
    engine.children = [];
    for (final change in [
      {'uuid': 'other'},
      {'base': 'ARRR'},
      {'rel': 'LTC'},
      {'matches': null},
      {
        'matches': {'pending': <String, dynamic>{}},
      },
      {'started_swaps': null},
      {'available_amount': '0.4'},
      {'cancellable': false},
    ]) {
      engine.orderFields = change;
      expect(
        await service.currentArrrBalance('wallet'),
        Decimal.zero,
        reason: change.keys.single,
      );
    }
    engine.orderFields = {};
    await store.upsert(bid.copyWith(childSwapUuids: ['fill']));
    expect(await service.currentArrrBalance('wallet'), Decimal.zero);
  });

  test(
    'unbounded proceeds cannot fund an opposing order or a withdrawal',
    () async {
      await started(maker: true);
      expect(await service.currentArrrBalance('wallet'), Decimal.zero);
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.arrr,
          address: 'recipient',
          amount: Decimal.one,
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(engine.preparations, 0);
      expect(
        await service.currentFundingBalance('wallet', asset: SwapAsset.varrr),
        engine.balance,
      );
    },
  );

  test('a completed fill cannot authorize a second delivery', () async {
    engine.confirmed = true;
    final first = await orchestrator.reconcile(await started());
    expect(first.status, SwapIntentStatus.completed);
    final duplicate = (await started()).copyWith(marketSwapUuid: 'other');
    await store.upsert(duplicate);
    final rejected = await orchestrator.reconcile(duplicate);
    expect(rejected.status, SwapIntentStatus.recoveryRequired);
    expect(rejected.journal['settlementIssue'], 'fillOwnership');
    final stopped = await orchestrator.stopAutomaticSettlement(rejected);
    expect(stopped.status, SwapIntentStatus.cancelled);
    expect(stopped.manualServiceFee, isNull);
    expect(engine.preparations, 2);
    expect(engine.broadcasts, hasLength(2));
  });

  test('an expired market order ends the foreground operation', () async {
    final quote = await service.quoteBuyArrr(
      walletId: 'wallet',
      ltcAmount: d('1'),
    );
    final intent = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'swapBalance',
    );
    engine.orderPhase = KdfOrderPhase.expired;
    engine.children = [];
    await orchestrator
        .executeBuyFlow(intent: intent, requiredLtc: d('1'))
        .timeout(const Duration(seconds: 2));
    expect(
      (await orchestrator.reload(intent)).status,
      SwapIntentStatus.cancelled,
    );
    expect(engine.dispatches, 1);
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'a standalone market swap records observed fill stages across polls',
    () async {
      final intent = await started();
      expect(intent.plan.executionLegs, isEmpty);
      final unopened = SwapOrderProgress.fromIntent(intent).fills.single;
      expect(unopened.stage, SwapFillStage.checking);
      expect(unopened.updates, isEmpty);

      engine.children = [];
      engine.orderPhase = KdfOrderPhase.active;
      engine.fills['order'] = const KdfSwapExecution(
        uuid: 'order',
        phase: KdfSwapPhase.notFound,
      );
      final matching = SwapOrderProgress.fromIntent(
        await orchestrator.reconcile(intent),
      ).fills.single;
      expect(matching.stage, SwapFillStage.matching);
      expect(matching.matchDeadline, isNull);

      engine.children = ['order'];
      engine.orderPhase = KdfOrderPhase.filled;
      engine.fills['order'] = const KdfSwapExecution(
        uuid: 'order',
        role: 'taker',
        phase: KdfSwapPhase.negotiating,
      );
      await orchestrator.reconcile(intent);
      engine.fills['order'] = const KdfSwapExecution(
        uuid: 'order',
        role: 'taker',
        phase: KdfSwapPhase.settling,
        events: ['MakerPaymentWaitConfirmStarted'],
      );
      await orchestrator.reconcile(intent);
      final waiting = await orchestrator.reconcile(intent);
      final reopened = SwapIntent.fromJson(waiting.toJson());
      final history = SwapOrderProgress.fromIntent(reopened).fills.single;
      expect(history.updates.map((update) => update.stage), [
        SwapFillStage.matching,
        SwapFillStage.preparing,
        SwapFillStage.awaitingConfirmation,
      ]);
      expect(engine.broadcasts, isEmpty);

      engine.fills['order'] = engine.fill('order');
      final pendingDelivery = await orchestrator.reconcile(intent);
      expect(pendingDelivery.status, SwapIntentStatus.settling);
      expect(
        SwapOrderProgress.fromIntent(pendingDelivery).fills.single.stage,
        SwapFillStage.settled,
      );
      engine.confirmed = true;
      final delivered = await orchestrator.reconcile(intent);
      expect(delivered.status, SwapIntentStatus.completed);
      expect(
        SwapOrderProgress.fromIntent(delivered).fills.single.updates,
        hasLength(4),
      );
      expect(engine.dispatches, 0);
      expect(engine.broadcasts, hasLength(2));
    },
  );

  test('an open maker order shows a fill only after KDF reports one', () async {
    final intent = await started(maker: true);
    engine.children = [];
    final open = await orchestrator.reconcile(intent);
    expect(SwapOrderProgress.fromIntent(open).fills, isEmpty);

    engine.children = ['matched'];
    engine.fills['matched'] = const KdfSwapExecution(
      uuid: 'matched',
      orderUuid: 'maker',
      role: 'maker',
      phase: KdfSwapPhase.settling,
      events: ['TakerPaymentWaitConfirmStarted'],
    );
    final active = await orchestrator.reconcile(intent);
    expect(active.status, SwapIntentStatus.limitOrderPlaced);
    expect(
      SwapOrderProgress.fromIntent(active).fills.single.stage,
      SwapFillStage.awaitingConfirmation,
    );
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'an atomic-unit reduction in principal can keep the same rounded fee',
    () async {
      engine.quotedProtocolFee = '0.0000546';
      final active = await started(amount: '0.02204002');
      final intent = active.copyWith(status: SwapIntentStatus.recoveryRequired);
      await store.upsert(intent);
      final gross = intent.plan.marketArrrAmount;
      engine.fills['fill'] = engine.fill(
        'fill',
        principal: '0.02204001',
        gross: gross.toString(),
        net: (gross - d('0.0001')).toString(),
        protocolAmount: '0.0000546',
      );
      engine.confirmed = true;
      final completed = await orchestrator.reconcile(intent);
      expect(completed.status, SwapIntentStatus.completed);
      expect(completed.actualPayAmount, d('0.02204001'));
      final fee = engine.broadcasts.singleWhere((tx) => tx.coin == 'LTC');
      expect(fee.amount + d('0.0000546'), d('0.00011020'));
      await orchestrator.reconcile(intent);
      expect(engine.broadcasts, hasLength(2));
    },
  );

  test('buy fees are in LTC without a phantom ARRR service reserve', () async {
    final quote = await service.quoteBuyArrr(
      walletId: 'wallet',
      ltcAmount: d('1'),
    );
    final fee = quote.plan.feeAssessment!;
    expect(fee.payAsset, SwapAsset.ltc);
    expect(fee.appFeeRecipient, appTakerFeeRecipientLtcAddress);
    expect(fee.totalServiceFee.amount, d('0.005'));
    expect(fee.appFee.amount + fee.protocolFee.amount, d('0.005'));
    expect(quote.plan.expectedReceiveAmount, d('99.9998'));
    expect(quote.plan.requestedPayAmount, d('1.0053'));
  });

  for (final (name, minerFee, verified, completes) in [
    (
      'uses the confirmed remainder at the approved total',
      '0.00020001',
      true,
      true,
    ),
    (
      'rejects one atomic unit over the approved total',
      '0.00020002',
      true,
      false,
    ),
    (
      'requires confirmed debits before reusing the reserve',
      '0.00020001',
      false,
      false,
    ),
  ]) {
    test('LTC settlement $name', () async {
      engine.quotedProtocolFee = '0.00008';
      final active = await started(amount: '0.04000001');
      final intent = active.copyWith(status: SwapIntentStatus.recoveryRequired);
      await store.upsert(intent);
      final gross = intent.plan.marketArrrAmount;
      engine.fills['fill'] = engine.fill(
        'fill',
        principal: '0.04',
        gross: gross.toString(),
        net: (gross - d('0.0001')).toString(),
        protocolAmount: '0.00008',
      );
      engine.confirmed = true;
      engine.ltcWithdrawalFee = d(minerFee);
      if (verified) {
        engine.takerDebits = (payment: d('0.04004'), protocol: d('0.00014'));
      }

      final result = await orchestrator.reconcile(intent);
      expect(
        result.status,
        completes
            ? SwapIntentStatus.completed
            : SwapIntentStatus.recoveryRequired,
      );
      if (!completes) {
        expect(result.journal['fee-settlement'], isNull);
        expect(engine.broadcasts, isEmpty);
        return;
      }
      final fee = engine.broadcasts.singleWhere((tx) => tx.coin == 'LTC');
      expect(fee.address, appTakerFeeRecipientLtcAddress);
      expect(fee.amount, d('0.00012'));
      expect(fee.networkFee, d(minerFee));
      await orchestrator.reconcile(intent);
      expect(engine.broadcasts, hasLength(2));
    });
  }

  test('review keeps the ARRR claim fee and reprices Ironwood delivery before dispatch', () async {
    const ironwoodDestination =
        'pirate13lens6t3edjt3emcnyydmr4a0h5j5689s635mw874xv7l5spd7h8vag2ltn7a9qkg67tjz3um7w';
    engine.arrClaimQuote = '0.00000496';
    engine.arrWithdrawalEstimate = '0.00000496';
    final initial = await service.quoteBuyArrr(
      walletId: 'wallet',
      ltcAmount: d('1'),
    );
    expect(
      initial.plan.feeAssessment!.receiveDeduction(SwapAsset.arrr),
      d('0.00000992'),
    );

    late SwapQuote revised;
    try {
      await service.prepareAcceptedQuote(
        quote: initial,
        source: 'swapBalance',
        receivingAddress: ironwoodDestination,
      );
      fail('A different fee must be reviewed before accepting the quote.');
    } on SwapQuoteChanged catch (changed) {
      revised = changed.quote;
    }
    expect(await store.load('wallet'), isEmpty);
    expect(engine.dispatches, 0);
    expect(
      revised.plan.feeAssessment!.receiveDeduction(SwapAsset.arrr),
      d('0.00010496'),
    );
    expect(revised.minimumReceiveAmount, d('99.99989504'));

    final intent = await service.prepareAcceptedQuote(
      quote: revised,
      source: 'swapBalance',
      receivingAddress: ironwoodDestination,
    );
    expect(intent.arrReceivingAddress, ironwoodDestination);
    await service.validateForExecution(intent);

    engine.fills['fill'] = engine.fill('fill', net: '99.99999504');
    engine.confirmed = true;
    await orchestrator.executeBuyFlow(
      intent: intent,
      requiredLtc: intent.requestedPayAmount,
    );
    final payout = engine.broadcasts.singleWhere((tx) => tx.coin == 'ARRR');
    expect(payout.address, ironwoodDestination);
    expect(payout.amount, revised.minimumReceiveAmount);
    expect(
      (await store.find('wallet', intent.id))!.status,
      SwapIntentStatus.completed,
    );
  });

  test('unfunded indicative quote cannot authorize dispatch', () async {
    engine.unfunded = true;
    final quote = await service.quoteBuyArrr(
      walletId: 'wallet',
      ltcAmount: d('1'),
    );
    expect(quote.plan.feeAssessment, isNull);
    final intent = await service.prepareAcceptedQuote(quote: quote);
    await expectLater(service.validateForExecution(intent), throwsStateError);
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'a changed funded quote requires consent and preserves the intent',
    () async {
      final quote = await service.quoteBuyArrr(
        walletId: 'wallet',
        ltcAmount: d('1'),
      );
      final intent = await service.prepareAcceptedQuote(
        quote: quote,
        source: 'swapBalance',
      );
      engine.price = d('0.011');
      await expectLater(
        service.validateForExecution(intent),
        throwsA(isA<SwapQuoteChanged>()),
      );
      expect((await store.find('wallet', intent.id))!.marketSwapUuid, isNull);
      expect(engine.broadcasts, isEmpty);
    },
  );

  test(
    'funded external buy transitions from waiting into one real execution flow',
    () async {
      engine.confirmed = true;
      final quote = await service.quoteBuyArrr(
        walletId: 'wallet',
        ltcAmount: d('1'),
      );
      final intent = await service.prepareAcceptedQuote(
        quote: quote,
        source: 'externalDeposit',
      );
      expect(intent.status, SwapIntentStatus.waitingForDeposit);
      await orchestrator.executeBuyFlow(
        intent: intent,
        requiredLtc: intent.requestedPayAmount,
      );
      final settled = (await store.find('wallet', intent.id))!;
      expect(engine.dispatches, 1);
      expect(settled.marketSwapUuid, 'order');
      expect(settled.status, SwapIntentStatus.completed);
      expect(engine.broadcasts, hasLength(2));
    },
  );

  test(
    'indicative maker funding has no taker service fee or transfer reserve',
    () async {
      engine.unfunded = true;
      final quote = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.buyArrr,
        pair: SwapPair.arrrLtc,
        amount: d('1'),
        price: d('0.01'),
      );
      expect(quote.plan.feeAssessment, isNull);
      expect(await service.fundingRequirement(quote), d('1.0001'));
      final taker = await service.quoteBuyArrr(
        walletId: 'wallet',
        ltcAmount: d('1'),
      );
      expect(await service.fundingRequirement(taker), d('1.0053'));
    },
  );

  test('cancelling while native funding is being signed preserves bytes without sending', () async {
    final quote = await service.quoteSellArrr(
      walletId: 'wallet',
      arrrAmount: d('1'),
    );
    final intent = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'wallet',
      destination: 'approved-ltc-destination',
      fundingFeeLimit: d('0.0001'),
    );
    engine.balance = Decimal.zero;
    final signerEntered = Completer<void>();
    final releaseSigner = Completer<SignedTx>();
    var fundingBroadcasts = 0;
    final fundingRunner = SwapOrchestrator(
      service: service,
      buildFunding: (walletId, outputs) async {
        final total = outputs.fold(
          BigInt.zero,
          (sum, output) => sum + output.amount,
        );
        return PendingTx(
          id: 'funding-preview',
          outputs: outputs,
          totalAmount: total,
          fee: BigInt.from(10000),
          change: BigInt.zero,
          inputTotal: total + BigInt.from(10000),
          numInputs: 1,
          expiryHeight: 5000000,
          createdAt: 1793030400,
        );
      },
      broadcastFunding: (tx) async {
        fundingBroadcasts++;
        return tx.txid;
      },
      fundingSeen: (_, _) async => false,
      fundingConfirmed: (_, _) async => false,
    );
    addTearDown(fundingRunner.dispose);
    final execution = fundingRunner.executeSellFlow(
      intent: intent,
      arrrAmount: d('1'),
      signPending: (pending) {
        signerEntered.complete();
        return releaseSigner.future;
      },
    );
    final failure = expectLater(execution, throwsStateError);
    await signerEntered.future;
    await service.cancelIntent(intent);
    releaseSigner.complete(
      SignedTx(
        txid: 'a' * 64,
        raw: Uint8List.fromList([1, 2, 3]),
        size: BigInt.from(3),
      ),
    );
    await failure;
    final saved = (await store.find('wallet', intent.id))!;
    final funding =
        saved.journal.entries
                .singleWhere((entry) => entry.key.startsWith('funding-'))
                .value
            as Map;
    expect(saved.status, SwapIntentStatus.cancelled);
    expect(funding['raw'], 'AQID');
    expect(funding['broadcast'], isFalse);
    expect(fundingBroadcasts, 0);
    expect(engine.dispatches, 0);
    expect(engine.broadcasts, isEmpty);
  });

  test('shared ARRR is used directly or partial native funding stops before signing', () async {
    final quote = await service.quoteSellArrr(
      walletId: 'wallet',
      arrrAmount: d('1'),
    );
    final intent = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'wallet',
      destination: 'approved-ltc-destination',
      fundingFeeLimit: d('0.0001'),
    );
    final fundingRunner = SwapOrchestrator(
      service: service,
      buildFunding: (_, _) async => fail('Unexpected native transfer'),
    );
    addTearDown(fundingRunner.dispose);
    expect(await fundingRunner.previewNativeFunding(quote), (
      fundingAmount: Decimal.zero,
      networkFee: Decimal.zero,
    ));

    engine.balance = d('0.5');
    final partialFundingRejected = isA<SwapOrchestratorException>().having(
      (error) => error.message,
      'message',
      contains('smaller trade'),
    );
    await expectLater(
      fundingRunner.previewNativeFunding(quote),
      throwsA(partialFundingRejected),
    );
    await expectLater(
      fundingRunner.executeSellFlow(
        intent: intent,
        arrrAmount: d('1'),
        signPending: (_) async => fail('Unexpected native signature'),
      ),
      throwsA(partialFundingRejected),
    );
    expect(
      (await store.find('wallet', intent.id))!.journal['orderDispatch'],
      isNull,
    );
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'an existing signed funding receipt still replays with a partial balance',
    () async {
      final quote = await service.quoteSellArrr(
        walletId: 'wallet',
        arrrAmount: d('1'),
      );
      final intent = await service.prepareAcceptedQuote(
        quote: quote,
        source: 'wallet',
        destination: 'approved-ltc-destination',
        fundingFeeLimit: d('0.0001'),
      );
      final txid = 'a' * 64;
      const action = 'funding-earlier-review';
      await service.journal.patch(intent, action, {
        'walletId': 'wallet',
        'txHash': txid,
        'raw': 'AQID',
        'size': '3',
        'broadcast': false,
      });
      engine.balance = d('0.5');
      var replays = 0;
      final fundingRunner = SwapOrchestrator(
        service: service,
        buildFunding: (_, _) async => fail('Do not replace signed funding'),
        fundingConfirmed: (_, _) async => false,
        fundingSeen: (_, _) async => false,
        broadcastFunding: (tx) async {
          replays++;
          expect(tx.txid, txid);
          expect(tx.raw, [1, 2, 3]);
          engine.balance = d('10');
          return tx.txid;
        },
      );
      addTearDown(fundingRunner.dispose);
      await expectLater(
        fundingRunner.executeSellFlow(
          intent: intent,
          arrrAmount: d('1'),
          signPending: (_) async => fail('Do not sign a replacement'),
        ),
        throwsA(isA<SwapQuoteChanged>()),
      );
      expect(replays, 1);
      final latest = (await store.find('wallet', intent.id))!;
      expect((latest.journal[action] as Map)['broadcast'], isTrue);
      expect(latest.journal['orderDispatch'], isNull);
    },
  );

  test(
    'uncertain cancellation with no known children stays in recovery',
    () async {
      final intent = await started(maker: true);
      final pending = intent.copyWith(
        status: SwapIntentStatus.settling,
        journal: {
          ...intent.journal,
          'remainderCancelled': true,
          'cancellationPending': true,
        },
      );
      await store.upsert(pending);
      engine.orderPhase = KdfOrderPhase.unknown;
      engine.children = [];
      final result = await orchestrator.reconcile(pending);
      expect(result.status, SwapIntentStatus.recoveryRequired);
      expect(result.limitOrderUuid, 'maker');
      expect(result.journal['cancellationPending'], isTrue);
      expect(engine.broadcasts, isEmpty);
    },
  );

  for (final phase in [
    KdfSwapPhase.refunded,
    KdfSwapPhase.refundPending,
    KdfSwapPhase.failed,
  ]) {
    test('$phase never collects a Stashi fee or creates a payout', () async {
      final intent = await started();
      engine.phase = phase;
      final result = await orchestrator.reconcile(intent);
      expect(result.status, isNot(SwapIntentStatus.completed));
      expect(engine.broadcasts, isEmpty);
    });
  }

  test(
    'a reported refund reserves funds until wallet history confirms it',
    () async {
      final intent = await started();
      const refund = KdfSwapExecution(
        uuid: 'fill',
        role: 'taker',
        phase: KdfSwapPhase.refunded,
      );
      engine.fills['fill'] = refund;
      final pending = await orchestrator.reconcile(intent);
      expect(pending.status, SwapIntentStatus.refundPending);
      expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));
      final free = engine.balance - intent.requestedPayAmount;
      expect(await service.currentLtcDepositBalance('wallet'), free);
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.ltc,
          address: 'destination',
          amount: free + d('0.00000001'),
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(engine.preparations, 0);
      expect(engine.broadcasts, isEmpty);

      engine.fills['fill'] = refund.withSettlement(refundConfirmed: true);
      final confirmed = await orchestrator.reconcile(pending);
      expect(confirmed.status, SwapIntentStatus.refunded);
      expect(await service.resumeIncompleteIntents('wallet'), isEmpty);
      expect(engine.broadcasts, isEmpty);
    },
  );

  test(
    'Max preserves a recovery budget and an unrelated order after restart',
    () async {
      final bid = await started(maker: true);
      final failed = (await started()).copyWith(
        status: SwapIntentStatus.recoveryRequired,
      );
      await store.upsert(SwapIntent.fromJson(failed.toJson()));
      final restarted = AtomicSwapService(engine: engine, intentStore: store);
      await restarted.withdrawAllLtc(walletId: 'wallet', address: 'recipient');
      final sent = engine.broadcasts.single;
      expect(
        sent.amount + sent.networkFee!,
        engine.balance - bid.requestedPayAmount - failed.requestedPayAmount,
      );
      expect(
        (await restarted.reload(failed)).status,
        SwapIntentStatus.recoveryRequired,
      );
    },
  );

  test(
    'a missing acknowledgement still reserves the approved sell budget',
    () async {
      final quote = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d('2'),
        price: d('0.02'),
        keepRelInSwapBalance: true,
      );
      final plan = await service.prepareAcceptedQuote(
        quote: quote,
        source: 'swapBalance',
        destination: 'funding-LTC',
      );
      final saved = plan.copyWith(
        status: SwapIntentStatus.recoveryRequired,
        journal: {'orderDispatch': 'pending'},
      );
      await store.upsert(saved);
      expect(
        await service.currentArrrBalance('wallet'),
        engine.balance - saved.requestedPayAmount,
      );
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.balance -
            quote.plan.feeAssessment!.additionalBalanceRequired(SwapAsset.ltc),
      );
      await store.upsert(
        SwapIntent.fromJson(saved.toJson()..remove('acceptedQuote')),
      );
      expect(await service.currentArrrBalance('wallet'), Decimal.zero);
      expect(await service.currentLtcDepositBalance('wallet'), Decimal.zero);
      expect(engine.dispatches, 0);
    },
  );

  test('resuming a failed negotiation releases both swap balances', () async {
    final saved = (await started()).copyWith(
      status: SwapIntentStatus.recoveryRequired,
    );
    await store.upsert(saved);
    expect(await service.currentArrrBalance('wallet'), Decimal.zero);
    expect(
      await service.fundingBalanceSnapshot('wallet', asset: SwapAsset.ltc),
      (
        available: engine.balance - saved.requestedPayAmount,
        held: saved.requestedPayAmount,
      ),
    );
    engine.fills['fill'] = KdfSwapExecution.fromResponse({
      'result': {
        'swap_type': 'TakerV1',
        'swap_data': {
          'uuid': 'fill',
          'my_order_uuid': 'order',
          'events': [
            for (final name in ['Started', 'NegotiateFailed', 'Finished'])
              {
                'event': {'type': name},
              },
          ],
        },
      },
    }, uuid: 'fill');

    expect(await orchestrator.resumeIncomplete('wallet'), isEmpty);
    expect((await service.reload(saved)).status, SwapIntentStatus.failed);
    expect(await service.currentArrrBalance('wallet'), engine.balance);
    expect(await service.currentLtcDepositBalance('wallet'), engine.balance);
    expect(engine.preparations, 0);
    expect(engine.broadcasts, isEmpty);
  });

  test('a contradictory failure cannot retire a signed delivery', () async {
    final saved = (await started()).copyWith(
      journal: {
        'payout-settlement': {'broadcast': false},
      },
    );
    await store.upsert(saved);
    engine.fills['fill'] = KdfSwapExecution.fromResponse({
      'type': 'Taker',
      'data': {
        'uuid': 'fill',
        'events': ['Started', 'NegotiateFailed', 'Finished'],
      },
    }, uuid: 'fill');
    final current = await orchestrator.reconcile(saved);
    expect(current.status, SwapIntentStatus.recoveryRequired);
    expect(current.hasSignedSettlement, isTrue);
    expect(await service.currentArrrBalance('wallet'), Decimal.zero);
    expect(engine.broadcasts, isEmpty);
  });

  test('a failed fill needs evidence that principal was never sent', () async {
    final intent = await started();
    engine.fills['fill'] = const KdfSwapExecution(
      uuid: 'fill',
      role: 'taker',
      phase: KdfSwapPhase.failed,
      events: ['TakerPaymentTransactionFailed', 'Finished'],
    );
    final unresolved = await orchestrator.reconcile(intent);
    expect(unresolved.status, SwapIntentStatus.recoveryRequired);
    expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));

    engine.fills['fill'] = KdfSwapExecution.fromResponse({
      'type': 'Taker',
      'data': {
        'uuid': 'fill',
        'events': ['StartFailed', 'Finished'],
      },
    }, uuid: 'fill');
    final failed = await orchestrator.reconcile(unresolved);
    expect(failed.status, SwapIntentStatus.failed);
    expect(await service.resumeIncompleteIntents('wallet'), isEmpty);
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'a filled maker order with no known fills still holds its reservation',
    () async {
      final intent = await started(maker: true);
      engine.children = [];
      engine.orderPhase = KdfOrderPhase.filled;
      final result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.recoveryRequired);
      expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));
      expect(engine.broadcasts, isEmpty);
    },
  );

  test('order and fill identities must match before settlement', () async {
    final intent = await started();
    engine.orderUuid = 'different-order';
    var result = await orchestrator.reconcile(intent);
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(result.childSwapUuids, isEmpty);
    expect(engine.preparations, 0);

    engine.orderUuid = null;
    engine.fills['fill'] = engine.fill('fill', orderUuid: 'different-order');
    result = await orchestrator.reconcile(result);
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(result.childSwapUuids, isEmpty);
    expect(engine.preparations, 0);
  });

  test(
    'a late timeout or cancellation cannot reopen a completed order',
    () async {
      final intent = await started();
      engine.confirmed = true;
      final finished = await orchestrator.reconcile(intent);
      expect(finished.status, SwapIntentStatus.completed);

      final timedOut = await service.markIntentFailed(
        intent,
        'Monitoring paused',
      );
      expect(timedOut.status, SwapIntentStatus.completed);
      final cancelled = await service.cancelIntent(intent);
      expect(cancelled.status, SwapIntentStatus.completed);
    },
  );

  test('unknown protocol receipt stops all automatic transfers', () async {
    final intent = await started();
    engine.protocol = null;
    final result = await orchestrator.reconcile(intent);
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(result.journal['settlementIssue'], 'protocolReceipt');
    expect(engine.broadcasts, isEmpty);
    engine.protocol = d('0.001287');
    engine.confirmed = true;
    final retried = await orchestrator.reconcile(result);
    expect(retried.status, SwapIntentStatus.completed);
    expect(retried.journal.containsKey('settlementIssue'), isFalse);
  });

  test('two fills cannot claim the same wallet-history credit', () async {
    final intent = await started();
    final receipt = 'ab' * 32;
    engine.children = ['half-1', 'half-2'];
    engine.fills = {
      'half-1': engine
          .fill('half-1', principal: '0.5', gross: '50', net: '49.99995')
          .withSettlement(receiveTxHash: receipt),
      'half-2': engine
          .fill('half-2', principal: '0.5', gross: '50', net: '49.99995')
          .withSettlement(receiveTxHash: receipt.toUpperCase()),
    };
    final result = await orchestrator.reconcile(intent);
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(engine.preparations, 0);
    expect(engine.broadcasts, isEmpty);
  });

  test('manual delivery releases proceeds and retains only the verified fee across restart', () async {
    final intent = await started();
    engine.expensiveAsset = SwapAsset.arrr;
    final failed = await orchestrator.reconcile(intent);
    expect(failed.canRequestManualSettlement, isTrue);
    final manual = await orchestrator.stopAutomaticSettlement(failed);
    expect(manual.hasPendingManualFee, isTrue);
    expect(engine.broadcasts.single.coin, 'LTC');
    expect(engine.broadcasts.single.amount, d('0.003713'));
    expect(await service.currentArrrBalance('wallet'), engine.balance);
    expect(
      await service.currentLtcDepositBalance('wallet'),
      engine.balance - d('0.003813'),
    );
    orchestrator.dispose();
    engine.confirmed = true;
    final restarted = SwapOrchestrator(
      service: AtomicSwapService(engine: engine, intentStore: store),
    );
    addTearDown(restarted.dispose);
    final done = await restarted.reconcile(manual);
    expect(done.status, SwapIntentStatus.cancelled);
    expect(done.settlementStopped, isTrue);
    expect(done.journal['fee-settlement'], containsPair('confirmed', true));
    expect(engine.broadcasts, hasLength(1));
  });

  test(
    'a fee above the transfer budget remains pending without holding proceeds',
    () async {
      final intent = await started();
      engine.expensiveAsset = SwapAsset.ltc;
      final failed = await orchestrator.reconcile(intent);
      final stopped = await orchestrator.stopAutomaticSettlement(failed);
      expect(stopped.status, SwapIntentStatus.recoveryRequired);
      expect(stopped.hasPendingManualFee, isTrue);
      expect(engine.broadcasts, isEmpty);
      expect(await service.currentArrrBalance('wallet'), engine.balance);
      engine.expensiveAsset = null;
      await orchestrator.reconcile(stopped, checkRecovery: true);
      expect(engine.broadcasts.single.coin, 'LTC');
    },
  );

  test(
    'a lost confirmation restores the reservation without immediate relay',
    () async {
      final pending = await orchestrator.reconcile(await started());
      engine.confirmed = true;
      engine.unindexed.add('LTC');
      final observed = await orchestrator.reconcile(pending);
      expect(await service.currentArrrBalance('wallet'), engine.balance);
      engine.unindexed.add('ARRR');
      final uncertain = await orchestrator.reconcile(observed);
      expect(uncertain.status, SwapIntentStatus.recoveryRequired);
      expect(
        await service.currentArrrBalance('wallet'),
        lessThan(engine.balance),
      );
      expect(engine.broadcasts, hasLength(2));
    },
  );

  test(
    'after three attempts only a recovery check can relay the signed fee again',
    () async {
      final pending = await orchestrator.reconcile(await started());
      const key = 'fee-settlement';
      await store.upsert(
        pending.copyWith(
          journal: {
            ...pending.journal,
            key: {
              ...pending.journal[key] as Map,
              'relayAttempts': 3,
              'lastAttemptAt': '2020-01-01T00:00:00Z',
            },
          },
        ),
      );
      engine.unindexed.add('LTC');
      engine.confirmed = true;
      await orchestrator.reconcile(pending);
      expect(engine.broadcasts, hasLength(2));
      await orchestrator.reconcile(pending, checkRecovery: true);
      await orchestrator.reconcile(pending, checkRecovery: true);
      expect(engine.broadcasts, hasLength(3));
      expect(engine.broadcasts.last.toJson(), engine.broadcasts[1].toJson());
      expect(engine.preparations, 2);
    },
  );

  for (final missing in ['ARRR', 'LTC']) {
    test(
      'only the missing $missing transfer is relayed again after restart',
      () async {
        final intent = await started();
        final pending = await orchestrator.reconcile(intent);
        final original = engine.broadcasts.singleWhere(
          (tx) => tx.coin == missing,
        );
        engine.unindexed.add(missing);
        engine.confirmed = true;
        final observed = await orchestrator.reconcile(pending);
        final confirmedKey = missing == 'ARRR'
            ? 'fee-settlement'
            : 'payout-settlement';
        expect(observed.journal[confirmedKey], containsPair('confirmed', true));
        expect(observed.status, SwapIntentStatus.recoveryRequired);
        expect(engine.broadcasts, hasLength(2));

        final key = missing == 'ARRR' ? 'payout-settlement' : 'fee-settlement';
        await store.upsert(
          observed.copyWith(
            journal: {
              ...observed.journal,
              key: {
                ...observed.journal[key] as Map,
                'lastAttemptAt': '2020-01-01T00:00:00Z',
              },
            },
          ),
        );
        orchestrator.dispose();
        final restarted = SwapOrchestrator(
          service: AtomicSwapService(engine: engine, intentStore: store),
        );
        addTearDown(restarted.dispose);
        await restarted.reconcile(observed);
        await restarted.reconcile(observed);
        expect(engine.broadcasts, hasLength(3));
        expect(engine.broadcasts.last.toJson(), original.toJson());
        expect(
          await service.currentFundingBalance(
            'wallet',
            asset: missing == 'ARRR' ? SwapAsset.ltc : SwapAsset.arrr,
          ),
          engine.balance,
        );
        expect(engine.preparations, 2);
        engine.unindexed.clear();
        expect(
          (await restarted.reconcile(observed)).status,
          SwapIntentStatus.completed,
        );
        expect(engine.broadcasts, hasLength(3));
      },
    );
  }

  test(
    'delivery and fee await confirmation; restart never repeats either payment',
    () async {
      final intent = await started();
      var result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.settling);
      expect(engine.broadcasts, hasLength(2));
      expect(engine.broadcasts.first.coin, 'ARRR');
      expect(engine.broadcasts.first.address, 'approved-arrr-destination');
      expect(engine.broadcasts.first.amount, d('99.9998'));
      expect(engine.broadcasts.last.coin, 'LTC');
      expect(engine.broadcasts.last.address, appTakerFeeRecipientLtcAddress);
      expect(result.journal['fill-settlement'], isA<Map<String, dynamic>>());
      expect(result.journal['payout-settlement'], isA<Map<String, dynamic>>());
      expect(result.journal['fee-settlement'], isA<Map<String, dynamic>>());

      orchestrator.dispose();
      final restarted = SwapOrchestrator(
        service: AtomicSwapService(engine: engine, intentStore: store),
      );
      addTearDown(restarted.dispose);
      engine.confirmed = true;
      result = await restarted.reconcile(result);
      expect(result.status, SwapIntentStatus.completed);
      expect(result.actualReceiveAmount, d('99.9998'));
      expect(engine.broadcasts, hasLength(2));
      expect(engine.preparations, 2);
    },
  );

  test(
    'two confirmed maker half fills stay in swap balance until order closes',
    () async {
      final intent = await started(maker: true);
      engine.children = ['half-1', 'half-2'];
      engine.fills = {
        for (final id in engine.children)
          id: engine.fill(id, principal: '0.5', gross: '50', net: '49.99995'),
      };
      engine.confirmed = true;
      var result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.limitOrderPlaced);
      expect(engine.broadcasts, isEmpty);
      expect(engine.preparations, 0);

      engine.orderPhase = KdfOrderPhase.cancelled;
      result = await orchestrator.reconcile(result);
      expect(result.status, SwapIntentStatus.completed);
      expect(engine.broadcasts, hasLength(1));
      expect(engine.broadcasts.single.coin, 'ARRR');
      expect(engine.broadcasts.single.amount, d('99.9998'));
      expect(result.actualPayAmount, d('1'));
      expect((result.journal['fill-settlement'] as Map)['fills'], [
        'half-1',
        'half-2',
      ]);
    },
  );

  test(
    'cancelling a paused maker buy delivers the confirmed partial fill',
    () async {
      final intent = await started(maker: true);
      engine.fills = {
        'fill': engine.fill(
          'fill',
          principal: '0.5',
          gross: '50',
          net: '49.9999',
        ),
      };
      engine.confirmed = true;
      engine.pauses = const [MakerPause.confirmations];
      final paused = await orchestrator.reconcile(intent);
      expect(paused.makerPauses, [MakerPause.confirmations]);
      expect(engine.broadcasts, isEmpty);

      final cancelled = await orchestrator.cancelIntent(paused);
      expect(cancelled.status, SwapIntentStatus.settling);
      expect(cancelled.makerPauses, isEmpty);
      final result = await orchestrator.reconcile(cancelled);

      expect(
        result.status,
        SwapIntentStatus.completed,
        reason: result.lastError,
      );
      expect(result.actualPayAmount, d('0.5'));
      expect(result.actualReceiveAmount, d('49.9998'));
      expect(engine.broadcasts.single.coin, 'ARRR');
      expect(engine.broadcasts.single.amount, d('49.9998'));
      expect(await orchestrator.resumeIncomplete('wallet'), isEmpty);
      expect(engine.broadcasts, hasLength(1));
    },
  );

  for (final (violation, gross, net) in [
    ('price', '49.99995', '49.99994'),
    ('receiving fee', '50.01', '50.00989999'),
  ]) {
    test(
      'a partial maker fill outside its $violation limit stays in recovery',
      () async {
        final intent = await started(maker: true);
        engine.fills = {
          'fill': engine.fill('fill', principal: '0.5', gross: gross, net: net),
        };

        final cancelled = await orchestrator.cancelIntent(intent);
        final result = await orchestrator.reconcile(cancelled);

        expect(result.status, SwapIntentStatus.recoveryRequired);
        expect(engine.preparations, 0);
        expect(engine.broadcasts, isEmpty);
      },
    );
  }

  test('two taker half fills settle one fee and one payout', () async {
    final intent = await started();
    engine.children = ['half-1', 'half-2'];
    engine.fills = {
      for (final id in engine.children)
        id: engine.fill(
          id,
          principal: '0.5',
          gross: '50',
          net: '49.99995',
          protocolAmount: '0.0006435',
        ),
    };
    engine.confirmed = true;
    final result = await orchestrator.reconcile(intent);
    expect(result.status, SwapIntentStatus.completed);
    expect(engine.broadcasts, hasLength(2));
    expect(engine.broadcasts.first.amount, d('99.9998'));
    expect(engine.broadcasts.last.amount, d('0.003713'));
    expect(result.actualPayAmount, d('1'));
    expect(engine.preparations, 2);
  });

  test(
    'a below-minimum confirmed fill broadcasts neither payout nor app fee',
    () async {
      final intent = await started();
      engine.fills = {'fill': engine.fill('fill', gross: '99', net: '98.9999')};
      final result = await orchestrator.reconcile(intent);
      expect(result.journal['settlementIssue'], 'belowMinimum');
      expect(result.status, SwapIntentStatus.recoveryRequired);
      expect(engine.broadcasts, isEmpty);
      expect(engine.preparations, 0);
    },
  );

  test(
    'two receiving-chain fees cannot bypass the aggregate accepted minimum',
    () async {
      final intent = await started();
      engine.children = ['half-1', 'half-2'];
      engine.fills = {
        for (final id in engine.children)
          id: engine.fill(
            id,
            principal: '0.5',
            gross: '50',
            net: '49.9999',
            protocolAmount: '0.0006435',
          ),
      };
      final result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.recoveryRequired);
      expect(engine.broadcasts, isEmpty);
      expect(engine.preparations, 0);
    },
  );

  for (final expensiveAsset in [SwapAsset.arrr, SwapAsset.ltc]) {
    test(
      'actual ${expensiveAsset.ticker} delivery cost above reserve prevents both sends',
      () async {
        final intent = await started();
        engine.expensiveAsset = expensiveAsset;
        final result = await orchestrator.reconcile(intent);
        expect(result.hasSignedSettlement, isFalse);
        expect(result.status, SwapIntentStatus.recoveryRequired);
        expect(engine.broadcasts, isEmpty);
      },
    );
  }

  test(
    'a cancelled closed order with no children is cancelled without transfers',
    () async {
      final intent = await started(maker: true);
      engine.children = [];
      engine.orderPhase = KdfOrderPhase.cancelled;
      final result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.cancelled);
      expect(engine.broadcasts, isEmpty);
      expect(engine.preparations, 0);
    },
  );

  test(
    'unconfirmed redemption remains pending and cannot trigger either transfer',
    () async {
      final intent = await started();
      engine.fills = {'fill': engine.fill('fill', receiveConfirmed: false)};
      final result = await orchestrator.reconcile(intent);
      expect(result.status, SwapIntentStatus.settling);
      expect(engine.broadcasts, isEmpty);
      expect(engine.preparations, 0);
    },
  );
}

class _Engine extends KdfSwapEngine {
  bool unfunded = false;
  bool confirmed = false;
  bool maker = false;
  List<MakerPause> pauses = const [];
  Decimal price = d('0.01');
  Decimal balance = d('10');
  Decimal? protocol = d('0.001287');
  String quotedProtocolFee = '0.001287';
  String arrClaimQuote = '0.0001';
  String arrWithdrawalEstimate = '0.0001';
  KdfSwapPhase phase = KdfSwapPhase.succeeded;
  KdfOrderPhase orderPhase = KdfOrderPhase.filled;
  String? orderUuid;
  SwapAsset? expensiveAsset;
  Decimal? ltcWithdrawalFee;
  ({Decimal payment, Decimal protocol})? takerDebits;
  List<String> children = ['fill'];
  Map<String, KdfSwapExecution> fills = {};
  Decimal creditBeforeSigning = Decimal.zero;
  int preparations = 0;
  int dispatches = 0;
  final List<PreparedKdfWithdrawal> broadcasts = [];
  final unindexed = <String>{};
  Future<KdfRecoveryReceipt> Function(String)? onRecover;
  bool recoveryCreditConfirmed = false;
  int recoveryCalls = 0;
  List<Map<String, dynamic>> attempts = [];
  bool running = false;
  bool wouldRefuse = false;
  bool claim = false;
  bool recoverable = true;
  List<Map<String, dynamic>> recordedBySwap = [];
  int previews = 0;
  String? confirmedHash;

  @override
  Future<KdfRecoveryStatus> recoveryStatus(
    KdfSwapExecution fill, {
    bool preview = false,
  }) async {
    if (preview) previews++;
    return KdfRecoveryStatus.fromJson({
      'uuid': fill.uuid,
      'role': fill.role,
      'version': 'legacy',
      'finished': true,
      'recoverable': recoverable,
      'recorded_by_swap': recordedBySwap,
      'recovery_running': running,
      'attempts': attempts,
      if (preview)
        'recovery_preview': wouldRefuse
            ? {'outcome': 'would_refuse', 'error': 'untrusted server text'}
            : {
                'outcome': 'would_send',
                'action': claim ? 'SpentOtherPayment' : 'RefundedMyPayment',
                'coin': claim ? fill.otherCoin : fill.myCoin,
              },
    }, fill);
  }

  @override
  Future<KdfRecoveryReceipt> recoverFunds(String uuid) {
    recoveryCalls++;
    return onRecover!(uuid);
  }

  @override
  Future<KdfSwapExecution> observeRecoveredFill(
    KdfSwapExecution fill,
    KdfRecoveryReceipt receipt,
  ) async => recoveryCreditConfirmed || receipt.txHash == confirmedHash
      ? fill.withSettlement(phase: KdfSwapPhase.refunded, refundConfirmed: true)
      : fill;

  @override
  Future<T> withWallet<T>(String walletId, Future<T> Function() action) =>
      action();
  @override
  Future<void Function()> retainWallet(String walletId) async => () {};
  @override
  Future<void> activatePair(SwapPair pair) async {}
  @override
  Future<void> activateAsset(SwapAsset asset) async {}
  @override
  Future<void> validateAddress(SwapAsset asset, String address) async {}
  @override
  Future<Decimal> coinBalance(SwapAsset asset) async => balance;
  @override
  Future<String> placeRemainderBuyLimitPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) async => 'maker-${++dispatches}';
  @override
  Future<String> startMarketBuyPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) async {
    dispatches++;
    return 'order';
  }

  KdfOrderbook? book;

  @override
  Future<KdfOrderbook> loadOrderbook(SwapPair pair) async =>
      book ??
      KdfOrderbook(
        asks: [
          SwapOrderbookLevel(priceLtcPerArrr: price, arrrAmount: d('1000')),
        ],
        bids: [
          SwapOrderbookLevel(priceLtcPerArrr: price, arrrAmount: d('1000')),
        ],
      );
  @override
  Future<Map<String, dynamic>> tradePreimageForPlan(
    SwapPlan plan, {
    required SwapPair pair,
  }) async {
    if (unfunded) {
      throw const KdfSwapEngineException('funding required', {
        'error_type': 'NotSufficientBalance',
      });
    }
    final buy = plan.side == SwapSide.buyArrr;
    return {
      'result': {
        'taker_fee': _fee(buy ? 'LTC' : 'ARRR', quotedProtocolFee, false),
        'base_coin_fee': _fee('ARRR', buy ? arrClaimQuote : '0.0001', buy),
        'rel_coin_fee': _fee('LTC', '0.0001', !buy),
        'fee_to_send_taker_fee': _fee(buy ? 'LTC' : 'ARRR', '0.0001', false),
      },
    };
  }

  @override
  Future<Map<String, dynamic>> tradePreimageForLimit({
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal priceRelPerArrr,
  }) async {
    if (unfunded) {
      throw const KdfSwapEngineException('funding required', {
        'error_type': 'NotSufficientBalance',
      });
    }
    return {
      'result': {
        'base_coin_fee': _fee('ARRR', '0.0001', true),
        'rel_coin_fee': _fee('LTC', '0.0001', false),
      },
    };
  }

  Map<String, dynamic> _fee(String coin, String amount, bool fromVolume) => {
    'coin': coin,
    'amount': amount,
    'paid_from_trading_vol': fromVolume,
  };
  @override
  Future<Decimal> estimateWithdrawalFee(SwapAsset asset) async =>
      d(asset == SwapAsset.arrr ? arrWithdrawalEstimate : '0.0001');
  @override
  Future<String> getDepositAddress(SwapAsset asset) async =>
      'funding-${asset.ticker}';
  @override
  Future<String> placeSellLimit({
    required Decimal arrrAmount,
    required Decimal priceLtcPerArrr,
    SwapPair pair = SwapPair.arrrLtc,
  }) async => 'sell-${++dispatches}';

  Map<String, dynamic> orderFields = {};

  @override
  Future<Map<String, dynamic>> myOrders() async => {
    'result': {
      'maker_orders': {
        'maker': {
          'uuid': 'maker',
          'base': 'LTC',
          'rel': 'ARRR',
          'max_base_vol': '1',
          'available_amount': '1',
          'matches': <String, dynamic>{},
          'started_swaps': children,
          'cancellable': true,
          ...orderFields,
        },
      },
    },
  };

  @override
  Future<KdfOrderSnapshot> inspectOrder(String uuid) async => KdfOrderSnapshot(
    uuid: orderUuid ?? uuid,
    role: maker ? 'maker' : 'taker',
    phase: orderPhase,
    pauses: pauses,
    startedSwaps: children,
    cancellable: orderPhase == KdfOrderPhase.active,
  );
  @override
  Future<void> cancelOrder(String uuid) async {
    orderPhase = KdfOrderPhase.cancelled;
  }

  @override
  Future<KdfSwapExecution> inspectSwap(String uuid) async =>
      fills[uuid] ?? fill(uuid);

  @override
  Future<({Decimal payment, Decimal protocol})?> confirmedTakerDebits(
    KdfSwapExecution fill,
    SwapAsset payAsset,
  ) async => takerDebits;

  KdfSwapExecution fill(
    String uuid, {
    String principal = '1',
    String gross = '100',
    String net = '99.9999',
    String? protocolAmount,
    bool receiveConfirmed = true,
    String? orderUuid,
  }) => KdfSwapExecution(
    uuid: uuid,
    phase: phase,
    role: maker ? 'maker' : 'taker',
    myCoin: 'LTC',
    myAmount: d(principal),
    otherCoin: 'ARRR',
    otherAmount: d(gross),
    protocolFee: maker
        ? Decimal.zero
        : protocolAmount == null
        ? protocol
        : d(protocolAmount),
    netReceivedAmount: d(net),
    receiveConfirmed: receiveConfirmed,
    orderUuid: orderUuid,
  );

  @override
  Future<PreparedKdfWithdrawal> prepareWithdrawal({
    required SwapAsset asset,
    required String address,
    Decimal? amount,
    bool max = false,
  }) async {
    preparations++;
    balance += creditBeforeSigning;
    return PreparedKdfWithdrawal(
      coin: asset.ticker,
      address: address,
      amount: max ? balance - d('0.0001') : amount!,
      txHex: preparations.toRadixString(16).padLeft(2, '0'),
      txHash: preparations.toRadixString(16).padLeft(64, '0'),
      networkFee:
          (asset == SwapAsset.ltc ? ltcWithdrawalFee : null) ??
          d(expensiveAsset == asset ? '0.0002' : '0.0001'),
    );
  }

  @override
  Future<String> broadcastWithdrawal(PreparedKdfWithdrawal transaction) async {
    broadcasts.add(transaction);
    return transaction.txHash;
  }

  @override
  Future<KdfWithdrawalObservation> withdrawalStatus(
    PreparedKdfWithdrawal transaction,
  ) async =>
      !unindexed.contains(transaction.coin) &&
          broadcasts.any((entry) => entry.txHash == transaction.txHash)
      ? confirmed
            ? KdfWithdrawalObservation.confirmed
            : KdfWithdrawalObservation.broadcast
      : KdfWithdrawalObservation.unknown;
}
