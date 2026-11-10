import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:uuid/uuid.dart';

import '../ffi/ffi_bridge.dart';
import '../i18n/arb_text_localizer.dart';
import 'kdf_swap_engine.dart';
import 'swap_execution_journal.dart';
import 'swap_fee_policy.dart';
import 'swap_intent_store.dart';
import 'swap_models.dart';
import 'swap_quote_engine.dart';

class SwapQuoteChanged implements Exception {
  const SwapQuoteChanged(this.quote);
  final SwapQuote quote;
  @override
  String toString() =>
      'The quote changed. Review the updated amounts and costs before continuing.';
}

class AtomicSwapService {
  AtomicSwapService({
    required this._engine,
    required SwapIntentStore intentStore,
    SwapQuoteEngine quoteEngine = const SwapQuoteEngine(),
    Future<String> Function(String)? receivingAddress,
  }) : _store = intentStore,
       _planner = quoteEngine,
       _receivingAddress = receivingAddress ?? FfiBridge.currentReceiveAddress,
       journal = SwapExecutionJournal(intentStore);
  final KdfSwapEngine _engine;
  final SwapIntentStore _store;
  final SwapQuoteEngine _planner;
  final Future<String> Function(String) _receivingAddress;
  final SwapExecutionJournal journal;
  final jobs = SwapJobQueue();
  static const _uuid = Uuid();
  static const _policy = SwapFeePolicy();

  Future<T> withWallet<T>(String walletId, Future<T> Function() work) =>
      _engine.withWallet(walletId, work);
  Future<void Function()> retainWallet(String walletId) =>
      _engine.retainWallet(walletId);
  Future<SwapQuote> quoteBuyArrr({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
  }) => _quote(walletId, SwapSide.buyArrr, ltcAmount, pair, slippageCap);
  Future<SwapQuote> quoteSellArrr({
    required String walletId,
    required Decimal arrrAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
  }) => _quote(walletId, SwapSide.sellArrr, arrrAmount, pair, slippageCap);

  Future<SwapQuote> _quote(
    String walletId,
    SwapSide side,
    Decimal amount,
    SwapPair pair,
    Decimal? slippage,
  ) => withWallet(walletId, () async {
    await _engine.activatePair(pair);
    final book = await _engine.loadOrderbook(pair);
    var plan = side == SwapSide.buyArrr
        ? _planner.planBuyArrr(
            relAmount: amount,
            asks: book.asks,
            pair: pair,
            slippageCap: slippage,
          )
        : _planner.planSellArrr(
            arrrAmount: amount,
            bids: book.bids,
            pair: pair,
            slippageCap: slippage,
          );
    Map<String, dynamic>? preimage;
    if (plan.hasMarketFill) {
      try {
        preimage = await _engine.tradePreimageForPlan(plan, pair: pair);
        final fee = _policy.assessTaker(
          payAsset: side == SwapSide.buyArrr ? pair.relAsset : pair.baseAsset,
          executedPayAmount: plan.marketPayAmount,
          preimage: preimage,
          pair: pair,
        );
        plan = plan.withFeeAssessment(await _deliveryCosts(plan, fee));
      } catch (error) {
        // A balance-gated preimage is unavailable before an external deposit.
        // This remains indicative and cannot authorise a trade.
        if (!isKdfInsufficientBalanceError(error)) rethrow;
      }
    }
    return _newQuote(walletId, pair, plan, preimage);
  });

  Future<SwapQuote> quoteLimit({
    required String walletId,
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
  }) => withWallet(walletId, () async {
    if (amount <= Decimal.zero || price <= Decimal.zero) {
      throw StateError('Enter a positive order amount and price.');
    }
    await _engine.activatePair(pair);
    final buy = side == SwapSide.buyArrr;
    var plan = SwapPlan(
      side: side,
      pair: pair,
      referencePriceLtcPerArrr: price,
      marketArrrAmount: Decimal.zero,
      marketLtcAmount: Decimal.zero,
      remainderLtcAmount: buy ? amount : Decimal.zero,
      remainderArrrAmount: buy
          ? (amount / price)
                .toDecimal(scaleOnInfinitePrecision: 8)
                .truncate(scale: 8)
          : amount,
      limitPriceLtcPerArrr: price,
      slippageCap: Decimal.zero,
      realizedSlippage: Decimal.zero,
      fills: const [],
      appFeeArrrAmount: Decimal.zero,
    );
    Map<String, dynamic>? preimage;
    try {
      preimage = await _engine.tradePreimageForLimit(
        side: side,
        pair: pair,
        amount: amount,
        priceRelPerArrr: price,
      );
      final fee = _policy.assessMaker(
        payAsset: buy ? pair.relAsset : pair.baseAsset,
        executedPayAmount: amount,
        preimage: preimage,
        pair: pair,
      );
      plan = plan.withFeeAssessment(await _deliveryCosts(plan, fee));
    } catch (error) {
      if (!isKdfInsufficientBalanceError(error)) rethrow;
    }
    return _newQuote(walletId, pair, plan, preimage);
  });

