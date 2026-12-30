import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:rational/rational.dart';
import 'package:uuid/uuid.dart';

import '../ffi/ffi_bridge.dart';
import '../i18n/arb_text_localizer.dart';
import 'kdf_swap_engine.dart';
import 'kdf_swap_payloads.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_trade_numbers.dart';
import 'swap_execution_journal.dart';
import 'swap_fee_policy.dart';
import 'swap_intent_store.dart';
import 'swap_models.dart';
import 'swap_order_progress.dart';
import 'swap_quote_engine.dart';

class SwapQuoteChanged implements Exception {
  const SwapQuoteChanged(this.quote);
  final SwapQuote quote;
  @override
  String toString() =>
      'The quote changed. Review the updated amounts and costs before continuing.';
}

class SwapDeliveryFeeLimitExceeded implements Exception {
  const SwapDeliveryFeeLimitExceeded();
}

class SwapRecoveryNotReady implements Exception {
  const SwapRecoveryNotReady();
}

class SwapFundsReserved implements Exception {
  const SwapFundsReserved();
}

/// Only these categories may leave the wallet in an opt-in diagnostic log.
enum SettlementIssue {
  missingTerms,
  missingLimit,
  invalidFill,
  fillOwnership,
  roleChanged,
  legCosts,
  belowLimit,
  protocolReceipt,
  makerFee,
  receiveCredit,
  duplicateCredit,
  receiveCosts,
  feePolicy,
  approvedCosts,
  missingRecipient,
  belowMinimum,
}

class SwapSettlementError extends StateError {
  SwapSettlementError(this.issue, super.message);
  final SettlementIssue issue;
}

class _Reservation {
  const _Reservation(this.amount, this.pendingReceipts);

  final Decimal amount;

  /// Open makers whose fills must still match after reading the balance.
  final Map<String, ({SwapAsset pay, Set<String> fills})> pendingReceipts;

  bool get isEmpty => amount == Decimal.zero && pendingReceipts.isEmpty;
}

