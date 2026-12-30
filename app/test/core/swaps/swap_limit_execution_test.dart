import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/atomic_swap_service.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/kdf_trade_numbers.dart';
import 'package:pirate_wallet/core/swaps/swap_execution_journal.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_orchestrator.dart';
import 'package:pirate_wallet/core/swaps/swap_order_progress.dart';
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
    service = AtomicSwapService(
      engine: engine,
      intentStore: store,
      receivingAddress: (_) async => 'fixture arrr address',
    );
  });

  Future<SwapQuote> quote({
    String amount = '80',
    bool keep = true,
    bool Function()? shouldContinue,
  }) => service.quoteLimit(
    walletId: 'wallet',
    side: SwapSide.sellArrr,
    pair: SwapPair.arrrLtc,
    amount: d(amount),
    price: d('0.0043'),
    keepRelInSwapBalance: keep,
    shouldContinue: shouldContinue,
  );
  Future<SwapIntent> accept(SwapQuote q) => service.prepareAcceptedQuote(
    quote: q,
    source: 'swapBalance',
    destination: q.plan.keepRelInSwapBalance ? 'funding-LTC' : 'custom-LTC',
  );

  test(
    'cancel an undispatched plan without revalidating an old quote',
    () async {
      final prepared = await accept(await quote());
      expect(prepared.plan.executionLegs, isNotEmpty);
      final restored = SwapIntent.fromJson(
        prepared.toJson()..remove('acceptedQuote'),
      );
      expect(restored.acceptedQuote, isNull);
      await store.upsert(restored);
      expect(
        SwapUnfilledCancellation.forIntent(restored),
        SwapUnfilledCancellation.available,
      );
      await service.cancelIntent(restored);
      expect(
        (await store.find(restored.walletId, restored.id))!.status,
        SwapIntentStatus.cancelled,
      );
    },
  );

  test(
    'an interrupted plan can be discarded before funding or dispatch',
    () async {
      final saved = (await accept(await quote()))
          .copyWith(status: SwapIntentStatus.recoveryRequired);
      await store.upsert(saved);
      final runner = SwapOrchestrator(service: service);
      addTearDown(runner.dispose);
      final checked = await runner.reconcile(saved, checkRecovery: true);
      expect(checked.status, SwapIntentStatus.recoveryRequired);
      expect(
        SwapUnfilledCancellation.forIntent(checked),
        SwapUnfilledCancellation.available,
      );
      for (final key in ['funding-quote', 'orderDispatch', 'execution-leg-0']) {
        expect(
          SwapUnfilledCancellation.canCancelLocally(
            saved.copyWith(journal: {key: 'pending'}),
          ),
          isFalse,
        );
      }
      expect(
        (await service.cancelIntent(saved)).status,
        SwapIntentStatus.cancelled,
      );
      expect(engine.dispatched, isEmpty);
    },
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

  test('a skipped leg keeps its place in recovery and maker fills have no assumed amount', () async {
    final intent = await accept(await quote());
    final saved = intent.copyWith(
      childSwapUuids: ['maker-a', 'second', 'maker-b'],
      journal: {
        SwapExecutionJournal.legKey(0): {'skipped': true},
        SwapExecutionJournal.legKey(1): {
          'uuid': 'taker',
          'children': ['second'],
        },
        SwapExecutionJournal.legKey(2): {
          'uuid': 'maker',
          'children': ['maker-a', 'maker-b'],
        },
      },
    );
    final fills = SwapOrderProgress.recoveryFills(saved);
    expect(fills.keys, ['second', 'maker-a', 'maker-b']);
    expect(fills['second'], (
      number: 2,
      payAmount: intent.plan.executionLegs[1].arrrAmount,
    ));
    expect(fills['maker-a'], (number: 3, payAmount: null));
    expect(fills['maker-b'], (number: 4, payAmount: null));
    final ambiguous = saved.copyWith(
      journal: {
        ...saved.journal,
        SwapExecutionJournal.legKey(0): {
          'uuid': 'another',
          'children': ['second'],
        },
      },
    );
    expect(
      SwapOrderProgress.recoveryFills(ambiguous)['second']!.payAmount,
      isNull,
    );
  });

  test('one full matching maker produces taker fees rather than a zero-fee maker label', () async {
    engine.bids = [offer(1, '124', '0.0043')];
    final q = await quote();
    expect(q.plan.takerPayAmount, d('80'));
    expect(q.plan.remainderArrrAmount, Decimal.zero);
    expect(q.plan.feeAssessment!.isMaker, isFalse);
    expect(q.plan.feeAssessment!.totalServiceFee.amount, d('0.4'));
    expect(q.plan.remainderArrrAmount, Decimal.zero);
    final intent = await accept(q);
    await service.dispatch(intent, maker: false);
    engine.complete(0, confirmed: false);
    await service.observeExecutionLegs(intent);
    // A failed fill can still cause the approved limit fallback to post.
    expect(
      SwapUnfilledCancellation.forIntent(await service.reload(intent)),
      SwapUnfilledCancellation.available,
    );
  });

  test('live inverse bids retain their exact all-or-nothing matching volumes', () async {
    final fixture = jsonDecode(
      File('test/fixtures/swaps/kdf_8762_inverse_bids.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    engine.bids = parseKdfOrderbook(fixture).bids;
    final q = await service.quoteLimit(
      walletId: 'wallet',
      side: SwapSide.sellArrr,
      pair: SwapPair.arrrLtc,
      amount: d('100'),
      price: d('0.0043669'),
      keepRelInSwapBalance: true,
    );
    expect(q.plan.executionLegs.where((leg) => !leg.isMaker), hasLength(32));
    expect(q.plan.marketArrrAmount, d('99.27841366'));
    expect(q.plan.remainderArrrAmount, d('0.72158634'));
    expect(q.plan.feeAssessment!.isMaker, isFalse);
    expect(q.plan.feeAssessment!.totalServiceFee.amount, d('0.49639206'));
    expect(q.plan.hasCurrentFeeAssessment, isTrue);
    final first = q.plan.executionLegs.first;
    expect(first.arrrAmount, d('3.11143234'));
    expect(first.relAmount, d('0.01358743'));
    expect(kdfFraction(first.matchAmounts!.arrr), {
      'numer': '155571617232758247543',
      'denom': '50000000000000000000',
    });

    // Production quote acceptance serializes the exact request before any RPC.
    var intent = await accept(q);
    intent = SwapIntent.fromJson(
      jsonDecode(jsonEncode(intent.toJson())) as Map<String, dynamic>,
    );
    await store.upsert(intent);
    service = AtomicSwapService(engine: engine, intentStore: store);
    await service.dispatch(intent, maker: false);
    expect(
      engine.dispatched.single.matchAmounts!.arrr,
      first.matchAmounts!.arrr,
    );
    expect(engine.dispatched.single.arrrAmount, first.arrrAmount);
    engine.complete(0);
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(2));
    expect(engine.dispatched.last.isMaker, isFalse);
    final fees = await service.assessFills(await service.reload(intent), [
      engine.fills['execution-0']!,
    ]);
    expect(fees.executedPayAmount, first.arrrAmount);
  });

  test(
    'fees cover both captured bid levels and reuse only identical previews',
    () async {
      final fixture = jsonDecode(
        File('test/fixtures/swaps/kdf_8762_first_two_bids.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      engine.bids = parseKdfOrderbook(fixture).bids;
      final quote = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d('263.13473498'),
        price: d('0.0041381'),
        keepRelInSwapBalance: true,
      );
      final plan = quote.plan;
      expect(plan.executionLegs.where((leg) => !leg.isMaker), hasLength(82));
      expect(plan.marketArrrAmount, d('263.13473445'));
      expect(plan.remainderArrrAmount, d('0.00000053'));
      expect(plan.limitReceiveForPay(plan.remainderArrrAmount), Decimal.zero);
      expect(plan.hasCurrentFeeAssessment, isTrue);
      expect(plan.feeAssessment!.totalServiceFee.amount, d('1.31567367'));
      // 25 distinct exact taker terms plus the maker fallback preview.
      expect(engine.previews, 26);
      expect(engine.dispatched, isEmpty);
    },
  );

  test(
    'an outdated preview drains its current batch before the next quote',
    () async {
      engine.bids = [for (var i = 1; i <= 8; i++) offer(i, '$i', '0.0043')];
      final blockedBatch = Completer<void>();
      engine.previewBarrier = blockedBatch;
      var current = true;
      final obsolete = expectLater(
        quote(amount: '36', shouldContinue: () => current),
        throwsA(isA<SwapQuoteUnavailableException>()),
      );
      await engine.previewEntered.future;
      expect(engine.previews, 4);

      current = false;
      final nextQuote = quote(amount: '1');
      await Future<void>.delayed(Duration.zero);
      expect(engine.previews, 4);
      blockedBatch.complete();

      await obsolete;
      final resolved = await nextQuote;
      expect(resolved.plan.hasCurrentFeeAssessment, isTrue);
      expect(resolved.plan.takerPayAmount, Decimal.one);
      expect(engine.previews, 6);
    },
  );

  test(
    'a timed-out fee preview reports a failure and launches no more batches',
    () async {
      service = AtomicSwapService(
        engine: engine,
        intentStore: store,
        feePreviewTimeout: const Duration(milliseconds: 25),
      );
      engine.bids = [for (var i = 1; i <= 8; i++) offer(i, '$i', '0.0043')];
      final blockedBatch = Completer<void>();
      engine.previewBarrier = blockedBatch;
      final timedOut = expectLater(
        quote(amount: '36'),
        throwsA(
          isA<SwapQuoteUnavailableException>().having(
            (error) => error.message,
            'message',
            contains('Fee estimates took too long'),
          ),
        ),
      );
      await engine.previewEntered.future;
      await timedOut;
      expect(engine.previews, 4);
      blockedBatch.complete();
      await Future<void>.delayed(Duration.zero);
      expect(engine.previews, 4);
      expect(engine.dispatched, isEmpty);
    },
  );

  test(
    'a fee rematch uses the same floor for the full amount suggestion',
    () async {
      engine.bids = [
        offer(1, '9.5', '1'),
        offer(2, '0.5', '1', minimum: '0'),
        offer(3, '0.5', '1.015', minimum: '0'),
        offer(4, '10', '1.02', minimum: '0'),
      ];
      // The last 0.5 LTC fits before KDF reports its higher minimum.
      engine.protocolMinimum = d('0.0025');
      Future<SwapQuote> buy(String cap) => service.quoteBuyArrr(
        walletId: 'wallet',
        ltcAmount: d('10'),
        slippageCap: d(cap),
      );
      final partial = await buy('0.01');
      expect(partial.plan.plannedPayAmount, d('10'));
      expect(partial.plan.marketPayAmount, d('9.5'));
      expect(partial.plan.hasCurrentFeeAssessment, isFalse);
      expect(partial.fullAmountLimitPercent, d('2'));
      final full = await buy('0.02');
      expect(full.plan.marketPayAmount, d('10'));
      expect(full.plan.hasCurrentFeeAssessment, isTrue);
      expect(full.plan.executionLegs.last.orderId, engine.bids[3].orderId);
      expect(engine.dispatched, isEmpty);
    },
  );

  test('a higher live fee skips the first bid and requotes the next', () async {
    engine.bids = [
      offer(1, '0.005', '0.0045', minimum: '0'),
      offer(2, '100', '0.0044'),
    ];
    engine.protocolMinimum = d('0.00003');
    final market = await service.quoteSellArrr(
      walletId: 'wallet',
      arrrAmount: d('80'),
      keepRelInSwapBalance: true,
    );
    expect(market.plan.executionLegs.single.orderId, engine.bids.last.orderId);
    expect(market.plan.marketPayAmount, d('80'));
    expect(market.plan.hasCurrentFeeAssessment, isTrue);
    final limit = await quote();
    expect(limit.plan.executionLegs.first.orderId, engine.bids.last.orderId);
    expect(limit.plan.takerPayAmount, d('80'));
    expect(limit.plan.hasCurrentFeeAssessment, isTrue);
    expect(engine.dispatched, isEmpty);
  });

  test('a sell skips a bid below the ARRR fee floor', () async {
    engine.bids = [
      offer(1, '0.00399999', '0.0045', minimum: '0'),
      offer(2, '0.004', '0.0044', minimum: '0'),
    ];
    engine.protocolRate = d('0.0025');
    final plan = (await quote()).plan;
    expect(plan.takerPayAmount, d('0.004'));
    expect(plan.executionLegs.first.orderId, engine.bids.last.orderId);
    expect(plan.executionLegs.last.isMaker, isTrue);
    expect(plan.feeAssessment!.appFee.amount, d('0.00001'));
  });

  test('a new protocol fee can rule out a taker leg before dispatch', () async {
    engine.bids = [offer(1, '40', '0.0043')];
    final intent = await accept(await quote(amount: '20'));
    engine.protocolRate = d('0.005');
    await service.dispatch(intent, maker: false);
    expect(engine.dispatched.single.isMaker, isTrue);
    expect(engine.dispatched.single.arrrAmount, d('20'));
  });

  test(
    'exact minimum changed after review prevents dispatch of the old volume',
    () async {
      engine.bids = [offer(1, '40', '0.0043')];
      final intent = await accept(await quote(amount: '20'));
      engine.bids = [offer(1, '40', '0.0043', minimum: '20.000000000001')];
      await service.dispatch(intent, maker: false);
      expect(engine.dispatched.single.isMaker, isTrue);
      expect(engine.dispatched.single.arrrAmount, d('20'));
    },
  );

  test(
    'whole grouped row keeps subminimum atomic remainder in the swap balance',
    () async {
      final fixture = jsonDecode(
        File('test/fixtures/swaps/kdf_8762_inverse_bids.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      engine.bids = parseKdfOrderbook(fixture).bids;
      final q = await service.quoteLimit(
        walletId: 'wallet',
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: d('124.65102452'),
        price: d('0.0043669'),
        keepRelInSwapBalance: true,
      );
      expect(q.plan.executionLegs.where((leg) => !leg.isMaker), hasLength(40));
      expect(q.plan.remainderArrrAmount, d('0.00000030'));
      expect(
        q.plan.limitReceiveForPay(q.plan.remainderArrrAmount),
        Decimal.zero,
      );
      final intent = await accept(q);
      final previewsBeforeDispatch = engine.previews;
      await service.dispatch(intent, maker: false);
      for (var index = 0; index < 40; index++) {
        engine.complete(index);
        await service.observeExecutionLegs(intent);
      }
      final state = await service.observeExecutionLegs(intent);
      expect(state.closed, isTrue);
      expect(state.makerOpen, isFalse);
      expect(engine.dispatched, hasLength(40));
      expect(engine.dispatched.every((leg) => !leg.isMaker), isTrue);
      expect(engine.previews - previewsBeforeDispatch, 40);
      final saved = await service.reload(intent);
      expect(
        (saved.journal['execution-leg-40'] as Map)['belowMinimum'],
        isTrue,
      );
      expect(saved.limitOrderUuid, isNull);
    },
  );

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
      engine.bids = List.generate(130, (i) => offer(i + 1, '2', '0.0043'));
      await expectLater(
        quote(amount: '260'),
        throwsA(isA<SwapQuoteUnavailableException>()),
      );
      expect(engine.previews, 0);
    },
  );

  test('order progress follows KDF through restart, overlap, timeout and confirmation', () async {
    final intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    await service.observeExecutionLegs(intent);
    Future<SwapOrderProgress> observedProgress() async {
      final saved = await service.reload(intent);
      final restored = SwapIntent.fromJson(
        jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>,
      );
      return SwapOrderProgress.fromIntent(restored);
    }

    final matching = await observedProgress();
    expect(matching.fills.map((fill) => fill.stage), [
      SwapFillStage.matching,
      SwapFillStage.queued,
    ]);
    expect(
      matching.fills.first.matchDeadline,
      engine.orders['execution-0']!.createdAt!.add(const Duration(seconds: 30)),
    );
    final firstSeen = matching.fills.first.updates.single.observedAt;
    expect(matching.fills.first.updates.single.stage, SwapFillStage.matching);
    expect(matching.fills.last.updates, isEmpty);
    final savedMatching = await service.reload(intent);
    await service.observeExecutionLegs(intent);
    expect((await service.reload(intent)).updatedAt, savedMatching.updatedAt);

    engine.complete(0, confirmed: false);
    engine.confirmedFunding.add('execution-0');
    await service.observeExecutionLegs(intent);
    await service.observeExecutionLegs(intent);
    final overlapping = await observedProgress();
    expect(overlapping.fills.map((fill) => fill.stage), [
      SwapFillStage.awaitingConfirmation,
      SwapFillStage.matching,
    ]);
    expect(overlapping.fills.first.startedAt, isNotNull);
    expect(overlapping.fills.first.matchDeadline, isNull);
    expect(overlapping.fills.first.updates.map((update) => update.stage), [
      SwapFillStage.matching,
      SwapFillStage.awaitingConfirmation,
    ]);
    expect(overlapping.fills.first.updates.first.observedAt, firstSeen);
    expect(overlapping.fills.last.updates.single.stage, SwapFillStage.matching);
    expect(
      SwapUnfilledCancellation.forIntent(await service.reload(intent)),
      SwapUnfilledCancellation.available,
    );

    engine.orders['execution-1'] = const KdfOrderSnapshot(
      uuid: 'execution-1',
      phase: KdfOrderPhase.expired,
      role: 'taker',
    );
    await service.observeExecutionLegs(intent);
    final timedOut = await observedProgress();
    expect(timedOut.fills.last.stage, SwapFillStage.skipped);
    expect(timedOut.fills.last.matchDeadline, isNull);
    expect(timedOut.fills.last.updates.map((update) => update.stage), [
      SwapFillStage.matching,
      SwapFillStage.skipped,
    ]);
    expect(
      SwapUnfilledCancellation.forIntent(await service.reload(intent)),
      SwapUnfilledCancellation
          .available, // The potential maker remainder can still be stopped.
    );

    engine.complete(0);
    await service.observeExecutionLegs(intent);
    final settled = await observedProgress();
    expect(settled.fills.map((fill) => fill.stage), [
      SwapFillStage.settled,
      SwapFillStage.skipped,
    ]);
    expect(settled.fills.first.updates.map((update) => update.stage), [
      SwapFillStage.matching,
      SwapFillStage.awaitingConfirmation,
      SwapFillStage.settled,
    ]);
  });

  test(
    'a fully matched sweep has nothing to cancel while its fills settle',
    () async {
      engine.bids = [offer(1, '40', '0.0043'), offer(2, '40', '0.0043')];
      final intent = await accept(
        await service.quoteSellArrr(
          walletId: 'wallet',
          arrrAmount: d('80'),
          keepRelInSwapBalance: true,
        ),
      );
      expect(intent.plan.executionLegs, hasLength(2));
      await service.dispatch(intent, maker: false);
      await service.observeExecutionLegs(intent);
      expect(
        SwapUnfilledCancellation.forIntent(await service.reload(intent)),
        SwapUnfilledCancellation.available,
      );

      engine.complete(0, confirmed: false);
      engine.confirmedFunding.add('execution-0');
      await service.observeExecutionLegs(intent);
      expect(
        SwapUnfilledCancellation.forIntent(await service.reload(intent)),
        SwapUnfilledCancellation.available,
      );
      engine.complete(1, confirmed: false);
      expect((await service.observeExecutionLegs(intent)).closed, isFalse);
      final saved = await service.reload(intent);
      expect(
        SwapOrderProgress.fromIntent(saved).fills.map((fill) => fill.stage),
        [
          SwapFillStage.awaitingConfirmation,
          SwapFillStage.awaitingConfirmation,
        ],
      );
      final restored = SwapIntent.fromJson(
        jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>,
      );
      expect(
        SwapUnfilledCancellation.forIntent(restored),
        SwapUnfilledCancellation.noneRemaining,
      );
      final cancelled = await service.cancelIntent(intent);
      expect(cancelled.journal['executionCancelled'], isNull);
      expect(cancelled.updatedAt, saved.updatedAt);
    },
  );

  test(
    'a matched sweep accounts for each payment and pending delivery once',
    () async {
      engine.bids = [offer(1, '40', '0.0043'), offer(2, '40', '0.0043')];
      final intent = await accept(
        await service.quoteSellArrr(walletId: 'wallet', arrrAmount: d('80')),
      );
      final runner = SwapOrchestrator(service: service);
      addTearDown(runner.dispose);
      await service.dispatch(intent, maker: false);
      engine.complete(0);
      await service.observeExecutionLegs(intent);
      engine.complete(1, confirmed: false);
      final pending = await runner.reconcile(intent);
      expect(pending.status, SwapIntentStatus.settling);
      expect(
        await service.currentArrrBalance('wallet'),
        engine.spendable - intent.requestedPayAmount + d('40'),
      );
      expect(
        await service.currentLtcDepositBalance('wallet'),
        engine.spendable -
            d('0.344') -
            intent.plan.feeAssessment!.additionalBalanceRequired(SwapAsset.ltc),
      );
      expect(engine.withdrawals, isEmpty);
    },
  );

  test(
    'a filled maker without a swap ID cannot bound sweep proceeds',
    () async {
      final intent = await accept(await quote(keep: false));
      final runner = SwapOrchestrator(service: service);
      addTearDown(runner.dispose);
      await service.dispatch(intent, maker: false);
      for (var index = 0; index < 2; index++) {
        engine.complete(index);
        await service.observeExecutionLegs(intent);
      }
      engine.orders['execution-2'] = const KdfOrderSnapshot(
        uuid: 'execution-2',
        role: 'maker',
        phase: KdfOrderPhase.filled,
      );
      await runner.reconcile(intent);
      expect(await service.currentLtcDepositBalance('wallet'), Decimal.zero);
      expect(engine.withdrawals, isEmpty);
    },
  );

  test('an older fill journal does not invent missing observations', () async {
    final intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    await service.observeExecutionLegs(intent);
    const key = 'execution-leg-0';
    final stored = await service.update(intent, (latest) {
      final leg = Map<String, dynamic>.from(latest.journal[key] as Map)
        ..remove('progressHistory')
        ..remove('orderClosed');
      return latest.copyWith(journal: {...latest.journal, key: leg});
    });
    final legacy = SwapOrderProgress.fromIntent(stored).fills.first;
    expect(legacy.stage, SwapFillStage.matching);
    expect(legacy.matchDeadline, isNotNull);
    expect(legacy.updates, isEmpty);
    expect(
      SwapUnfilledCancellation.forIntent(stored),
      SwapUnfilledCancellation.available,
    );

    engine.complete(0, confirmed: false);
    await service.observeExecutionLegs(intent);
    final resumed = SwapOrderProgress.fromIntent(await service.reload(intent))
        .fills
        .first;
    expect(resumed.updates.single.stage, SwapFillStage.awaitingConfirmation);
  });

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

  test('verified funding allows overlap while the maker remainder waits for all fills', () async {
    engine.bids = [...engine.bids, offer(3, '5', '0.0043')];
    final intent = await accept(await quote());
    await service.dispatch(intent, maker: false);
    engine.complete(0, confirmed: false);
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(1));

    engine.confirmedFunding.add('execution-0');
    engine.spendable = d('30');
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(1));
    final queued = await service.reload(intent);
    expect(queued.journal.containsKey('execution-leg-1'), isFalse);

    // Reopen while a previous fill is still settling. The funding proof is
    // read again, so an unavailable/reorged receipt cannot start another fill.
    await store.upsert(
      SwapIntent.fromJson(
        jsonDecode(jsonEncode(queued.toJson())) as Map<String, dynamic>,
      ),
    );
    service = AtomicSwapService(engine: engine, intentStore: store);
    engine.spendable = d('100');
    engine.confirmedFunding.clear();
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(1));

    engine.confirmedFunding.add('execution-0');
    final started = await service.observeExecutionLegs(intent);
    expect(started.closed, isFalse);
    expect(started.children, {'execution-0'});
    expect(engine.dispatched.map((leg) => leg.arrrAmount), [d('40'), d('30')]);

    // The next order is still matching. Its uncommitted funding can't be
    // used by a third order even though the first one's debits are confirmed.
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(2));

    engine.complete(1);
    final pending = await service.observeExecutionLegs(intent);
    expect(pending.closed, isFalse);
    expect(pending.children, {'execution-0', 'execution-1'});
    expect(engine.dispatched, hasLength(3));
    expect(engine.dispatched.last.isMaker, isFalse);
    engine.complete(2);
    expect((await service.observeExecutionLegs(intent)).closed, isFalse);
    expect(engine.dispatched, hasLength(3));
    expect(engine.withdrawals, isEmpty);

    engine.complete(0);
    final maker = await service.observeExecutionLegs(intent);
    expect(maker.makerOpen, isTrue);
    expect(engine.dispatched.last.arrrAmount, d('5'));
    expect(engine.dispatched.last.isMaker, isTrue);
  });

  test('confirmed LTC funding lets an ARRR buy start its next fill', () async {
    final quote = await service.quoteLimit(
      walletId: 'wallet',
      side: SwapSide.buyArrr,
      pair: SwapPair.arrrLtc,
      amount: d('0.32'),
      price: d('0.0045'),
    );
    final intent = await service.prepareAcceptedQuote(
      quote: quote,
      source: 'swapBalance',
      receivingAddress: 'fixture arrr address',
    );
    await service.dispatch(intent, maker: false);
    expect(engine.dispatched, hasLength(1));
    engine.complete(0, confirmed: false, side: SwapSide.buyArrr);
    engine.confirmedFunding.add('execution-0');
    await service.observeExecutionLegs(intent);
    expect(engine.dispatched, hasLength(2));
    expect(engine.dispatched.every((leg) => !leg.isMaker), isTrue);
  });

  test('cancelling overlapping fills preserves every started swap', () async {
    final intent = await accept(await quote());
    final orchestrator = SwapOrchestrator(service: service);
    addTearDown(orchestrator.dispose);
    await service.dispatch(intent, maker: false);
    engine.complete(0, confirmed: false);
    engine.confirmedFunding.add('execution-0');
    await service.observeExecutionLegs(intent);
    engine.complete(1, confirmed: false);

    final cancelled = await service.cancelIntent(intent);
    expect(cancelled.status, SwapIntentStatus.settling);
    expect(cancelled.childSwapUuids.toSet(), {'execution-0', 'execution-1'});
    engine.complete(1);
    expect(
      (await orchestrator.reconcile(intent)).status,
      SwapIntentStatus.settling,
    );
    expect(engine.withdrawals, isEmpty);

    engine.complete(0);
    final complete = await orchestrator.reconcile(intent);
    expect(complete.status, SwapIntentStatus.completed);
    expect(complete.actualPayAmount, d('70'));
    expect(engine.dispatched, hasLength(2));
    expect(engine.withdrawals, hasLength(1));
  });

  test('unmatched taker timeouts leave a full maker order open without collecting fees', () async {
    final intent = await accept(await quote());
    final orchestrator = SwapOrchestrator(service: service);
    addTearDown(orchestrator.dispose);
    await service.dispatch(intent, maker: false);
    for (var index = 0; index < 2; index++) {
      final uuid = 'execution-$index';
      engine.orders[uuid] = KdfOrderSnapshot(
        uuid: uuid,
        role: 'taker',
        phase: KdfOrderPhase.expired,
      );
      await orchestrator.reconcile(intent);
    }
    final open = await orchestrator.reconcile(intent);
    expect(open.status, SwapIntentStatus.limitOrderPlaced);
    expect(open.childSwapUuids, isEmpty);
    expect(open.actualPayAmount, isNull);
    expect(open.actualReceiveAmount, isNull);
    final maker = engine.orders['execution-2']!;
    engine.orders[maker.uuid] = KdfOrderSnapshot(
      uuid: maker.uuid,
      role: 'maker',
      phase: KdfOrderPhase.active,
      pauses: const [MakerPause.sync],
    );
    final paused = await orchestrator.reconcile(open);
    expect(paused.status, SwapIntentStatus.limitOrderPlaced);
    expect(paused.makerPauses, [MakerPause.sync]);
    expect((await service.reload(open)).makerPauses, [MakerPause.sync]);
    engine.orders[maker.uuid] = maker;
    expect((await orchestrator.reconcile(paused)).makerPauses, isEmpty);
    expect(engine.dispatched.map((leg) => leg.arrrAmount), [
      d('40'),
      d('30'),
      d('80'),
    ]);
    expect(engine.withdrawals, isEmpty);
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
      expect(SwapExecutionJournal.hasUnacknowledgedDispatch(intent), isFalse);
      expect(SwapExecutionJournal.hasUnacknowledgedDispatch(saved), isTrue);
      expect(
        SwapExecutionJournal.hasUnacknowledgedDispatch(
          saved.copyWith(marketSwapUuid: 'earlier-leg'),
        ),
        isTrue,
      );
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
        (plan) =>
            (((plan['executionLegs'] as List)[0] as Map)['matchAmounts']
                as Map)['arrr'] = {
              'numer': '1000',
              'denom': '1',
            },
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
    expect(requests.last['timeout'], 30);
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
    expect(requests.last.containsKey('timeout'), isFalse);
    expect(requests.last['price'], {'numer': '1', 'denom': '3'});
  });

  test(
    'preimage and dispatch use the same exact inverse-bid fraction',
    () async {
      final fixture = jsonDecode(
        File('test/fixtures/swaps/kdf_8762_inverse_bids.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      const planner = SwapQuoteEngine();
      final leg = planner
          .planLimit(
            side: SwapSide.sellArrr,
            pair: SwapPair.arrrLtc,
            amount: d('4'),
            price: d('0.0043669'),
            offers: [parseKdfOrderbook(fixture).bids.first],
          )
          .executionLegs
          .first;
      final requests = <Map<String, dynamic>>[];
      final rpc = KdfSwapEngine(
        rpcForTesting: (request) async {
          requests.add(request);
          return {
            'result': {'uuid': 'saved-order'},
          };
        },
      );
      await rpc.tradePreimageForLeg(
        leg,
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
      );
      await rpc.startExecutionLeg(
        leg,
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
      );
      final preview = requests.first['params'] as Map;
      expect(requests.last['volume'], preview['volume']);
      expect(requests.last['price'], preview['price']);
      expect(requests.last['volume'], {
        'numer': '82465003333304802639',
        'denom': '25000000000000000000',
      });
      expect(requests.last['price'], {
        'numer': '500000000000',
        'denom': '114496720301601',
      });
      expect(requests.last['method'], 'sell');
      expect(requests.last['match_by'], {
        'type': 'Orders',
        'data': [leg.orderId],
      });
    },
  );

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

  test('a small tail can meet the final maker minimum without increasing the order', () async {
    engine.bids = [offer(1, '64.5', '0.0025'), offer(2, '80', '0.00244')];
    Future<SwapQuote> sell(String limit) => service.quoteSellArrr(
      walletId: 'wallet',
      arrrAmount: d('64.6'),
      slippageCap: d(limit),
      keepRelInSwapBalance: true,
    );

    final partial = await sell('0.01');
    expect(partial.plan.marketPayAmount, d('64.5'));
    expect(partial.fullAmountLimitPercent, d('2.4'));
    expect(engine.previews, 0);

    final full = await sell('0.024');
    expect(full.plan.hasCurrentFeeAssessment, isTrue);
    expect(full.plan.marketPayAmount, d('64.6'));
    expect(full.plan.marketRelAmount, d('0.16144'));
    expect(full.plan.executionLegs.map((leg) => leg.arrrAmount), [
      d('63.6'),
      d('1'),
    ]);
    expect(full.plan.executionLegs.any((leg) => leg.isMaker), isFalse);
    expect(engine.dispatched, isEmpty);

    engine.bids = [
      offer(1, '64.5', '0.0025', minimum: '64.5'),
      engine.bids.last,
    ];
    expect((await sell('0.01')).fullAmountLimitPercent, isNull);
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
  final confirmedFunding = <String>{};
  final List<PreparedKdfWithdrawal> withdrawals = [];
  Decimal receiveFee = Decimal.zero;
  Decimal protocolRate = d('0.001');
  Decimal protocolMinimum = Decimal.zero;
  Decimal spendable = d('1000');
  Decimal? makerMinimum;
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
  Future<Decimal> coinBalance(SwapAsset asset) async => spendable;
  @override
  Future<Decimal> spendableTradingBalance(SwapAsset asset) async => spendable;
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
    if (leg.isMaker &&
        makerMinimum != null &&
        leg.payAmount(side) < makerMinimum!) {
      throw KdfSwapEngineException('Below the native minimum.', {
        'error_type': 'VolumeTooLow',
        'error_data': {'coin': 'ARRR', 'threshold': makerMinimum.toString()},
      });
    }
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
    final protocol = (leg.payAmount(side) * protocolRate).floor(scale: 8);
    return {
      'result': {
        if (!leg.isMaker)
          'taker_fee': fee(
            pay,
            protocol < protocolMinimum ? protocolMinimum : protocol,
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
      createdAt: DateTime.now().toUtc(),
      cancellable: true,
    );
    return uuid;
  }

  void complete(
    int index, {
    bool confirmed = true,
    SwapSide side = SwapSide.sellArrr,
  }) {
    final leg = dispatched[index];
    final buy = side == SwapSide.buyArrr;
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
      myCoin: buy ? 'LTC' : 'ARRR',
      myAmount: leg.payAmount(side),
      otherCoin: buy ? 'ARRR' : 'LTC',
      otherAmount: buy ? leg.arrrAmount : leg.relAmount,
      protocolFee: leg.isMaker
          ? Decimal.zero
          : (leg.payAmount(side) * d('0.001')).floor(scale: 8),
      netReceivedAmount: buy ? leg.arrrAmount : leg.relAmount,
      startedAt: DateTime.now().toUtc(),
      receiveTxHash: index.toRadixString(16).padLeft(64, '0'),
      receiveConfirmed: confirmed,
    );
  }

  @override
  Future<KdfOrderSnapshot> inspectOrder(String uuid) async => orders[uuid]!;
  @override
  Future<KdfSwapExecution> inspectSwap(String uuid) async =>
      fills[uuid] ?? KdfSwapExecution(uuid: uuid, phase: KdfSwapPhase.notFound);
  @override
  Future<bool> hasConfirmedTakerFunding(
    KdfSwapExecution fill,
    SwapFeeAssessment approved,
  ) async => confirmedFunding.contains(fill.uuid);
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