  Future<SwapFeeAssessment> _deliveryCosts(
    SwapPlan plan,
    SwapFeeAssessment fee,
  ) async {
    final receive = plan.side == SwapSide.buyArrr
        ? plan.pair.baseAsset
        : plan.pair.relAsset;
    return _policy.assessExecuted(
      payAsset: fee.payAsset,
      executedPayAmount: fee.executedPayAmount,
      protocolFee: fee.protocolFee,
      pair: plan.pair,
      isMaker: fee.isMaker,
      networkFees: [
        ...fee.networkFees,
        SwapFeeAmount(
          asset: receive,
          amount: await _engine.estimateWithdrawalFee(receive),
          kind: SwapFeeKind.withdrawal,
          paidFromTradingVolume: true,
          source: 'delivery',
        ),
        if (fee.appFee.amount > Decimal.zero)
          SwapFeeAmount(
            asset: fee.payAsset,
            amount: await _engine.estimateWithdrawalFee(fee.payAsset),
            source: 'app_fee_transfer',
          ),
      ],
    );
  }

  SwapQuote _newQuote(
    String walletId,
    SwapPair pair,
    SwapPlan plan,
    Map<String, dynamic>? preimage,
  ) => SwapQuote.fromJson(
    jsonDecode(
      jsonEncode(
        SwapQuote(
          id: _uuid.v4(),
          walletId: walletId,
          side: plan.side,
          pair: pair,
          baseAsset: pair.baseAsset,
          relAsset: pair.relAsset,
          requestedLtcAmount: plan.marketRelAmount + plan.remainderRelAmount,
          plan: plan,
          fees: SwapFeeBreakdown(assessment: plan.feeAssessment),
          createdAt: DateTime.now().toUtc(),
          preimage: preimage,
        ).toJson(),
      ),
    ) as Map<String, dynamic>,
  );

  Future<SwapIntent> prepareAcceptedQuote({
    required SwapQuote quote,
    String? destination,
    String? receivingAddress,
    String source = 'externalDeposit',
    SwapIntent? existing,
    Decimal? fundingFeeLimit,
  }) async {
    final stored = existing == null ? null : await reload(existing);
    if (quote.isExpired(DateTime.now().toUtc()) || quote.id.isEmpty) {
      throw SwapQuoteChanged(quote);
    }
    if (quote.plan.accountingVersion != 2) {
      throw StateError('Legacy quotes must be reviewed again.');
    }
    if (quote.plan.hasMarketFill && quote.plan.hasLimitRemainder) {
      throw StateError(
        'Choose the available smaller amount or place a limit order.',
      );
    }
    final buy = quote.side == SwapSide.buyArrr;
    if (!buy && (destination?.trim().isEmpty ?? true)) {
      throw StateError('A receiving address is required.');
    }
    if (stored != null &&
        (stored.walletId != quote.walletId ||
            stored.pair != quote.pair ||
            stored.side != quote.side ||
            !_canReprepare(stored))) {
      throw StateError('This quote does not belong to the funded swap.');
    }
    return withWallet(quote.walletId, () async {
      await _engine.activatePair(quote.pair);
      final receive = buy
          ? receivingAddress ??
                stored?.arrReceivingAddress ??
                await _receivingAddress(quote.walletId)
          : null;
      await _engine.validateAddress(
        buy ? SwapAsset.arrr : quote.pair.relAsset,
        buy ? receive! : destination!,
      );
      final appFee = quote.plan.feeAssessment?.appFee;
      if (appFee != null && appFee.amount > Decimal.zero) {
        await _engine.validateAddress(
          appFee.asset,
          appFee.asset.appFeeRecipient,
        );
      }
      final deposit =
          stored?.relDepositAddress ??
          await _engine.getDepositAddress(
            buy ? quote.pair.relAsset : SwapAsset.arrr,
          );
      final now = DateTime.now().toUtc();
      final feeReserve = await fundingRequirement(quote);
      if (stored == null) {
        final intent = SwapIntent(
          id: _uuid.v4(),
          walletId: quote.walletId,
          side: quote.side,
          pair: quote.pair,
          status: buy && source == 'externalDeposit'
              ? SwapIntentStatus.waitingForDeposit
              : SwapIntentStatus.prepared,
          createdAt: now,
          updatedAt: now,
          plan: quote.plan,
          acceptedQuote: quote,
          ltcDepositAddress: deposit,
          arrReceivingAddress: receive,
          destinationLtcAddress: destination,
          journal: {
            'source': source,
            'fundingRequired': feeReserve.toString(),
            if (fundingFeeLimit != null)
              'fundingFeeLimit': fundingFeeLimit.toString(),
          },
        );
        await _store.upsert(intent);
        return intent;
      }
      return update(stored, (latest) {
        if (!_canReprepare(latest)) {
          throw StateError(
            'This swap changed while reviewing its quote. Resume its saved record before continuing.',
          );
        }
        return latest.copyWith(
          plan: quote.plan,
          acceptedQuote: quote,
          destinationLtcAddress: destination,
          arrReceivingAddress: receive,
          status: SwapIntentStatus.prepared,
          journal: {
            ...latest.journal,
            'source': source,
            'fundingRequired': feeReserve.toString(),
            if (fundingFeeLimit != null)
              'fundingFeeLimit': fundingFeeLimit.toString(),
          },
        );
      });
    });
  }

