import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';

import '../ffi/ffi_bridge.dart';
import '../ffi/generated/models.dart';
import '../i18n/arb_text_localizer.dart';
import '../logging/debug_event_log.dart';
import 'atomic_swap_service.dart';
import 'kdf_swap_engine.dart';
import 'swap_amount_utils.dart';
import 'swap_fee_policy.dart';
import 'swap_models.dart';

typedef SwapSignCallback = Future<SignedTx> Function(PendingTx pending);
typedef SwapProgressCallback = void Function(SwapProgress progress);
typedef SwapBuildFunding = Future<PendingTx> Function(
  String walletId,
  List<Output> outputs,
);

class SwapOrchestratorException implements Exception {
  const SwapOrchestratorException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Wallet-bound jobs outlive the screen. Persist the intent before issuing a
/// write and retain its transaction receipt when available.
class SwapOrchestrator {
  SwapOrchestrator({
    required this._service,
    SwapBuildFunding? buildFunding,
    Future<String> Function(SignedTx)? broadcastFunding,
    Future<bool> Function(String, String)? fundingSeen,
    Future<bool> Function(String, String)? fundingConfirmed,
  }) : _buildFunding =
           buildFunding ??
           ((walletId, outputs) =>
               FfiBridge.buildTx(walletId: walletId, outputs: outputs)),
       _broadcastFunding = broadcastFunding ?? FfiBridge.broadcastTx,
       _fundingConfirmed =
           fundingConfirmed ??
           ((walletId, hash) async =>
               (await FfiBridge.listTransactions(walletId))
                   .any((tx) => tx.txid == hash && tx.confirmed)),
       _fundingSeen =
           fundingSeen ??
           ((walletId, hash) async =>
               (await FfiBridge.listTransactions(walletId))
                   .any((tx) => tx.txid == hash));
  final AtomicSwapService _service;
  final SwapBuildFunding _buildFunding;
  final Future<String> Function(SignedTx) _broadcastFunding;
  final Future<bool> Function(String, String) _fundingSeen;
  final Future<bool> Function(String, String) _fundingConfirmed;
  static const depositPollInterval = Duration(seconds: 5);
  static const depositTimeout = swapDepositWindow;
  static const swapPollInterval = Duration(seconds: 4);
  static const swapPollTimeout = Duration(hours: 2);
  final Map<String, Future<void Function()>> _walletPins = {};
  final Map<String, SwapIntent> _monitored = {};
  Timer? _monitorTimer;
  bool _disposed = false;

  bool _needsMonitoring(SwapIntent intent) =>
      !intent.status.isTerminal &&
      !intent.hasUnpreparedRecoveryWithdrawal &&
      (intent.marketSwapUuid != null ||
          intent.limitOrderUuid != null ||
          intent.isRecoveryWithdrawal ||
          intent.journal['orderDispatch'] != null);

