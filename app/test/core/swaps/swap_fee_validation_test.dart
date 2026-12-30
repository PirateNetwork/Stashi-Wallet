import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_execution_journal.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';

Decimal _d(String value) => Decimal.parse(value);

void main() {
  late _Engine engine;
  late InMemorySwapIntentStore store;
  late AtomicSwapService service;

  setUp(() {
    engine = _Engine();
    store = InMemorySwapIntentStore();
    service = AtomicSwapService(engine: engine, intentStore: store);
  });

  for (final pair in SwapPair.values) {
    for (final side in SwapSide.values) {
      test(
        '${pair.name} ${side.name}: uses executed protocol receipt, not quoted percentage',
        () async {
          final intent = _intent(pair: pair, side: side);
          final pay = side == SwapSide.buyArrr ? pair.relAsset : SwapAsset.arrr;
          final receive = side == SwapSide.buyArrr
              ? SwapAsset.arrr
              : pair.relAsset;
          final assessment = await service.assessFill(
            intent,
            _fill(pair: pair, side: side),
          );

          expect(assessment.payAsset, pay);
          expect(assessment.appFeeRecipient, pay.appFeeRecipient);
          expect(assessment.protocolFee.amount, _d('0.0015'));
          expect(assessment.appFee.amount, _d('0.0035'));
          expect(assessment.totalServiceFee.amount, _d('0.005'));
          // Only this fill's observed receive-chain cost plus approved delivery.
          // Its principal must not pay the quoted protocol/miner estimates twice.
          expect(assessment.receiveDeduction(receive), _d('0.0003'));
          expect(assessment.networkFees.map((entry) => entry.source), [
            'executed_receive',
            'delivery',
          ]);
        },
      );
    }
  }

  test(
    'unknown actual protocol fee cannot be replaced by preimage estimate',
    () async {
      await expectLater(
        service.assessFill(_intent(), _fill(protocol: null)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('protocol fee'),
          ),
        ),
      );
      expect(engine.dispatches, 0);
    },
  );

  test(
    'matched gross amount without observed receiving credit is not settlement',
    () async {
      await expectLater(
        service.assessFill(_intent(), _fill(net: null)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('received amount'),
          ),
        ),
      );
    },
  );

  test(
    'observed protocol minimum above total service cap stops app collection',
    () async {
      await expectLater(
        service.assessFill(_intent(), _fill(protocol: '0.00500001')),
        throwsA(isA<SwapFeePolicyException>()),
      );
    },
  );

  test(
    'maker success has zero service fee even when a quote was taker-priced',
    () async {
      final fee = await service.assessFill(
        _intent(),
        _fill(maker: true, protocol: null),
      );
      expect(fee.isMaker, isTrue);
      expect(fee.protocolFee.amount, Decimal.zero);
      expect(fee.appFee.amount, Decimal.zero);
      expect(fee.totalServiceFee.amount, Decimal.zero);
    },
  );

  test(
    'two half fills settle one service cap and one delivery transaction',
    () async {
      final fee = await service.assessFills(_intent(), [
        _fill(
          uuid: 'first',
          principal: '0.5',
          gross: '50',
          net: '49.9999',
          protocol: '0.00075',
        ),
        _fill(
          uuid: 'second',
          principal: '0.5',
          gross: '50',
          net: '49.9999',
          protocol: '0.00075',
        ),
      ]);
      expect(fee.executedPayAmount, Decimal.one);
      expect(fee.protocolFee.amount, _d('0.0015'));
      expect(fee.appFee.amount, _d('0.0035'));
      expect(fee.receiveDeduction(SwapAsset.arrr), _d('0.0003'));
      expect(
        fee.networkFees.where((entry) => entry.source == 'delivery'),
        hasLength(1),
      );
    },
  );

  test('duplicate child IDs cannot inflate an aggregate settlement', () async {
    await expectLater(
      service.assessFills(_intent(), [_fill(), _fill()]),
      throwsStateError,
    );
  });

  test('a reported maker protocol fee is not silently labelled zero', () async {
    await expectLater(
      service.assessFills(_intent(), [_fill(maker: true)]),
      throwsStateError,
    );
  });

  test(
    'an unconfirmed redemption cannot be used to collect the aggregate fee',
    () async {
      await expectLater(
        service.assessFills(_intent(), [_fill(confirmed: false)]),
        throwsStateError,
      );
    },
  );

  test(
    'unknown child role cannot receive maker exemption or taker treatment',
    () async {
      const unknown = KdfSwapExecution(
        uuid: 'unknown',
        phase: KdfSwapPhase.succeeded,
        myCoin: 'LTC',
        otherCoin: 'ARRR',
        receiveConfirmed: true,
      );
      await expectLater(
        service.assessFills(_intent(), [unknown]),
        throwsStateError,
      );
    },
  );

  test(
    'a prepared order can be cancelled until dispatch is recorded',
    () async {
      final prepared = _intent();
      await store.upsert(prepared);
      expect(
        SwapUnfilledCancellation.forIntent(prepared),
        SwapUnfilledCancellation.available,
      );
      expect(
        SwapUnfilledCancellation.forIntent(
          prepared.copyWith(journal: {'orderDispatch': 'pending'}),
        ),
        SwapUnfilledCancellation.unavailable,
      );
      expect(
        (await service.cancelIntent(prepared)).status,
        SwapIntentStatus.cancelled,
      );
      expect(engine.dispatches, 0);
    },
  );

  test(
    'cancelled durable record cannot dispatch from a stale prepared object',
    () async {
      final prepared = _intent();
      await store.upsert(prepared.copyWith(status: SwapIntentStatus.cancelled));

      await expectLater(
        service.dispatch(prepared, maker: false),
        throwsStateError,
      );
      expect(engine.dispatches, 0);
      expect(
        (await store.find(prepared.walletId, prepared.id))!.status,
        SwapIntentStatus.cancelled,
      );
    },
  );

  test(
    'cancellation cannot erase a dispatch checkpoint created after its read',
    () async {
      final racingStore = _BeforeUpdateStore();
      final racingService = AtomicSwapService(
        engine: engine,
        intentStore: racingStore,
      );
      final prepared = _intent();
      await racingStore.upsert(prepared);
      racingStore.beforeUpdate = () async {
        await racingService.dispatch(prepared, maker: false);
      };

      await expectLater(racingService.cancelIntent(prepared), throwsStateError);
      final result = (await racingStore.find(prepared.walletId, prepared.id))!;
      expect(result.marketSwapUuid, 'unexpected-order');
      expect(result.status, isNot(SwapIntentStatus.cancelled));
      expect(engine.dispatches, 1);
    },
  );

  test(
    'cancelling a partial remainder preserves children for settlement',
    () async {
      final placed = _intent().copyWith(
        status: SwapIntentStatus.limitOrderPlaced,
        limitOrderUuid: 'limit',
        childSwapUuids: ['earlier-fill'],
      );
      await store.upsert(placed);
      engine.order = const KdfOrderSnapshot(
        uuid: 'limit',
        phase: KdfOrderPhase.active,
        cancellable: true,
        startedSwaps: ['current-fill'],
      );

      final cancelled = await service.cancelIntent(placed);
      expect(engine.cancellations, ['limit']);
      expect(cancelled.status, SwapIntentStatus.settling);
      expect(
        cancelled.childSwapUuids,
        containsAll(['earlier-fill', 'current-fill']),
      );
      expect(cancelled.journal['remainderCancelled'], isTrue);
      expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));
    },
  );

  test('an acknowledged closed remainder can resume after cancellation response was lost', () async {
    final placed = _intent().copyWith(
      status: SwapIntentStatus.limitOrderPlaced,
      limitOrderUuid: 'limit',
    );
    await store.upsert(placed);
    engine.order = const KdfOrderSnapshot(
      uuid: 'limit',
      phase: KdfOrderPhase.cancelled,
      startedSwaps: ['fill'],
    );

    final cancelled = await service.cancelIntent(placed);
    expect(engine.cancellations, isEmpty);
    expect(cancelled.status, SwapIntentStatus.settling);
    expect(cancelled.childSwapUuids, ['fill']);
  });

  test(
    'a child matched during cancellation remains pinned for settlement',
    () async {
      final placed = _intent().copyWith(
        status: SwapIntentStatus.limitOrderPlaced,
        limitOrderUuid: 'limit',
      );
      await store.upsert(placed);
      engine.order = const KdfOrderSnapshot(
        uuid: 'limit',
        phase: KdfOrderPhase.active,
        cancellable: true,
      );
      engine.afterCancel = () {
        engine.order = const KdfOrderSnapshot(
          uuid: 'limit',
          phase: KdfOrderPhase.cancelled,
          startedSwaps: ['matched-during-cancel'],
        );
      };
      final result = await service.cancelIntent(placed);
      expect(result.status, SwapIntentStatus.settling);
      expect(result.childSwapUuids, ['matched-during-cancel']);
      expect(result.journal['cancellationPending'], isFalse);
      expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));
    },
  );

  test('unknown post-cancellation status preserves recovery record and reserved funds', () async {
    final placed = _intent().copyWith(
      status: SwapIntentStatus.limitOrderPlaced,
      limitOrderUuid: 'limit',
    );
    await store.upsert(placed);
    engine.order = const KdfOrderSnapshot(
      uuid: 'limit',
      phase: KdfOrderPhase.active,
      cancellable: true,
    );
    engine.afterCancel = () {
      engine.order = const KdfOrderSnapshot(
        uuid: 'limit',
        phase: KdfOrderPhase.unknown,
      );
    };
    await expectLater(service.cancelIntent(placed), throwsStateError);
    final result = (await store.find('wallet', placed.id))!;
    expect(result.status, SwapIntentStatus.recoveryRequired);
    expect(result.limitOrderUuid, 'limit');
    expect(result.journal['remainderCancelled'], isTrue);
    expect(result.journal['cancellationPending'], isTrue);
    expect(await service.resumeIncompleteIntents('wallet'), hasLength(1));
  });

  test(
    'a withdrawal outside the trading pair leaves the order intact',
    () async {
      final order = _intent().copyWith(
        status: SwapIntentStatus.recoveryRequired,
        marketSwapUuid: 'closed',
        childSwapUuids: ['fill'],
      );
      await store.upsert(order);
      await service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.varrr,
        address: 'recipient',
        amount: Decimal.one,
      );
      expect(engine.broadcasts, hasLength(1));
      expect((await service.reload(order)).toJson(), order.toJson());
    },
  );

  test('an uncertain order dispatch blocks a recovery withdrawal', () async {
    await store.upsert(
      _intent().copyWith(journal: {'orderDispatch': 'pending acknowledgement'}),
    );
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: Decimal.one,
      ),
      throwsA(isA<SwapFundsReserved>()),
    );
    expect(engine.preparations, 0);
    expect(engine.broadcasts, isEmpty);
  });

  test(
    'closed confirmed trade with unverifiable fees permits explicit recovery',
    () async {
      final original = _intent().copyWith(
        status: SwapIntentStatus.recoveryRequired,
        marketSwapUuid: 'closed',
        childSwapUuids: ['fill'],
      );
      await store.upsert(original);
      engine.order = const KdfOrderSnapshot(
        uuid: 'closed',
        phase: KdfOrderPhase.filled,
        startedSwaps: ['fill'],
      );
      engine.execution = _fill(protocol: null);
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.ltc,
          address: 'recipient',
          amount: _d('0.01'),
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(engine.preparations, 0);
      expect(
        (await service.reload(original)).status,
        SwapIntentStatus.recoveryRequired,
      );
      await service.stopAutomaticSettlement(original);
      expect(engine.preparations, 0);
      expect(engine.broadcasts, isEmpty);
      await service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.arrr,
        address: 'recipient',
        amount: Decimal.one,
      );
      final abandoned = (await store.find('wallet', original.id))!;
      expect(abandoned.status, SwapIntentStatus.cancelled);
      expect(abandoned.journal['automaticSettlementAbandoned'], isTrue);
      expect(engine.broadcasts, hasLength(1));
      expect(engine.broadcasts.single.address, 'recipient');
    },
  );

  test('a newly discovered fill invalidates the recovery review', () async {
    final reviewed = _intent().copyWith(
      status: SwapIntentStatus.recoveryRequired,
      marketSwapUuid: 'closed',
      childSwapUuids: ['fill'],
    );
    await store.upsert(reviewed);
    engine.order = const KdfOrderSnapshot(
      uuid: 'closed',
      phase: KdfOrderPhase.filled,
      startedSwaps: ['fill', 'another'],
    );
    await expectLater(
      service.stopAutomaticSettlement(reviewed),
      throwsStateError,
    );
    expect((await service.reload(reviewed)).settlementStopped, isFalse);
    await store.upsert(
      reviewed.copyWith(
        journal: {
          'payout-settlement': {'broadcast': false},
        },
      ),
    );
    await expectLater(
      service.stopAutomaticSettlement(reviewed),
      throwsA(isA<SwapRecoveryNotReady>()),
    );
    expect((await service.reload(reviewed)).settlementStopped, isFalse);
  });

  test('a live matched HTLC cannot be abandoned for manual recovery', () async {
    final original = _intent().copyWith(
      status: SwapIntentStatus.recoveryRequired,
      marketSwapUuid: 'closed',
      childSwapUuids: ['fill'],
    );
    await store.upsert(original);
    engine.order = const KdfOrderSnapshot(
      uuid: 'closed',
      phase: KdfOrderPhase.filled,
      startedSwaps: ['fill'],
    );
    engine.execution = const KdfSwapExecution(
      uuid: 'fill',
      phase: KdfSwapPhase.funding,
    );
    await expectLater(
      service.stopAutomaticSettlement(original),
      throwsStateError,
    );
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.arrr,
        address: 'recipient',
        amount: Decimal.one,
      ),
      throwsA(isA<SwapFundsReserved>()),
    );
    expect(
      (await store.find('wallet', original.id))!.status,
      SwapIntentStatus.recoveryRequired,
    );
    expect(engine.broadcasts, isEmpty);
  });

  for (final observation in const [
    KdfSwapExecution(uuid: 'fill', phase: KdfSwapPhase.refunded),
    KdfSwapExecution(
      uuid: 'fill',
      phase: KdfSwapPhase.failed,
      events: ['Started', 'TakerPaymentTransactionFailed', 'Finished'],
    ),
    KdfSwapExecution(
      uuid: 'fill',
      phase: KdfSwapPhase.failed,
      events: ['Aborted', 'Finished'],
    ),
  ]) {
    test(
      'ambiguous ${observation.phase}/${observation.events} cannot release a legacy swap reserve',
      () async {
        final original = _intent().copyWith(
          status: SwapIntentStatus.recoveryRequired,
          marketSwapUuid: 'closed',
          childSwapUuids: ['fill'],
        );
        await store.upsert(original);
        engine.order = const KdfOrderSnapshot(
          uuid: 'closed',
          phase: KdfOrderPhase.filled,
          startedSwaps: ['fill'],
        );
        engine.execution = observation;
        await expectLater(
          service.stopAutomaticSettlement(original),
          throwsStateError,
        );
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
        expect(engine.broadcasts, isEmpty);
      },
    );
  }

  test(
    'an existing signed payout prevents abandoning automatic settlement',
    () async {
      final original = _intent().copyWith(
        status: SwapIntentStatus.recoveryRequired,
        marketSwapUuid: 'closed',
        journal: {
          'payout-settlement': {'broadcast': false},
        },
      );
      await store.upsert(original);
      engine.order = const KdfOrderSnapshot(
        uuid: 'closed',
        phase: KdfOrderPhase.filled,
        startedSwaps: ['fill'],
      );
      engine.execution = _fill(protocol: null);
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.arrr,
          address: 'recipient',
          amount: Decimal.one,
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(
        (await store.find(
          'wallet',
          original.id,
        ))!.journal['automaticSettlementAbandoned'],
        isNull,
      );
      expect(engine.broadcasts, isEmpty);
    },
  );

  test(
    'filled order without discoverable children cannot be assumed recovered',
    () async {
      final original = _intent().copyWith(
        status: SwapIntentStatus.recoveryRequired,
        marketSwapUuid: 'closed',
      );
      await store.upsert(original);
      engine.order = const KdfOrderSnapshot(
        uuid: 'closed',
        phase: KdfOrderPhase.filled,
      );
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.arrr,
          address: 'recipient',
          amount: Decimal.one,
        ),
        throwsA(isA<SwapFundsReserved>()),
      );
      expect(engine.broadcasts, isEmpty);
    },
  );

  test('fresh review binds a changed payout address and retains funding checkpoints', () async {
    final original = _intent(side: SwapSide.sellArrr).copyWith(
      destinationLtcAddress: 'old-recipient',
      journal: {
        'funding-original': {'txHash': 'saved'},
      },
    );
    await store.upsert(original);
    final updated = await service.prepareAcceptedQuote(
      quote: original.acceptedQuote!,
      destination: 'new-recipient',
      existing: original,
    );
    expect(updated.destinationRelAddress, 'new-recipient');
    expect(updated.journal['funding-original'], {'txHash': 'saved'});
  });

  test('a signed withdrawal cannot be repurposed as a swap', () async {
    engine.loseBroadcastAcknowledgement = true;
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'withdrawal-recipient',
        amount: Decimal.one,
      ),
      throwsA(isA<KdfSwapEngineException>()),
    );
    final saved = (await store.load('wallet')).single;
    final proposed = _intent(side: SwapSide.sellArrr);
    await expectLater(
      service.prepareAcceptedQuote(
        quote: proposed.acceptedQuote!,
        destination: 'swap-recipient',
        existing: saved,
      ),
      throwsStateError,
    );
    final current = (await store.load('wallet')).single;
    expect(current.status, SwapIntentStatus.recoveryRequired);
    expect(current.destinationRelAddress, 'withdrawal-recipient');
    expect(current.journal, saved.journal);
  });

  test(
    'invalid vARRR recipient is rejected before saving or dispatching a trade',
    () async {
      final proposed = _intent(
        pair: SwapPair.arrrVarrr,
        side: SwapSide.sellArrr,
      );
      engine.invalidAddress = 'invalid-varrr-recipient';
      await expectLater(
        service.prepareAcceptedQuote(
          quote: proposed.acceptedQuote!,
          destination: engine.invalidAddress,
        ),
        throwsA(isA<KdfSwapEngineException>()),
      );
      expect(engine.validated.single.asset, SwapAsset.varrr);
      expect(engine.validated.single.address, engine.invalidAddress);
      expect(await store.load(proposed.walletId), isEmpty);
      expect(engine.dispatches, 0);
      expect(engine.preparations, 0);
    },
  );

  test(
    'review validates the exact receiving and hardcoded fee destinations',
    () async {
      final proposed = _intent();
      await service.prepareAcceptedQuote(
        quote: proposed.acceptedQuote!,
        receivingAddress: 'shown-arrr-recipient',
      );
      expect(engine.validated, [
        (asset: SwapAsset.arrr, address: 'shown-arrr-recipient'),
        (asset: SwapAsset.ltc, address: appTakerFeeRecipientLtcAddress),
      ]);
    },
  );

  test('a cancelled or dispatch-pending intent cannot be resurrected by a new quote', () async {
    final original = _intent();
    for (final unavailable in [
      original.copyWith(status: SwapIntentStatus.cancelled),
      original.copyWith(journal: {'orderDispatch': 'pending'}),
    ]) {
      await store.upsert(unavailable);
      await expectLater(
        service.prepareAcceptedQuote(
          quote: original.acceptedQuote!,
          existing: original,
          receivingAddress: 'recipient',
        ),
        throwsStateError,
      );
    }
  });

  test('cancellation during re-review is rechecked under serialized storage update', () async {
    final racingStore = _BeforeUpdateStore();
    final racingService = AtomicSwapService(
      engine: engine,
      intentStore: racingStore,
    );
    final original = _intent();
    await racingStore.upsert(original);
    racingStore.beforeUpdate = () async {
      await racingService.cancelIntent(original);
    };
    await expectLater(
      racingService.prepareAcceptedQuote(
        quote: original.acceptedQuote!,
        existing: original,
        receivingAddress: 'recipient',
      ),
      throwsStateError,
    );
    expect(
      (await racingStore.find('wallet', original.id))!.status,
      SwapIntentStatus.cancelled,
    );
  });

  test('vARRR withdrawal activates its own coin across restart', () async {
    await service.withdrawFundingAsset(
      walletId: 'wallet',
      asset: SwapAsset.varrr,
      address: 'recipient',
      amount: Decimal.one,
    );
    final saved = (await store.load('wallet')).single;
    expect(saved.pair, SwapPair.arrrVarrr);
    expect(saved.plan.pair, SwapPair.arrrVarrr);
    expect(saved.journal['withdrawalAmount'], '1');
    expect(saved.journal['withdrawalMax'], isFalse);
    expect(engine.activatedAssets, [SwapAsset.varrr]);

    engine.activatedAssets.clear();
    await service.activateIntent(saved);
    expect(engine.activatedAssets, [SwapAsset.varrr]);
    expect(engine.activated, isEmpty);
  });

  test('failed withdrawal preparation leaves no pending withdrawal', () async {
    engine.failPreparation = true;
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: Decimal.one,
      ),
      throwsA(isA<KdfSwapEngineException>()),
    );
    expect(await store.load('wallet'), isEmpty);
    expect(engine.broadcasts, isEmpty);

    engine.failPreparation = false;
    final restarted = AtomicSwapService(engine: engine, intentStore: store);
    await restarted.withdrawFundingAsset(
      walletId: 'wallet',
      asset: SwapAsset.ltc,
      address: 'recipient',
      amount: _d('0.5'),
    );
    expect(engine.broadcasts.single.amount, _d('0.5'));
  });

  test('exact withdrawals must use whole atomic units', () async {
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.arrr,
        address: 'recipient',
        amount: _d('1.000000001'),
      ),
      throwsArgumentError,
    );
    expect(engine.preparations, 0);
    expect(await store.load('wallet'), isEmpty);
  });

  for (final checkRecovery in [true, false]) {
    test(
      'legacy unsigned withdrawal is cleared by '
      '${checkRecovery ? 'checking recovery' : 'withdrawing a different amount'}',
      () async {
        final draft = _intent(side: SwapSide.sellArrr).copyWith(
          destinationLtcAddress: 'recipient',
          status: SwapIntentStatus.recoveryRequired,
          journal: {
            'recoveryWithdrawal': true,
            'asset': SwapAsset.ltc.ticker,
            'withdrawalMax': false,
            'withdrawalAmount': '1',
          },
        );
        await store.upsert(SwapIntent.fromJson(draft.toJson()));
        if (checkRecovery) {
          final orchestrator = SwapOrchestrator(service: service);
          addTearDown(orchestrator.dispose);
          final recovered = await orchestrator.reconcile(draft);
          expect(recovered.status, SwapIntentStatus.cancelled);
          expect(engine.activatedAssets, isEmpty);
          expect(engine.broadcasts, isEmpty);
        }

        await service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.ltc,
          address: 'recipient',
          amount: _d('0.5'),
        );
        expect(
          (await service.reload(draft)).status,
          SwapIntentStatus.cancelled,
        );
        expect(engine.broadcasts.single.amount, _d('0.5'));
      },
    );
  }

  test('same pending exact withdrawal resumes its original bytes', () async {
    await service.withdrawFundingAsset(
      walletId: 'wallet',
      asset: SwapAsset.ltc,
      address: 'recipient',
      amount: Decimal.one,
    );
    final original = (await store.load('wallet'))
        .single
        .journal['recoveryDelivery'];
    final restarted = AtomicSwapService(engine: engine, intentStore: store);
    await restarted.withdrawFundingAsset(
      walletId: 'wallet',
      asset: SwapAsset.ltc,
      address: 'recipient',
      amount: Decimal.one,
    );

    expect(engine.preparations, 1);
    expect(engine.broadcasts, hasLength(1));
    expect(
      (await store.load('wallet')).single.journal['recoveryDelivery'],
      original,
    );
  });

  test('a missing broadcast acknowledgement cannot authorize a different withdrawal', () async {
    engine.loseBroadcastAcknowledgement = true;
    await expectLater(
      service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: Decimal.one,
      ),
      throwsA(isA<KdfSwapEngineException>()),
    );
    final record = (await store.load('wallet')).single;
    final restarted = AtomicSwapService(engine: engine, intentStore: store);
    final orchestrator = SwapOrchestrator(service: restarted);
    addTearDown(orchestrator.dispose);
    engine.withdrawalIndexed = false;
    expect(
      (await orchestrator.reconcile(record)).status,
      SwapIntentStatus.recoveryRequired,
    );
    await expectLater(
      restarted.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: _d('2'),
      ),
      throwsStateError,
    );
    await expectLater(
      restarted.withdrawAllLtc(walletId: 'wallet', address: 'recipient'),
      throwsStateError,
    );
    await expectLater(
      restarted.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'different',
        amount: Decimal.one,
      ),
      throwsStateError,
    );
    expect(
      (await restarted.reload(record)).journal[SwapIntent.recoveryDeliveryKey],
      record.journal[SwapIntent.recoveryDeliveryKey],
    );
    expect(engine.preparations, 1);
    expect(engine.broadcasts, hasLength(1));
    engine.withdrawalIndexed = true;
    expect(
      (await orchestrator.reconcile(record)).status,
      SwapIntentStatus.settling,
    );
    expect(engine.broadcasts, hasLength(1));
  });

  test(
    'max withdrawal identity survives restart without becoming an exact amount',
    () async {
      await service.withdrawFundingAsset(
        walletId: 'wallet',
        asset: SwapAsset.ltc,
        address: 'recipient',
        amount: null,
      );
      final saved = (await store.load('wallet')).single;
      expect(saved.journal['withdrawalMax'], isTrue);
      expect(saved.journal.containsKey('withdrawalAmount'), isFalse);
      await service.withdrawAllLtc(walletId: 'wallet', address: 'recipient');
      await expectLater(
        service.withdrawFundingAsset(
          walletId: 'wallet',
          asset: SwapAsset.ltc,
          address: 'recipient',
          amount: _d('2'),
        ),
        throwsStateError,
      );
      expect(engine.preparations, 1);
      expect(engine.broadcasts, hasLength(1));
    },
  );
}