  bool _canReprepare(SwapIntent intent) =>
      intent.executionVersion == 2 &&
      {
        SwapIntentStatus.prepared,
        SwapIntentStatus.waitingForDeposit,
        SwapIntentStatus.recoveryRequired,
      }.contains(intent.status) &&
      intent.marketSwapUuid == null &&
      intent.limitOrderUuid == null &&
      intent.journal['orderDispatch'] == null &&
      intent.journal['automaticSettlementAbandoned'] != true &&
      !_hasSignedSettlement(intent);

  bool _hasSignedSettlement(SwapIntent intent) => intent.journal.keys.any(
    (key) => key.startsWith('fee-') || key.startsWith('payout-'),
  );

  Future<SwapQuote> refreshIntentQuote(SwapIntent intent) {
    final plan = intent.plan;
    if (!plan.hasMarketFill && plan.limitPriceRelPerArrr != null) {
      return quoteLimit(
        walletId: intent.walletId,
        side: intent.side,
        pair: intent.pair,
        amount: intent.side == SwapSide.buyArrr
            ? plan.remainderRelAmount
            : plan.remainderArrrAmount,
        price: plan.limitPriceRelPerArrr!,
      );
    }
    return _quote(
      intent.walletId,
      intent.side,
      plan.marketPayAmount,
      intent.pair,
      plan.slippageCap,
    );
  }

  Future<Decimal> fundingRequirement(SwapQuote quote) async {
    if (quote.plan.hasCurrentFeeAssessment) {
      return quote.plan.requestedPayAmount;
    }
    final plan = quote.plan;
    final principal = plan.hasMarketFill
        ? plan.marketPayAmount
        : quote.side == SwapSide.buyArrr
        ? plan.remainderRelAmount
        : plan.remainderArrrAmount;
    final pay = quote.side == SwapSide.buyArrr
        ? quote.pair.relAsset
        : SwapAsset.arrr;
    // This is a recoverable funding reserve, not a fee or executable quote.
    // Exact costs still require a funded preimage and renewed consent.
    final maker = !plan.hasMarketFill && plan.limitPriceRelPerArrr != null;
    return (principal *
                (maker ? Decimal.one : Decimal.one + totalTakerFeeRate) +
            await _engine.estimateWithdrawalFee(pay) *
                Decimal.fromInt(maker ? 1 : 3))
        .ceil(scale: pay.decimals);
  }

  Future<SwapIntent> validateForExecution(SwapIntent supplied) async {
    final intent = await reload(supplied);
    if (intent.executionVersion != 2 ||
        intent.acceptedQuote == null ||
        !intent.plan.hasCurrentFeeAssessment) {
      throw StateError(
        'Review a current funded quote before starting this swap.',
      );
    }
    final accepted = intent.acceptedQuote!;
    final fresh = await refreshIntentQuote(intent);
    if (accepted.isExpired(DateTime.now().toUtc()) ||
        !fresh.plan.hasCurrentFeeAssessment ||
        fresh.plan.requestedPayAmount > accepted.plan.requestedPayAmount ||
        fresh.plan.expectedReceiveAmount < accepted.minimumReceiveAmount ||
        fresh.plan.hasLimitRemainder != accepted.plan.hasLimitRemainder ||
        fresh.plan.marketPayAmount != accepted.plan.marketPayAmount) {
      throw SwapQuoteChanged(fresh);
    }
    return update(intent, (latest) {
      if (!{
            SwapIntentStatus.prepared,
            SwapIntentStatus.waitingForDeposit,
          }.contains(latest.status) ||
          latest.marketSwapUuid != null ||
          latest.limitOrderUuid != null ||
          latest.journal['orderDispatch'] != null ||
          latest.journal['automaticSettlementAbandoned'] == true ||
          latest.acceptedQuote?.id != accepted.id) {
        throw StateError(
          'This swap changed during quote validation. Resume its saved record before starting another order.',
        );
      }
      return latest.copyWith(
        plan: fresh.plan,
        status: SwapIntentStatus.prepared,
      );
    });
  }