class AtomicSwapService {
  AtomicSwapService({
    required this._engine,
    required SwapIntentStore intentStore,
    SwapQuoteEngine quoteEngine = const SwapQuoteEngine(),
    Future<String> Function(String)? receivingAddress,
    this._feePreviewTimeout = const Duration(seconds: 25),
  }) : _store = intentStore,
       _planner = quoteEngine,
       _receivingAddress = receivingAddress ?? FfiBridge.currentReceiveAddress,
       journal = SwapExecutionJournal(intentStore);
  final KdfSwapEngine _engine;
  final SwapIntentStore _store;
  final SwapQuoteEngine _planner;
  final Future<String> Function(String) _receivingAddress;
  final Duration _feePreviewTimeout;
  Future<void> _feePreviewTail = Future<void>.value();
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
    bool Function()? shouldContinue,
  }) => _quote(
    walletId,
    SwapSide.buyArrr,
    ltcAmount,
    pair,
    slippageCap,
    shouldContinue: shouldContinue,
  );
  Future<SwapQuote> quoteSellArrr({
    required String walletId,
    required Decimal arrrAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool keepRelInSwapBalance = false,
    bool Function()? shouldContinue,
  }) => _quote(
    walletId,
    SwapSide.sellArrr,
    arrrAmount,
    pair,
    slippageCap,
    keepRelInSwapBalance: keepRelInSwapBalance,
    shouldContinue: shouldContinue,
  );

  Future<SwapQuote> _quote(
    String walletId,
    SwapSide side,
    Decimal amount,
    SwapPair pair,
    Decimal? slippage, {
    bool keepRelInSwapBalance = false,
    String? arrrPayoutAddress,
    bool Function()? shouldContinue,
  }) => withWallet(walletId, () async {
    Future<Decimal> estimateArrrPayout() =>
        _estimateArrrPayout(walletId, arrrPayoutAddress);
    _requireCurrentQuote(shouldContinue);
    await _engine.activatePair(pair);
    _requireCurrentQuote(shouldContinue);
    final book = await _engine.loadOrderbook(pair);
    _requireCurrentQuote(shouldContinue);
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
            keepRelInSwapBalance: keepRelInSwapBalance,
          );
    final offers = side == SwapSide.buyArrr ? book.asks : book.bids;
    plan = _planner.withMarketExecutionLegs(plan, offers);
    // A wider price limit must still exclude fills ruled out by KDF.
    SwapQuote partial(SwapPlan matched, {Decimal? minimumPayment}) => _newQuote(
      walletId,
      pair,
      matched,
      null,
      fullAmountLimitPercent: _planner.fullAmountLimitPercent(
        matched,
        offers,
        minimumPayment: minimumPayment,
      ),
    );
    if (plan.hasLimitRemainder) return partial(plan);
    Map<String, dynamic>? preimage;
    if (plan.hasMarketFill) {
      try {
        if (plan.executionLegs.isNotEmpty) {
          Decimal? observedMinimum;
          final assessed = await _assessLegs(
            plan,
            estimateArrrPayout,
            shouldContinue,
            (minimum) {
              observedMinimum = minimum;
              return _planner.withMarketExecutionLegs(
                plan,
                offers,
                minimumPayment: minimum,
              );
            },
          );
          if (assessed.plan.hasLimitRemainder) {
            return partial(assessed.plan, minimumPayment: observedMinimum);
          }
          return _newQuote(walletId, pair, assessed.plan, assessed.preimage);
        }
        preimage = await _engine.tradePreimageForPlan(plan, pair: pair);
        _requireCurrentQuote(shouldContinue);
        final fee = _policy.assessTaker(
          payAsset: side == SwapSide.buyArrr ? pair.relAsset : pair.baseAsset,
          executedPayAmount: plan.marketPayAmount,
          preimage: preimage,
          pair: pair,
        );
        plan = plan.withFeeAssessment(
          await _deliveryCosts(
            plan,
            fee,
            estimateArrrPayout: estimateArrrPayout,
            requireCurrent: () => _requireCurrentQuote(shouldContinue),
          ),
        );
      } catch (error) {
        // A balance-gated preimage is unavailable before an external deposit.
        // This remains indicative and cannot authorise a trade.
        if (!isKdfInsufficientBalanceError(error)) rethrow;
      }
    }
    return _newQuote(walletId, pair, plan, preimage);
  });

  void _requireCurrentQuote(bool Function()? shouldContinue) {
    if (shouldContinue?.call() == false) {
      throw const SwapQuoteUnavailableException('The quote was cancelled.');
    }
  }

  Future<({SwapPlan plan, Map<String, dynamic>? preimage})> _assessLegs(
    SwapPlan plan,
    Future<Decimal> Function() estimateArrrPayout,
    bool Function()? shouldContinue,
    SwapPlan Function(Decimal minimumPayment) replan,
  ) {
    var expired = false;
    final appraisal = _feePreviewTail.then((_) async {
      void requireCurrent() {
        if (expired) {
          throw SwapQuoteUnavailableException(
            'Fee estimates took too long. Try again.'.tr,
          );
        }
        _requireCurrentQuote(shouldContinue);
      }

      try {
        return await _assessLegBatches(
          plan,
          estimateArrrPayout,
          requireCurrent,
        );
      } on UncollectibleTakerFee catch (error) {
        // KDF prices the payment, not the maker ID. Rematch once with
        // the observed floor, inside the original deadline and price cap.
        requireCurrent();
        final revised = replan(error.minimumPayment);
        if (revised.limitPriceRelPerArrr == null && revised.hasLimitRemainder) {
          return (plan: revised, preimage: null);
        }
        return _assessLegBatches(revised, estimateArrrPayout, requireCurrent);
      }
    });
    // Keep this queue tied to the real batch, even if the result has timed
    // out for the caller. Read-only RPCs already sent may still be draining.
    _feePreviewTail = appraisal.then<void>((_) {}, onError: (Object _) {});
    return appraisal.timeout(
      _feePreviewTimeout,
      onTimeout: () {
        expired = true;
        throw SwapQuoteUnavailableException(
          'Fee estimates took too long. Try again.'.tr,
        );
      },
    );
  }

  Future<({SwapPlan plan, Map<String, dynamic> preimage})> _assessLegBatches(
    SwapPlan initialPlan,
    Future<Decimal> Function() estimateArrrPayout,
    void Function() requireCurrent,
  ) async {
    var plan = initialPlan;
    final pay = plan.side == SwapSide.buyArrr
        ? plan.pair.relAsset
        : plan.pair.baseAsset;
    final estimated = <SwapExecutionLeg>[];
    final network = <SwapFeeAmount>[];
    var protocol = Decimal.zero;
    Future<SwapFeeAssessment> assessFee(SwapExecutionLeg leg) async {
      final preview = await _engine.tradePreimageForLeg(
        leg,
        side: plan.side,
        pair: plan.pair,
      );
      return leg.isMaker
          ? _policy.assessMaker(
              payAsset: pay,
              executedPayAmount: leg.payAmount(plan.side),
              preimage: preview,
              pair: plan.pair,
            )
          : _policy.assessTaker(
              payAsset: pay,
              executedPayAmount: leg.payAmount(plan.side),
              preimage: preview,
              pair: plan.pair,
            );
    }

    // KDF does not receive the maker ID for a fee preview. Exact duplicate
    // terms share one request in this quote, but every leg retains its fees.
    final exactFees = <(Rational, Rational), Future<SwapFeeAssessment>>{};
    Future<SwapExecutionLeg> assessLeg(SwapExecutionLeg leg) async {
      final terms = leg.isMaker ? null : leg.matchAmounts;
      final fee = await (terms == null
          ? assessFee(leg)
          : exactFees.putIfAbsent((
              terms.arrr,
              terms.rel,
            ), () => assessFee(leg)));
      return leg.withFees(fee);
    }

    const batchSize = 4;
    for (var start = 0; start < plan.executionLegs.length; start += batchSize) {
      requireCurrent();
      final batch = await Future.wait(
        plan.executionLegs.skip(start).take(batchSize).map(assessLeg),
      );
      estimated.addAll(batch);
      for (final leg in batch) {
        final fee = leg.feeAssessment!;
        network.addAll(fee.networkFees);
        protocol += fee.protocolFee.amount;
      }
    }
    requireCurrent();
    plan = plan.withExecutionLegs(estimated);
    final fee = _policy.assessExecuted(
      payAsset: pay,
      executedPayAmount: plan.plannedPayAmount,
      takerPayAmount: plan.takerPayAmount,
      isMaker: plan.takerPayAmount == Decimal.zero,
      protocolFee: SwapFeeAmount(
        asset: pay,
        amount: protocol,
        kind: SwapFeeKind.protocol,
      ),
      networkFees: network,
      pair: plan.pair,
    );
    return (
      plan: plan.withFeeAssessment(
        await _deliveryCosts(
          plan,
          fee,
          estimateArrrPayout: estimateArrrPayout,
          requireCurrent: requireCurrent,
        ),
      ),
      preimage: {
        'executionLegs': estimated.map((leg) => leg.toJson()).toList(),
      },
    );
  }

  Future<SwapQuote> quoteLimit({
    required String walletId,
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
    bool keepRelInSwapBalance = false,
    String? arrrPayoutAddress,
    bool Function()? shouldContinue,
  }) => withWallet(walletId, () async {
    Future<Decimal> estimateArrrPayout() =>
        _estimateArrrPayout(walletId, arrrPayoutAddress);
    if (amount <= Decimal.zero || price <= Decimal.zero) {
      throw StateError('Enter a positive order amount and price.');
    }
    _requireCurrentQuote(shouldContinue);
    await _engine.activatePair(pair);
    _requireCurrentQuote(shouldContinue);
    final buy = side == SwapSide.buyArrr;
    final book = await _engine.loadOrderbook(pair);
    _requireCurrentQuote(shouldContinue);
    SwapPlan match([Decimal? minimum]) => _planner.planLimit(
      side: side,
      pair: pair,
      amount: amount,
      price: price,
      offers: buy ? book.asks : book.bids,
      minimumPayment: minimum,
      keepRelInSwapBalance: !buy && keepRelInSwapBalance,
    );
    var plan = match();
    Map<String, dynamic>? preimage;
    try {
      final pay = buy ? pair.relAsset : pair.baseAsset;
      if (plan.executionLegs.isEmpty) {
        preimage = await _engine.tradePreimageForLimit(
          side: side,
          pair: pair,
          amount: amount,
          priceRelPerArrr: price,
        );
        _requireCurrentQuote(shouldContinue);
        final maker = _policy.assessMaker(
          payAsset: pay,
          executedPayAmount: amount,
          preimage: preimage,
          pair: pair,
        );
        plan = plan.withFeeAssessment(
          await _deliveryCosts(
            plan,
            maker,
            estimateArrrPayout: estimateArrrPayout,
            requireCurrent: () => _requireCurrentQuote(shouldContinue),
          ),
        );
        return _newQuote(walletId, pair, plan, preimage);
      }
      final assessed = await _assessLegs(
        plan,
        estimateArrrPayout,
        shouldContinue,
        match,
      );
      plan = assessed.plan;
      preimage = assessed.preimage;
    } catch (error) {
      if (!isKdfInsufficientBalanceError(error)) rethrow;
    }
    return _newQuote(walletId, pair, plan, preimage);
  });

  Future<SwapFeeAssessment> _deliveryCosts(
    SwapPlan plan,
    SwapFeeAssessment fee, {
    required Future<Decimal> Function() estimateArrrPayout,
    void Function()? requireCurrent,
  }) async {
    final receive = plan.side == SwapSide.buyArrr
        ? plan.pair.baseAsset
        : plan.pair.relAsset;
    Future<Decimal> estimate(Future<Decimal> Function() request) async {
      requireCurrent?.call();
      final fee = await request();
      requireCurrent?.call();
      return fee;
    }

    return _policy.assessExecuted(
      payAsset: fee.payAsset,
      executedPayAmount: fee.executedPayAmount,
      protocolFee: fee.protocolFee,
      pair: plan.pair,
      isMaker: fee.isMaker,
      takerPayAmount: fee.takerPayAmount,
      networkFees: [
        ...fee.networkFees,
        if (!plan.keepRelInSwapBalance)
          SwapFeeAmount(
            asset: receive,
            amount: await estimate(
              receive == SwapAsset.arrr
                  ? estimateArrrPayout
                  : () => _engine.estimateWithdrawalFee(receive),
            ),
            kind: SwapFeeKind.withdrawal,
            paidFromTradingVolume: true,
            source: 'delivery',
          ),
        if (fee.appFee.amount > Decimal.zero)
          SwapFeeAmount(
            asset: fee.payAsset,
            amount: await estimate(
              () => _engine.estimateWithdrawalFee(fee.payAsset),
            ),
            source: 'app_fee_transfer',
          ),
      ],
    );
  }

  Future<Decimal> _estimateArrrPayout(String walletId, String? address) async =>
      _engine.estimateArrrWithdrawalFee(
        address ?? await _receivingAddress(walletId),
      );

  SwapQuote _newQuote(
    String walletId,
    SwapPair pair,
    SwapPlan plan,
    Map<String, dynamic>? preimage, {
    Decimal? fullAmountLimitPercent,
  }) => SwapQuote.fromJson(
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
          fullAmountLimitPercent: fullAmountLimitPercent,
          minimumReceiveOverride: plan.limitPriceRelPerArrr == null
              ? null
              : (plan.side == SwapSide.buyArrr
                        ? (plan.plannedPayAmount / plan.limitPriceRelPerArrr!)
                              .toDecimal(scaleOnInfinitePrecision: 16)
                              .floor(scale: 8)
                        : (plan.plannedPayAmount * plan.limitPriceRelPerArrr!)
                              .floor(scale: 8)) -
                    (plan.feeAssessment?.receiveDeduction(
                          plan.side == SwapSide.buyArrr
                              ? SwapAsset.arrr
                              : pair.relAsset,
                        ) ??
                        Decimal.zero),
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
    if ((quote.plan.executionLegs.isEmpty ||
            quote.plan.limitPriceRelPerArrr == null) &&
        quote.plan.hasMarketFill &&
        quote.plan.hasLimitRemainder) {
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
            !stored.canReprepare)) {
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
      if (quote.plan.keepRelInSwapBalance &&
          (buy ||
              destination !=
                  await _engine.getDepositAddress(quote.pair.relAsset))) {
        throw StateError(
          'The receiving address does not match this swap balance. Review the destination again.',
        );
      }
      final fees = quote.plan.feeAssessment;
      if (receive != null && fees != null) {
        final reserve = fees.networkFees
            .where((entry) => entry.source == 'delivery')
            .fold(Decimal.zero, (sum, entry) => sum + entry.amount);
        if (reserve != await _engine.estimateArrrWithdrawalFee(receive)) {
          throw SwapQuoteChanged(
            await _refreshPlanQuote(quote.walletId, quote.plan, receive),
          );
        }
      }
      final appFee = fees?.appFee;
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
        if (!latest.canReprepare) {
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

  Future<SwapQuote> refreshIntentQuote(SwapIntent intent) => _refreshPlanQuote(
    intent.walletId,
    intent.plan,
    intent.arrReceivingAddress,
  );

  Future<SwapQuote> refreshReviewQuote(
    SwapQuote quote, {
    String? arrrPayoutAddress,
    required bool Function() shouldContinue,
  }) => _refreshPlanQuote(
    quote.walletId,
    quote.plan,
    arrrPayoutAddress,
    shouldContinue: shouldContinue,
  );

  Future<SwapQuote> _refreshPlanQuote(
    String walletId,
    SwapPlan plan,
    String? arrrPayoutAddress, {
    bool Function()? shouldContinue,
  }) {
    if (plan.limitPriceRelPerArrr != null) {
      return quoteLimit(
        walletId: walletId,
        side: plan.side,
        pair: plan.pair,
        amount: plan.plannedPayAmount,
        price: plan.limitPriceRelPerArrr!,
        keepRelInSwapBalance: plan.keepRelInSwapBalance,
        arrrPayoutAddress: arrrPayoutAddress,
        shouldContinue: shouldContinue,
      );
    }
    return _quote(
      walletId,
      plan.side,
      plan.marketPayAmount,
      plan.pair,
      plan.slippageCap,
      keepRelInSwapBalance: plan.keepRelInSwapBalance,
      arrrPayoutAddress: arrrPayoutAddress,
      shouldContinue: shouldContinue,
    );
  }

  Future<Decimal> fundingRequirement(SwapQuote quote) async {
    if (quote.plan.hasCurrentFeeAssessment) {
      return quote.plan.requestedPayAmount;
    }
    final plan = quote.plan;
    final principal = plan.executionLegs.isNotEmpty
        ? plan.plannedPayAmount
        : plan.hasMarketFill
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
    return (principal +
            (plan.executionLegs.isNotEmpty
                    ? plan.takerPayAmount
                    : maker
                    ? Decimal.zero
                    : principal) *
                totalTakerFeeRate +
            await _engine.estimateWithdrawalFee(pay) *
                Decimal.fromInt(
                  plan.executionLegs.isNotEmpty
                      ? plan.executionLegs.length * 3
                      : maker
                      ? 1
                      : 3,
                ))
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
    final approvedFees = accepted.plan.feeAssessment;
    final freshFees = fresh.plan.feeAssessment;
    if (accepted.isExpired(DateTime.now().toUtc()) ||
        !fresh.plan.hasCurrentFeeAssessment ||
        approvedFees == null ||
        freshFees == null ||
        fresh.plan.keepRelInSwapBalance != accepted.plan.keepRelInSwapBalance ||
        freshFees.takerPayAmount > approvedFees.takerPayAmount ||
        freshFees.totalServiceFee.amount >
            approvedFees.totalServiceFee.amount ||
        SwapAsset.values.any(
          (asset) => [false, true].any(
            (fromVolume) =>
                freshFees.networkFeeFor(
                  asset,
                  paidFromTradingVolume: fromVolume,
                ) >
                approvedFees.networkFeeFor(
                  asset,
                  paidFromTradingVolume: fromVolume,
                ),
          ),
        ) ||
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
          latest.settlementStopped ||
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
    if (intent.plan.executionLegs.isNotEmpty) {
      await observeExecutionLegs(intent);
      return reload(intent);
    }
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

  /// Resume a saved sweep. A new taker may overlap settlement only when prior
  /// pending takers' outgoing payments and fees are confirmed and KDF reports
  /// enough spendable balance. A maker remainder requires every taker to close.
  Future<({Set<String> children, bool closed, bool makerOpen})>
  observeExecutionLegs(
    SwapIntent supplied, {
    bool allowOrderChanges = true,
  }) async {
    var intent = await reload(supplied);
    if (!intent.plan.hasCurrentFeeAssessment ||
        intent.acceptedQuote == null ||
        intent.plan.executionLegs.isEmpty ||
        intent.plan.keepRelInSwapBalance !=
            intent.acceptedQuote!.plan.keepRelInSwapBalance) {
      throw StateError(
        'Review valid execution and fee terms before continuing this order.',
      );
    }
    final allChildren = <String>{...intent.childSwapUuids};
    final observedChildren = <String>{};
    final observedOrders = <String>{};
    final unsettledFunding = <(KdfSwapExecution, SwapFeeAssessment)>[];
    final pay = intent.side == SwapSide.buyArrr
        ? intent.pair.relAsset
        : SwapAsset.arrr;
    final receive = intent.side == SwapSide.buyArrr
        ? SwapAsset.arrr
        : intent.pair.relAsset;
    var waitingForFunding = false;
    var allTerminal = true;
    var makerOpen = false;
    var successfulPay = Decimal.zero;
    for (var index = 0; index < intent.plan.executionLegs.length; index++) {
      final key = SwapExecutionJournal.legKey(index);
      final planned = intent.plan.executionLegs[index];
      var record = intent.journal[key] is Map
          ? Map<String, dynamic>.from(intent.journal[key] as Map)
          : null;
      if (record == null) {
        if (intent.journal['executionCancelled'] == true) continue;
        if (!allowOrderChanges) {
          return (children: allChildren, closed: false, makerOpen: makerOpen);
        }
        if (!allTerminal) {
          if (planned.isMaker || waitingForFunding) {
            return (children: allChildren, closed: false, makerOpen: makerOpen);
          }
          for (final (fill, fees) in unsettledFunding) {
            if (!await _engine.hasConfirmedTakerFunding(fill, fees)) {
              return (
                children: allChildren,
                closed: false,
                makerOpen: makerOpen,
              );
            }
          }
        }
        final dispatched = await _dispatchExecutionLeg(
          intent,
          index,
          successfulPay,
          overlapsSettlement: !allTerminal,
        );
        if (dispatched == null) {
          return (children: allChildren, closed: false, makerOpen: makerOpen);
        }
        intent = dispatched;
        record = Map<String, dynamic>.from(intent.journal[key] as Map);
        if (record['skipped'] == true) continue;
        return (
          children: allChildren,
          closed: false,
          makerOpen: planned.isMaker,
        );
      }
      if (record['skipped'] == true) continue;
      final uuid = record['uuid'];
      if (uuid is! String || uuid.isEmpty) {
        await markIntentFailed(
          intent,
          'An order acknowledgement is uncertain. Keep this saved order for reconciliation; it will not be submitted again.',
        );
        throw StateError(
          'Order acknowledgement is uncertain. Reconcile the existing order before continuing.',
        );
      }
      if (!observedOrders.add(uuid)) {
        throw StateError('Multiple fills have the same saved order identity.');
      }
      final actualLeg = SwapExecutionLeg.fromJson(
        Map<String, dynamic>.from(record['leg'] as Map),
      );
      final savedFees = actualLeg.feeAssessment;
      if (actualLeg.isMaker != planned.isMaker ||
          actualLeg.priceRelPerArrr != planned.priceRelPerArrr ||
          actualLeg.orderId != planned.orderId ||
          actualLeg.matchAmounts?.arrr != planned.matchAmounts?.arrr ||
          actualLeg.matchAmounts?.rel != planned.matchAmounts?.rel ||
          actualLeg.payAmount(intent.side) <= Decimal.zero ||
          actualLeg.payAmount(intent.side) > planned.payAmount(intent.side) ||
          (planned.isMaker
              ? actualLeg.payAmount(intent.side) >
                    intent.plan.plannedPayAmount - successfulPay
              : actualLeg.arrrAmount != planned.arrrAmount ||
                    actualLeg.relAmount != planned.relAmount) ||
          savedFees?.isCurrentPolicy != true ||
          savedFees!.payAsset != pay ||
          savedFees.isMaker != planned.isMaker ||
          savedFees.executedPayAmount != actualLeg.payAmount(intent.side)) {
        throw StateError(
          'Saved order quantities or fee terms differ from the approved execution.',
        );
      }
      var order = await _engine.inspectOrder(uuid);
      if (order.uuid != uuid) {
        throw StateError('Order identity does not match the saved execution.');
      }
      final expectedBase = planned.isMaker && intent.side == SwapSide.buyArrr
          ? intent.pair.relTicker
          : intent.pair.baseTicker;
      final expectedRel = planned.isMaker && intent.side == SwapSide.buyArrr
          ? intent.pair.baseTicker
          : intent.pair.relTicker;
      if (order.role != null &&
              order.role != (planned.isMaker ? 'maker' : 'taker') ||
          order.base != null && order.base != expectedBase ||
          order.rel != null && order.rel != expectedRel) {
        throw StateError('The saved order role or trading pair changed.');
      }
      if (allowOrderChanges &&
          intent.journal['executionCancelled'] == true &&
          order.cancellable &&
          !{
            KdfOrderPhase.filled,
            KdfOrderPhase.cancelled,
            KdfOrderPhase.expired,
          }.contains(order.phase)) {
        await _engine.cancelOrder(uuid);
        order = await _engine.inspectOrder(uuid);
        if (order.uuid != uuid) {
          throw StateError('Cancelled order identity changed.');
        }
      }
      final children = <String>{
        ...List<String>.from(record['children'] as List? ?? const []),
        ...order.startedSwaps,
      };
      if (!planned.isMaker && order.phase == KdfOrderPhase.filled) {
        children.add(uuid);
      }
      allChildren.addAll(children);
      final closed = {
        KdfOrderPhase.filled,
        KdfOrderPhase.cancelled,
        KdfOrderPhase.expired,
      }.contains(order.phase);
      var terminal =
          closed && !(order.phase == KdfOrderPhase.filled && children.isEmpty);
      var paid = Decimal.zero;
      KdfSwapExecution? pendingTaker;
      KdfSwapExecution? observedTaker;
      for (final child in children) {
        if (!observedChildren.add(child)) {
          throw StateError('A matched swap belongs to multiple saved orders.');
        }
        final fill = await inspectIntentFill(intent, child);
        if (fill.uuid != child ||
            fill.orderUuid != null && fill.orderUuid != uuid ||
            (fill.role != null || fill.isTerminal) &&
                fill.role != (planned.isMaker ? 'maker' : 'taker')) {
          throw StateError(
            'The matched swap does not belong to its saved order role.',
          );
        }
        if (!planned.isMaker && children.length == 1) observedTaker = fill;
        if (fill.isSuccessful &&
            fill.receiveConfirmed &&
            fill.myAmount != null &&
            fill.otherAmount != null) {
          final base = intent.side == SwapSide.buyArrr
              ? fill.otherAmount!
              : fill.myAmount!;
          final rel = intent.side == SwapSide.buyArrr
              ? fill.myAmount!
              : fill.otherAmount!;
          final bound = intent.plan.executionPriceLimit * base;
          if (fill.myCoin?.toUpperCase() != pay.ticker.toUpperCase() ||
              fill.otherCoin?.toUpperCase() != receive.ticker.toUpperCase() ||
              fill.myAmount != fill.myAmount!.truncate(scale: pay.decimals) ||
              fill.otherAmount !=
                  fill.otherAmount!.truncate(scale: receive.decimals) ||
              base <= Decimal.zero ||
              rel <= Decimal.zero ||
              (intent.side == SwapSide.buyArrr
                  ? base <
                        (rel / intent.plan.executionPriceLimit)
                            .toDecimal(scaleOnInfinitePrecision: 16)
                            .floor(scale: intent.pair.baseAsset.decimals)
                  : rel < bound.floor(scale: intent.pair.relAsset.decimals))) {
            throw StateError(
              'The matched price violates the approved limit. Automatic execution stopped.',
            );
          }
          paid += fill.myAmount!;
        } else if (!(fill.phase == KdfSwapPhase.refunded &&
                fill.refundConfirmed ||
            fill.failedBeforeFunding)) {
          terminal = false;
          if (!intent.journal.containsKey(SwapIntent.kdfRecoveryKey(child)) &&
              !planned.isMaker &&
              order.phase == KdfOrderPhase.filled &&
              children.length == 1 &&
              child == uuid &&
              savedFees.additionalBalanceRequired(receive) == Decimal.zero &&
              fill.otherCoin?.toUpperCase() == receive.ticker.toUpperCase() &&
              fill.myAmount == actualLeg.payAmount(intent.side) &&
              fill.otherAmount ==
                  (intent.side == SwapSide.buyArrr
                      ? actualLeg.arrrAmount
                      : actualLeg.relAmount)) {
            pendingTaker = fill;
          }
        }
      }
      if (paid > actualLeg.payAmount(intent.side)) {
        throw StateError('Matched volume exceeds the approved order.');
      }
      final recordedChildren = record['children'] as List? ?? const [];
      final progress = planned.isMaker
          ? null
          : children.length > 1
          ? const SwapFillProgress(SwapFillStage.checking)
          : SwapFillProgress.observed(
              order: order,
              fill: observedTaker,
              receiptVerified: terminal && paid > Decimal.zero,
              preFundingFailure:
                  terminal && (observedTaker?.failedBeforeFunding ?? false),
              matchWindow: KdfSwapPayloads.targetedMatchWindow,
            );
      final progressData = progress?.toJournal();
      final recordedProgress = record['progress'];
      final pauses = order.pauseNames;
      final savedPauses = record['makerPauses'];
      if ((planned.isMaker &&
              !listEquals(
                savedPauses is List ? savedPauses : const [],
                pauses,
              )) ||
          children.length != recordedChildren.length ||
          record['orderClosed'] != closed ||
          record['completed'] != terminal ||
          record['successfulPay'] != paid.toString() ||
          (progress?.isNewObservation(record) ?? false) ||
          !mapEquals(
            recordedProgress is Map ? recordedProgress : null,
            progressData,
          ) ||
          !allChildren.every(intent.childSwapUuids.contains)) {
        final observedAt = DateTime.now().toUtc();
        intent = await update(intent, (latest) {
          final latestRecord = latest.journal[key] as Map;
          return latest.copyWith(
            childSwapUuids: {...latest.childSwapUuids, ...allChildren}.toList(),
            journal: {
              ...latest.journal,
              key: {
                ...latestRecord,
                if (planned.isMaker) 'makerPauses': pauses,
                'children': children.toList(),
                'orderClosed': closed,
                'completed': terminal,
                'successfulPay': paid.toString(),
                'progress': ?progressData,
                if (progress != null && progress.isNewObservation(latestRecord))
                  'progressHistory': progress.appendObservation(
                    latestRecord,
                    observedAt,
                  ),
              },
            },
          );
        });
      }
      successfulPay += paid;
      if (!terminal) {
        allTerminal = false;
        makerOpen |= planned.isMaker && !closed;
        if (pendingTaker == null) {
          waitingForFunding = true;
        } else {
          unsettledFunding.add((pendingTaker, savedFees));
        }
      }
    }
    return (children: allChildren, closed: allTerminal, makerOpen: makerOpen);
  }

  Future<SwapIntent?> _dispatchExecutionLeg(
    SwapIntent supplied,
    int index,
    Decimal successfulPay, {
    required bool overlapsSettlement,
  }) async {
    var intent = supplied;
    final key = SwapExecutionJournal.legKey(index);
    final planned = intent.plan.executionLegs[index];
    Future<SwapIntent> skip({bool belowMinimum = false}) => update(
      intent,
      (latest) => latest.copyWith(
        journal: {
          ...latest.journal,
          key: {
            'skipped': true,
            'completed': true,
            'successfulPay': '0',
            if (belowMinimum) 'belowMinimum': true,
          },
        },
      ),
    );
    var leg = planned;
    if (planned.isMaker) {
      final remaining = intent.plan.plannedPayAmount - successfulPay;
      if (remaining <= Decimal.zero) return skip();
      final receive = intent.plan.limitReceiveForPay(remaining);
      if (receive <= Decimal.zero) return skip(belowMinimum: true);
      leg = SwapExecutionLeg(
        arrrAmount: intent.side == SwapSide.buyArrr ? receive : remaining,
        relAmount: intent.side == SwapSide.buyArrr ? remaining : receive,
        priceRelPerArrr: planned.priceRelPerArrr,
        isMaker: true,
      );
    } else {
      // A row is an advertisement, not a reservation. If the exact offer has
      // gone, preserve that principal for the final maker remainder.
      final book = await _engine.loadOrderbook(intent.pair);
      final offers = intent.side == SwapSide.buyArrr ? book.asks : book.bids;
      final current = offers
          .where((offer) => offer.orderId == leg.orderId)
          .firstOrNull;
      final entry = current?.raw['entry'] is Map
          ? Map<String, dynamic>.from(current!.raw['entry'] as Map)
          : current?.raw;
      final minimum = current == null
          ? null
          : kdfOrderbookNumber(current, 'base_min_volume');
      final exactPrice = current == null
          ? null
          : kdfOrderbookNumber(current, 'price') ??
                current.priceRelPerArrr.toRational();
      final maximum = current == null
          ? null
          : kdfOrderbookNumber(current, 'base_max_volume') ??
                current.arrrAmount.toRational();
      final requested = leg.matchAmounts?.arrr ?? leg.arrrAmount.toRational();
      if (current == null ||
          entry?['is_mine'] == true ||
          exactPrice !=
              (leg.matchAmounts?.price ?? leg.priceRelPerArrr.toRational()) ||
          maximum == null ||
          maximum < requested ||
          minimum == null ||
          requested < minimum) {
        return skip();
      }
    }
    final pay = intent.side == SwapSide.buyArrr
        ? intent.pair.relAsset
        : SwapAsset.arrr;
    final SwapFeeAssessment fresh;
    try {
      final preview = await _engine.tradePreimageForLeg(
        leg,
        side: intent.side,
        pair: intent.pair,
      );
      fresh = leg.isMaker
          ? _policy.assessMaker(
              payAsset: pay,
              executedPayAmount: leg.payAmount(intent.side),
              preimage: preview,
              pair: intent.pair,
            )
          : _policy.assessTaker(
              payAsset: pay,
              executedPayAmount: leg.payAmount(intent.side),
              preimage: preview,
              pair: intent.pair,
            );
    } on UncollectibleTakerFee {
      // The fresh preimage ruled out this leg before submission.
      return skip();
    } on KdfSwapEngineException catch (error) {
      if (overlapsSettlement && isKdfInsufficientBalanceError(error)) {
        return null;
      }
      // The canonical minimum rejection proves no order was submitted.
      final cause = error.cause;
      if (!leg.isMaker ||
          cause is! Map ||
          cause['error_type'] != 'VolumeTooLow') {
        rethrow;
      }
      return skip(belowMinimum: true);
    }
    final approved = planned.feeAssessment;
    if (approved == null ||
        fresh.executedPayAmount > approved.executedPayAmount ||
        fresh.totalServiceFee.amount > approved.totalServiceFee.amount ||
        SwapAsset.values.any(
          (asset) => [false, true].any(
            (fromVolume) =>
                fresh.networkFeeFor(asset, paidFromTradingVolume: fromVolume) >
                approved.networkFeeFor(
                  asset,
                  paidFromTradingVolume: fromVolume,
                ),
          ),
        )) {
      throw StateError(
        'Order costs changed. Review the saved order before continuing.',
      );
    }
    final history = await _store.load(intent.walletId);
    final reservedPay = _reservation(history, pay, excluding: intent.id);
    final receive = intent.side == SwapSide.buyArrr
        ? SwapAsset.arrr
        : intent.pair.relAsset;
    final additionalReceiveBalance = fresh.additionalBalanceRequired(receive);
    final reservedReceive = additionalReceiveBalance > Decimal.zero
        ? _reservation(history, receive, excluding: intent.id)
        : _Reservation(Decimal.zero, const {});
    if (reservedPay == null || reservedReceive == null) return null;
    if (overlapsSettlement ||
        !reservedPay.isEmpty ||
        !reservedReceive.isEmpty) {
      final reviewed = intent.plan.feeAssessment!;
      final feeReserve =
          reviewed.appFee.amount +
          reviewed.networkFees
              .where((fee) => fee.source == 'app_fee_transfer')
              .fold(Decimal.zero, (sum, fee) => sum + fee.amount);
      Future<Decimal> available(
        SwapAsset asset,
        _Reservation reservation,
      ) async => _available(
        await _engine.spendableTradingBalance(asset),
        asset,
        reservation,
      );
      if (await available(pay, reservedPay) <
              fresh.requiredPayAmount - fresh.appFee.amount + feeReserve ||
          (additionalReceiveBalance > Decimal.zero &&
              await available(receive, reservedReceive) <
                  additionalReceiveBalance)) {
        return null;
      }
    }
    final record = {
      'dispatch': DateTime.now().toUtc().toIso8601String(),
      'leg': leg.withFees(fresh).toJson(),
    };
    intent = await update(intent, (latest) {
      if (latest.journal[key] != null ||
          latest.journal['executionCancelled'] == true ||
          latest.settlementStopped ||
          latest.acceptedQuote?.id != intent.acceptedQuote?.id ||
          !latest.plan.hasCurrentFeeAssessment ||
          {
            SwapIntentStatus.cancelled,
            SwapIntentStatus.completed,
            SwapIntentStatus.failed,
            SwapIntentStatus.refunded,
          }.contains(latest.status)) {
        throw StateError(
          'This order changed before dispatch. Resume its saved record.',
        );
      }
      return latest.copyWith(
        journal: {
          ...latest.journal,
          'fill-reservation': null,
          'orderDispatch':
              latest.journal['orderDispatch'] ?? record['dispatch'],
          key: record,
        },
      );
    });
    final uuid = await _engine.startExecutionLeg(
      leg,
      side: intent.side,
      pair: intent.pair,
    );
    return update(
      intent,
      (latest) => latest.copyWith(
        marketSwapUuid: leg.isMaker ? null : latest.marketSwapUuid ?? uuid,
        limitOrderUuid: leg.isMaker ? uuid : null,
        status: leg.isMaker
            ? SwapIntentStatus.limitOrderPlaced
            : SwapIntentStatus.marketSwapStarted,
        journal: {
          ...latest.journal,
          key: {...record, 'uuid': uuid},
        },
      ),
    );
  }

  bool recoveryMatchesOrder(SwapIntent intent, KdfSwapExecution fill) {
    final pay = intent.side == SwapSide.buyArrr
        ? intent.pair.relTicker
        : intent.pair.baseTicker;
    final receive = intent.side == SwapSide.buyArrr
        ? intent.pair.baseTicker
        : intent.pair.relTicker;
    if (fill.myCoin != pay || fill.otherCoin != receive) return false;
    if (intent.plan.executionLegs.isEmpty) {
      final order = intent.limitOrderUuid ?? intent.marketSwapUuid;
      return order != null &&
          (fill.orderUuid == null || fill.orderUuid == order) &&
          fill.role == (intent.limitOrderUuid == null ? 'taker' : 'maker');
    }
    final order = SwapExecutionJournal.orderForFill(intent, fill.uuid);
    return order != null &&
        (fill.orderUuid == null || fill.orderUuid == order.uuid) &&
        fill.role == (order.leg.isMaker ? 'maker' : 'taker');
  }

  Future<KdfSwapExecution> inspectIntentFill(
    SwapIntent intent,
    String uuid,
  ) async {
    final fill = await _engine.inspectSwap(uuid);
    final key = SwapIntent.kdfRecoveryKey(uuid);
    final attempted = intent.journal.containsKey(key);
    if (!attempted && !fill.needsRecoveryStatus) return fill;
    if (fill.uuid == uuid && fill.phase == KdfSwapPhase.notFound) {
      return fill.withSettlement(phase: KdfSwapPhase.refundPending);
    }
    if (fill.uuid != uuid || !recoveryMatchesOrder(intent, fill)) {
      // Newly discovered children are linked to their leg by the first
      // observation. Never use a recovery record before that link exists.
      if (!attempted) return fill.withSettlement(recoveryOffered: false);
      throw StateError(
        'The recovery observation does not match the saved fill.',
      );
    }
    if (fill.refundConfirmed || (fill.isSuccessful && fill.receiveConfirmed)) {
      return fill.withSettlement(recoveryOffered: false);
    }

    final saved = intent.journal[key];
    if (attempted && saved is! Map) {
      throw StateError('Invalid saved recovery attempt.');
    }
    final receipt = saved is Map && saved.isNotEmpty
        ? KdfRecoveryReceipt.fromJson(Map<String, dynamic>.from(saved))
        : null;
    // A saved receipt can still be checked if KDF lost its recovery record.
    if (receipt != null) {
      final confirmed = await _confirmedRecovery(fill, receipt);
      if (confirmed != null) return confirmed;
    }
    final status = await _engine.recoveryStatus(
      fill,
      preview: fill.hasUnconfirmedLegacyClaim && receipt == null,
    );
    final seen = <String>{
      if (receipt != null) receipt.txHash,
      // inspectSwap already looked up this claim in wallet history.
      if (fill.hasUnconfirmedLegacyClaim) fill.receiveTxHash!,
    };
    for (final candidate in status.receipts) {
      if (!seen.add(candidate.txHash)) continue;
      final confirmed = await _confirmedRecovery(fill, candidate);
      if (confirmed != null) {
        await journal.patch(intent, key, candidate.toJson());
        return confirmed;
      }
    }
    // An accepted broadcast is a receipt, never a confirmation. Retain it
    // even if the original RPC reply was lost before Stashi could save it.
    if (receipt == null && status.accepted != null) {
      await journal.patch(intent, key, status.accepted!.toJson());
    }
    if (!attempted &&
        !status.hasAttempt &&
        !status.canRecover &&
        (fill.hasUnconfirmedLegacyClaim ||
            !status.recoverable && status.receipts.isEmpty)) {
      return fill.withSettlement(recoveryOffered: false);
    }
    return fill.withSettlement(
      phase: KdfSwapPhase.refundPending,
      recoveryOffered:
          fill.needsRecoveryStatus &&
          status.canRecover &&
          receipt == null &&
          (!attempted || status.hasAttempt),
      refundAvailableAt: status.refundNotBefore,
    );
  }

  Future<KdfSwapExecution?> _confirmedRecovery(
    KdfSwapExecution fill,
    KdfRecoveryReceipt receipt,
  ) async {
    if (receipt.coin != receipt.action.coinFor(fill)) {
      throw const FormatException('Unexpected recovery asset.');
    }
    final observed = await _engine.observeRecoveredFill(fill, receipt);
    return switch (receipt.action) {
      KdfRecoveryAction.refundedMyPayment when observed.refundConfirmed =>
        observed.withSettlement(recoveryOffered: false),
      KdfRecoveryAction.spentOtherPayment
          when observed.isSuccessful &&
              observed.receiveConfirmed &&
              observed.receiveTxHash == receipt.txHash =>
        observed.withSettlement(recoveryOffered: false),
      _ => null,
    };
  }

  Future<void> recoverFill(
    SwapIntent supplied,
    String uuid, {
    required bool Function() isAuthorized,
  }) => jobs.run(
    supplied.walletId,
    'recover-${supplied.id}-$uuid',
    () => withWallet(supplied.walletId, () async {
      var intent = await reload(supplied);
      if (!isAuthorized() || !intent.recoverableFillUuids.contains(uuid)) {
        return;
      }
      await activateIntent(intent);
      final fill = await _engine.inspectSwap(uuid);
      if (fill.uuid != uuid ||
          !fill.needsRecoveryStatus ||
          !recoveryMatchesOrder(intent, fill)) {
        return;
      }
      final key = SwapIntent.kdfRecoveryKey(uuid);
      // The preview checks the chain, unlike the saved 'recoverable' flag.
      // KDF repeats that check at execution and decides which side to spend.
      final status = await _engine.recoveryStatus(fill, preview: true);
      if (!status.canRecover ||
          (intent.journal.containsKey(key) && !status.hasAttempt)) {
        return;
      }
      final waitUntil = status.refundNotBefore ?? fill.refundAvailableAt;
      if (status.preview != KdfRecoveryAction.spentOtherPayment &&
          waitUntil != null &&
          DateTime.now().isBefore(waitUntil)) {
        throw const SwapRecoveryNotReady();
      }
      if (status.preview == null) {
        throw StateError('Recovery is not available for this fill.');
      }
      for (final receipt in status.receipts) {
        if (await _confirmedRecovery(fill, receipt) != null) return;
      }
      final previous = intent.journal[key];
      var recordedAttempt = false;
      intent = await update(intent, (latest) {
        if (!isAuthorized() || !latest.recoverableFillUuids.contains(uuid)) {
          return latest;
        }
        recordedAttempt = true;
        return latest.copyWith(
          journal: {
            ...latest.journal,
            key: <String, dynamic>{},
            SwapIntent.kdfRecoveryCandidatesKey: [
              for (final candidate in latest.recoverableFillUuids)
                if (candidate != uuid) candidate,
            ],
          },
        );
      });
      if (!recordedAttempt) return;

      // A wallet can switch while storing the marker. At this point we can
      // still prove no RPC was issued.
      if (!isAuthorized()) {
        await update(intent, (latest) {
          final journal = {...latest.journal};
          if (previous == null) journal.remove(key);
          return latest.copyWith(journal: journal);
        });
        return;
      }
      final KdfRecoveryReceipt receipt;
      try {
        receipt = await _engine.recoverFunds(uuid);
      } catch (_) {
        // Legacy errors carry text, including node error strings. They cannot
        // prove KDF stopped before broadcast. Keep the marker for verification.
        return;
      }
      if (receipt.coin != receipt.action.coinFor(fill)) return;
      await journal.patch(intent, key, receipt.toJson());
    }),
  );
  Future<KdfOrderSnapshot> inspectOrder(String walletId, String uuid) =>
      withWallet(walletId, () => _engine.inspectOrder(uuid));

  /// Save UI observations without changing dispatch or settlement state.
  Future<SwapIntent> recordStandaloneFillProgress(
    SwapIntent intent, {
    required KdfOrderSnapshot order,
    required KdfSwapExecution? fill,
  }) async {
    final maker = intent.limitOrderUuid != null;
    final uuid = intent.limitOrderUuid ?? intent.marketSwapUuid;
    final role = maker ? 'maker' : 'taker';
    if (order.uuid != uuid ||
        (order.role != null && order.role != role) ||
        intent.childSwapUuids.length > 1 ||
        (maker && fill == null) ||
        (fill != null &&
            (!intent.childSwapUuids.contains(fill.uuid) ||
                (fill.orderUuid != null && fill.orderUuid != uuid) ||
                (fill.role != null && fill.role != role)))) {
      return intent;
    }
    final progress = SwapFillProgress.observed(
      order: order,
      fill: fill,
      receiptVerified:
          fill != null &&
          fill.isSuccessful &&
          fill.receiveConfirmed &&
          fill.myAmount != null &&
          fill.otherAmount != null,
      preFundingFailure: fill?.failedBeforeFunding ?? false,
    );
    const key = SwapOrderProgress.standaloneFillKey;
    final data = progress.toJournal();
    final saved = intent.journal[key];
    final previous = saved is Map ? saved : const <Object?, Object?>{};
    final previousData = previous['progress'];
    if (!progress.isNewObservation(previous) &&
        mapEquals(previousData is Map ? previousData : null, data)) {
      return intent;
    }
    final observedAt = DateTime.now().toUtc();
    return update(intent, (latest) {
      final saved = latest.journal[key];
      final record = saved is Map ? saved : const <Object?, Object?>{};
      return latest.copyWith(
        journal: {
          ...latest.journal,
          key: {
            'progress': data,
            'progressHistory': progress.isNewObservation(record)
                ? progress.appendObservation(record, observedAt)
                : record['progressHistory'],
          },
        },
      );
    });
  }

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
    final approvedFees = intent.plan.feeAssessment;
    if (fills.isEmpty || approvedFees == null) {
      throw SwapSettlementError(
        SettlementIssue.missingTerms,
        'Verified execution amounts are unavailable. No service fee was collected.',
      );
    }
    final batch = intent.plan.executionLegs.isNotEmpty;
    final standaloneMaker = !batch && intent.limitOrderUuid != null;
    final makerLimitPrice = standaloneMaker
        ? intent.acceptedQuote?.plan.limitPriceRelPerArrr
        : null;
    if (standaloneMaker &&
        (makerLimitPrice == null || makerLimitPrice <= Decimal.zero)) {
      throw SwapSettlementError(
        SettlementIssue.missingLimit,
        'The approved maker limit price is unavailable.',
      );
    }
    final maker = fills.every((fill) => fill.role == 'maker');
    var principal = Decimal.zero;
    var takerPrincipal = Decimal.zero;
    var protocol = Decimal.zero;
    var receivingCosts = Decimal.zero;
    final seen = <String>{};
    final seenReceipts = <String>{};
    for (final fill in fills) {
      final fillMaker = fill.role == 'maker';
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
          (batch
              ? !{'maker', 'taker'}.contains(fill.role)
              : fill.role != (maker ? 'maker' : 'taker'))) {
        throw SwapSettlementError(
          SettlementIssue.invalidFill,
          'Verified execution amounts are unavailable. No service fee was collected.',
        );
      }
      if (batch) {
        final owners = intent.journal.entries
            .where(
              (entry) =>
                  entry.key.startsWith(SwapExecutionJournal.legKeyPrefix) &&
                  entry.value is Map &&
                  ((entry.value as Map)['uuid'] == fill.uuid ||
                      ((entry.value as Map)['children'] as List? ?? const [])
                          .contains(fill.uuid)),
            )
            .toList();
        if (owners.length != 1) {
          throw SwapSettlementError(
            SettlementIssue.fillOwnership,
            'A matched swap is not uniquely owned by this saved order.',
          );
        }
        final leg = SwapExecutionLeg.fromJson(
          Map<String, dynamic>.from((owners.single.value as Map)['leg'] as Map),
        );
        if (leg.isMaker != fillMaker) {
          throw SwapSettlementError(
            SettlementIssue.roleChanged,
            'The matched swap role changed.',
          );
        }
        final approved = leg.feeAssessment;
        if (approved == null ||
            fill.myAmount! > approved.executedPayAmount ||
            fill.netReceivedAmount == null ||
            fill.otherAmount! - fill.netReceivedAmount! >
                approved.receiveDeduction(receive)) {
          throw SwapSettlementError(
            SettlementIssue.legCosts,
            'The received amount or blockchain cost exceeds the reviewed fill terms.',
          );
        }
      }
      if (makerLimitPrice != null) {
        // Each matched swap rounds independently when KDF builds its payment.
        final minimumGross = kdfAtomicAmount(
          intent.side == SwapSide.buyArrr
              ? fill.myAmount! / makerLimitPrice
              : (fill.myAmount! * makerLimitPrice).toRational(),
          decimals: receive.decimals,
        );
        if (fill.otherAmount! < minimumGross) {
          throw SwapSettlementError(
            SettlementIssue.belowLimit,
            'A confirmed maker fill is below the approved limit price.',
          );
        }
      }
      if (!fillMaker &&
          (fill.protocolFee == null ||
              fill.protocolFee! < Decimal.zero ||
              fill.protocolFee !=
                  fill.protocolFee!.truncate(scale: pay.decimals))) {
        throw SwapSettlementError(
          SettlementIssue.protocolReceipt,
          'The engine must expose the protocol fee paid for this fill before Stashi can settle its fee. Funds remain recoverable.',
        );
      }
      if (fillMaker &&
          fill.protocolFee != null &&
          fill.protocolFee != Decimal.zero) {
        throw SwapSettlementError(
          SettlementIssue.makerFee,
          'The engine reported a protocol fee for a maker fill. Review the execution before settlement.',
        );
      }
      if (!fill.receiveConfirmed ||
          fill.netReceivedAmount == null ||
          fill.netReceivedAmount! <= Decimal.zero ||
          fill.netReceivedAmount! > fill.otherAmount! ||
          fill.netReceivedAmount !=
              fill.netReceivedAmount!.truncate(scale: receive.decimals)) {
        throw SwapSettlementError(
          SettlementIssue.receiveCredit,
          'The received amount has not been reconciled with the chain. No service fee was collected.',
        );
      }
      // KDF supplies the credit for an entire wallet transaction. Two fills
      // cannot each account for that same credit without output-level evidence.
      final receipt = fill.receiveTxHash;
      if (receipt != null && !seenReceipts.add(receipt.toLowerCase())) {
        throw SwapSettlementError(
          SettlementIssue.duplicateCredit,
          'Multiple fills claim the same wallet-history credit.',
        );
      }
      principal += fill.myAmount!;
      if (!fillMaker) takerPrincipal += fill.myAmount!;
      protocol += fillMaker ? Decimal.zero : fill.protocolFee!;
      receivingCosts += fill.otherAmount! - fill.netReceivedAmount!;
    }
    final deliveryReserve = approvedFees.networkFees
        .where((entry) => entry.source == 'delivery')
        .fold(Decimal.zero, (sum, entry) => sum + entry.amount);
    if ((batch || standaloneMaker) &&
        receivingCosts >
            approvedFees.receiveDeduction(receive) - deliveryReserve) {
      throw SwapSettlementError(
        SettlementIssue.receiveCosts,
        'Received blockchain costs exceed the approved order reserve. No service fee was collected.',
      );
    }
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
      takerPayAmount: takerPrincipal,
    );
  }

  /// Apply the same fee and minimum-receipt checks before automatic
  /// delivery and when the user chooses to withdraw proceeds manually.
  Future<
    ({
      SwapFeeAssessment fee,
      SwapFeeAssessment approved,
      SwapAsset receive,
      String address,
      Decimal net,
      Decimal payoutReserve,
      Decimal feeReserve,
    })
  >
  settlementTerms(SwapIntent intent, List<KdfSwapExecution> successful) async {
    final fee = await assessFills(intent, successful);
    final accepted = intent.acceptedQuote;
    final approved = accepted?.plan.feeAssessment;
    // The policy rounds the fee once in atomic units. Reapplying the
    // already-rounded quote as a ratio rejects valid smaller fills.
    if (accepted == null ||
        approved == null ||
        !approved.isCurrentPolicy ||
        fee.payAsset != approved.payAsset ||
        fee.executedPayAmount > approved.executedPayAmount ||
        fee.takerPayAmount > approved.takerPayAmount ||
        fee.totalServiceFee.amount > approved.totalServiceFee.amount ||
        (intent.plan.executionLegs.isEmpty &&
            fee.isMaker != (intent.limitOrderUuid != null))) {
      throw SwapSettlementError(
        SettlementIssue.approvedCosts,
        'Executed costs exceed the reviewed service-fee terms. Automatic collection stopped.',
      );
    }
    final receive = intent.side == SwapSide.buyArrr
        ? SwapAsset.arrr
        : intent.pair.relAsset;
    final address = intent.side == SwapSide.buyArrr
        ? intent.arrReceivingAddress
        : intent.destinationRelAddress;
    if (address == null || address.isEmpty) {
      throw SwapSettlementError(
        SettlementIssue.missingRecipient,
        'The approved receiving address is missing.',
      );
    }
    final gross = successful.fold(
      Decimal.zero,
      (sum, fill) => sum + fill.otherAmount!,
    );
    final net = (gross - fee.receiveDeduction(receive)).truncate(
      scale: receive.decimals,
    );
    final payoutReserve = approved.networkFees
        .where((entry) => entry.source == 'delivery')
        .fold(Decimal.zero, (sum, entry) => sum + entry.amount);
    final feeReserve = approved.appFeeTransferReserve;
    // Pro-rate the exchange amount for a cancelled partial order, then
    // deduct the single fixed delivery reserve once (not per child).
    final batchGrossMinimum = intent.side == SwapSide.buyArrr
        ? (fee.executedPayAmount / intent.plan.executionPriceLimit)
              .toDecimal(scaleOnInfinitePrecision: 16)
              .floor(scale: receive.decimals)
        : (fee.executedPayAmount * intent.plan.executionPriceLimit).floor(
            scale: receive.decimals,
          );
    final batchNetMinimum =
        batchGrossMinimum - approved.receiveDeduction(receive);
    // Standalone maker fills were checked against the limit price and
    // receiving fee reserve separately. A partial fill still pays the
    // full claim cost even though it uses less of the approved principal.
    if (net <= Decimal.zero ||
        (intent.plan.executionLegs.isNotEmpty && net < batchNetMinimum) ||
        (intent.plan.executionLegs.isEmpty &&
            intent.limitOrderUuid == null &&
            (net + payoutReserve) * approved.executedPayAmount <
                (accepted.minimumReceiveAmount + payoutReserve) *
                    fee.executedPayAmount)) {
      throw SwapSettlementError(
        SettlementIssue.belowMinimum,
        'Confirmed proceeds are below the reviewed minimum after blockchain costs. Review recovery before any service fee is collected.',
      );
    }
    return (
      fee: fee,
      approved: approved,
      receive: receive,
      address: address,
      net: net,
      payoutReserve: payoutReserve,
      feeReserve: feeReserve,
    );
  }

  /// Observe a previously validated transfer. An unknown transaction may
  /// already be mined. Only the saved bytes may be relayed again.
  Future<KdfWithdrawalObservation> reconcileDelivery(
    SwapIntent intent,
    String action, {
    required bool checkRecovery,
    bool allowBroadcast = true,
  }) async {
    final record = Map<String, dynamic>.from(intent.journal[action] as Map);
    final signed = PreparedKdfWithdrawal.fromJson(record);
    var observation = await _engine.withdrawalStatus(signed);
    if (observation == KdfWithdrawalObservation.unknown &&
        record['confirmed'] == true) {
      // A stale confirmation can no longer release the reservation. Give
      // the index time to recover before considering a same-byte relay.
      await journal.patch(intent, action, {
        ...record,
        'confirmed': false,
        'lastAttemptAt': DateTime.now().toUtc().toIso8601String(),
      });
      return observation;
    }
    if (observation == KdfWithdrawalObservation.unknown && allowBroadcast) {
      final now = DateTime.now().toUtc();
      final previous = DateTime.tryParse(
        record['lastAttemptAt'] as String? ??
            record['broadcastAt'] as String? ??
            '',
      );
      final attempts = record['relayAttempts'] as int? ?? 0;
      // Persist the attempt before the RPC. A lost response or restart must
      // not turn a temporary indexing failure into a broadcast every poll.
      if (previous != null &&
              now.difference(previous) < const Duration(minutes: 5) ||
          attempts >= 3 && !checkRecovery) {
        return observation;
      }
      final attempt = {
        ...record,
        'lastAttemptAt': now.toIso8601String(),
        'relayAttempts': attempts + 1,
      };
      await journal.patch(intent, action, attempt);
      final String hash;
      try {
        hash = await _engine.broadcastWithdrawal(signed);
      } on KdfSwapEngineException {
        // The RPC may have failed after submission. Still observe the other
        // transfer without authorizing an additional payment.
        return KdfWithdrawalObservation.unknown;
      }
      if (hash.toLowerCase() != signed.txHash.toLowerCase()) {
        throw StateError('Broadcast returned a different transaction ID.');
      }
      observation = await _engine.withdrawalStatus(signed);
      await journal.patch(intent, action, {
        ...attempt,
        'broadcast': true,
        'broadcastAt': now.toIso8601String(),
        'confirmed': observation == KdfWithdrawalObservation.confirmed,
      });
      return observation == KdfWithdrawalObservation.unknown
          ? KdfWithdrawalObservation.broadcast
          : observation;
    }
    final confirmed = observation == KdfWithdrawalObservation.confirmed;
    if (observation != KdfWithdrawalObservation.unknown &&
        (record['broadcast'] != true ||
            (record['confirmed'] == true) != confirmed)) {
      await journal.patch(intent, action, {
        ...record,
        'broadcast': true,
        'broadcastAt':
            record['broadcastAt'] ?? DateTime.now().toUtc().toIso8601String(),
        'confirmed': confirmed,
      });
    }
    return observation;
  }

  Future<KdfWithdrawalObservation> deliveryStatus(
    Map<String, dynamic> record,
  ) => _engine.withdrawalStatus(PreparedKdfWithdrawal.fromJson(record));

  Future<void> activateIntent(SwapIntent intent) {
    if (intent.journal case {
      'recoveryWithdrawal': true,
      'asset': final String ticker,
    }) {
      return _engine.activateAsset(SwapAsset.parse(ticker));
    }
    return _engine.activatePair(intent.pair);
  }

  // A completed order still owns its fills. A shared fill cannot justify
  // another delivery or reduce the outstanding payment of a second order.
  bool _sharesFill(SwapIntent intent, Iterable<SwapIntent> history) {
    final children = intent.childSwapUuids.toSet();
    return history.any(
      (other) =>
          other.id != intent.id && other.childSwapUuids.any(children.contains),
    );
  }

  void _checkFillOwnership(SwapIntent intent, List<SwapIntent> history) {
    if (_sharesFill(intent, history)) {
      throw SwapSettlementError(
        SettlementIssue.fillOwnership,
        'A matched swap belongs to multiple saved orders.',
      );
    }
  }

  /// Two signed transactions can select the same input even if their
  /// amounts fit. Wait for earlier deliveries of these coins before signing
  /// a new batch. Matching and observation can continue in the meantime.
  Future<bool> canPrepareSettlement(
    SwapIntent intent,
    Set<SwapAsset> assets,
  ) async {
    final history = await _store.load(intent.walletId);
    _checkFillOwnership(intent, history);
    for (final other in history) {
      if (other.id == intent.id || other.status.isTerminal) continue;
      for (final key in [
        SwapIntent.recoveryDeliveryKey,
        'fee-settlement',
        'payout-settlement',
      ]) {
        final transfer = other.journal[key];
        if (transfer is Map &&
            transfer['confirmed'] != true &&
            assets.any((asset) => asset.ticker == transfer['coin'])) {
          return false;
        }
      }
    }
    return true;
  }

  Future<Map<String, dynamic>> prepareDelivery({
    required SwapAsset asset,
    required String address,
    required Decimal amount,
    required Decimal maxNetworkFee,
    ({KdfSwapExecution fill, SwapFeeAssessment approved})? standaloneLtcFee,
  }) async {
    final prepared = await _engine.prepareWithdrawal(
      asset: asset,
      address: address,
      amount: amount,
    );
    final networkFee = prepared.networkFee;
    if (networkFee == null ||
        networkFee != networkFee.truncate(scale: asset.decimals)) {
      throw const SwapDeliveryFeeLimitExceeded();
    }
    if (networkFee > maxNetworkFee) {
      // KDF can fold uneconomical LTC change into the miner fee. Use the
      // unused portion of this order's approved total only after verifying
      // both earlier debits, including their miner fees.
      final debits = standaloneLtcFee == null
          ? null
          : await _engine.confirmedTakerDebits(standaloneLtcFee.fill, asset);
      if (debits == null ||
          debits.protocol < standaloneLtcFee!.fill.protocolFee! ||
          debits.payment + debits.protocol + amount + networkFee >
              standaloneLtcFee.approved.requiredPayAmount) {
        throw const SwapDeliveryFeeLimitExceeded();
      }
    }
    return {...prepared.toJson(), 'broadcast': false};
  }

  Future<List<SwapIntent>> loadIntentHistory(String walletId) async {
    final intents = await _store.load(walletId);
    intents.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return intents;
  }

  Future<List<SwapIntent>> resumeIncompleteIntents(String walletId) async {
    final active = <SwapIntent>[];
    for (var intent in await loadIntentHistory(walletId)) {
      if (intent.status.isTerminal) continue;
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
    if (intent.status.isTerminal || intent.settlementStopped) return intent;
    // Discarding an undispatched plan does not require a still-executable
    // quote. Serialize the decision with the first dispatch checkpoint.
    if (SwapUnfilledCancellation.canCancelLocally(intent)) {
      return update(intent, (latest) {
        if (latest.status.isTerminal) return latest;
        if (!SwapUnfilledCancellation.canCancelLocally(latest)) {
          throw StateError('This order changed before cancellation.');
        }
        return latest.copyWith(
          status: SwapIntentStatus.cancelled,
          journal: {
            ...latest.journal,
            'executionCancelled': true,
            'remainderCancelled': true,
          },
        );
      });
    }
    if (intent.plan.executionLegs.isNotEmpty) {
      if (SwapUnfilledCancellation.forIntent(intent) ==
          SwapUnfilledCancellation.noneRemaining) {
        return intent;
      }
      intent = await update(
        intent,
        (latest) => latest.status.isTerminal
            ? latest
            : latest.copyWith(
                journal: {...latest.journal, 'executionCancelled': true},
              ),
      );
      if (intent.status.isTerminal) return intent;
      final observation = await observeExecutionLegs(intent);
      return update(
        intent,
        (latest) => latest.status.isTerminal
            ? latest
            : latest.copyWith(
                status: observation.closed && observation.children.isEmpty
                    ? SwapIntentStatus.cancelled
                    : SwapIntentStatus.settling,
                childSwapUuids: {
                  ...latest.childSwapUuids,
                  ...observation.children,
                }.toList(),
                journal: {...latest.journal, 'remainderCancelled': true},
                lastError: observation.closed && observation.children.isEmpty
                    ? 'Unfilled order cancelled. Remaining swap funds can be withdrawn.'
                    : 'Unfilled remainder cancelled. Started swaps still need to settle.',
              ),
      );
    }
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
        (latest) => latest.status.isTerminal
            ? latest
            : latest.copyWith(
                status: SwapIntentStatus.settling,
                childSwapUuids: {
                  ...latest.childSwapUuids,
                  ...children,
                }.toList(),
                journal: {
                  ...latest.journal,
                  'remainderCancelled': true,
                  'cancellationPending': true,
                },
              ),
      );
      if (intent.status.isTerminal) return intent;
      try {
        final closed = await _engine.inspectOrder(uuid);
        if (closed.uuid != uuid ||
            !{
              KdfOrderPhase.cancelled,
              KdfOrderPhase.expired,
              KdfOrderPhase.filled,
            }.contains(closed.phase)) {
          throw StateError('The cancelled remainder has not been reconciled.');
        }
        children.addAll(closed.startedSwaps);
        if (closed.phase == KdfOrderPhase.filled && children.isEmpty) {
          throw StateError('The cancelled remainder has not been reconciled.');
        }
      } catch (_) {
        final latest = await update(
          intent,
          (latest) => latest.status.isTerminal
              ? latest
              : latest.copyWith(
                  status: SwapIntentStatus.recoveryRequired,
                  childSwapUuids: {
                    ...latest.childSwapUuids,
                    ...children,
                  }.toList(),
                  lastError: 'Cancellation was acknowledged, but its started swaps still need reconciliation. Keep this existing record; do not start a replacement order.',
                ),
        );
        if (latest.status.isTerminal) return latest;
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
      if (latest.status.isTerminal) return latest;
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
  Future<SwapIntent> markIntentFailed(
    SwapIntent intent,
    String error, {
    SettlementIssue? issue,
  }) => update(
    intent,
    (latest) => latest.status.isTerminal
        ? latest
        : latest.copyWith(
            status: SwapIntentStatus.recoveryRequired,
            lastError: error,
            journal: issue == null
                ? null
                : {...latest.journal, 'settlementIssue': issue.name},
          ),
  );

  /// Save only the amounts established by this observation. The balance
  /// reader must still check for later matches on an open maker order.
  Future<Map<String, dynamic>?> fillReservation(
    SwapIntent intent,
    List<KdfSwapExecution> fills, {
    required bool closed,
    required bool makerOpen,
  }) async {
    if (fills.isEmpty ||
        SwapExecutionJournal.hasUnacknowledgedDispatch(intent)) {
      return null;
    }
    final terms = intent.acceptedQuote?.plan.feeAssessment;
    if (terms == null) return null;
    final receive = intent.side == SwapSide.buyArrr
        ? intent.pair.baseAsset
        : intent.pair.relAsset;
    var paid = Decimal.zero;
    var proceeds = Decimal.zero;
    var principal = Decimal.zero;
    final children = <String>{};
    final makerFills = <String>[];
    final payments = <String>{};
    final receipts = <String>{};
    for (final fill in fills) {
      if (fill.uuid.isEmpty || !children.add(fill.uuid)) return null;
      if (fill.role == 'maker') makerFills.add(fill.uuid);
      if (fill.failedBeforeFunding ||
          (fill.phase == KdfSwapPhase.refunded && fill.refundConfirmed)) {
        continue;
      }
      if (fill.phase == KdfSwapPhase.unknown ||
          fill.phase == KdfSwapPhase.notFound) {
        return null;
      }
      final payment = fill.myAmount;
      final gross = fill.otherAmount;
      if (!recoveryMatchesOrder(intent, fill) ||
          payment == null ||
          payment <= Decimal.zero ||
          payment != payment.truncate(scale: terms.payAsset.decimals) ||
          gross == null ||
          gross <= Decimal.zero ||
          gross != gross.truncate(scale: receive.decimals)) {
        return null;
      }
      if (fill.takerPaymentTxHash case final hash?) {
        if (!payments.add(hash.toLowerCase())) return null;
      }
      principal += payment;
      // A negotiated amount bounds a possible payout, but cannot prove
      // that the principal has left the trading account.
      if (fill.isSuccessful && fill.receiveConfirmed) {
        final credit = fill.netReceivedAmount;
        if (credit == null ||
            credit <= Decimal.zero ||
            credit > gross ||
            credit != credit.truncate(scale: receive.decimals)) {
          return null;
        }
        if (fill.receiveTxHash case final hash?) {
          if (!receipts.add(hash.toLowerCase())) return null;
        }
        paid += payment;
        proceeds += credit;
      } else {
        proceeds += gross;
        // A refund can be pending long after the original payment left
        // the wallet. Never count the refund itself before confirmation.
        if (fill.takerPaymentTxHash != null && fill.protocolFeeTxHash != null) {
          try {
            final debits = await _engine.confirmedTakerDebits(
              fill,
              terms.payAsset,
            );
            if (debits != null && debits.payment >= payment) paid += payment;
          } on KdfSwapEngineException {
            // Missing history keeps the payment reserved without preventing recovery.
          }
        }
      }
    }
    if (principal > terms.executedPayAmount) return null;
    // A sweep can have outstanding confirmations after its last order
    // stopped matching. Queued legs are invalidated before dispatch.
    final legs = intent.plan.executionLegs;
    final allOrdersClosed = legs.isEmpty
        ? closed
        : legs.indexed.every((entry) {
            final record =
                intent.journal[SwapExecutionJournal.legKey(entry.$1)];
            if (record is! Map) return false;
            if (record['skipped'] == true) return true;
            // KDF may report a filled maker before its swap IDs appear.
            final children = record['children'];
            return record['orderClosed'] == true &&
                (record['completed'] == true ||
                    children is List && children.isNotEmpty);
          });
    return {
      'maker': ?intent.limitOrderUuid,
      'taker': ?intent.marketSwapUuid,
      'children': children.toList(),
      'paid': paid.toString(),
      'proceeds': proceeds.toString(),
      'closed': allOrdersClosed,
      if (!allOrdersClosed && makerOpen) 'makerFills': makerFills,
    };
  }

  /// The trading account RPCs report coin balances. KDF applies its locks
  /// separately when admitting trades. Account for each Stashi order once,
  /// without also subtracting KDF's aggregate lock for the same fills.
  ///
  /// A null result means the outstanding debit cannot be bounded.
  _Reservation? _reservation(
    Iterable<SwapIntent> history,
    SwapAsset asset, {
    String? excluding,
  }) {
    final pendingReceipts = <String, ({SwapAsset pay, Set<String> fills})>{};
    var total = Decimal.zero;
    for (final order in history) {
      if (order.status.isTerminal || order.id == excluding) continue;
      if (order.isRecoveryWithdrawal) {
        if (order.hasUnpreparedRecoveryWithdrawal) continue;
        if (order.withdrawalTicker == asset.ticker ||
            order.withdrawalTicker.isEmpty) {
          return null;
        }
        continue;
      }
      if (asset != order.pair.baseAsset && asset != order.pair.relAsset) {
        continue;
      }
      if (!order.hasDispatchedOrder && !order.hasSignedSettlement) continue;
      final plan = order.acceptedQuote?.plan;
      if (order.executionVersion != 2 ||
          plan == null ||
          plan.side != order.side ||
          plan.pair != order.pair ||
          !plan.hasCurrentFeeAssessment ||
          order.acceptedQuote!.walletId != order.walletId ||
          order.acceptedQuote!.side != plan.side ||
          order.acceptedQuote!.pair != plan.pair) {
        return null;
      }
      final fees = plan.feeAssessment!;
      final paying = asset == fees.payAsset;
      if (order.hasPendingManualFee) {
        // The user is free to withdraw the proceeds. The only remaining
        // commitment is the verified fee and its approved transfer cost.
        if (paying) {
          total += order.manualServiceFee! + fees.appFeeTransferReserve;
        }
        continue;
      }
      // Once all fills are reconciled, their principal is spent. Only
      // the signed delivery and fee transfers can still debit this order.
      final settlement = order.journal['fill-settlement'];
      if (settlement is Map &&
          (order.status == SwapIntentStatus.settling ||
              order.status == SwapIntentStatus.recoveryRequired)) {
        final transfer =
            order.journal[paying ? 'fee-settlement' : 'payout-settlement'];
        if (transfer == null &&
            (paying ? fees.isMaker : plan.keepRelInSwapBalance)) {
          continue;
        }
        if (transfer is! Map || transfer['broadcast'] != true) return null;
        if (transfer['confirmed'] == true) continue;
        final signed = PreparedKdfWithdrawal.fromJson(
          Map<String, dynamic>.from(transfer),
        );
        final fee = signed.networkFee;
        if (signed.coin != asset.ticker ||
            fee == null ||
            fee != fee.truncate(scale: asset.decimals) ||
            signed.amount != signed.amount.truncate(scale: asset.decimals)) {
          return null;
        }
        total += signed.amount + fee;
      } else if (order.hasSignedSettlement) {
        // Two signed transactions can select the same input even if their
        // amounts fit. Keep the hold until their disposition is known.
        return null;
      } else {
        final saved = order.journal['fill-reservation'];
        final current =
            saved is Map &&
            saved['maker'] == order.limitOrderUuid &&
            saved['taker'] == order.marketSwapUuid &&
            saved['children'] is List &&
            listEquals(saved['children'] as List, order.childSwapUuids) &&
            order.childSwapUuids.isNotEmpty &&
            !SwapExecutionJournal.hasUnacknowledgedDispatch(order) &&
            !_sharesFill(order, history);
        if (paying) {
          // A missing acknowledgement or pending refund does not increase
          // the approved payment. Only deduct verified spent principal.
          final paid = current ? kdfDecimal(saved['paid']) : Decimal.zero;
          if (paid == null ||
              paid < Decimal.zero ||
              paid > fees.executedPayAmount ||
              paid != paid.truncate(scale: asset.decimals)) {
            return null;
          }
          total += fees.requiredPayAmount - paid;
          continue;
        }
        if (!plan.keepRelInSwapBalance) {
          if (current) {
            final proceeds = kdfDecimal(saved['proceeds']);
            if (proceeds == null ||
                proceeds < Decimal.zero ||
                proceeds != proceeds.truncate(scale: asset.decimals)) {
              return null;
            }
            total += proceeds;
          }
          if (!current || saved['closed'] != true) {
            final uuid = order.limitOrderUuid;
            if (uuid == null ||
                order.journal['cancellationPending'] == true ||
                order.journal['executionCancelled'] == true ||
                pendingReceipts.containsKey(uuid)) {
              return null;
            }
            final Set<String> fills;
            if (current && saved['makerFills'] is List) {
              fills = Set<String>.from(saved['makerFills'] as List);
            } else if (fees.isMaker &&
                order.status == SwapIntentStatus.limitOrderPlaced &&
                order.marketSwapUuid == null &&
                order.childSwapUuids.isEmpty) {
              fills = const {};
            } else {
              return null;
            }
            pendingReceipts[uuid] = (pay: fees.payAsset, fills: fills);
          }
        }
        total += fees.additionalBalanceRequired(asset);
      }
    }
    return _Reservation(total, pendingReceipts);
  }

  Future<Decimal> _available(
    Decimal balance,
    SwapAsset asset,
    _Reservation? reserved,
  ) async {
    if (reserved == null || balance <= reserved.amount) return Decimal.zero;
    // Check after reading the balance. A match may precede the next journal
    // update, and price improvement can increase delivery beyond the quote.
    if (reserved.pendingReceipts.isNotEmpty) {
      final makers = await _engine.cancellableMakerOrders();
      for (final entry in reserved.pendingReceipts.entries) {
        final maker = makers[entry.key];
        if (maker == null ||
            maker.base != entry.value.pay.ticker ||
            maker.rel != asset.ticker ||
            !setEquals(maker.startedSwaps.toSet(), entry.value.fills)) {
          return Decimal.zero;
        }
      }
    }
    return balance - reserved.amount;
  }

  Future<Decimal> currentFundingBalance(
    String walletId, {
    required SwapAsset asset,
  }) async => (await fundingBalanceSnapshot(walletId, asset: asset)).available;

  /// Both amounts come from one coin balance. When the outstanding debit
  /// is unknown, the entire balance is held pending reconciliation.
  Future<({Decimal available, Decimal held})> fundingBalanceSnapshot(
    String walletId, {
    required SwapAsset asset,
  }) => withWallet(walletId, () async {
    final balance = await _engine.coinBalance(asset);
    final available = await _available(
      balance,
      asset,
      _reservation(await _store.load(walletId), asset),
    );
    return (available: available, held: balance - available);
  });

  Future<bool> hasArrrReservation(String walletId) async =>
      _reservation(await _store.load(walletId), SwapAsset.arrr)?.isEmpty !=
      true;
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
    await _engine.activateAsset(asset);
    return _engine.getDepositAddress(asset);
  });
  Future<String> getArrrDepositAddress(String walletId) =>
      getFundingDepositAddress(walletId, asset: SwapAsset.arrr);

  /// A null amount requests the available maximum, including fees, capped
  /// at the balance displayed when the user chose Max.
  Future<void> withdrawFundingAsset({
    required String walletId,
    required SwapAsset asset,
    required String address,
    required Decimal? amount,
    Decimal? maxBudget,
  }) => _withdraw(walletId, asset, address, amount, maxBudget: maxBudget);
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

  /// Prepare an exact transfer when KDF's account-wide Max would spend
  /// reserved funds or exceed the amount shown in the withdrawal dialog.
  Future<PreparedKdfWithdrawal> _prepareWithdrawal({
    required SwapAsset asset,
    required String address,
    required Decimal? amount,
    required _Reservation reserved,
    required Decimal? maxBudget,
  }) async {
    if (reserved.isEmpty && maxBudget == null) {
      return _engine.prepareWithdrawal(
        asset: asset,
        address: address,
        amount: amount,
        max: amount == null,
      );
    }

    final balance = await _engine.coinBalance(asset);
    final available = await _available(balance, asset, reserved);
    final budget = maxBudget != null && maxBudget < available
        ? maxBudget
        : available;
    if (budget <= Decimal.zero || amount != null && amount > budget) {
      throw const SwapFundsReserved();
    }
    var recipientAmount = amount;
    if (amount == null && budget < balance) {
      final estimate = asset == SwapAsset.arrr
          ? await _engine.estimateArrrWithdrawalFee(address)
          : await _engine.estimateWithdrawalFee(asset);
      recipientAmount = budget - estimate;
      if (recipientAmount <= Decimal.zero ||
          recipientAmount != recipientAmount.truncate(scale: asset.decimals)) {
        throw const SwapFundsReserved();
      }
    }
    final prepared = await _engine.prepareWithdrawal(
      asset: asset,
      address: address,
      amount: recipientAmount,
      max: recipientAmount == null,
    );
    // An estimate cannot authorize spending change as an extra miner fee.
    // Check the signed cost and re-read the balance before saving any bytes.
    final fee = prepared.networkFee;
    if (fee == null ||
        fee < Decimal.zero ||
        fee != fee.truncate(scale: asset.decimals) ||
        recipientAmount != null && prepared.amount != recipientAmount ||
        prepared.amount + fee > budget ||
        prepared.amount + fee + reserved.amount >
            await _engine.coinBalance(asset)) {
      throw const SwapFundsReserved();
    }
    return prepared;
  }

  Future<void> _withdraw(
    String walletId,
    SwapAsset asset,
    String address,
    Decimal? amount, {
    Decimal? maxBudget,
  }) async {
    if (maxBudget != null &&
        (amount != null ||
            maxBudget <= Decimal.zero ||
            maxBudget != maxBudget.truncate(scale: asset.decimals))) {
      throw ArgumentError('Enter a withdrawal amount.'.tr);
    }
    if (amount != null &&
        (amount <= Decimal.zero ||
            amount != amount.truncate(scale: asset.decimals))) {
      throw ArgumentError('Enter a withdrawal amount.'.tr);
    }
    final id = 'withdraw-${_uuid.v4()}';
    await jobs.run(
      walletId,
      id,
      () => withWallet(walletId, () async {
        await _engine.activateAsset(asset);
        final history = await loadIntentHistory(walletId);
        final previous = history.where(
          (entry) =>
              entry.isRecoveryWithdrawal &&
              entry.status != SwapIntentStatus.completed &&
              entry.journal['asset'] == asset.ticker,
        );
        SwapIntent? pending;
        for (final entry in previous) {
          final latest =
              entry.status == SwapIntentStatus.recoveryRequired &&
                  entry.hasUnpreparedRecoveryWithdrawal
              ? await cancelUnpreparedWithdrawal(entry)
              : entry;
          if (!latest.hasUnpreparedRecoveryWithdrawal) pending ??= latest;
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
        var intent = pending;
        if (intent == null) {
          final reserved = _reservation(history, asset);
          if (reserved == null) throw const SwapFundsReserved();
          final prepared = await _prepareWithdrawal(
            asset: asset,
            address: address,
            amount: amount,
            reserved: reserved,
            maxBudget: maxBudget,
          );
          final zero = Decimal.zero;
          final pair = asset == SwapAsset.varrr
              ? SwapPair.arrrVarrr
              : SwapPair.arrrLtc;
          intent = SwapIntent(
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
              SwapIntent.recoveryDeliveryKey: {
                ...prepared.toJson(),
                'broadcast': false,
              },
            },
          );
          await _store.upsert(intent);
        }
        await journal.send(
          intent: intent,
          action: SwapIntent.recoveryDeliveryKey,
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

  Future<SwapIntent> cancelUnpreparedWithdrawal(SwapIntent intent) =>
      update(intent, (latest) {
        return latest.status == SwapIntentStatus.recoveryRequired &&
                latest.hasUnpreparedRecoveryWithdrawal
            ? latest.copyWith(status: SwapIntentStatus.cancelled)
            : latest;
      });

  Future<SwapIntent> stopAutomaticSettlement(SwapIntent reviewed) async {
    bool matchesReview(SwapIntent current) =>
        current.canRequestManualSettlement &&
        current.pair == reviewed.pair &&
        current.side == reviewed.side &&
        current.marketSwapUuid == reviewed.marketSwapUuid &&
        current.limitOrderUuid == reviewed.limitOrderUuid &&
        listEquals(current.childSwapUuids, reviewed.childSwapUuids);

    await jobs.run(
      reviewed.walletId,
      'stop-settlement-${reviewed.id}',
      () => withWallet(reviewed.walletId, () async {
        final intent = await reload(reviewed);
        if (!reviewed.canRequestManualSettlement || !matchesReview(intent)) {
          throw const SwapRecoveryNotReady();
        }
        final successful = await _verifyManualRecovery(intent);
        Decimal? serviceFee;
        try {
          _checkFillOwnership(intent, await _store.load(intent.walletId));
          final terms = await settlementTerms(intent, successful);
          if (terms.fee.appFee.amount > Decimal.zero) {
            serviceFee = terms.fee.appFee.amount;
          }
        } catch (error) {
          // Confirmed proceeds may be recovered even if the fee cannot be
          // substantiated. Never use the quoted fee as a fallback.
          if (error is! SwapSettlementError &&
              error is! SwapFeePolicyException) {
            rethrow;
          }
        }
        await update(intent, (latest) {
          if (!matchesReview(latest)) throw const SwapRecoveryNotReady();
          return latest.copyWith(
            status: serviceFee == null
                ? SwapIntentStatus.cancelled
                : SwapIntentStatus.settling,
            journal: {
              ...latest.journal,
              'automaticSettlementAbandoned': true,
              if (serviceFee != null) 'manualServiceFee': serviceFee.toString(),
            },
            lastError: 'Received funds stay in your swap balance.'.tr,
          );
        });
      }),
    );
    return reload(reviewed);
  }

  /// This path cannot create a payout, place an order or change the fee.
  /// Recheck the fill evidence before signing. Once signed, the existing
  /// receipt is sufficient to monitor the transfer across restarts.
  Future<void> reconcileManualFee(
    SwapIntent intent, {
    required bool checkRecovery,
  }) async {
    final amount = intent.manualServiceFee;
    final approved = intent.acceptedQuote?.plan.feeAssessment;
    if (!intent.hasPendingManualFee ||
        amount == null ||
        approved == null ||
        !approved.isCurrentPolicy ||
        amount > approved.totalServiceFee.amount ||
        intent.journal.containsKey('payout-settlement')) {
      throw const SwapRecoveryNotReady();
    }
    const action = 'fee-settlement';
    final asset = approved.payAsset;
    var current = intent;
    if (!intent.journal.containsKey(action)) {
      final fills = await _verifyManualRecovery(intent);
      final terms = await settlementTerms(intent, fills);
      if (terms.fee.appFee.amount != amount || terms.fee.payAsset != asset) {
        throw const SwapRecoveryNotReady();
      }
      if (!await canPrepareSettlement(intent, {asset})) return;
      final prepared = await prepareDelivery(
        asset: asset,
        address: approved.appFeeRecipient,
        amount: amount,
        maxNetworkFee: terms.feeReserve,
      );
      current = await journal.patch(intent, action, prepared);
    } else {
      await _engine.activateAsset(asset);
    }
    final signed = PreparedKdfWithdrawal.fromJson(
      Map<String, dynamic>.from(current.journal[action] as Map),
    );
    if (signed.amount != amount ||
        signed.coin != asset.ticker ||
        signed.address != approved.appFeeRecipient ||
        signed.networkFee == null ||
        signed.networkFee! > approved.appFeeTransferReserve) {
      throw const SwapRecoveryNotReady();
    }
    final observation = await reconcileDelivery(
      current,
      action,
      checkRecovery: checkRecovery,
    );
    final status = switch (observation) {
      KdfWithdrawalObservation.confirmed => SwapIntentStatus.cancelled,
      KdfWithdrawalObservation.broadcast => SwapIntentStatus.settling,
      KdfWithdrawalObservation.unknown => SwapIntentStatus.recoveryRequired,
    };
    if (current.status != status) {
      await update(current, (latest) => latest.copyWith(status: status));
    }
  }

  Future<List<KdfSwapExecution>> _verifyManualRecovery(
    SwapIntent intent,
  ) async {
    final message = 'Finish or cancel the existing order before withdrawing its reserved funds. Pending swaps and signed deliveries must be reconciled first.'
        .tr;
    await _engine.activatePair(intent.pair);
    final Set<String> children;
    if (intent.plan.executionLegs.isNotEmpty) {
      final observation = await observeExecutionLegs(
        intent,
        allowOrderChanges: false,
      );
      if (!observation.closed) throw StateError(message);
      children = observation.children;
    } else {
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
      children = {...intent.childSwapUuids, ...order.startedSwaps};
    }
    if (children.length != intent.childSwapUuids.length ||
        !children.containsAll(intent.childSwapUuids)) {
      throw StateError(message);
    }
    final successful = <KdfSwapExecution>[];
    for (final child in children) {
      final fill = await inspectIntentFill(intent, child);
      if (fill.uuid != child || !recoveryMatchesOrder(intent, fill)) {
        throw StateError(message);
      }
      if (fill.isSuccessful && fill.receiveConfirmed) {
        successful.add(fill);
      } else if (!(fill.phase == KdfSwapPhase.refunded &&
              fill.refundConfirmed ||
          fill.failedBeforeFunding)) {
        throw StateError(message);
      }
    }
    if (successful.isEmpty) throw StateError(message);
    return successful;
  }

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