SwapIntent _intent({
  SwapPair pair = SwapPair.arrrLtc,
  SwapSide side = SwapSide.buyArrr,
}) {
  final buy = side == SwapSide.buyArrr;
  final pay = buy ? pair.relAsset : SwapAsset.arrr;
  final receive = buy ? SwapAsset.arrr : pair.relAsset;
  final fee = const SwapFeePolicy().assessExecuted(
    payAsset: pay,
    executedPayAmount: Decimal.one,
    protocolFee: SwapFeeAmount(
      asset: pay,
      amount: _d('0.0013'),
      kind: SwapFeeKind.protocol,
    ),
    networkFees: [
      SwapFeeAmount(
        asset: pay,
        amount: _d('0.0007'),
        source: 'quoted_pay_cost',
      ),
      SwapFeeAmount(
        asset: receive,
        amount: _d('0.0008'),
        paidFromTradingVolume: true,
        source: 'quoted_receive_cost',
      ),
      SwapFeeAmount(
        asset: receive,
        amount: _d('0.0001'),
        kind: SwapFeeKind.withdrawal,
        paidFromTradingVolume: true,
        source: 'delivery',
      ),
    ],
    pair: pair,
  );
  final plan = SwapPlan(
    side: side,
    pair: pair,
    referencePriceLtcPerArrr: _d(buy ? '0.01' : '100'),
    marketArrrAmount: _d(buy ? '100' : '1'),
    marketLtcAmount: _d(buy ? '1' : '100'),
    remainderLtcAmount: Decimal.zero,
    remainderArrrAmount: Decimal.zero,
    slippageCap: Decimal.zero,
    realizedSlippage: Decimal.zero,
    fills: const [],
    appFeeArrrAmount: Decimal.zero,
    feeAssessment: fee,
  );
  final now = DateTime.now().toUtc();
  return SwapIntent(
    id: 'intent',
    walletId: 'wallet',
    pair: pair,
    side: side,
    status: SwapIntentStatus.prepared,
    createdAt: now,
    updatedAt: now,
    plan: plan,
    acceptedQuote: SwapQuote(
      id: 'quote',
      walletId: 'wallet',
      pair: pair,
      side: side,
      baseAsset: pair.baseAsset,
      relAsset: pair.relAsset,
      requestedLtcAmount: plan.marketRelAmount,
      plan: plan,
      fees: SwapFeeBreakdown(assessment: fee),
      createdAt: now,
    ),
  );
}