  Future<SwapIntent> reload(SwapIntent intent) async =>
      await _store.find(intent.walletId, intent.id) ??
      (throw StateError('Swap record is missing.'));
  Future<SwapIntent> update(
    SwapIntent intent,
    SwapIntent Function(SwapIntent) change,
  ) => _store.update(intent.walletId, intent.id, change);
  Future<SwapIntent> dispatch(
    SwapIntent supplied, {
    required bool maker,
  }) async {
    var intent = await reload(supplied);
    if ((maker ? intent.limitOrderUuid : intent.marketSwapUuid) != null) {
      return intent;
    }
    if (intent.journal['orderDispatch'] != null) {
      throw StateError(
        'Order acknowledgement is uncertain. Reconcile the existing order before creating another.',
      );
    }
    intent = await update(intent, (latest) {
      if (latest.status != SwapIntentStatus.prepared ||
          latest.journal['orderDispatch'] != null) {
        throw StateError(
          'This swap is cancelled, already dispatched, or requires recovery.',
        );
      }
      return latest.copyWith(
        journal: {
          ...latest.journal,
          'orderDispatch': DateTime.now().toUtc().toIso8601String(),
        },
      );
    });
    final plan = intent.plan;
    final uuid = maker
        ? intent.side == SwapSide.buyArrr
              ? await _engine.placeRemainderBuyLimitPair(
                  plan,
                  pair: intent.pair,
                )
              : await _engine.placeSellLimit(
                  arrrAmount: plan.remainderArrrAmount,
                  priceLtcPerArrr: plan.limitPriceRelPerArrr!,
                  pair: intent.pair,
                )
        : intent.side == SwapSide.buyArrr
        ? await _engine.startMarketBuyPair(plan, pair: intent.pair)
        : await _engine.startMarketSell(
            arrrAmount: plan.marketArrrAmount,
            expectedLtcAmount: plan.marketRelAmount,
            pair: intent.pair,
          );
    return update(
      intent,
      (latest) => latest.copyWith(
        status: maker
            ? SwapIntentStatus.limitOrderPlaced
            : SwapIntentStatus.marketSwapStarted,
        marketSwapUuid: maker ? null : uuid,
        limitOrderUuid: maker ? uuid : null,
      ),
    );
  }

  Future<KdfSwapExecution> inspectSwap(String walletId, String uuid) =>
      withWallet(walletId, () => _engine.inspectSwap(uuid));
  Future<KdfOrderSnapshot> inspectOrder(String walletId, String uuid) =>
      withWallet(walletId, () => _engine.inspectOrder(uuid));
  Future<SwapFeeAssessment> assessFill(
    SwapIntent intent,
    KdfSwapExecution fill,
  ) => assessFills(intent, [fill]);