  Future<void> _retain(SwapIntent intent) async {
    if (_disposed) {
      throw StateError('Unlock the wallet to resume its existing swap.');
    }
    final pin = _walletPins.putIfAbsent(
      intent.id,
      () => _service.retainWallet(intent.walletId),
    );
    try {
      await pin;
      if (_disposed) {
        _release(intent.id);
        return;
      }
      _monitored[intent.id] = intent;
      _monitorTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
        for (final saved in _monitored.values.toList()) {
          unawaited(
            reconcile(saved)
                .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
          );
        }
      });
    } catch (_) {
      if (identical(_walletPins[intent.id], pin)) {
        final ignored = _walletPins.remove(intent.id);
        assert(
          identical(ignored, pin),
          'Only the failed wallet lease should be removed.',
        );
      }
      rethrow;
    }
  }

  void _release(String id) {
    _monitored.remove(id);
    if (_monitored.isEmpty) {
      _monitorTimer?.cancel();
      _monitorTimer = null;
    }
    final pin = _walletPins.remove(id);
    if (pin != null) {
      unawaited(pin.then((release) => release(), onError: (Object _) {}));
    }
  }

  void dispose() {
    _disposed = true;
    _monitorTimer?.cancel();
    _walletPins.keys.toList().forEach(_release);
  }

  Future<SwapQuote> quoteBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool Function()? shouldContinue,
  }) => _service.quoteBuyArrr(
    walletId: walletId,
    ltcAmount: ltcAmount,
    slippageCap: slippageCap,
    pair: pair,
    shouldContinue: shouldContinue,
  );
  Future<SwapQuote> quoteSell({
    required String walletId,
    required Decimal arrrAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
    bool keepRelInSwapBalance = false,
    bool Function()? shouldContinue,
  }) => _service.quoteSellArrr(
    walletId: walletId,
    arrrAmount: arrrAmount,
    slippageCap: slippageCap,
    pair: pair,
    keepRelInSwapBalance: keepRelInSwapBalance,
    shouldContinue: shouldContinue,
  );
  Future<SwapQuote> quoteLimit({
    required String walletId,
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal price,
    bool keepRelInSwapBalance = false,
    bool Function()? shouldContinue,
  }) => _service.quoteLimit(
    walletId: walletId,
    side: side,
    pair: pair,
    amount: amount,
    price: price,
    keepRelInSwapBalance: keepRelInSwapBalance,
    shouldContinue: shouldContinue,
  );
  Future<SwapIntent> acceptQuote({
    required SwapQuote quote,
    String? destination,
    String? receivingAddress,
    required String source,
    SwapIntent? existing,
    Decimal? fundingFeeLimit,
  }) => _service.prepareAcceptedQuote(
    quote: quote,
    destination: destination,
    receivingAddress: receivingAddress,
    source: source,
    existing: existing,
    fundingFeeLimit: fundingFeeLimit,
  );

  Future<({Decimal fundingAmount, Decimal networkFee})> previewNativeFunding(
    SwapQuote quote,
  ) => _service.withWallet(quote.walletId, () async {
    final balance = await currentFundingBalance(
      quote.walletId,
      asset: SwapAsset.arrr,
    );
    final required = await _service.fundingRequirement(quote);
    final amount = await _nativeFundingAmount(
      quote.walletId,
      required,
      balance,
    );
    if (amount == Decimal.zero) {
      return (fundingAmount: amount, networkFee: Decimal.zero);
    }
    final address = await _service.getArrrDepositAddress(quote.walletId);
    final pending = await _buildFunding(quote.walletId, [
      Output(addr: address, amount: arrrToZatoshis(amount)),
    ]);
    return (fundingAmount: amount, networkFee: arrrFromZatoshis(pending.fee));
  });

  Future<Decimal> _nativeFundingAmount(
    String walletId,
    Decimal required,
    Decimal swapBalance,
  ) async {
    if (swapBalance >= required) return Decimal.zero;
    if (swapBalance > Decimal.zero ||
        await _service.hasArrrReservation(walletId)) {
      // Native note selection can spend the same Sapling notes that KDF
      // counts here. Sending only the difference may reduce its balance.
      throw SwapOrchestratorException(
        'Choose a smaller trade or add ARRR separately before continuing.'.tr,
      );
    }
    return required;
  }

  Future<SwapQuote> refreshIntentQuote(SwapIntent intent) =>
      _service.refreshIntentQuote(intent);
  Future<SwapQuote> refreshReviewQuote(
    SwapQuote quote, {
    String? arrrPayoutAddress,
    required bool Function() shouldContinue,
  }) => _service.refreshReviewQuote(
    quote,
    arrrPayoutAddress: arrrPayoutAddress,
    shouldContinue: shouldContinue,
  );
  Future<Decimal> fundingRequirement(SwapQuote quote) =>
      _service.fundingRequirement(quote);
  Future<SwapIntent> reload(SwapIntent intent) => _service.reload(intent);

  // Retained entry points for integrations; the UI uses acceptQuote so a
  // previously reviewed quote can never silently be replaced here.
  Future<SwapIntent> prepareBuy({
    required String walletId,
    required Decimal ltcAmount,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
  }) async => acceptQuote(
    quote: await quoteBuy(
      walletId: walletId,
      ltcAmount: ltcAmount,
      slippageCap: slippageCap,
      pair: pair,
    ),
    source: 'externalDeposit',
  );
  Future<SwapIntent> prepareSell({
    required String walletId,
    required Decimal arrrAmount,
    required String destinationLtcAddress,
    Decimal? slippageCap,
    SwapPair pair = SwapPair.arrrLtc,
  }) async => acceptQuote(
    quote: await quoteSell(
      walletId: walletId,
      arrrAmount: arrrAmount,
      slippageCap: slippageCap,
      pair: pair,
    ),
    destination: destinationLtcAddress,
    source: 'wallet',
  );
  Future<SwapIntent> prepareBuyLimit({
    required String walletId,
    required Decimal ltcAmount,
    required Decimal priceLtcPerArrr,
    SwapPair pair = SwapPair.arrrLtc,
  }) async => acceptQuote(
    quote: await quoteLimit(
      walletId: walletId,
      side: SwapSide.buyArrr,
      pair: pair,
      amount: ltcAmount,
      price: priceLtcPerArrr,
    ),
    source: 'externalDeposit',
  );

  Future<List<SwapIntent>> loadHistory(String walletId) =>
      _service.loadIntentHistory(walletId);
  Future<SwapIntent> cancelIntent(SwapIntent intent) async {
    final result = await _service.cancelIntent(intent);
    if (!_needsMonitoring(result)) _release(result.id);
    return result;
  }

  Future<SwapIntent> stopAutomaticSettlement(SwapIntent intent) async {
    final stopped = await _service.stopAutomaticSettlement(intent);
    _release(stopped.id);
    return stopped;
  }

  Future<SwapIntent> failIntent(SwapIntent intent, String error) =>
      _service.markIntentFailed(intent, error);

  Future<SwapIntent> recoverFill(
    SwapIntent intent,
    String fillUuid, {
    required bool Function() isAuthorized,
  }) async {
    await _retain(intent);
    await _service.recoverFill(
      intent,
      fillUuid,
      isAuthorized: () => !_disposed && isAuthorized(),
    );
    return reconcile(intent);
  }

  Future<List<SwapIntent>> resumeIncomplete(String walletId) async {
    final intents = await _service.resumeIncompleteIntents(walletId);
    for (final intent in intents) {
      if (intent.executionVersion != 2) continue;
      if (_needsMonitoring(intent)) await _retain(intent);
      // Reconcile without issuing a new order or repeating a funding action.
      if (intent.marketSwapUuid != null ||
          intent.limitOrderUuid != null ||
          intent.isRecoveryWithdrawal) {
        try {
          await reconcile(intent);
        } catch (_) {
          /* preserve resumable record */
        }
      }
    }
    return _service.resumeIncompleteIntents(walletId);
  }

  Future<({List<SwapOrderbookLevel> asks, List<SwapOrderbookLevel> bids})>
  loadOrderbook(String walletId, {SwapPair pair = SwapPair.arrrLtc}) =>
      _service.loadOrderbook(walletId, pair: pair);
  Future<Decimal> currentFundingBalance(
    String walletId, {
    required SwapAsset asset,
  }) => _service.currentFundingBalance(walletId, asset: asset);
  Future<Decimal> currentArrrFundingBalance(String walletId) =>
      currentFundingBalance(walletId, asset: SwapAsset.arrr);
  Future<Decimal> currentRelDepositBalance(
    String walletId, {
    SwapPair pair = SwapPair.arrrLtc,
  }) => _service.currentRelDepositBalance(walletId, pair: pair);
  Future<Decimal> currentLtcDepositBalance(String walletId) =>
      currentRelDepositBalance(walletId);
  Future<String> getFundingDepositAddress(
    String walletId, {
    required SwapAsset asset,
  }) => _service.getFundingDepositAddress(walletId, asset: asset);
  Future<void> withdrawFundingAsset({
    required String walletId,
    required SwapAsset asset,
    required String address,
    required Decimal? amount,
    Decimal? maxBudget,
  }) => _service.withdrawFundingAsset(
    walletId: walletId,
    asset: asset,
    address: address,
    amount: amount,
    maxBudget: maxBudget,
  );
  Future<void> withdrawAllFundingRel({
    required String walletId,
    required String address,
    SwapPair pair = SwapPair.arrrLtc,
  }) =>
      _service.withdrawAllRel(walletId: walletId, address: address, pair: pair);
  Future<void> withdrawAllFundingLtc({
    required String walletId,
    required String address,
  }) => withdrawAllFundingRel(walletId: walletId, address: address);
  Future<void> withdrawAllFundingArrrToWallet(String walletId) async =>
      _service.withdrawAllArrrToWallet(
        walletId: walletId,
        address: await FfiBridge.currentReceiveAddress(walletId),
      );

  Future<void> executeBuyFlow({
    required SwapIntent intent,
    required Decimal requiredLtc,
    SwapProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) => _execute(intent, onProgress: onProgress, isCancelled: isCancelled);
  Future<SwapIntent> executeBuyLimitFlow({
    required SwapIntent intent,
    required Decimal requiredLtc,
    SwapProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    await _execute(intent, onProgress: onProgress, isCancelled: isCancelled);
    return _service.reload(intent);
  }

  Future<void> executeSellFlow({
    required SwapIntent intent,
    required Decimal arrrAmount,
    required SwapSignCallback signPending,
    SwapProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) => _execute(
    intent,
    signPending: signPending,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );
  Future<void> continueBuyFromDeposit({
    required SwapIntent intent,
    required Decimal requiredLtc,
    SwapProgressCallback? onProgress,
  }) => _execute(intent, onProgress: onProgress);
  Future<void> continueStartedSwapFlow({
    required SwapIntent intent,
    SwapProgressCallback? onProgress,
  }) => _follow(intent, onProgress: onProgress);

  Future<void> _execute(
    SwapIntent supplied, {
    SwapSignCallback? signPending,
    SwapProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) => _service.jobs
      .run(
        supplied.walletId,
        supplied.id,
        () => _service.withWallet(supplied.walletId, () async {
          if (_disposed) {
            throw StateError('Unlock the wallet to resume its existing swap.');
          }
          var intent = await _service.reload(supplied);
          if (intent.status != SwapIntentStatus.prepared &&
              intent.status != SwapIntentStatus.waitingForDeposit &&
              intent.marketSwapUuid == null &&
              intent.limitOrderUuid == null) {
            throw const SwapOrchestratorException(
              'This existing swap must be reconciled before any new funding or order.',
            );
          }
          if (intent.executionVersion != 2) {
            throw const SwapOrchestratorException(
              'Older swaps require recovery, not automatic re-execution.',
            );
          }
          if (intent.marketSwapUuid != null || intent.limitOrderUuid != null) {
            return;
          }
          if (isCancelled?.call() ?? false) return;
          final pay = intent.side == SwapSide.buyArrr
              ? intent.pair.relAsset
              : SwapAsset.arrr;
          final current = await currentFundingBalance(
            intent.walletId,
            asset: pay,
          );
          final required =
              intent.acceptedQuote?.plan.requestedPayAmount ??
              intent.requestedPayAmount;
          if (current < required &&
              intent.journal['source'] == 'wallet' &&
              pay == SwapAsset.arrr) {
            if (signPending == null) {
              throw const SwapOrchestratorException(
                'Unlock the original wallet to approve its funding transaction.',
              );
            }
            await _fundArrr(intent, required, signPending);
            _emit(
              onProgress,
              intent,
              SwapProgressStage.waitingForDeposit,
              'Funding sent. Waiting for confirmed ARRR before reviewing final costs.'
                  .tr,
            );
            final deadline = DateTime.now().toUtc().add(depositTimeout);
            while (await currentFundingBalance(intent.walletId, asset: pay) <
                required) {
              if (_disposed) return;
              if ((isCancelled?.call() ?? false) ||
                  DateTime.now().toUtc().isAfter(deadline)) {
                await _service.markIntentFailed(
                  intent,
                  'Funding is awaiting confirmation. Resume this record or recover its balance.'
                      .tr,
                );
                return;
              }
              await Future<void>.delayed(depositPollInterval);
            }
            throw SwapQuoteChanged(await _service.refreshIntentQuote(intent));
          }
          if (current < required) {
            throw SwapOrchestratorException(
              'Add ${formatSwapAmount(required - current)} ${pay.ticker} to the swap balance before continuing.',
            );
          }
          intent = await _service.validateForExecution(intent);
          final receive = pay == SwapAsset.arrr
              ? intent.pair.relAsset
              : SwapAsset.arrr;
          final extra = intent.acceptedQuote!.plan.feeAssessment!
              .additionalBalanceRequired(receive);
          if (extra > Decimal.zero) {
            final available = await currentFundingBalance(
              intent.walletId,
              asset: receive,
            );
            if (available < extra) {
              throw SwapOrchestratorException(
                'Add ${formatSwapAmount(extra - available)} ${receive.ticker} to the swap balance before continuing.',
              );
            }
          }
          if (_disposed) return;
          if (isCancelled?.call() ?? false) return;
          final maker =
              !intent.plan.hasMarketFill &&
              intent.plan.limitPriceRelPerArrr != null;
          _emit(
            onProgress,
            intent,
            SwapProgressStage.matchingMarketOrder,
            maker
                ? 'Placing your limit order…'.tr
                : 'Finding a matching order…'.tr,
          );
          // Keep this engine and its original wallet alive between RPC polls,
          // including when dispatch acknowledgement is lost.
          await _retain(intent);
          try {
            await _service.dispatch(intent, maker: maker);
          } finally {
            final latest = await _service.reload(intent);
            if (!_needsMonitoring(latest)) _release(intent.id);
          }
        }),
      )
      .then((_) async {
        final intent = await _service.reload(supplied);
        if (intent.marketSwapUuid != null) {
          await _follow(intent, onProgress: onProgress);
        } else if (intent.limitOrderUuid != null) {
          _emit(
            onProgress,
            intent,
            SwapProgressStage.placingLimitRemainder,
            'Limit order placed. Unfilled funds remain reserved while it is open.'
                .tr,
          );
        }
      });

  Future<void> _fundArrr(
    SwapIntent intent,
    Decimal required,
    SwapSignCallback sign,
  ) async {
    String? pendingAction;
    final latest = await _service.reload(intent);
    for (final entry in latest.journal.entries.where(
      (entry) => entry.key.startsWith('funding-'),
    )) {
      final record = Map<String, dynamic>.from(entry.value as Map);
      if (!await _fundingConfirmed(
        intent.walletId,
        record['txHash'] as String,
      )) {
        pendingAction = entry.key;
        break;
      }
    }
    await _service.journal.send(
      intent: intent,
      action:
          pendingAction ?? 'funding-${intent.acceptedQuote?.id ?? 'original'}',
      prepare: () async {
        final beforeFunding = await _service.reload(intent);
        if (!{
              SwapIntentStatus.prepared,
              SwapIntentStatus.waitingForDeposit,
            }.contains(beforeFunding.status) ||
            beforeFunding.journal['orderDispatch'] != null) {
          throw StateError(
            'This swap was cancelled or changed before funding.',
          );
        }
        // The journal invokes prepare only for new transactions. Keep
        // reconciling and replaying previously signed funding unchanged.
        final address = await _service.getArrrDepositAddress(intent.walletId);
        final balance = await currentFundingBalance(
          intent.walletId,
          asset: SwapAsset.arrr,
        );
        final amount = await _nativeFundingAmount(
          intent.walletId,
          required,
          balance,
        );
        if (amount == Decimal.zero) {
          throw SwapQuoteChanged(
            await _service.refreshIntentQuote(beforeFunding),
          );
        }
        final pending = await _buildFunding(intent.walletId, [
          Output(addr: address, amount: arrrToZatoshis(amount)),
        ]);
        final approvedFee = Decimal.tryParse(
          intent.journal['fundingFeeLimit']?.toString() ?? '',
        );
        if (approvedFee == null ||
            arrrFromZatoshis(pending.fee) > approvedFee) {
          throw const SwapOrchestratorException(
            'Review the main-wallet funding fee before approving this transaction.',
          );
        }
        final tx = await sign(pending);
        if (_disposed) {
          throw StateError('Unlock the wallet to resume its existing swap.');
        }
        return {
          'walletId': intent.walletId,
          'txHash': tx.txid,
          'raw': base64Encode(tx.raw),
          'size': tx.size.toString(),
          'amount': amount.toString(),
          'address': address,
        };
      },
      alreadyBroadcast: (record) =>
          _fundingSeen(intent.walletId, record['txHash'] as String),
      broadcast: (record) async {
        if (_disposed) {
          throw StateError('Unlock the wallet to resume its existing swap.');
        }
        final beforeSend = await _service.reload(intent);
        if (!{
              SwapIntentStatus.prepared,
              SwapIntentStatus.waitingForDeposit,
            }.contains(beforeSend.status) ||
            beforeSend.journal['orderDispatch'] != null) {
          throw StateError(
            'This swap was cancelled or changed before funding was sent. Its signed record was preserved.',
          );
        }
        if (record['walletId'] != intent.walletId) {
          throw StateError(
            'Funding wallet does not match the saved transaction.',
          );
        }
        return _broadcastFunding(
          SignedTx(
            txid: record['txHash'] as String,
            raw: Uint8List.fromList(base64Decode(record['raw'] as String)),
            size: BigInt.parse(record['size'] as String),
          ),
        );
      },
    );
  }

  Future<void> _follow(
    SwapIntent intent, {
    SwapProgressCallback? onProgress,
  }) async {
    final deadline = DateTime.now().toUtc().add(swapPollTimeout);
    while (!_disposed && DateTime.now().toUtc().isBefore(deadline)) {
      final current = await reconcile(intent, onProgress: onProgress);
      if (current.status.isTerminal ||
          {
            SwapIntentStatus.refundPending,
            SwapIntentStatus.recoveryRequired,
            SwapIntentStatus.limitOrderPlaced,
          }.contains(current.status)) {
        return;
      }
      await Future<void>.delayed(swapPollInterval);
    }
    if (_disposed) return;
    await _service.markIntentFailed(
      intent,
      'Monitoring paused. The swap may still be settling. Resume this existing swap; do not create another.'
          .tr,
    );
  }

  Future<SwapIntent> reconcile(
    SwapIntent supplied, {
    SwapProgressCallback? onProgress,
    bool checkRecovery = false,
  }) async {
    if (_disposed) {
      throw StateError('Unlock the wallet to resume its existing swap.');
    }
    final initial = await _service.reload(supplied);
    if (initial.settlementStopped) {
      _release(initial.id);
      return initial;
    }
    final jobId = 'reconcile-${supplied.id}';
    if (initial.hasUnpreparedRecoveryWithdrawal) {
      if (!initial.status.isTerminal) {
        await _service.jobs.run(supplied.walletId, jobId, () async {
          await _service.cancelUnpreparedWithdrawal(initial);
        });
      }
      _release(initial.id);
      return _service.reload(initial);
    }
    if (_needsMonitoring(initial)) await _retain(initial);
    await _service.jobs.run(
      supplied.walletId,
      jobId,
      () => _service.withWallet(supplied.walletId, () async {
        var intent = await _service.reload(supplied);
        if (intent.settlementStopped) return;
        if (intent.executionVersion != 2 ||
            intent.status == SwapIntentStatus.completed ||
            intent.status == SwapIntentStatus.cancelled) {
          return;
        }
        await _service.activateIntent(intent);
        if (intent.isRecoveryWithdrawal) {
          final delivery = intent.journal[SwapIntent.recoveryDeliveryKey];
          if (delivery is! Map) return;
          final signed = PreparedKdfWithdrawal.fromJson(
            Map<String, dynamic>.from(delivery),
          );
          // Older records can still be observed when they lack the original
          // request needed to authorize a relay.
          final matchesRequest =
              signed.coin == intent.withdrawalTicker &&
              signed.address == intent.destinationRelAddress &&
              (intent.journal['withdrawalMax'] == true ||
                  signed.amount.toString() ==
                      intent.journal['withdrawalAmount']);
          final observation = await _service.reconcileDelivery(
            intent,
            SwapIntent.recoveryDeliveryKey,
            checkRecovery: checkRecovery,
            allowBroadcast: matchesRequest && delivery['broadcast'] == true,
          );
          final status = switch (observation) {
            KdfWithdrawalObservation.confirmed => SwapIntentStatus.completed,
            KdfWithdrawalObservation.broadcast
                when intent.status == SwapIntentStatus.recoveryRequired =>
              SwapIntentStatus.settling,
            KdfWithdrawalObservation.broadcast => intent.status,
            KdfWithdrawalObservation.unknown =>
              SwapIntentStatus.recoveryRequired,
          };
          if (status != intent.status) {
            await _service.update(intent, (latest) {
              if (latest.status != intent.status) return latest;
              return latest.copyWith(
                status: status,
                lastError: status == SwapIntentStatus.recoveryRequired
                    ? 'Stashi could not confirm whether this withdrawal was sent.'
                          .tr
                    : null,
              );
            });
          }
          return;
        }
        late final Set<String> children;
        late final bool closed;
        KdfOrderSnapshot? standaloneOrder;
        String? provisionalTakerUuid;
        var makerOpen = intent.limitOrderUuid != null;
        final unresolvedMessage = 'Delivery or matching is still being confirmed. This swap remains recoverable.'
            .tr;
        if (intent.plan.executionLegs.isNotEmpty) {
          final execution = await _service.observeExecutionLegs(intent);
          children = execution.children;
          closed = execution.closed;
          makerOpen = execution.makerOpen;
          intent = await _service.reload(intent);
        } else {
          final uuid = intent.limitOrderUuid ?? intent.marketSwapUuid;
          if (uuid == null) return;
          final order = await _service.inspectOrder(intent.walletId, uuid);
          if (order.uuid != uuid ||
              order.role != null &&
                  order.role != (makerOpen ? 'maker' : 'taker')) {
            await _service.markIntentFailed(intent, unresolvedMessage);
            return;
          }
          standaloneOrder = order;
          children = {...intent.childSwapUuids, ...order.startedSwaps};
          // A legacy taker swap can share the order's UUID even when the
          // fulfilled order response omits its list of started swaps.
          if (!makerOpen &&
              order.phase == KdfOrderPhase.filled &&
              children.isEmpty) {
            children.add(uuid);
          }
          if (intent.journal['cancellationPending'] == true) {
            final verifiedClosed = {
              KdfOrderPhase.cancelled,
              KdfOrderPhase.expired,
              KdfOrderPhase.filled,
            }.contains(order.phase);
            if (!verifiedClosed ||
                (children.isEmpty && order.phase == KdfOrderPhase.filled)) {
              await _service.markIntentFailed(
                intent,
                'Cancellation is awaiting order reconciliation. Keep the saved record; a matched swap may still need to settle.'
                    .tr,
              );
              return;
            }
            intent = await _service.update(
              intent,
              (latest) => latest.copyWith(
                journal: {...latest.journal, 'cancellationPending': false},
              ),
            );
          }
          closed =
              intent.journal['remainderCancelled'] == true ||
              order.phase == KdfOrderPhase.filled ||
              order.phase == KdfOrderPhase.cancelled ||
              order.phase == KdfOrderPhase.expired;
          if (!makerOpen && children.isEmpty && !closed) {
            provisionalTakerUuid = uuid;
          }
          if (order.phase == KdfOrderPhase.filled && children.isEmpty) {
            await _service.markIntentFailed(intent, unresolvedMessage);
            return;
          }
        }
        final successful = <KdfSwapExecution>[];
        var pending = false;
        var refunded = false;
        var failed = false;
        var unresolvedFailure = false;
        var refundPending = false;
        final pendingRecoveries = <String>[];
        final recoverable = <String>[];
        DateTime? refundAvailableAt;
        KdfSwapExecution? standaloneFill;
        for (final child in {...children, ?provisionalTakerUuid}) {
          final fill = await _service.inspectIntentFill(intent, child);
          if (standaloneOrder != null) {
            if (fill.uuid != child ||
                fill.orderUuid != null &&
                    fill.orderUuid != standaloneOrder.uuid ||
                (fill.role != null || fill.isTerminal) &&
                    fill.role != (makerOpen ? 'maker' : 'taker')) {
              await _service.markIntentFailed(intent, unresolvedMessage);
              return;
            }
            if (fill.phase == KdfSwapPhase.notFound) {
              if (child == provisionalTakerUuid) continue;
              // v1.3.0 saved its taker-order probe as a child. Discard it
              // only when KDF also reports the same taker closed unmatched.
              if (child == intent.marketSwapUuid &&
                  children.length == 1 &&
                  standaloneOrder.role == 'taker' &&
                  standaloneOrder.startedSwaps.isEmpty &&
                  (standaloneOrder.phase == KdfOrderPhase.expired ||
                      standaloneOrder.phase == KdfOrderPhase.cancelled) &&
                  !intent.hasSignedSettlement &&
                  !intent.journal.containsKey('fill-settlement')) {
                children.remove(child);
                continue;
              }
            }
            children.add(child);
            if (children.length == 1) standaloneFill = fill;
          }
          if (fill.recoveryOffered &&
              _service.recoveryMatchesOrder(intent, fill)) {
            recoverable.add(child);
          }
          if (fill.phase == KdfSwapPhase.refundPending ||
              fill.phase == KdfSwapPhase.refunded && !fill.refundConfirmed) {
            refundPending = pending = true;
            pendingRecoveries.add(SwapIntent.kdfRecoveryKey(child));
            refundAvailableAt = fill.refundAvailableAt ?? refundAvailableAt;
          } else if (fill.phase == KdfSwapPhase.refunded) {
            refunded = true;
          } else if (fill.phase == KdfSwapPhase.failed) {
            if (fill.failedBeforeFunding) {
              failed = true;
            } else {
              unresolvedFailure = true;
            }
          } else if (fill.isSuccessful && fill.receiveConfirmed) {
            successful.add(fill);
          } else {
            pending = true;
          }
        }
        intent = await _service.update(
          intent,
          (latest) => latest.copyWith(
            childSwapUuids: children.toList(),
            journal: {
              ...latest.journal,
              if (recoverable.isNotEmpty ||
                  latest.journal.containsKey(
                    SwapIntent.kdfRecoveryCandidatesKey,
                  ))
                SwapIntent.kdfRecoveryCandidatesKey: recoverable,
            },
          ),
        );
        if (standaloneOrder != null) {
          intent = await _service.recordStandaloneFillProgress(
            intent,
            order: standaloneOrder,
            fill: standaloneFill,
          );
        }
        if (unresolvedFailure) {
          await _service.markIntentFailed(intent, unresolvedMessage);
          return;
        }
        // Settle an order once, after its remainder closes and all child swaps
        // terminate. This avoids multiplying fixed delivery costs per fill.
        // Confirmed matched proceeds remain in the user's swap balance meanwhile.
        if (!closed || pending) {
          final attempts = pendingRecoveries
              .map((key) => intent.journal[key])
              .whereType<Map<Object?, Object?>>();
          final recoveryUnknown = attempts.any((attempt) => attempt.isEmpty);
          final recoverySent = attempts.any((attempt) => attempt.isNotEmpty);
          await _service.update(
            intent,
            (latest) => latest.copyWith(
              status: refundPending
                  ? SwapIntentStatus.refundPending
                  : !closed && makerOpen
                  ? SwapIntentStatus.limitOrderPlaced
                  : SwapIntentStatus.settling,
              journal: {
                ...latest.journal,
                if (refundAvailableAt != null)
                  'refundAvailableAt': refundAvailableAt.toIso8601String(),
              },
              lastError: recoverable.isNotEmpty
                  ? 'Stashi will ask before sending a claim or refund. Network fees may apply.'
                        .tr
                  : recoveryUnknown
                  ? 'The recovery result is unknown. Check recovery to verify whether it was sent.'
                        .tr
                  : recoverySent
                  ? 'Recovery sent. Waiting for blockchain confirmation.'.tr
                  : refundPending
                  ? 'Funds remain in a pending refund. Check recovery; no Stashi fee is collected for a refunded fill.'
                        .tr
                  : 'Matched proceeds remain in the swap balance until the order closes and all fills settle.'
                        .tr,
            ),
          );
          return;
        }
        if (successful.isEmpty) {
          await _service.update(
            intent,
            (latest) => latest.copyWith(
              status: children.isEmpty
                  ? SwapIntentStatus.cancelled
                  : refunded
                  ? SwapIntentStatus.refunded
                  : failed
                  ? SwapIntentStatus.failed
                  : SwapIntentStatus.recoveryRequired,
            ),
          );
          return;
        }
        var failureMessage = 'Confirmed swap amounts could not be reconciled with the approved order. Check recovery to try again.'
            .tr;
        try {
          final fee = await _service.assessFills(intent, successful);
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
          final feeReserve = approved.networkFees
              .where((entry) => entry.source == 'app_fee_transfer')
              .fold(Decimal.zero, (sum, entry) => sum + entry.amount);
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
          if (!intent.hasSignedSettlement &&
              !await _service.canPrepareSettlement(intent, {
                if (!intent.plan.keepRelInSwapBalance) receive,
                if (fee.appFee.amount > Decimal.zero) fee.payAsset,
              })) {
            await _service.update(
              intent,
              (latest) => latest.copyWith(status: SwapIntentStatus.settling),
            );
            return;
          }
          if (!intent.plan.keepRelInSwapBalance) {
            failureMessage = 'The fill is confirmed. Stashi could not prepare delivery to the receiving address. Check recovery to try again.'
                .tr;
            await _service.prepareDelivery(
              intent,
              action: 'payout-settlement',
              asset: receive,
              address: address,
              amount: net,
              maxNetworkFee: payoutReserve,
            );
          }
          if (fee.appFee.amount > Decimal.zero) {
            failureMessage = 'The fill is confirmed. Stashi could not prepare the service fee transfer. Check recovery to try again.'
                .tr;
            await _service.prepareDelivery(
              intent,
              action: 'fee-settlement',
              asset: fee.payAsset,
              address: fee.appFeeRecipient,
              amount: fee.appFee.amount,
              maxNetworkFee: feeReserve,
              standaloneLtcFee:
                  fee.payAsset == SwapAsset.ltc &&
                      !fee.isMaker &&
                      intent.marketSwapUuid != null &&
                      intent.limitOrderUuid == null &&
                      intent.plan.executionLegs.isEmpty &&
                      children.length == 1 &&
                      successful.length == 1
                  ? (fill: successful.single, approved: approved)
                  : null,
            );
          }
          failureMessage = 'The fill is confirmed. Stashi could not finish sending or verifying the final transfers. Check recovery to try again.'
              .tr;
          intent = await _service.reload(intent);
          if (_disposed || intent.settlementStopped) {
            return;
          }
          // A signed payload is immutable even after a lost acknowledgement.
          // A newly discovered child must never overwrite an already signed batch.
          for (final delivery in [
            if (!intent.plan.keepRelInSwapBalance)
              ('payout-settlement', receive, address, net),
            if (fee.appFee.amount > Decimal.zero)
              (
                'fee-settlement',
                fee.payAsset,
                fee.appFeeRecipient,
                fee.appFee.amount,
              ),
          ]) {
            final saved = PreparedKdfWithdrawal.fromJson(
              Map<String, dynamic>.from(intent.journal[delivery.$1] as Map),
            );
            if (saved.coin.toUpperCase() != delivery.$2.ticker.toUpperCase() ||
                saved.address != delivery.$3 ||
                saved.amount != delivery.$4) {
              throw StateError(
                'Saved settlement terms changed. Reconcile the existing signed delivery before continuing.',
              );
            }
          }
          // Observe both transfers independently. An unresolved payout must
          // not authorize a new fee broadcast or hide a confirmed fee.
          final payout = intent.plan.keepRelInSwapBalance
              ? null
              : await _service.reconcileDelivery(
                  intent,
                  'payout-settlement',
                  checkRecovery: checkRecovery,
                );
          final feeDelivery = fee.appFee.amount == Decimal.zero
              ? null
              : await _service.reconcileDelivery(
                  intent,
                  'fee-settlement',
                  checkRecovery: checkRecovery,
                  allowBroadcast: payout != KdfWithdrawalObservation.unknown,
                );
          final confirmed =
              (payout == null ||
                  payout == KdfWithdrawalObservation.confirmed) &&
              (feeDelivery == null ||
                  feeDelivery == KdfWithdrawalObservation.confirmed);
          final uncertain =
              payout == KdfWithdrawalObservation.unknown ||
              feeDelivery == KdfWithdrawalObservation.unknown;
          intent = await _service.update(
            intent,
            (latest) => latest.copyWith(
              status: confirmed
                  ? SwapIntentStatus.completed
                  : uncertain
                  ? SwapIntentStatus.recoveryRequired
                  : SwapIntentStatus.settling,
              lastError: uncertain ? failureMessage : null,
              actualPayAmount: fee.executedPayAmount,
              actualReceiveAmount: net,
              journal: {
                for (final entry in latest.journal.entries)
                  if (entry.key != 'settlementIssue') entry.key: entry.value,
                'fill-settlement': {
                  'pay': fee.executedPayAmount.toString(),
                  'receive': net.toString(),
                  'fees': fee.toJson(),
                  'deliveryConfirmed': confirmed,
                  'fills': successful.map((fill) => fill.uuid).toList(),
                  'refundedFills': refunded,
                  'failedFills': failed,
                },
              },
            ),
          );
          _emit(
            onProgress,
            intent,
            uncertain
                ? SwapProgressStage.failed
                : confirmed
                ? SwapProgressStage.complete
                : SwapProgressStage.withdrawing,
            uncertain
                ? failureMessage
                : confirmed
                ? intent.plan.keepRelInSwapBalance
                      ? 'Swap settled. Received funds are available in your swap balance.'
                            .tr
                      : 'Swap settled and delivery confirmed.'.tr
                : 'Delivery broadcast. Waiting for blockchain confirmation…'.tr,
          );
        } on SwapDeliveryFeeLimitExceeded {
          await _service.markIntentFailed(
            intent,
            'The fill is confirmed. Stashi could not verify a final transfer fee within the amount you approved. Check recovery to try again.'
                .tr,
          );
        } catch (error) {
          // Engine/RPC errors may contain transaction data. Persist only a
          // fixed, actionable message; signed recovery bytes stay in the journal.
          final issue = switch (error) {
            SwapSettlementError(:final issue) => issue,
            SwapFeePolicyException() => SettlementIssue.feePolicy,
            _ => null,
          };
          if (issue != null &&
              (checkRecovery ||
                  intent.journal['settlementIssue'] != issue.name)) {
            unawaited(
              appendDebugEvent(
                id: 'log_swap_settlement_check',
                message: 'Swap settlement check failed',
                fields: {'diagnostic_code': issue.name},
              ),
            );
          }
          await _service.markIntentFailed(intent, failureMessage, issue: issue);
        }
      }),
    );
    final result = await _service.reload(supplied);
    if (!_needsMonitoring(result)) _release(result.id);
    return result;
  }

  void _emit(
    SwapProgressCallback? callback,
    SwapIntent intent,
    SwapProgressStage stage,
    String message,
  ) => callback?.call(
    SwapProgress(intentId: intent.id, stage: stage, message: message),
  );
}