KdfSwapExecution _fill({
  String uuid = 'fill',
  SwapPair pair = SwapPair.arrrLtc,
  SwapSide side = SwapSide.buyArrr,
  String principal = '1',
  String gross = '100',
  String? protocol = '0.0015',
  String? net = '99.9998',
  bool maker = false,
  bool confirmed = true,
}) => KdfSwapExecution(
  uuid: uuid,
  phase: KdfSwapPhase.succeeded,
  role: maker ? 'maker' : 'taker',
  myCoin: (side == SwapSide.buyArrr ? pair.relAsset : SwapAsset.arrr).ticker,
  otherCoin: (side == SwapSide.buyArrr ? SwapAsset.arrr : pair.relAsset).ticker,
  myAmount: _d(principal),
  otherAmount: _d(gross),
  protocolFee: protocol == null ? null : _d(protocol),
  netReceivedAmount: net == null ? null : _d(net),
  receiveConfirmed: confirmed,
);

class _Engine extends KdfSwapEngine {
  int dispatches = 0;
  int preparations = 0;
  bool failPreparation = false;
  bool loseBroadcastAcknowledgement = false;
  bool withdrawalIndexed = true;
  KdfOrderSnapshot? order;
  KdfSwapExecution? execution;
  final List<String> cancellations = [];
  final List<SwapPair> activated = [];
  final List<SwapAsset> activatedAssets = [];
  final List<PreparedKdfWithdrawal> broadcasts = [];
  final List<({SwapAsset asset, String address})> validated = [];
  String? invalidAddress;
  void Function()? afterCancel;