  /// One parent order settles once. Confirmed children contribute their actual
  /// volume and costs, while its delivery transaction uses one shared reserve.
  Future<SwapFeeAssessment> assessFills(
    SwapIntent intent,
    List<KdfSwapExecution> fills,
  ) async {
    final pay = intent.side == SwapSide.buyArrr
        ? intent.pair.relAsset
        : SwapAsset.arrr;
    final receive = intent.side == SwapSide.buyArrr
        ? SwapAsset.arrr
        : intent.pair.relAsset;
    if (fills.isEmpty || intent.plan.feeAssessment == null) {
      throw StateError(
        'Verified execution amounts are unavailable. No service fee was collected.',
      );
    }
    final maker = fills.first.role == 'maker';
    var principal = Decimal.zero;
    var protocol = Decimal.zero;
    var receivingCosts = Decimal.zero;
    final seen = <String>{};
    for (final fill in fills) {
      if (!fill.isSuccessful ||
          fill.uuid.isEmpty ||
          !seen.add(fill.uuid) ||
          fill.myCoin?.toUpperCase() != pay.ticker.toUpperCase() ||
          fill.otherCoin?.toUpperCase() != receive.ticker.toUpperCase() ||
          fill.myAmount == null ||
          fill.myAmount! <= Decimal.zero ||
          fill.myAmount != fill.myAmount!.truncate(scale: pay.decimals) ||
          fill.otherAmount == null ||
          fill.otherAmount! <= Decimal.zero ||
          fill.otherAmount !=
              fill.otherAmount!.truncate(scale: receive.decimals) ||
          fill.role != (maker ? 'maker' : 'taker')) {
        throw StateError(
          'Verified execution amounts are unavailable. No service fee was collected.',
        );
      }
      if (!maker &&
          (fill.protocolFee == null ||
              fill.protocolFee! < Decimal.zero ||
              fill.protocolFee !=
                  fill.protocolFee!.truncate(scale: pay.decimals))) {
        throw StateError(
          'The engine must expose the protocol fee paid for this fill before Stashi can settle its fee. Funds remain recoverable.',
        );
      }
      if (maker &&
          fill.protocolFee != null &&
          fill.protocolFee != Decimal.zero) {
        throw StateError(
          'The engine reported a protocol fee for a maker fill. Review the execution before settlement.',
        );
      }
      if (!fill.receiveConfirmed ||
          fill.netReceivedAmount == null ||
          fill.netReceivedAmount! <= Decimal.zero ||
          fill.netReceivedAmount! > fill.otherAmount! ||
          fill.netReceivedAmount !=
              fill.netReceivedAmount!.truncate(scale: receive.decimals)) {
        throw StateError(
          'The received amount has not been reconciled with the chain. No service fee was collected.',
        );
      }
      principal += fill.myAmount!;
      protocol += maker ? Decimal.zero : fill.protocolFee!;
      receivingCosts += fill.otherAmount! - fill.netReceivedAmount!;
    }
    final deliveryReserve = intent.plan.feeAssessment!.networkFees
        .where((entry) => entry.source == 'delivery')
        .fold(Decimal.zero, (sum, entry) => sum + entry.amount);
    return _policy.assessExecuted(
      payAsset: pay,
      executedPayAmount: principal,
      protocolFee: SwapFeeAmount(
        asset: pay,
        amount: protocol,
        kind: SwapFeeKind.protocol,
      ),
      networkFees: [
        SwapFeeAmount(
          asset: receive,
          amount: receivingCosts,
          paidFromTradingVolume: true,
          source: 'executed_receive',
        ),
        SwapFeeAmount(
          asset: receive,
          amount: deliveryReserve,
          kind: SwapFeeKind.withdrawal,
          paidFromTradingVolume: true,
          source: 'delivery',
        ),
      ],
      pair: intent.pair,
      isMaker: maker,
    );
  }

  Future<Map<String, dynamic>> deliver(
    SwapIntent intent, {
    required String action,
    required SwapAsset asset,
    required String address,
    required Decimal amount,
    required Decimal maxNetworkFee,
  }) => journal.send(
    intent: intent,
    action: action,
    prepare: () async {
      final prepared = await _engine.prepareWithdrawal(
        asset: asset,
        address: address,
        amount: amount,
      );
      if (prepared.networkFee == null || prepared.networkFee! > maxNetworkFee) {
        throw StateError(
          'The current delivery fee exceeds the approved blockchain reserve. Review updated costs before broadcasting.',
        );
      }
      return prepared.toJson();
    },
    alreadyBroadcast: (record) async =>
        await deliveryStatus(record) != KdfWithdrawalObservation.unknown,
    broadcast: (record) =>
        _engine.broadcastWithdrawal(PreparedKdfWithdrawal.fromJson(record)),
  );
  Future<KdfWithdrawalObservation> deliveryStatus(
    Map<String, dynamic> record,
  ) => _engine.withdrawalStatus(PreparedKdfWithdrawal.fromJson(record));

  Future<void> activateIntent(SwapIntent intent) =>
      _engine.activatePair(intent.pair);

  Future<void> prepareDelivery(
    SwapIntent intent, {
    required String action,
    required SwapAsset asset,
    required String address,
    required Decimal amount,
    required Decimal maxNetworkFee,
  }) async {
    final latest = await reload(intent);
    if (latest.journal[action] != null) return;
    final prepared = await _engine.prepareWithdrawal(
      asset: asset,
      address: address,
      amount: amount,
    );
    if (prepared.networkFee == null || prepared.networkFee! > maxNetworkFee) {
      throw StateError(
        'Delivery costs changed. Review the blockchain reserve before sending funds or collecting a fee.',
      );
    }
    await journal.patch(latest, action, {
      ...prepared.toJson(),
      'broadcast': false,
    });
  }