  @override
  Future<Decimal> coinBalance(SwapAsset asset) async => Decimal.one;

  @override
  Future<void> validateAddress(SwapAsset asset, String address) async {
    validated.add((asset: asset, address: address));
    if (address == invalidAddress) {
      throw const KdfSwapEngineException(
        'The receiving address could not be validated.',
      );
    }
  }

  @override
  Future<T> withWallet<T>(String walletId, Future<T> Function() action) =>
      action();
  @override
  Future<void Function()> retainWallet(String walletId) async => () {};
  @override
  Future<String> startMarketBuyPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) async {
    dispatches += 1;
    return 'unexpected-order';
  }

  @override
  Future<KdfOrderSnapshot> inspectOrder(String uuid) async => order!;
  @override
  Future<KdfSwapExecution> inspectSwap(String uuid) async => execution!;
  @override
  Future<void> cancelOrder(String uuid) async {
    cancellations.add(uuid);
    if (afterCancel != null) {
      afterCancel!();
    } else {
      order = KdfOrderSnapshot(
        uuid: uuid,
        phase: KdfOrderPhase.cancelled,
        startedSwaps: order?.startedSwaps ?? const [],
      );
    }
  }

  @override
  Future<void> activatePair(SwapPair pair) async {
    activated.add(pair);
  }

  @override
  Future<void> activateAsset(SwapAsset asset) async {
    activatedAssets.add(asset);
  }

  @override
  Future<String> getDepositAddress(SwapAsset asset) async =>
      'deposit-${asset.ticker}';

  @override
  Future<Decimal> estimateWithdrawalFee(SwapAsset asset) async => _d('0.0001');

  @override
  Future<PreparedKdfWithdrawal> prepareWithdrawal({
    required SwapAsset asset,
    required String address,
    Decimal? amount,
    bool max = false,
  }) async {
    preparations++;
    if (failPreparation) throw const KdfSwapEngineException('withdraw failed');
    return PreparedKdfWithdrawal(
      coin: asset.ticker,
      address: address,
      amount: amount ?? _d('2'),
      txHex: '00',
      txHash: preparations.toRadixString(16).padLeft(64, '0'),
      networkFee: _d('0.0001'),
    );
  }

  @override
  Future<String> broadcastWithdrawal(PreparedKdfWithdrawal prepared) async {
    broadcasts.add(prepared);
    if (loseBroadcastAcknowledgement) {
      throw const KdfSwapEngineException('Broadcast timed out.');
    }
    return prepared.txHash;
  }

  @override
  Future<KdfWithdrawalObservation> withdrawalStatus(
    PreparedKdfWithdrawal prepared,
  ) async =>
      withdrawalIndexed &&
          broadcasts.any((entry) => entry.txHash == prepared.txHash)
      ? KdfWithdrawalObservation.broadcast
      : KdfWithdrawalObservation.unknown;
}

class _BeforeUpdateStore extends InMemorySwapIntentStore {
  Future<void> Function()? beforeUpdate;

  @override
  Future<SwapIntent> update(
    String walletId,
    String intentId,
    SwapIntent Function(SwapIntent) change,
  ) async {
    final callback = beforeUpdate;
    beforeUpdate = null;
    await callback?.call();
    return super.update(walletId, intentId, change);
  }
}