  Future<List<SwapIntent>> loadIntentHistory(String walletId) async {
    final intents = await _store.load(walletId);
    intents.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return intents;
  }

  Future<List<SwapIntent>> resumeIncompleteIntents(String walletId) async {
    final active = <SwapIntent>[];
    for (var intent in await loadIntentHistory(walletId)) {
      if ({
        SwapIntentStatus.completed,
        SwapIntentStatus.cancelled,
        SwapIntentStatus.failed,
        SwapIntentStatus.refunded,
      }.contains(intent.status)) {
        continue;
      }
      if (intent.executionVersion != 2) {
        intent = await update(
          intent,
          (latest) => latest.copyWith(
            status: SwapIntentStatus.recoveryRequired,
            lastError: 'This older swap needs reconciliation. Its funds and records were preserved.'
                .tr,
          ),
        );
      } else if (intent.isDepositExpired(DateTime.now().toUtc())) {
        intent = await update(
          intent,
          (latest) => latest.copyWith(
            status: SwapIntentStatus.recoveryRequired,
            lastError: 'The quote expired. Check for late deposits and review a fresh quote or recover the balance.'
                .tr,
          ),
        );
      }
      active.add(intent);
    }
    return active;
  }

  Future<SwapIntent> cancelIntent(
    SwapIntent supplied,
  ) => withWallet(supplied.walletId, () async {
    var intent = await reload(supplied);
    final uuid = intent.limitOrderUuid ?? intent.marketSwapUuid;
    final children = {...intent.childSwapUuids};
    if (uuid != null) {
      final order = await _engine.inspectOrder(uuid);
      if (order.uuid != uuid) {
        throw StateError('The order response does not match this swap.');
      }
      children.addAll(order.startedSwaps);
      final alreadyClosed =
          order.phase == KdfOrderPhase.cancelled ||
          order.phase == KdfOrderPhase.expired ||
          order.phase == KdfOrderPhase.filled;
      if (!alreadyClosed && !order.cancellable) {
        throw StateError(
          'This order cannot be cancelled while matching. Started swaps still need to settle.',
        );
      }
      if (!alreadyClosed) await _engine.cancelOrder(uuid);
      // A new match can be committed while cancellation removes the remainder.
      // Keep monitoring pinned until a fresh closed-order response reveals all
      // its children; the earlier empty list does not prove nothing started.
      intent = await update(
        intent,
        (latest) => latest.copyWith(
          status: SwapIntentStatus.settling,
          childSwapUuids: {...latest.childSwapUuids, ...children}.toList(),
          journal: {
            ...latest.journal,
            'remainderCancelled': true,
            'cancellationPending': true,
          },
        ),
      );
      try {
        final closed = await _engine.inspectOrder(uuid);
        children.addAll(closed.startedSwaps);
        if (closed.uuid != uuid ||
            !{
              KdfOrderPhase.cancelled,
              KdfOrderPhase.expired,
              KdfOrderPhase.filled,
            }.contains(closed.phase) ||
            closed.phase == KdfOrderPhase.filled && children.isEmpty) {
          throw StateError('The cancelled remainder has not been reconciled.');
        }
      } catch (_) {
        await update(
          intent,
          (latest) => latest.copyWith(
            status: SwapIntentStatus.recoveryRequired,
            childSwapUuids: {...latest.childSwapUuids, ...children}.toList(),
            lastError: 'Cancellation was acknowledged, but its started swaps still need reconciliation. Keep this existing record; do not start a replacement order.',
          ),
        );
        throw StateError(
          'Cancellation needs reconciliation before its remaining funds can be released.',
        );
      }
    } else if (intent.journal['orderDispatch'] != null) {
      throw StateError(
        'Reconcile the uncertain order acknowledgement before cancellation.',
      );
    }
    return update(intent, (latest) {
      // Dispatch and cancellation can both wait on the same storage read.
      // Recheck under the store's serialized update before declaring success.
      if (uuid == null &&
          (latest.marketSwapUuid != null ||
              latest.limitOrderUuid != null ||
              latest.journal['orderDispatch'] != null)) {
        throw StateError(
          'The order started during cancellation. Reconcile it before cancelling its remainder.',
        );
      }
      if (uuid != null &&
          (latest.limitOrderUuid ?? latest.marketSwapUuid) != uuid) {
        throw StateError(
          'The order changed during cancellation. Reconcile its saved record.',
        );
      }
      final allChildren = {...latest.childSwapUuids, ...children};
      return latest.copyWith(
        status: allChildren.isEmpty
            ? SwapIntentStatus.cancelled
            : SwapIntentStatus.settling,
        childSwapUuids: allChildren.toList(),
        journal: {
          ...latest.journal,
          'remainderCancelled': true,
          'cancellationPending': false,
        },
        lastError: allChildren.isEmpty
            ? 'Unfilled order cancelled. Remaining swap funds can be withdrawn.'
                  .tr
            : 'Unfilled remainder cancelled. Started swaps are still being settled and delivered.'
                  .tr,
      );
    });
  });
  Future<SwapIntent> markIntentFailed(SwapIntent intent, String error) =>
      update(
        intent,
        (latest) => latest.copyWith(
          status: SwapIntentStatus.recoveryRequired,
          lastError: error,
        ),
      );

  Future<Decimal> currentFundingBalance(
    String walletId, {
    required SwapAsset asset,
  }) => withWallet(walletId, () async {
    await _activate(asset);
    return _engine.coinBalance(asset);
  });
  Future<Decimal> currentRelDepositBalance(
    String walletId, {
    SwapPair pair = SwapPair.arrrLtc,
  }) => currentFundingBalance(walletId, asset: pair.relAsset);
  Future<Decimal> currentLtcDepositBalance(String walletId) =>
      currentRelDepositBalance(walletId);
  Future<Decimal> currentArrrBalance(String walletId) =>
      currentFundingBalance(walletId, asset: SwapAsset.arrr);
  Future<String> getFundingDepositAddress(
    String walletId, {
    required SwapAsset asset,
  }) => withWallet(walletId, () async {
    await _activate(asset);
    return _engine.getDepositAddress(asset);
  });
  Future<String> getArrrDepositAddress(String walletId) =>
      getFundingDepositAddress(walletId, asset: SwapAsset.arrr);
  Future<void> withdrawFundingAsset({
    required String walletId,
    required SwapAsset asset,
    required String address,
    required Decimal amount,
  }) => _withdraw(walletId, asset, address, amount);
  Future<void> withdrawAllArrrToWallet({
    required String walletId,
    required String address,
  }) => _withdraw(walletId, SwapAsset.arrr, address, null);
  Future<void> withdrawAllRel({
    required String walletId,
    required String address,
    SwapPair pair = SwapPair.arrrLtc,
  }) => _withdraw(walletId, pair.relAsset, address, null);
  Future<void> withdrawAllLtc({
    required String walletId,
    required String address,
  }) => withdrawAllRel(walletId: walletId, address: address);
  Future<void> _withdraw(
    String walletId,
    SwapAsset asset,
    String address,
    Decimal? amount,
  ) async {
    final id = 'withdraw-${_uuid.v4()}';
    await jobs.run(
      walletId,
      id,
      () => withWallet(walletId, () async {
        await _activate(asset);
        final pending = (await loadIntentHistory(walletId))
            .where(
              (entry) =>
                  entry.journal['recoveryWithdrawal'] == true &&
                  entry.status != SwapIntentStatus.completed &&
                  entry.journal['asset'] == asset.ticker,
            )
            .firstOrNull;
        final reserved = (await resumeIncompleteIntents(walletId))
            .where(
              (entry) =>
                  entry.journal['recoveryWithdrawal'] != true &&
                  (entry.marketSwapUuid != null ||
                      entry.limitOrderUuid != null ||
                      entry.journal['orderDispatch'] != null),
            )
            .toList();
        // A recovery request may abandon automatic collection only after the
        // engine proves every HTLC is finished and no signed settlement exists.
        for (final entry in reserved) {
          await _verifyManualRecovery(entry);
        }
        if (pending != null &&
            (pending.destinationRelAddress != address ||
                pending.journal['withdrawalMax'] != (amount == null) ||
                (amount != null &&
                    pending.journal['withdrawalAmount'] !=
                        amount.toString()))) {
          throw StateError(
            'A different withdrawal of this asset is still pending. Reconcile that saved withdrawal before creating another.',
          );
        }
        for (final entry in reserved) {
          await update(entry, (latest) {
            if (latest.status != SwapIntentStatus.recoveryRequired ||
                _hasSignedSettlement(latest) ||
                latest.marketSwapUuid != entry.marketSwapUuid ||
                latest.limitOrderUuid != entry.limitOrderUuid) {
              throw StateError(
                'The swap changed during recovery. Reconcile it before withdrawing.',
              );
            }
            return latest.copyWith(
              status: SwapIntentStatus.cancelled,
              journal: {
                ...latest.journal,
                'automaticSettlementAbandoned': true,
              },
              lastError: 'Automatic settlement was abandoned for an explicitly requested recovery withdrawal.',
            );
          });
        }
        final zero = Decimal.zero;
        final pair = asset == SwapAsset.varrr
            ? SwapPair.arrrVarrr
            : SwapPair.arrrLtc;
        final intent =
            pending ??
            SwapIntent(
              id: id,
              walletId: walletId,
              pair: pair,
              side: SwapSide.sellArrr,
              status: SwapIntentStatus.recoveryRequired,
              createdAt: DateTime.now().toUtc(),
              updatedAt: DateTime.now().toUtc(),
              destinationLtcAddress: address,
              plan: SwapPlan(
                side: SwapSide.sellArrr,
                pair: pair,
                referencePriceLtcPerArrr: zero,
                marketArrrAmount: zero,
                marketLtcAmount: zero,
                remainderLtcAmount: zero,
                remainderArrrAmount: zero,
                slippageCap: zero,
                realizedSlippage: zero,
                fills: const [],
                appFeeArrrAmount: zero,
              ),
              journal: {
                'recoveryWithdrawal': true,
                'asset': asset.ticker,
                'withdrawalMax': amount == null,
                if (amount != null) 'withdrawalAmount': amount.toString(),
              },
            );
        if (pending == null) await _store.upsert(intent);
        await journal.send(
          intent: intent,
          action: 'recoveryDelivery',
          prepare: () async => (await _engine.prepareWithdrawal(
            asset: asset,
            address: address,
            amount: amount,
            max: amount == null,
          )).toJson(),
          alreadyBroadcast: (record) async =>
              await deliveryStatus(record) != KdfWithdrawalObservation.unknown,
          broadcast: (record) => _engine.broadcastWithdrawal(
            PreparedKdfWithdrawal.fromJson(record),
          ),
        );
        await update(
          intent,
          (latest) => latest.copyWith(
            status: SwapIntentStatus.settling,
            lastError: 'Withdrawal broadcast. Delivery is awaiting blockchain confirmation.'
                .tr,
          ),
        );
      }),
    );
  }

  Future<void> _verifyManualRecovery(SwapIntent intent) async {
    final message = 'Finish or cancel the existing order before withdrawing its reserved funds. Pending swaps and signed deliveries must be reconciled first.'
        .tr;
    if (intent.executionVersion != 2 ||
        intent.status != SwapIntentStatus.recoveryRequired ||
        _hasSignedSettlement(intent)) {
      throw StateError(message);
    }
    final uuid = intent.limitOrderUuid ?? intent.marketSwapUuid;
    if (uuid == null) throw StateError(message);
    final order = await _engine.inspectOrder(uuid);
    if (order.uuid != uuid ||
        !{
          KdfOrderPhase.filled,
          KdfOrderPhase.cancelled,
          KdfOrderPhase.expired,
        }.contains(order.phase)) {
      throw StateError(message);
    }
    final children = {...intent.childSwapUuids, ...order.startedSwaps};
    if (children.isEmpty && order.phase == KdfOrderPhase.filled) {
      throw StateError(message);
    }
    for (final child in children) {
      final fill = await _engine.inspectSwap(child);
      final preFundingFailure =
          fill.phase == KdfSwapPhase.failed &&
          !fill.recoverable &&
          fill.events.any(
            (event) => event.endsWith('Failed') || event == 'Aborted',
          ) &&
          !fill.events.any(
            (event) => const {
              'MakerPaymentSent',
              'TakerPaymentSent',
              'TakerFundingSent',
              'MakerPaymentSentFundingSpendGenerated',
            }.contains(event),
          );
      if (fill.uuid != child ||
          !(fill.isSuccessful && fill.receiveConfirmed ||
              fill.phase == KdfSwapPhase.refunded ||
              preFundingFailure)) {
        throw StateError(message);
      }
    }
  }

  Future<void> _activate(SwapAsset asset) => _engine.activatePair(
    asset == SwapAsset.varrr ? SwapPair.arrrVarrr : SwapPair.arrrLtc,
  );
  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) =>
      withWallet(walletId, () async {
        // The public order book does not depend on a wallet's coin activation
        // or scan. Funding, fee previews and execution still activate the pair.
        final book = await _engine.loadOrderbook(pair);
        return (asks: book.asks, bids: book.bids);
      });
  Future<void> shutdown() => _engine.dispose();
}
