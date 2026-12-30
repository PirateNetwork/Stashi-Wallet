import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ffi/ffi_bridge.dart';
import '../../core/ffi/generated/models.dart';
import '../../core/providers/wallet_providers.dart';
import '../../core/swaps/ltc_address.dart';
import '../../core/swaps/atomic_swap_service.dart'
    show SwapFundsReserved, SwapQuoteChanged, SwapRecoveryNotReady;
import '../../core/swaps/kdf_orderbook_parser.dart' show KdfOrderbook;
import '../../core/swaps/swap_amount_utils.dart';
import '../../core/swaps/swap_error_messages.dart';
import '../../core/swaps/swap_keychain_access.dart';
import '../../core/swaps/swap_models.dart';
import '../../core/swaps/swap_market_snapshot.dart';
import '../../core/swaps/swap_orchestrator.dart';
import '../../core/swaps/swap_providers.dart';
import '../../core/swaps/swap_quote_engine.dart'
    show SwapQuoteUnavailableException;
import '../../core/i18n/arb_text_localizer.dart';

enum SwapUiStep { compose, review, deposit, executing, complete, error }

enum SwapAdvancedOrderType { market, limit }

enum SwapAmountInputMode { pay, receive }

enum SwapFundingSource { wallet, swapBalance, externalDeposit }

enum SwapBalanceShortfall { amount, fees }

enum SwapReviewField { pay, receive, rate, minimum, fees }

typedef SwapQuickAmountPreview = ({
  int percent,
  Decimal budget,
  Decimal? grossReceive,
});

/// An amount the order book can cover at the selected price limit.
/// A non-null percentage preserves the requested budget across limit changes.
/// The available amount is a suggestion until the user selects it.
typedef SwapDepthNotice = ({
  Decimal payAmount,
  Decimal? fullAmountLimitPercent,
  int? balancePercent,
});

typedef _BalancePortionQuote = ({
  SwapQuote quote,
  Decimal fundingFee,
  bool cappedByLiquidity,
  Decimal? fullAmountLimitPercent,
});

typedef _QuickAmountContext = ({
  String walletId,
  SwapOrchestrator orchestrator,
  SwapPair pair,
  SwapSide side,
  Decimal balance,
  double slippage,
  bool keepReceivedBalance,
  String destination,
});

class _SupersededQuickAmount implements Exception {
  const _SupersededQuickAmount();
}

class _QuickAmountQuotes {
  _QuickAmountQuotes(this.context);

  final _QuickAmountContext context;
  final age = Stopwatch()..start();
  final _ready = <int, _BalancePortionQuote>{};
  final _pending = <int, Future<_BalancePortionQuote>>{};
  final warmed = <int>{};
  bool isWarming = false;
  bool requestedBook = false;
  ({KdfOrderbook book, DateTime updatedAt})? market;

  _BalancePortionQuote? ready(int percent) {
    final result = _ready[percent];
    return result == null || result.quote.isExpired(DateTime.now().toUtc())
        ? null
        : result;
  }

  Future<_BalancePortionQuote> obtain(
    int percent,
    Future<_BalancePortionQuote> Function() load,
  ) async {
    final cached = ready(percent);
    if (cached != null) return cached;
    final pending = _pending[percent];
    if (pending != null) return pending;

    final request = load();
    _pending[percent] = request;
    try {
      final result = await request;
      _ready[percent] = result;
      return result;
    } finally {
      final _ = _pending.remove(percent);
    }
  }
}

const swapLimitPriceDecimals = 8;

Duration _swapBootstrapRetryDelay(int attempt) {
  if (attempt < 2) return const Duration(seconds: 2);
  if (attempt < 5) return const Duration(seconds: 5);
  return const Duration(seconds: 15);
}

class SwapViewModelState {
  const SwapViewModelState({
    this.step = SwapUiStep.compose,
    this.pair = SwapPair.arrrLtc,
    this.side = SwapSide.buyArrr,
    this.payAmountText = '',
    this.receiveAmountText = '',
    this.amountInputMode = SwapAmountInputMode.pay,
    this.pendingQuickAmount,
    this.appliedMaxBalance,
    this.ltcPayoutAddress = '',
    this.slippagePercent = 1.0,
    this.fundingSource = SwapFundingSource.swapBalance,
    this.useSwapReceivingAddress = true,
    this.advancedOrderType = SwapAdvancedOrderType.market,
    this.limitPriceText = '',
    this.isQuoting = false,
    this.isExecuting = false,
    this.isCancelling = false,
    this.isCheckingRecovery = false,
    this.isRecoveringFunds = false,
    this.quoteError,
    this.executionError,
    this.quote,
    this.activeIntent,
    this.progress,
    this.progressMessage,
    this.orderbookAsks = const [],
    this.orderbookBids = const [],
    this.isLoadingOrderbook = false,
    this.fundingLtcBalance,
    this.fundingArrrBalance,
    this.fundingVarrrBalance,
    this.isLoadingFundingBalance = false,
    this.isFundingActionPending = false,
    this.fundingBalanceError,
    this.heldFundingBalances = const {},
    this.unavailableFundingAssets = const {},
    this.fundingActionMessage,
    this.incompleteIntents = const [],
    this.history = const [],
    this.isAdvanced = false,
    this.capNotice,
    this.limitPriceError,
    this.depositDetected = false,
    this.orderbookUpdatedAt,
    this.orderbookError,
    this.quoteExpiresAt,
    this.reviewRefreshError,
    this.updatedReviewFields = const {},
    this.minReceiveAmountText,
    this.fundingNetworkFee,
    this.arrReceivingAddress,
  });

  final SwapUiStep step;
  final SwapPair pair;
  final SwapSide side;
  final String payAmountText;
  final String receiveAmountText;
  final SwapAmountInputMode amountInputMode;
  final SwapQuickAmountPreview? pendingQuickAmount;
  final Decimal? appliedMaxBalance;
  final String ltcPayoutAddress;
  final bool useSwapReceivingAddress;
  final double slippagePercent;
  final SwapFundingSource fundingSource;
  final DateTime? orderbookUpdatedAt;
  final String? orderbookError;
  final DateTime? quoteExpiresAt;
  final String? reviewRefreshError;
  final Set<SwapReviewField> updatedReviewFields;
  final String? minReceiveAmountText;
  final Decimal? fundingNetworkFee;
  final String? arrReceivingAddress;
  final SwapAdvancedOrderType advancedOrderType;
  final String limitPriceText;
  final bool isQuoting;
  final bool isExecuting;
  final bool isCancelling;
  final bool isCheckingRecovery;
  final bool isRecoveringFunds;
  final String? quoteError;
  final String? executionError;
  final SwapQuote? quote;
  final SwapIntent? activeIntent;
  final SwapProgressStage? progress;
  final String? progressMessage;
  final List<SwapOrderbookLevel> orderbookAsks;
  final List<SwapOrderbookLevel> orderbookBids;
  final bool isLoadingOrderbook;
  final Decimal? fundingLtcBalance;
  final Decimal? fundingArrrBalance;
  final Decimal? fundingVarrrBalance;
  final bool isLoadingFundingBalance;
  final bool isFundingActionPending;
  final String? fundingBalanceError;
  final Map<SwapAsset, Decimal> heldFundingBalances;
  final Set<SwapAsset> unavailableFundingAssets;
  final String? fundingActionMessage;
  final List<SwapIntent> incompleteIntents;

  /// All persisted intents (most recent first) used for the history list.
  final List<SwapIntent> history;
  final bool isAdvanced;

  /// Informational notice (not an error) - e.g. amount auto-capped by slippage.
  final SwapDepthNotice? capNotice;

  /// Validation message for the limit-price field (advanced limit orders).
  final String? limitPriceError;

  /// True once the awaited LTC deposit has been seen on the deposit screen.
  final bool depositDetected;

  bool get isBuy => side == SwapSide.buyArrr;
  SwapAsset get payAsset => isBuy ? pair.relAsset : SwapAsset.arrr;
  Decimal? get paySwapBalance => fundingBalance(payAsset);
  Decimal? fundingBalance(SwapAsset asset) => switch (asset) {
    SwapAsset.arrr => fundingArrrBalance,
    SwapAsset.ltc => fundingLtcBalance,
    SwapAsset.varrr => fundingVarrrBalance,
  };
  SwapAsset get receiveAsset => isBuy ? SwapAsset.arrr : pair.relAsset;
  String get relTicker => pair.relTicker;
  bool get isViewingPreparedOrder =>
      step == SwapUiStep.executing &&
      !isExecuting &&
      activeIntent?.status == SwapIntentStatus.prepared;

  bool get canEditPreparedOrder =>
      isViewingPreparedOrder &&
      activeIntent!.canReprepare &&
      (isAdvanced || activeIntent!.plan.limitPriceRelPerArrr == null);

  bool get isLimit =>
      isAdvanced && advancedOrderType == SwapAdvancedOrderType.limit;

  SwapBalanceShortfall? get swapBalanceShortfall {
    final balance = paySwapBalance;
    if (step != SwapUiStep.compose ||
        isLimit ||
        isExecuting ||
        fundingSource != SwapFundingSource.swapBalance ||
        amountInputMode != SwapAmountInputMode.pay ||
        pendingQuickAmount != null ||
        quoteError != null ||
        capNotice != null ||
        balance == null ||
        balance <= Decimal.zero) {
      return null;
    }
    final amount = Decimal.tryParse(payAmountText.trim());
    if (amount == null || amount <= Decimal.zero) return null;
    if (amount > balance) return SwapBalanceShortfall.amount;

    // A valid market order has a positive taker service fee even if KDF
    // rejects the fee estimate for an order that would spend the full balance.
    final required = quote?.plan.feeAssessment?.requiredPayAmount;
    if (required == null ? amount == balance : required > balance) {
      return SwapBalanceShortfall.fees;
    }
    return null;
  }

  bool get isMaxApplied =>
      quote != null &&
      appliedMaxBalance != null &&
      appliedMaxBalance == paySwapBalance &&
      swapBalanceShortfall == null;

  SwapViewModelState copyWith({
    SwapUiStep? step,
    SwapPair? pair,
    SwapSide? side,
    String? payAmountText,
    String? receiveAmountText,
    SwapAmountInputMode? amountInputMode,
    SwapQuickAmountPreview? pendingQuickAmount,
    Decimal? appliedMaxBalance,
    String? ltcPayoutAddress,
    bool? useSwapReceivingAddress,
    double? slippagePercent,
    SwapFundingSource? fundingSource,
    DateTime? orderbookUpdatedAt,
    String? orderbookError,
    DateTime? quoteExpiresAt,
    String? reviewRefreshError,
    Set<SwapReviewField>? updatedReviewFields,
    String? minReceiveAmountText,
    Decimal? fundingNetworkFee,
    String? arrReceivingAddress,
    SwapAdvancedOrderType? advancedOrderType,
    String? limitPriceText,
    bool? isQuoting,
    bool? isExecuting,
    bool? isCancelling,
    bool? isCheckingRecovery,
    bool? isRecoveringFunds,
    String? quoteError,
    String? executionError,
    SwapQuote? quote,
    SwapIntent? activeIntent,
    SwapProgressStage? progress,
    String? progressMessage,
    List<SwapOrderbookLevel>? orderbookAsks,
    List<SwapOrderbookLevel>? orderbookBids,
    bool? isLoadingOrderbook,
    Decimal? fundingLtcBalance,
    Decimal? fundingArrrBalance,
    Decimal? fundingVarrrBalance,
    bool? isLoadingFundingBalance,
    bool? isFundingActionPending,
    String? fundingBalanceError,
    Map<SwapAsset, Decimal>? heldFundingBalances,
    Set<SwapAsset>? unavailableFundingAssets,
    String? fundingActionMessage,
    List<SwapIntent>? incompleteIntents,
    List<SwapIntent>? history,
    bool? isAdvanced,
    SwapDepthNotice? capNotice,
    String? limitPriceError,
    bool? depositDetected,
    bool clearQuote = false,
    bool clearIntent = false,
    bool clearErrors = false,
    bool clearCapNotice = false,
    bool clearFundingMessages = false,
    bool clearLimitPriceError = false,
    bool clearProgress = false,
    bool clearOrderbookError = false,
    bool clearOrderbook = false,
    bool clearReviewRefreshError = false,
  }) {
    final unavailable =
        unavailableFundingAssets ?? this.unavailableFundingAssets;
    final reviewing = (step ?? this.step) == SwapUiStep.review && !clearQuote;
    return SwapViewModelState(
      step: step ?? this.step,
      pair: pair ?? this.pair,
      side: side ?? this.side,
      payAmountText: payAmountText ?? this.payAmountText,
      receiveAmountText: receiveAmountText ?? this.receiveAmountText,
      amountInputMode: amountInputMode ?? this.amountInputMode,
      pendingQuickAmount:
          pendingQuickAmount ??
          (clearQuote || isQuoting == false ? null : this.pendingQuickAmount),
      appliedMaxBalance:
          clearQuote || (quote != null && quote.id != this.quote?.id)
          ? appliedMaxBalance
          : appliedMaxBalance ?? this.appliedMaxBalance,
      ltcPayoutAddress: ltcPayoutAddress ?? this.ltcPayoutAddress,
      useSwapReceivingAddress:
          useSwapReceivingAddress ?? this.useSwapReceivingAddress,
      slippagePercent: slippagePercent ?? this.slippagePercent,
      fundingSource: fundingSource ?? this.fundingSource,
      orderbookUpdatedAt: clearOrderbook
          ? null
          : orderbookUpdatedAt ?? this.orderbookUpdatedAt,
      orderbookError: clearOrderbookError
          ? null
          : orderbookError ?? this.orderbookError,
      quoteExpiresAt: clearQuote ? null : quoteExpiresAt ?? this.quoteExpiresAt,
      reviewRefreshError: reviewing && !clearReviewRefreshError
          ? reviewRefreshError ?? this.reviewRefreshError
          : null,
      updatedReviewFields: reviewing
          ? updatedReviewFields ?? this.updatedReviewFields
          : const {},
      minReceiveAmountText: clearQuote
          ? null
          : minReceiveAmountText ?? this.minReceiveAmountText,
      fundingNetworkFee: clearQuote
          ? null
          : fundingNetworkFee ?? this.fundingNetworkFee,
      arrReceivingAddress: clearQuote
          ? null
          : arrReceivingAddress ?? this.arrReceivingAddress,
      advancedOrderType: advancedOrderType ?? this.advancedOrderType,
      limitPriceText: limitPriceText ?? this.limitPriceText,
      isQuoting: isQuoting ?? (!clearQuote && this.isQuoting),
      isExecuting: isExecuting ?? this.isExecuting,
      isCancelling: isCancelling ?? this.isCancelling,
      isCheckingRecovery:
          isCheckingRecovery ??
          (!clearIntent &&
              (activeIntent == null ||
                  activeIntent.id == this.activeIntent?.id) &&
              this.isCheckingRecovery),
      isRecoveringFunds:
          isRecoveringFunds ??
          (!clearIntent &&
              (activeIntent == null ||
                  activeIntent.id == this.activeIntent?.id) &&
              this.isRecoveringFunds),
      quoteError: clearErrors ? null : (quoteError ?? this.quoteError),
      executionError: clearErrors
          ? null
          : (executionError ?? this.executionError),
      quote: clearQuote ? null : (quote ?? this.quote),
      activeIntent: clearIntent ? null : (activeIntent ?? this.activeIntent),
      progress: clearProgress ? progress : progress ?? this.progress,
      progressMessage: clearProgress
          ? progressMessage
          : progressMessage ?? this.progressMessage,
      orderbookAsks: clearOrderbook
          ? const []
          : orderbookAsks ?? this.orderbookAsks,
      orderbookBids: clearOrderbook
          ? const []
          : orderbookBids ?? this.orderbookBids,
      isLoadingOrderbook: isLoadingOrderbook ?? this.isLoadingOrderbook,
      fundingLtcBalance: unavailable.contains(SwapAsset.ltc)
          ? null
          : fundingLtcBalance ?? this.fundingLtcBalance,
      fundingArrrBalance: unavailable.contains(SwapAsset.arrr)
          ? null
          : fundingArrrBalance ?? this.fundingArrrBalance,
      fundingVarrrBalance: unavailable.contains(SwapAsset.varrr)
          ? null
          : fundingVarrrBalance ?? this.fundingVarrrBalance,
      isLoadingFundingBalance:
          isLoadingFundingBalance ?? this.isLoadingFundingBalance,
      isFundingActionPending:
          isFundingActionPending ?? this.isFundingActionPending,
      fundingBalanceError: clearFundingMessages
          ? null
          : (fundingBalanceError ?? this.fundingBalanceError),
      heldFundingBalances: heldFundingBalances ?? this.heldFundingBalances,
      unavailableFundingAssets: unavailable,
      fundingActionMessage: clearFundingMessages
          ? null
          : (fundingActionMessage ?? this.fundingActionMessage),
      incompleteIntents: incompleteIntents ?? this.incompleteIntents,
      history: history ?? this.history,
      isAdvanced: isAdvanced ?? this.isAdvanced,
      capNotice: clearCapNotice ? null : (capNotice ?? this.capNotice),
      limitPriceError: clearLimitPriceError
          ? null
          : (limitPriceError ?? this.limitPriceError),
      depositDetected: depositDetected ?? this.depositDetected,
    );
  }
}

class SwapViewModel extends Notifier<SwapViewModelState> {
  SwapViewModel({this._quoteTimeout = const Duration(seconds: 45)});

  static const _depositPollInterval = Duration(seconds: 8);
  final Duration _quoteTimeout;

  Timer? _quoteDebounce;
  Timer? _quoteDeadline;
  Timer? _depositPollTimer;
  Timer? _bootstrapRetryTimer;
  bool _cancelRequested = false;
  String? _lastBootstrapWalletId;
  String? _bootstrapInFlightWalletId;
  int _quoteGeneration = 0;
  int _bookGeneration = 0;
  int _walletGeneration = 0;
  int _historyRequest = 0;
  bool _confirming = false;
  bool _disposed = false;
  bool _limitPriceWasEdited = false;
  final _defaultPayoutAddresses = <SwapPair, String>{};
  final _fundingBalanceRequests = <SwapAsset, Future<void>>{};
  int _payoutAddressGeneration = 0;
  String? _executionWalletId;
  _QuickAmountQuotes? _quickAmountQuotes;

  void _invalidateQuote({bool keepQuickAmounts = false}) {
    if (!keepQuickAmounts) _quickAmountQuotes = null;
    _quoteGeneration++;
    _quoteDebounce?.cancel();
    _quoteDeadline?.cancel();
  }

  void _startQuoteDeadline(int request) {
    _quoteDeadline = Timer(_quoteTimeout, () {
      if (_disposed || request != _quoteGeneration) return;
      _invalidateQuote();
      state = state.copyWith(
        clearQuote: true,
        receiveAmountText: state.amountInputMode == SwapAmountInputMode.pay
            ? ''
            : null,
        quoteError: 'Quote timed out. Try again.'.tr,
      );
    });
  }

  void _finishQuoteDeadline(int request) {
    if (request == _quoteGeneration) _quoteDeadline?.cancel();
  }

  bool _sameWallet(String walletId, int generation) =>
      !_disposed &&
      generation == _walletGeneration &&
      ref.read(activeWalletProvider) == walletId;

  SwapOrchestrator get _orchestrator => ref.read(swapOrchestratorProvider);
  KdfSwapWarmupService get _warmup => ref.read(kdfSwapWarmupServiceProvider);

  bool get _advanced => state.isAdvanced;

  bool get _limit =>
      _advanced && state.advancedOrderType == SwapAdvancedOrderType.limit;

  @override
  SwapViewModelState build() {
    ref
      ..onDispose(() {
        _disposed = true;
        _invalidateQuote();
        _bookGeneration++;
        _depositPollTimer?.cancel();
        _bootstrapRetryTimer?.cancel();
      })
      ..listen<WalletId?>(activeWalletProvider, (previous, next) {
        if (next == previous) return;
        _walletGeneration++;
        _invalidateQuote();
        _bookGeneration++;
        _stopDepositPolling();
        _limitPriceWasEdited = false;
        _defaultPayoutAddresses.clear();
        _fundingBalanceRequests.clear();
        _payoutAddressGeneration++;
        // Background jobs retain their original wallet binding. This view must
        // never show or sign another wallet's pending operation.
        state = const SwapViewModelState();
        _lastBootstrapWalletId = null;
        _bootstrapInFlightWalletId = null;
        _bootstrapRetryTimer?.cancel();
        if (next != null) unawaited(_bootstrapForWallet(next));
      });
    Future.microtask(_bootstrap);
    return const SwapViewModelState();
  }

  Future<void> _bootstrap() async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    await _bootstrapForWallet(walletId);
  }

  Future<void> _bootstrapForWallet(String walletId, {int attempt = 0}) async {
    final generation = _walletGeneration;
    if (_lastBootstrapWalletId == walletId ||
        _bootstrapInFlightWalletId == walletId) {
      return;
    }
    _bootstrapInFlightWalletId = walletId;
    _bootstrapRetryTimer?.cancel();

    try {
      // Opening the page and restoring its history only require the engine.
      // Coin activation belongs to the funding and trading operations that use
      // it; a failed wallet scan must not prevent reading the public market.
      await _warmup.warm(walletId);
    } on SwapKeychainAccessDeclined catch (error) {
      if (_sameWallet(walletId, generation)) {
        state = state.copyWith(fundingBalanceError: friendlySwapError(error));
      }
      return;
    } catch (_) {
      if (_sameWallet(walletId, generation)) {
        _scheduleBootstrapRetry(walletId, attempt);
      }
      return;
    } finally {
      if (_bootstrapInFlightWalletId == walletId) {
        _bootstrapInFlightWalletId = null;
      }
    }

    if (!_sameWallet(walletId, generation)) return;
    _lastBootstrapWalletId = walletId;
    try {
      final incomplete = await _orchestrator.resumeIncomplete(walletId);
      if (!_sameWallet(walletId, generation)) return;
      // Warmup reads the coin balance before loading order reservations.
      Decimal? initialBalance(SwapAsset asset) =>
          incomplete.isEmpty && state.fundingBalance(asset) == null
          ? _warmup.recentBalance(walletId, asset)
          : null;
      state = state.copyWith(
        incompleteIntents: incomplete,
        fundingLtcBalance: initialBalance(SwapAsset.ltc),
        fundingArrrBalance: initialBalance(SwapAsset.arrr),
        fundingVarrrBalance: initialBalance(SwapAsset.varrr),
      );
      unawaited(_loadHistory(walletId));
    } catch (_) {
      // Resume/history are best-effort on first load.
    } finally {
      unawaited(refreshFundingBalances());
      unawaited(_refreshReceivingAddress());
    }
  }

  void _scheduleBootstrapRetry(String walletId, int attempt) {
    _bootstrapRetryTimer?.cancel();
    _bootstrapRetryTimer = Timer(_swapBootstrapRetryDelay(attempt), () {
      unawaited(_bootstrapForWallet(walletId, attempt: attempt + 1));
    });
  }

  Future<void> refreshOrders() async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId != null) await _loadHistory(walletId);
  }

  /// Follow the displayed order and refresh balances for settling orders.
  Future<void> refreshActiveOrder() async {
    final intent = state.activeIntent;
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    final generation = _walletGeneration;
    final settlingAssets = <SwapAsset>{};
    for (final order in [?intent, ...state.incompleteIntents]) {
      if (order.walletId != walletId || order.status.isTerminal) continue;
      if ((_isShowingOrder(order) && state.isExecuting) ||
          order.status == SwapIntentStatus.marketSwapStarted ||
          order.status == SwapIntentStatus.settling ||
          order.status == SwapIntentStatus.refundPending) {
        settlingAssets.addAll([order.pair.baseAsset, order.pair.relAsset]);
      }
    }
    for (final asset in settlingAssets) {
      unawaited(_refreshFundingBalance(walletId, generation, asset));
    }
    if (intent == null ||
        !_isShowingOrder(intent) ||
        intent.status.isTerminal ||
        walletId != intent.walletId) {
      return;
    }
    try {
      final current = await _orchestrator.reload(intent);
      if (_sameWallet(intent.walletId, generation)) {
        _refreshPresentedIntent(current);
      }
    } catch (_) {
      // A local read may race with locking the wallet. The next poll retries.
    }
  }

  void _refreshPresentedIntent(SwapIntent current) {
    if (!_isShowingOrder(current)) return;
    final shown = state.activeIntent!;
    if (!current.updatedAt.isAfter(shown.updatedAt)) return;
    if (current.status != shown.status ||
        current.lastError != shown.lastError ||
        (current.childSwapUuids.isEmpty != shown.childSwapUuids.isEmpty &&
            current.status == SwapIntentStatus.limitOrderPlaced) ||
        (current.journal['fill-settlement'] != null) !=
            (shown.journal['fill-settlement'] != null)) {
      _presentIntent(current);
    } else {
      state = state.copyWith(activeIntent: current);
    }
  }

  Future<void> _loadHistory(String walletId) async {
    final generation = _walletGeneration;
    final request = ++_historyRequest;
    try {
      final history = await _orchestrator.loadHistory(walletId);
      if (!_sameWallet(walletId, generation) || request != _historyRequest) {
        return;
      }
      final previouslyOpen = state.incompleteIntents
          .map((intent) => intent.id)
          .toSet();
      state = state.copyWith(
        history: history,
        incompleteIntents: [
          for (final intent in history)
            if (!intent.status.isTerminal) intent,
        ],
      );
      if (history.any(
        (intent) =>
            intent.status.isTerminal && previouslyOpen.contains(intent.id),
      )) {
        unawaited(refreshFundingBalances(clearMessages: false));
      }
      final shown = state.activeIntent;
      if (shown == null || !_isShowingOrder(shown)) return;
      final current = history
          .where((intent) => intent.id == shown.id)
          .firstOrNull;
      if (current != null) _refreshPresentedIntent(current);
    } on SwapKeychainAccessDeclined catch (error) {
      if (_sameWallet(walletId, generation) && request == _historyRequest) {
        state = state.copyWith(fundingBalanceError: friendlySwapError(error));
      }
    } catch (_) {
      // History is best-effort.
    }
  }

  void setTradeMode(bool trade) {
    if (state.isAdvanced == trade) return;
    _invalidateQuote();
    state = state.copyWith(
      isAdvanced: trade,
      amountInputMode: SwapAmountInputMode.pay,
      clearQuote: true,
    );
    if (trade) {
      _seedLimitPrice();
      unawaited(refreshOrderbook());
    }
  }

  void setSide(SwapSide side) {
    if (state.side == side) return;
    _invalidateQuote();
    state = state.copyWith(
      side: side,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
      clearLimitPriceError: true,
      payAmountText: '',
      receiveAmountText: '',
      amountInputMode: SwapAmountInputMode.pay,
      fundingSource: SwapFundingSource.swapBalance,
    );
    _resetAutomaticFundingSource();
    unawaited(_refreshReceivingAddress());
  }

  void setPair(SwapPair pair) {
    if (state.pair == pair) return;
    _invalidateQuote();
    _bookGeneration++;
    _limitPriceWasEdited = false;
    state = state.copyWith(
      pair: pair,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
      clearFundingMessages: true,
      payAmountText: '',
      receiveAmountText: '',
      limitPriceText: '',
      ltcPayoutAddress: '',
      useSwapReceivingAddress: true,
      amountInputMode: SwapAmountInputMode.pay,
      clearOrderbook: true,
      isLoadingOrderbook: false,
    );
    _resetAutomaticFundingSource();
    unawaited(refreshOrderbook());
    unawaited(refreshFundingBalances());
    unawaited(_refreshReceivingAddress());
  }

  /// Prefills the visible depth through this row in the ticket's pay asset.
  void selectOrderbookLevel(SwapOrderbookSelection level) {
    final priceRelPerArrr = level.priceRelPerArrr;
    final payAmount = (state.isBuy ? level.cumulativeRel : level.cumulativeArrr)
        .floor(scale: state.payAsset.decimals);
    if (_confirming ||
        state.isExecuting ||
        priceRelPerArrr <= Decimal.zero ||
        payAmount <= Decimal.zero ||
        state.orderbookError != null ||
        state.orderbookUpdatedAt == null ||
        DateTime.now().toUtc().difference(state.orderbookUpdatedAt!.toUtc()) >
            const Duration(seconds: 45)) {
      return;
    }
    _invalidateQuote();
    _limitPriceWasEdited = true;
    state = state.copyWith(
      advancedOrderType: SwapAdvancedOrderType.limit,
      limitPriceText: priceRelPerArrr.toString(),
      amountInputMode: SwapAmountInputMode.pay,
      payAmountText: formatSwapAmount(payAmount),
      receiveAmountText: '',
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
      clearLimitPriceError: true,
    );
    _scheduleQuote();
  }

  void setFundingSource(SwapFundingSource source) {
    if (state.isExecuting || _confirming) return;
    if (state.isBuy && source == SwapFundingSource.wallet) return;
    if (!state.isBuy && source == SwapFundingSource.externalDeposit) return;
    _invalidateQuote();
    state = state.copyWith(
      fundingSource: source,
      clearQuote: true,
      clearErrors: true,
    );
    _scheduleQuote();
  }

  void _resetAutomaticFundingSource() {
    if (state.step != SwapUiStep.compose || _confirming || state.isExecuting) {
      return;
    }
    // New trades use the engine balance. Persisted funding flows retain their
    // original source when resumed; opening a form never initiates a transfer.
    state = state.copyWith(fundingSource: SwapFundingSource.swapBalance);
  }

  void selectSimpleAsset({required bool isPayRow, required SwapAsset asset}) {
    final currentPay = state.payAsset;
    final currentReceive = state.receiveAsset;
    var nextPay = isPayRow ? asset : currentPay;
    var nextReceive = isPayRow ? currentReceive : asset;

    // If the user selects the coin currently on the opposite row, treat that
    // as a flip. This avoids invalid duplicate assets such as ARRR/ARRR.
    if (nextPay == nextReceive) {
      if (isPayRow) {
        nextReceive = currentPay;
      } else {
        nextPay = currentReceive;
      }
    }

    final next = _swapStateForAssets(pay: nextPay, receive: nextReceive);
    if (next == null || (next.pair == state.pair && next.side == state.side)) {
      return;
    }

    _invalidateQuote();
    _bookGeneration++;
    _limitPriceWasEdited = false;

    state = state.copyWith(
      pair: next.pair,
      side: next.side,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
      clearFundingMessages: true,
      payAmountText: '',
      receiveAmountText: '',
      limitPriceText: '',
      ltcPayoutAddress: '',
      useSwapReceivingAddress: true,
      amountInputMode: SwapAmountInputMode.pay,
      fundingSource: SwapFundingSource.swapBalance,
      clearOrderbook: true,
      isLoadingOrderbook: false,
    );
    _resetAutomaticFundingSource();
    unawaited(refreshOrderbook());
    unawaited(refreshFundingBalances());
    unawaited(_refreshReceivingAddress());
  }

  ({SwapPair pair, SwapSide side})? _swapStateForAssets({
    required SwapAsset pay,
    required SwapAsset receive,
  }) {
    if (pay == receive) return null;
    if (receive == SwapAsset.arrr && pay != SwapAsset.arrr) {
      final pair = _pairForRelAsset(pay);
      return pair == null ? null : (pair: pair, side: SwapSide.buyArrr);
    }
    if (pay == SwapAsset.arrr && receive != SwapAsset.arrr) {
      final pair = _pairForRelAsset(receive);
      return pair == null ? null : (pair: pair, side: SwapSide.sellArrr);
    }
    return null;
  }

  SwapPair? _pairForRelAsset(SwapAsset asset) {
    for (final pair in SwapPair.values) {
      if (pair.relAsset == asset) return pair;
    }
    return null;
  }

  void flipSide() {
    _invalidateQuote();
    state = state.copyWith(
      side: state.isBuy ? SwapSide.sellArrr : SwapSide.buyArrr,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
      clearLimitPriceError: true,
      payAmountText: '',
      receiveAmountText: '',
      amountInputMode: SwapAmountInputMode.pay,
      fundingSource: SwapFundingSource.swapBalance,
    );
    _resetAutomaticFundingSource();
    unawaited(_refreshReceivingAddress());
  }

  void updatePayAmount(String value) {
    _invalidateQuote();
    state = state.copyWith(
      payAmountText: value,
      receiveAmountText: '',
      amountInputMode: SwapAmountInputMode.pay,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
    );
    _scheduleQuote();
  }

  void updateReceiveAmount(String value) {
    _invalidateQuote();
    state = state.copyWith(
      receiveAmountText: value,
      amountInputMode: SwapAmountInputMode.receive,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
    );
    _scheduleQuote();
  }

  void updateLtcPayoutAddress(String value) {
    if (_confirming || state.isExecuting) return;
    final changedMode = state.useSwapReceivingAddress;
    if (changedMode) _invalidateQuote();
    state = state.copyWith(
      ltcPayoutAddress: value.trim(),
      useSwapReceivingAddress: false,
      clearQuote: changedMode,
    );
    if (changedMode) _scheduleQuote();
  }

  void setUseSwapReceivingAddress({required bool useDefault}) {
    if (_confirming ||
        state.isExecuting ||
        state.useSwapReceivingAddress == useDefault) {
      return;
    }
    _invalidateQuote();
    state = state.copyWith(
      useSwapReceivingAddress: useDefault,
      ltcPayoutAddress: useDefault
          ? _defaultPayoutAddresses[state.pair] ?? ''
          : '',
      // Keep the displayed amounts stable while delivery fees are refreshed.
      // Every review/funding/confirmation entry point rejects isQuoting.
      isQuoting: state.quote != null,
      clearErrors: true,
    );
    if (useDefault) unawaited(_refreshReceivingAddress());
    _scheduleQuote();
  }

  Future<void> _refreshReceivingAddress() async {
    if (state.isBuy || !state.useSwapReceivingAddress) return;
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    final pair = state.pair;
    final generation = _walletGeneration;
    final request = ++_payoutAddressGeneration;
    try {
      final address = await _orchestrator.getFundingDepositAddress(
        walletId,
        asset: pair.relAsset,
      );
      if (!_sameWallet(walletId, generation) ||
          request != _payoutAddressGeneration ||
          state.pair != pair) {
        return;
      }
      _defaultPayoutAddresses[pair] = address;
      if (state.useSwapReceivingAddress) {
        state = state.copyWith(ltcPayoutAddress: address);
      }
    } catch (error) {
      if (_sameWallet(walletId, generation) &&
          request == _payoutAddressGeneration &&
          state.pair == pair &&
          state.useSwapReceivingAddress) {
        state = state.copyWith(fundingBalanceError: friendlySwapError(error));
      }
    }
  }

  void updateSlippage(double value) {
    if (!value.isFinite || value < 0.5 || value > maxSwapSlippagePercent) {
      return;
    }
    final portion = state.capNotice?.balancePercent;
    _invalidateQuote();
    state = state.copyWith(
      slippagePercent: value,
      clearErrors: true,
      clearCapNotice: true,
      clearQuote: true,
    );
    // Preserve the input that the user actually selected. A capped Max
    // still asks for a fee-aware maximum, not the previous partial amount.
    if (portion != null) {
      unawaited(usePayBalancePortion(portion));
    } else {
      _scheduleQuote();
    }
  }

  void updateLimitPrice(String value) {
    _invalidateQuote();
    _limitPriceWasEdited = true;
    state = state.copyWith(
      limitPriceText: value,
      receiveAmountText: state.amountInputMode == SwapAmountInputMode.pay
          ? ''
          : null,
      clearQuote: true,
      clearLimitPriceError: true,
    );
    _scheduleQuote();
  }

  void setAdvancedOrderType(SwapAdvancedOrderType type) {
    _invalidateQuote();
    state = state.copyWith(advancedOrderType: type, clearQuote: true);
    _seedLimitPrice();
    _scheduleQuote();
  }

  void _seedLimitPrice() {
    if (!_limit ||
        _limitPriceWasEdited ||
        state.limitPriceText.isNotEmpty ||
        state.orderbookError != null ||
        state.orderbookUpdatedAt == null ||
        DateTime.now().toUtc().difference(state.orderbookUpdatedAt!.toUtc()) >
            const Duration(seconds: 45)) {
      return;
    }
    final market = SwapMarketSnapshot.fromLevels(
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
    );
    final price =
        market.midPrice ??
        (state.isBuy ? market.bestAsk : market.bestBid) ??
        market.bestAsk ??
        market.bestBid;
    final suggested = price?.round(scale: swapLimitPriceDecimals);
    if (suggested != null && suggested > Decimal.zero) {
      state = state.copyWith(
        limitPriceText: suggested.toString(),
        clearLimitPriceError: true,
      );
    }
  }

  Future<void> goToReview() async {
    final quote = state.quote;
    if (quote == null || state.isQuoting || (_limit && !hasValidLimitInputs)) {
      return;
    }
    if (state.step == SwapUiStep.compose &&
        (state.quoteError != null ||
            state.capNotice != null ||
            (!_limit && quote.plan.hasLimitRemainder))) {
      return;
    }
    if (!_validateSellAddressOrReport()) return;
    if (state.fundingSource == SwapFundingSource.swapBalance &&
        (quote.plan.feeAssessment == null ||
            (state.paySwapBalance ?? Decimal.zero) <
                quote.plan.feeAssessment!.requiredPayAmount)) {
      state = state.copyWith(
        quoteError:
            'Add {ticker} to your swap balance before reviewing this trade.'
                .trArgs({'ticker': state.payAsset.ticker}),
      );
      return;
    }
    _quickAmountQuotes = null;
    final generation = _quoteGeneration;
    final walletGeneration = _walletGeneration;
    try {
      if (state.isBuy) {
        final address =
            state.activeIntent?.arrReceivingAddress ??
            await ref.read(currentAddressProvider.future);
        if (!_sameWallet(quote.walletId, walletGeneration) ||
            generation != _quoteGeneration) {
          return;
        }
        if (address == null || address.isEmpty) {
          throw StateError('The wallet receiving address is unavailable.');
        }
        state = state.copyWith(arrReceivingAddress: address);
      }
    } catch (error) {
      if (_sameWallet(quote.walletId, walletGeneration) &&
          generation == _quoteGeneration) {
        state = state.copyWith(quoteError: friendlySwapError(error));
      }
      return;
    }
    if (state.fundingSource == SwapFundingSource.wallet) {
      final generation = _quoteGeneration;
      state = state.copyWith(isQuoting: true);
      try {
        final funding = await _orchestrator.previewNativeFunding(quote);
        if (_disposed || generation != _quoteGeneration) return;
        state = state.copyWith(
          fundingNetworkFee: funding.networkFee,
          isQuoting: false,
        );
      } catch (error) {
        if (!_disposed && generation == _quoteGeneration) {
          state = state.copyWith(
            quoteError: friendlySwapError(error),
            isQuoting: false,
          );
        }
        return;
      }
    }
    state = state.copyWith(step: SwapUiStep.review, clearErrors: true);
  }

  void backToCompose() {
    if (state.step == SwapUiStep.review) {
      if (state.isExecuting || _confirming) return;
      final needsQuote = state.reviewRefreshError != null;
      _invalidateQuote();
      state = state.copyWith(
        step: SwapUiStep.compose,
        isQuoting: false,
        clearQuote: needsQuote,
        clearErrors: true,
      );
      if (needsQuote) _scheduleQuote();
      return;
    }
    _stopDepositPolling();
    _invalidateQuote();
    state = state.copyWith(
      step: SwapUiStep.compose,
      isCancelling: false,
      clearIntent: true,
      clearQuote: true,
      clearErrors: true,
      clearProgress: true,
    );
    unawaited(refreshOrders());
    _scheduleQuote();
  }

  Future<void> refreshOrderbook() async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    if (state.isLoadingOrderbook) return;
    final generation = ++_bookGeneration;
    final walletGeneration = _walletGeneration;
    final pair = state.pair;
    final snapshot = state.orderbookUpdatedAt == null
        ? _warmup.recentOrderbook(walletId, pair)
        : null;
    state = state.copyWith(
      isLoadingOrderbook: true,
      orderbookAsks: snapshot?.book.asks,
      orderbookBids: snapshot?.book.bids,
      orderbookUpdatedAt: snapshot?.updatedAt,
    );
    try {
      final book = await _orchestrator.loadOrderbook(walletId, pair: pair);
      if (!_sameWallet(walletId, walletGeneration) ||
          generation != _bookGeneration ||
          pair != state.pair) {
        return;
      }
      state = state.copyWith(
        orderbookAsks: book.asks,
        orderbookBids: book.bids,
        isLoadingOrderbook: false,
        orderbookUpdatedAt: DateTime.now().toUtc(),
        clearOrderbookError: true,
      );
      final hadPrice = state.limitPriceText.isNotEmpty;
      _seedLimitPrice();
      if (!hadPrice && state.limitPriceText.isNotEmpty) _scheduleQuote();
    } catch (error) {
      if (!_sameWallet(walletId, walletGeneration) ||
          generation != _bookGeneration ||
          pair != state.pair) {
        return;
      }
      state = state.copyWith(
        isLoadingOrderbook: false,
        orderbookError: friendlySwapError(error),
      );
    }
  }

  Future<void> retryFundingBalances() async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    final retryKeychain = ref
        .read(swapKeychainAccessProvider)
        .allowRetry(walletId);
    await Future.wait([
      refreshFundingBalances(),
      if (retryKeychain && _lastBootstrapWalletId == walletId)
        _loadHistory(walletId)
      else if (retryKeychain)
        _bootstrapForWallet(walletId),
    ]);
  }

  Future<void> refreshFundingBalances({bool clearMessages = true}) async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    final generation = _walletGeneration;
    final startsBatch = !state.isLoadingFundingBalance;

    if (startsBatch || clearMessages) {
      state = state.copyWith(
        isLoadingFundingBalance: true,
        clearFundingMessages: clearMessages,
      );
    }
    await Future.wait([
      for (final asset in SwapAsset.values)
        if (startsBatch || !_fundingBalanceRequests.containsKey(asset))
          _refreshFundingBalance(walletId, generation, asset),
    ]);
    if (startsBatch && _sameWallet(walletId, generation)) {
      state = state.copyWith(isLoadingFundingBalance: false);
    }
  }

  Future<void> _refreshFundingBalance(
    String walletId,
    int generation,
    SwapAsset asset,
  ) async {
    final pending = _fundingBalanceRequests[asset];
    if (pending != null) return pending;
    final request = _readFundingBalance(walletId, generation, asset);
    _fundingBalanceRequests[asset] = request;
    try {
      await request;
    } finally {
      _fundingBalanceRequests.removeWhere(
        (coin, pending) => coin == asset && identical(pending, request),
      );
    }
  }

  Future<void> _readFundingBalance(
    String walletId,
    int generation,
    SwapAsset asset,
  ) async {
    final unavailable = state.unavailableFundingAssets;
    if (unavailable.contains(asset)) {
      // Once a replacement read starts, its outcome is pending. Leave the
      // balance empty until that read completes.
      state = state.copyWith(
        unavailableFundingAssets: Set.unmodifiable(
          unavailable.where((failed) => failed != asset),
        ),
      );
    }
    try {
      final (available: balance, :held) = await _orchestrator
          .fundingBalanceSnapshot(walletId, asset: asset);
      if (!_sameWallet(walletId, generation)) return;
      if (state.fundingBalance(asset) == balance &&
          (state.heldFundingBalances[asset] ?? Decimal.zero) == held &&
          !state.unavailableFundingAssets.contains(asset)) {
        return;
      }
      state = state.copyWith(
        heldFundingBalances: Map.unmodifiable({
          ...state.heldFundingBalances,
          asset: held,
        }),
        fundingLtcBalance: asset == SwapAsset.ltc ? balance : null,
        fundingArrrBalance: asset == SwapAsset.arrr ? balance : null,
        fundingVarrrBalance: asset == SwapAsset.varrr ? balance : null,
        unavailableFundingAssets: Set.unmodifiable(
          state.unavailableFundingAssets.where((other) => other != asset),
        ),
      );
    } catch (error) {
      if (!_sameWallet(walletId, generation)) return;
      state = state.copyWith(
        heldFundingBalances: Map.unmodifiable(
          Map.of(state.heldFundingBalances)..remove(asset),
        ),
        fundingBalanceError: error is SwapKeychainAccessDeclined
            ? friendlySwapError(error)
            : null,
        unavailableFundingAssets: Set.unmodifiable({
          ...state.unavailableFundingAssets,
          asset,
        }),
      );
    }
  }

  void useFundingLtcBalance() {
    final balance = state.pair.relAsset == SwapAsset.ltc
        ? state.fundingLtcBalance
        : state.fundingVarrrBalance;
    if (balance == null || balance <= Decimal.zero) return;
    state = state.copyWith(
      step: SwapUiStep.compose,
      side: SwapSide.buyArrr,
      fundingSource: SwapFundingSource.swapBalance,
      amountInputMode: SwapAmountInputMode.pay,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
    );
    unawaited(usePayBalancePortion(100));
  }

  Future<String> getFundingDepositAddress(SwapAsset asset) async {
    final walletId = ref.read(activeWalletProvider);
    final generation = _walletGeneration;
    if (walletId == null) {
      throw const SwapOrchestratorException('No wallet is currently unlocked.');
    }

    state = state.copyWith(
      isFundingActionPending: true,
      clearFundingMessages: true,
    );
    try {
      final address = await _orchestrator.getFundingDepositAddress(
        walletId,
        asset: asset,
      );
      if (!_sameWallet(walletId, generation)) {
        throw StateError(
          'Return to the original wallet to view its deposit address.',
        );
      }
      state = state.copyWith(isFundingActionPending: false);
      return address;
    } catch (error) {
      if (!_sameWallet(walletId, generation)) rethrow;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingBalanceError: friendlySwapError(error),
      );
      rethrow;
    }
  }

  Future<void> withdrawFundingAsset({
    required SwapAsset asset,
    required String address,
    required Decimal? amount,
    Decimal? maxBudget,
  }) async {
    final walletId = ref.read(activeWalletProvider);
    final generation = _walletGeneration;
    if (walletId == null || (amount != null && amount <= Decimal.zero)) return;

    state = state.copyWith(
      isFundingActionPending: true,
      clearFundingMessages: true,
    );
    try {
      await _orchestrator.withdrawFundingAsset(
        walletId: walletId,
        asset: asset,
        address: address,
        amount: amount,
        maxBudget: maxBudget,
      );
      if (!_sameWallet(walletId, generation)) return;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingActionMessage: amount == null
            ? 'Withdrawal broadcast. Delivery is awaiting blockchain confirmation.'
                  .tr
            : 'Sending ${formatSwapAmount(amount, fractionDigits: 8)} ${asset.ticker} from the swap funding wallet. It will appear after the network confirms it.',
      );
      await refreshFundingBalances(clearMessages: false);
    } on SwapFundsReserved {
      if (!_sameWallet(walletId, generation)) return;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingActionMessage: 'A pending order reserves this asset. Open the order and check recovery or review More actions.'
            .tr,
      );
    } catch (error) {
      if (!_sameWallet(walletId, generation)) return;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingBalanceError: friendlySwapError(error),
      );
    }
  }

  Future<void> withdrawFundingLtc(String address) async {
    final walletId = ref.read(activeWalletProvider);
    final generation = _walletGeneration;
    final pair = state.pair;
    final balance = pair.relAsset == SwapAsset.ltc
        ? state.fundingLtcBalance
        : state.fundingVarrrBalance;
    if (walletId == null || balance == null || balance <= Decimal.zero) return;

    state = state.copyWith(
      isFundingActionPending: true,
      clearFundingMessages: true,
    );
    try {
      await _orchestrator.withdrawAllFundingRel(
        walletId: walletId,
        address: address,
        pair: pair,
      );
      if (!_sameWallet(walletId, generation)) return;
      final ticker = pair.relTicker;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingActionMessage:
            'Refunding ${formatSwapAmount(balance, fractionDigits: 8)} $ticker to your address. It will appear after the network confirms it.',
      );
      await refreshFundingBalances(clearMessages: false);
    } catch (error) {
      if (!_sameWallet(walletId, generation)) return;
      state = state.copyWith(
        isFundingActionPending: false,
        fundingBalanceError: friendlySwapError(error),
      );
    }
  }

  /// Validates that a sell has a usable payout address. Returns true when
  /// OK; otherwise sets [SwapViewModelState.quoteError] and returns false.
  bool _validateSellAddressOrReport() {
    if (state.isBuy) return true;
    if (state.pair.relAsset == SwapAsset.ltc) {
      final check = checkLtcAddress(state.ltcPayoutAddress);
      if (!check.isValid) {
        state = state.copyWith(quoteError: check.error);
        return false;
      }
    } else if (state.ltcPayoutAddress.trim().isEmpty) {
      state = state.copyWith(
        quoteError: 'Enter a ${state.pair.relTicker} receiving address.',
      );
      return false;
    }
    return true;
  }

  /// Opens external funding without authorising a trade. Even an already
  /// funded balance must pass through a fresh review before execution.
  Future<void> prepareExternalFunding() async {
    if (_confirming ||
        state.isExecuting ||
        state.isQuoting ||
        state.fundingSource != SwapFundingSource.externalDeposit) {
      return;
    }
    final walletId = ref.read(activeWalletProvider);
    final quote = state.quote;
    if (walletId == null ||
        quote == null ||
        quote.walletId != walletId ||
        quote.pair != state.pair ||
        quote.side != state.side) {
      return;
    }
    if (!_validateSellAddressOrReport()) return;
    if (quote.isExpired(DateTime.now().toUtc())) {
      await _refreshQuote();
      return;
    }
    final generation = _walletGeneration;
    final quoteGeneration = _quoteGeneration;
    final destination = state.ltcPayoutAddress;
    final existing = state.activeIntent;
    bool current() =>
        _sameWallet(walletId, generation) &&
        quoteGeneration == _quoteGeneration &&
        state.quote?.id == quote.id &&
        state.fundingSource == SwapFundingSource.externalDeposit;
    _confirming = true;
    state = state.copyWith(isExecuting: true, clearErrors: true);
    try {
      final receiving = quote.side == SwapSide.buyArrr
          ? await ref.read(currentAddressProvider.future)
          : null;
      if (!current()) return;
      if (quote.side == SwapSide.buyArrr &&
          (receiving == null || receiving.isEmpty)) {
        throw StateError('The wallet receiving address is unavailable.');
      }
      if (existing != null && !existing.canReprepare) {
        throw StateError(
          'Resume the existing swap before preparing another funding request.',
        );
      }
      final intent = await _orchestrator.acceptQuote(
        quote: quote,
        destination: destination,
        receivingAddress: receiving,
        source: SwapFundingSource.externalDeposit.name,
        existing: existing,
      );
      if (!current()) return;
      // Polling can open a refreshed review, but never starts execution.
      _confirming = false;
      state = state.copyWith(
        isExecuting: false,
        arrReceivingAddress: receiving,
      );
      _showDepositIntent(intent);
    } on SwapQuoteChanged catch (changed) {
      if (current()) _showChangedQuote(changed.quote);
    } catch (error) {
      if (current()) _failWith(error);
    } finally {
      _confirming = false;
      if (_sameWallet(walletId, generation)) {
        state = state.copyWith(isExecuting: false);
      }
    }
  }

  Future<void> refreshReviewQuote(SwapQuote shown) async {
    if (_confirming ||
        state.step != SwapUiStep.review ||
        !identical(shown, state.quote) ||
        ref.read(activeWalletProvider) != shown.walletId ||
        state.isQuoting ||
        state.isExecuting) {
      return;
    }
    final snapshot = state;
    _invalidateQuote();
    final request = _quoteGeneration;
    final walletGeneration = _walletGeneration;
    bool current() =>
        _sameWallet(shown.walletId, walletGeneration) &&
        request == _quoteGeneration &&
        state.step == SwapUiStep.review &&
        identical(state.quote, shown);
    state = state.copyWith(isQuoting: true, clearReviewRefreshError: true);

    Future<({SwapQuote quote, Decimal? fundingFee})> fetch() async {
      final quote = await _orchestrator.refreshReviewQuote(
        shown,
        arrrPayoutAddress: snapshot.arrReceivingAddress,
        shouldContinue: current,
      );
      if (!current()) return (quote: quote, fundingFee: null);
      if (shown.plan.limitPriceRelPerArrr == null &&
          quote.plan.hasLimitRemainder) {
        final wider = quote.fullAmountLimitPercent;
        if (wider != null) {
          throw SwapQuoteUnavailableException(
            'Try {percent}% for the full amount. You may get a worse price.'
                .trArgs({'percent': wider.toStringAsFixed(1)}),
          );
        }
        throw const SwapOrchestratorException(
          'Not enough liquidity for this amount. Go back to adjust the swap.',
        );
      }
      if (shown.plan.hasCurrentFeeAssessment &&
          !quote.plan.hasCurrentFeeAssessment) {
        throw const SwapOrchestratorException(
          'Current fees are unavailable. Try refreshing the quote again.',
        );
      }
      final fundingFee = snapshot.fundingSource == SwapFundingSource.wallet
          ? (await _orchestrator.previewNativeFunding(quote)).networkFee
          : null;
      return (quote: quote, fundingFee: fundingFee);
    }

    try {
      final refreshed = await fetch().timeout(_quoteTimeout);
      if (!current()) return;
      final quote = refreshed.quote;
      if (quote.isExpired(DateTime.now().toUtc())) {
        throw TimeoutException('Quote expired');
      }
      final changes = _updatedTerms(
        shown,
        quote,
        snapshot.fundingNetworkFee,
        refreshed.fundingFee,
      );
      final required = quote.plan.feeAssessment?.requiredPayAmount;
      final underfunded =
          snapshot.fundingSource == SwapFundingSource.swapBalance &&
          (required == null ||
              (state.paySwapBalance ?? Decimal.zero) < required);
      state = state.copyWith(
        quote: quote,
        quoteExpiresAt: quote.expiresAt,
        receiveAmountText: formatSwapAmount(quote.plan.expectedReceiveAmount),
        minReceiveAmountText: formatSwapAmount(quote.minimumReceiveAmount),
        fundingNetworkFee: refreshed.fundingFee,
        isQuoting: false,
        updatedReviewFields: changes.isEmpty ? null : changes,
        reviewRefreshError: underfunded
            ? 'The updated total exceeds your swap balance. Go back to adjust the amount.'
                  .tr
            : null,
      );
    } catch (error) {
      if (!current()) return;
      _invalidateQuote();
      state = state.copyWith(
        isQuoting: false,
        reviewRefreshError: error is TimeoutException
            ? 'Quote timed out. Try again.'.tr
            : friendlySwapError(error),
      );
    }
  }

  Set<SwapReviewField> _updatedTerms(
    SwapQuote previous,
    SwapQuote current,
    Decimal? previousFundingFee,
    Decimal? currentFundingFee,
  ) {
    final before = previous.plan.feeAssessment;
    final after = current.plan.feeAssessment;
    final feesChanged =
        previousFundingFee != currentFundingFee ||
        before?.isMaker != after?.isMaker ||
        before?.totalServiceFee.amount != after?.totalServiceFee.amount ||
        SwapAsset.values.any(
          (asset) =>
              before?.networkFeeFor(asset) != after?.networkFeeFor(asset),
        );
    return {
      if (previous.plan.requestedPayAmount +
              (previousFundingFee ?? Decimal.zero) !=
          current.plan.requestedPayAmount + (currentFundingFee ?? Decimal.zero))
        SwapReviewField.pay,
      if (previous.plan.expectedReceiveAmount !=
          current.plan.expectedReceiveAmount)
        SwapReviewField.receive,
      if (previous.plan.effectiveMarketPriceRelPerArrr !=
          current.plan.effectiveMarketPriceRelPerArrr)
        SwapReviewField.rate,
      if (previous.minimumReceiveAmount != current.minimumReceiveAmount)
        SwapReviewField.minimum,
      if (feesChanged) SwapReviewField.fees,
    };
  }

  Future<void> confirmReviewedQuote(SwapQuote shown) async {
    if (!identical(state.quote, shown)) return;
    await confirmSwap();
  }

  Future<void> confirmSwap() async {
    if (_confirming ||
        state.step != SwapUiStep.review ||
        state.isExecuting ||
        state.reviewRefreshError != null) {
      return;
    }
    final walletId = ref.read(activeWalletProvider);
    final quote = state.quote;
    if (walletId == null ||
        quote == null ||
        quote.walletId != walletId ||
        quote.pair != state.pair ||
        quote.side != state.side ||
        state.isQuoting) {
      return;
    }
    if (!_validateSellAddressOrReport()) return;
    if (quote.isExpired(DateTime.now().toUtc())) {
      await refreshReviewQuote(quote);
      return;
    }
    _confirming = true;
    final generation = _walletGeneration;
    final source = state.fundingSource;
    final destination = state.ltcPayoutAddress;
    final receivingAddress = state.arrReceivingAddress;
    if (state.isBuy && (receivingAddress == null || receivingAddress.isEmpty)) {
      _confirming = false;
      state = state.copyWith(
        quoteError: 'Review the wallet receiving address before confirming.',
      );
      return;
    }
    final existing = state.activeIntent;
    state = state.copyWith(
      isExecuting: true,
      clearErrors: true,
      clearProgress: true,
    );
    _executionWalletId = walletId;
    _cancelRequested = false;
    SwapIntent? acceptedIntent;
    bool showResult() {
      final intent = acceptedIntent;
      return _sameWallet(walletId, generation) &&
          (intent == null
              ? state.step == SwapUiStep.review
              : _isShowingOrder(intent) ||
                    state.step == SwapUiStep.review &&
                        state.activeIntent?.id == intent.id);
    }

    // A confirmed order can still need a wallet signature after navigation.
    final execution = ref.keepAlive();
    try {
      final intent = await _orchestrator.acceptQuote(
        quote: quote,
        destination: destination,
        receivingAddress: receivingAddress,
        source: source.name,
        fundingFeeLimit: state.fundingNetworkFee,
        existing:
            existing != null &&
                existing.marketSwapUuid == null &&
                existing.limitOrderUuid == null &&
                existing.status != SwapIntentStatus.completed
            ? existing
            : null,
      );
      if (!_sameWallet(walletId, generation)) return;
      acceptedIntent = intent;
      state = state.copyWith(activeIntent: intent);
      if (source == SwapFundingSource.externalDeposit) {
        final balance = await _orchestrator.currentRelDepositBalance(
          walletId,
          pair: intent.pair,
        );
        if (!_sameWallet(walletId, generation)) return;
        if (balance < intent.requestedPayAmount ||
            !intent.plan.hasCurrentFeeAssessment) {
          _showDepositIntent(intent);
          return;
        }
      }
      await _runAcceptedIntent(intent, generation);
    } on SwapQuoteChanged catch (changed) {
      if (showResult()) _showChangedQuote(changed.quote);
    } catch (error) {
      if (showResult()) _failWith(error);
    } finally {
      _confirming = false;
      if (_sameWallet(walletId, generation)) {
        state = state.copyWith(isExecuting: false);
        if (acceptedIntent != null) _refreshOrdersAndBalances(walletId);
        if (state.step == SwapUiStep.compose) _scheduleQuote();
      }
      execution.close();
    }
  }

  void _showChangedQuote(SwapQuote quote) {
    _invalidateQuote();
    state = state.copyWith(
      step: SwapUiStep.review,
      isExecuting: false,
      quote: quote,
      quoteExpiresAt: quote.expiresAt,
      receiveAmountText: formatSwapAmount(quote.plan.expectedReceiveAmount),
      minReceiveAmountText: formatSwapAmount(quote.minimumReceiveAmount),
      quoteError: 'Funding or market conditions changed. Review the updated costs before continuing.',
    );
    unawaited(goToReview());
  }

  Future<void> _runAcceptedIntent(SwapIntent intent, int generation) async {
    state = state.copyWith(
      step: SwapUiStep.executing,
      isExecuting: true,
      activeIntent: intent,
      clearProgress: true,
    );
    void onProgress(SwapProgress progress) =>
        _onProgress(intent, generation, progress);
    if (intent.side == SwapSide.sellArrr) {
      await _orchestrator.executeSellFlow(
        intent: intent,
        arrrAmount: intent.plan.marketPayAmount,
        signPending: (pending) => _signForWallet(intent.walletId, pending),
        isCancelled: () => _cancelRequested,
        onProgress: onProgress,
      );
    } else if (!intent.plan.hasMarketFill) {
      await _orchestrator.executeBuyLimitFlow(
        intent: intent,
        requiredLtc: intent.requestedPayAmount,
        isCancelled: () => _cancelRequested,
        onProgress: onProgress,
      );
    } else {
      await _orchestrator.executeBuyFlow(
        intent: intent,
        requiredLtc: intent.requestedPayAmount,
        isCancelled: () => _cancelRequested,
        onProgress: onProgress,
      );
    }
    final saved = await _orchestrator.reload(intent);
    if (_sameWallet(intent.walletId, generation) && _isShowingOrder(saved)) {
      _presentIntent(saved);
    }
  }

  bool _isShowingOrder(SwapIntent intent) =>
      state.activeIntent?.id == intent.id &&
      switch (state.step) {
        SwapUiStep.executing || SwapUiStep.complete || SwapUiStep.error => true,
        _ => false,
      };

  void _presentIntent(
    SwapIntent intent, {
    bool recoveryStatusUnchanged = false,
  }) {
    if (_disposed || ref.read(activeWalletProvider) != intent.walletId) return;
    final complete = intent.status == SwapIntentStatus.completed;
    final cancelled = intent.status == SwapIntentStatus.cancelled;
    final maker = intent.status == SwapIntentStatus.limitOrderPlaced;
    final needsRecovery = {
      SwapIntentStatus.failed,
      SwapIntentStatus.recoveryRequired,
      SwapIntentStatus.refunded,
      SwapIntentStatus.refundPending,
    }.contains(intent.status);
    final prepared = intent.status == SwapIntentStatus.prepared;
    final baseMessage = switch (intent.status) {
      SwapIntentStatus.prepared =>
        intent.lastError ??
            (intent.side == SwapSide.buyArrr
                    ? 'Buy ARRR with {ticker}'
                    : 'Sell ARRR for {ticker}')
                .trArgs({'ticker': intent.pair.relTicker}),
      SwapIntentStatus.completed when intent.isRecoveryWithdrawal =>
        'Confirmed'.tr,
      SwapIntentStatus.cancelled when intent.settlementStopped =>
        'Received funds stay in your swap balance.'.tr,
      SwapIntentStatus.completed =>
        intent.plan.keepRelInSwapBalance
            ? 'Received funds stay in your swap balance.'.tr
            : 'Settlement and delivery confirmed.'.tr,
      SwapIntentStatus.cancelled =>
        intent.hasUnpreparedRecoveryWithdrawal
            ? 'This withdrawal was never sent. Start a new withdrawal from Manage swap funds.'
                  .tr
            : intent.marketSwapUuid != null && intent.childSwapUuids.isEmpty
            ? 'No swap started. Unused funds remain in your swap balance.'.tr
            : 'Swap cancelled.'.tr,
      SwapIntentStatus.limitOrderPlaced =>
        intent.childSwapUuids.isEmpty
            ? 'No fills recorded yet. Your limit order is on the order book.'.tr
            : 'Limit order open. Matched fills settle separately.'.tr,
      SwapIntentStatus.settling when intent.isRecoveryWithdrawal =>
        'Withdrawal broadcast. Delivery is awaiting blockchain confirmation.'
            .tr,
      _ =>
        intent.lastError ??
            (intent.isRecoveryWithdrawal
                ? 'Stashi could not confirm whether this withdrawal was sent.'
                      .tr
                : 'Delivery or matching is still being confirmed. This swap remains recoverable.'
                      .tr),
    };
    final fee = intent.manualServiceFee;
    final transfer = intent.journal['fee-settlement'];
    final feeConfirmed = transfer is Map && transfer['confirmed'] == true;
    final ticker = intent.side == SwapSide.buyArrr
        ? intent.pair.relTicker
        : SwapAsset.arrr.ticker;
    final message = fee == null
        ? baseMessage
        : [
            'Received funds stay in your swap balance.'.tr,
            '${'Stashi service fee'.tr} · ${formatSwapAmount(fee, fractionDigits: 8)} $ticker · ${feeConfirmed ? 'Confirmed'.tr : 'Pending'.tr}',
            if (needsRecovery &&
                baseMessage != 'Received funds stay in your swap balance.'.tr)
              baseMessage,
          ].join('\n');
    state = state.copyWith(
      activeIntent: intent,
      step: complete || cancelled
          ? SwapUiStep.complete
          : needsRecovery
          ? SwapUiStep.error
          : SwapUiStep.executing,
      clearProgress: prepared,
      progress: prepared
          ? null
          : complete
          ? SwapProgressStage.complete
          : maker
          ? SwapProgressStage.placingLimitRemainder
          : needsRecovery || cancelled
          ? SwapProgressStage.failed
          : intent.journal['fill-settlement'] != null
          ? SwapProgressStage.withdrawing
          : SwapProgressStage.matchingMarketOrder,
      progressMessage: recoveryStatusUnchanged && needsRecovery
          ? '$message\n\n${'Recovery check complete. The status is unchanged.'.tr}'
          : message,
      clearErrors: true,
    );
  }

  Future<void> confirmDepositAndExecute() async {
    // Deposits can take longer than a quote's lifetime. Funding is not consent
    // to any later price: show a fresh funded proposal before sending a trade.
    final intent = state.activeIntent;
    if (intent == null || _confirming) return;
    _stopDepositPolling();
    final generation = _walletGeneration;
    _confirming = true;
    try {
      final quote = await _orchestrator.refreshIntentQuote(intent);
      if (!_sameWallet(intent.walletId, generation) ||
          state.activeIntent?.id != intent.id) {
        return;
      }
      _showChangedQuote(quote);
    } catch (error) {
      if (_sameWallet(intent.walletId, generation) &&
          state.activeIntent?.id == intent.id) {
        _failWith(error);
      }
    } finally {
      _confirming = false;
    }
  }

  Future<void> checkDepositOrStartSwap() async {
    if (state.depositDetected) {
      await confirmDepositAndExecute();
      return;
    }
    await recheckDeposit();
  }

  void _failWith(Object error) {
    if (error is SwapQuoteChanged) {
      _showChangedQuote(error.quote);
      return;
    }
    state = state.copyWith(
      step: SwapUiStep.error,
      isExecuting: false,
      executionError: friendlySwapError(error),
      progress: SwapProgressStage.failed,
    );
    final walletId = ref.read(activeWalletProvider);
    if (walletId != null) _refreshOrdersAndBalances(walletId);
  }

  void _refreshOrdersAndBalances(String walletId) {
    unawaited(_loadHistory(walletId));
    unawaited(refreshFundingBalances(clearMessages: false));
  }

  Future<void> cancelSwap() async {
    _stopDepositPolling();
    final intent = state.activeIntent;
    final generation = _walletGeneration;
    _cancelRequested = true;
    if (intent != null) {
      try {
        await _orchestrator.cancelIntent(intent);
      } catch (error) {
        if (_sameWallet(intent.walletId, generation)) _failWith(error);
        return;
      }
      if (!_sameWallet(intent.walletId, generation)) return;
    }
    state = state.copyWith(
      step: SwapUiStep.compose,
      isExecuting: false,
      clearIntent: true,
      clearQuote: true,
    );
    final walletId = ref.read(activeWalletProvider);
    if (walletId != null) _refreshOrdersAndBalances(walletId);
  }

  Future<void> stopAutomaticSettlement(SwapIntent reviewed) async {
    if (!_isShowingOrder(reviewed) ||
        state.isCancelling ||
        state.isCheckingRecovery ||
        state.isRecoveringFunds ||
        ref.read(activeWalletProvider) != reviewed.walletId) {
      return;
    }
    final generation = _walletGeneration;
    state = state.copyWith(isCancelling: true);
    try {
      final updated = await _orchestrator.stopAutomaticSettlement(reviewed);
      if (!_sameWallet(reviewed.walletId, generation)) return;
      if (_isShowingOrder(reviewed)) _presentIntent(updated);
      _refreshOrdersAndBalances(reviewed.walletId);
    } catch (_) {
      if (_sameWallet(reviewed.walletId, generation) &&
          _isShowingOrder(reviewed)) {
        state = state.copyWith(
          executionError: 'Finish or cancel the existing order before withdrawing its reserved funds. Pending swaps and signed deliveries must be reconciled first.'
              .tr,
        );
      }
    } finally {
      if (_sameWallet(reviewed.walletId, generation)) {
        state = state.copyWith(isCancelling: false);
      }
    }
  }

  Future<void> cancelUnfilledOrders() async {
    final intent = state.activeIntent;
    if (intent == null || state.isCancelling) return;
    final generation = _walletGeneration;
    state = state.copyWith(isCancelling: true);
    try {
      final updated = await _orchestrator.cancelIntent(intent);
      if (!_sameWallet(intent.walletId, generation)) return;
      // Keep the saved operation visible while any dispatched swaps settle.
      // Cancellation removes only work that has not already matched.
      if (_isShowingOrder(intent)) _presentIntent(updated);
      _refreshOrdersAndBalances(intent.walletId);
    } catch (error) {
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        state = state.copyWith(progressMessage: friendlySwapError(error));
      }
    } finally {
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        state = state.copyWith(isCancelling: false);
      }
    }
  }

  /// Returns to compose after a failure, preserving the user's inputs so they
  /// can adjust and try again (rather than starting from scratch).
  void retryAfterError() {
    final walletId = ref.read(activeWalletProvider);
    if (walletId != null) {
      ref.read(swapKeychainAccessProvider).allowRetry(walletId);
    }
    final intent = state.activeIntent;
    if (intent != null) {
      resumeIntent(intent, checkRecovery: true);
      return;
    }
    _cancelRequested = false;
    state = state.copyWith(
      step: SwapUiStep.compose,
      isExecuting: false,
      clearIntent: true,
      clearQuote: true,
      clearErrors: true,
      clearProgress: true,
    );
    unawaited(_warmThenRefresh());
  }

  Future<void> _warmThenRefresh() async {
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;

    try {
      await _warmup.warm(walletId, pair: state.pair);
    } catch (error) {
      final message = friendlySwapError(error);
      state = state.copyWith(quoteError: message, fundingBalanceError: message);
      return;
    }

    _scheduleQuote();
    unawaited(refreshFundingBalances(clearMessages: false));
    if (_advanced) {
      unawaited(refreshOrderbook());
    }
  }

  void resetAfterComplete() {
    _stopDepositPolling();
    _limitPriceWasEdited = false;
    state = state.copyWith(
      step: SwapUiStep.compose,
      clearIntent: true,
      clearQuote: true,
      clearErrors: true,
      clearProgress: true,
      payAmountText: '',
      receiveAmountText: '',
      limitPriceText: '',
      fundingSource: SwapFundingSource.swapBalance,
      useSwapReceivingAddress: true,
      ltcPayoutAddress: _defaultPayoutAddresses[state.pair] ?? '',
      amountInputMode: SwapAmountInputMode.pay,
    );
    unawaited(_bootstrap());
  }

  void resumeIntent(SwapIntent intent, {bool checkRecovery = false}) {
    if (ref.read(activeWalletProvider) != intent.walletId) return;
    _stopDepositPolling();

    if (intent.status == SwapIntentStatus.waitingForDeposit) {
      if (intent.isDepositExpired(DateTime.now().toUtc())) {
        unawaited(_orchestrator.failIntent(intent, 'Deposit window expired.'));
        state = state.copyWith(
          incompleteIntents: [
            for (final entry in state.incompleteIntents)
              if (entry.id != intent.id) entry,
          ],
        );
        return;
      }
      _showDepositIntent(intent);
      return;
    }

    if ({
      SwapIntentStatus.marketSwapStarted,
      SwapIntentStatus.settling,
      SwapIntentStatus.refundPending,
      SwapIntentStatus.refunded,
      SwapIntentStatus.recoveryRequired,
      SwapIntentStatus.failed,
    }.contains(intent.status)) {
      unawaited(_continueStartedSwap(intent, checkRecovery: checkRecovery));
      return;
    }

    if (intent.status.isTerminal ||
        intent.status == SwapIntentStatus.limitOrderPlaced ||
        intent.status == SwapIntentStatus.prepared) {
      _invalidateQuote();
      _presentIntent(intent);
      unawaited(refreshOrders());
    }
  }

  void editPreparedIntent() {
    final intent = state.activeIntent;
    if (intent == null ||
        ref.read(activeWalletProvider) != intent.walletId ||
        state.isCancelling ||
        !state.canEditPreparedOrder) {
      return;
    }
    final price = intent.plan.limitPriceRelPerArrr;
    setPair(intent.pair);
    _invalidateQuote();
    _limitPriceWasEdited = price != null;
    state = state.copyWith(
      activeIntent: intent,
      advancedOrderType: price == null
          ? SwapAdvancedOrderType.market
          : SwapAdvancedOrderType.limit,
      limitPriceText: price?.toString() ?? '',
      clearLimitPriceError: true,
      isQuoting: false,
      side: intent.side,
      ltcPayoutAddress: intent.destinationLtcAddress ?? '',
      useSwapReceivingAddress: intent.plan.keepRelInSwapBalance,
      fundingSource: SwapFundingSource.values.firstWhere(
        (source) => source.name == intent.journal['source'],
        orElse: () => SwapFundingSource.swapBalance,
      ),
      step: SwapUiStep.compose,
      payAmountText: formatSwapAmount(intent.requestedPayAmount),
      receiveAmountText: formatSwapAmount(intent.expectedReceiveAmount),
      amountInputMode: SwapAmountInputMode.pay,
      clearErrors: true,
      clearQuote: true,
      clearProgress: true,
    );
    _scheduleQuote();
  }

  Future<void> _continueStartedSwap(
    SwapIntent intent, {
    required bool checkRecovery,
  }) async {
    if (checkRecovery &&
        (state.isCheckingRecovery || state.isRecoveringFunds)) {
      return;
    }
    final generation = _walletGeneration;
    _presentIntent(intent);
    if (checkRecovery) state = state.copyWith(isCheckingRecovery: true);
    try {
      final current = await _orchestrator.reconcile(
        intent,
        checkRecovery: checkRecovery,
        onProgress: (progress) => _onProgress(intent, generation, progress),
      );
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        _presentIntent(
          current,
          recoveryStatusUnchanged:
              checkRecovery &&
              current.status == intent.status &&
              current.lastError == intent.lastError,
        );
      }
    } catch (error) {
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        _failWith(error);
      }
    } finally {
      if (_sameWallet(intent.walletId, generation)) {
        if (checkRecovery && _isShowingOrder(intent)) {
          state = state.copyWith(isCheckingRecovery: false);
        }
        _refreshOrdersAndBalances(intent.walletId);
      }
    }
  }

  Future<void> recoverFill(SwapIntent intent, String fillUuid) async {
    if (state.isRecoveringFunds ||
        state.isCheckingRecovery ||
        !_isShowingOrder(intent) ||
        ref.read(activeWalletProvider) != intent.walletId) {
      return;
    }
    final generation = _walletGeneration;
    final execution = ref.keepAlive();
    state = state.copyWith(isRecoveringFunds: true, clearErrors: true);
    try {
      final current = await _orchestrator.recoverFill(
        intent,
        fillUuid,
        isAuthorized: () => _sameWallet(intent.walletId, generation),
      );
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        _presentIntent(current);
      }
    } catch (error) {
      if (_sameWallet(intent.walletId, generation) && _isShowingOrder(intent)) {
        state = state.copyWith(
          executionError: error is SwapRecoveryNotReady
              ? 'The refund is not available yet. Check recovery and try again later.'
                    .tr
              : 'Check recovery to verify the current status before trying again.'
                    .tr,
        );
      }
    } finally {
      if (_sameWallet(intent.walletId, generation)) {
        if (_isShowingOrder(intent)) {
          state = state.copyWith(isRecoveringFunds: false);
        }
        _refreshOrdersAndBalances(intent.walletId);
      }
      execution.close();
    }
  }

  Future<void> cancelIntent(SwapIntent intent) async {
    await _orchestrator.cancelIntent(intent);
    if (!_disposed && ref.read(activeWalletProvider) == intent.walletId) {
      _refreshOrdersAndBalances(intent.walletId);
    }
  }

  Future<void> expireActiveDeposit() async {
    final intent = state.activeIntent;
    if (intent == null ||
        intent.status != SwapIntentStatus.waitingForDeposit ||
        !intent.isDepositExpired(DateTime.now().toUtc())) {
      return;
    }
    _stopDepositPolling();

    await _orchestrator.failIntent(
      intent,
      'Deposit window expired before ${intent.pair.relTicker} was detected.',
    );
    state = state.copyWith(
      step: SwapUiStep.error,
      isExecuting: false,
      progress: SwapProgressStage.failed,
      executionError: 'Deposit window expired. Start a fresh quote before sending more {ticker}. If you already sent funds, check the funding balance once it confirms.'
          .trArgs({'ticker': intent.pair.relTicker}),
      clearIntent: true,
      clearQuote: true,
    );
  }

  void _showDepositIntent(SwapIntent intent) {
    state = state.copyWith(
      activeIntent: intent,
      pair: intent.pair,
      side: intent.side,
      fundingSource: SwapFundingSource.externalDeposit,
      step: SwapUiStep.deposit,
      payAmountText: formatSwapAmount(intent.requestedPayAmount),
      receiveAmountText: formatSwapAmount(intent.expectedReceiveAmount),
      amountInputMode: SwapAmountInputMode.pay,
      progressMessage: 'Checking for your {ticker} deposit...'.trArgs({
        'ticker': intent.pair.relTicker,
      }),
      depositDetected: false,
      clearErrors: true,
    );
    _startDepositPolling();
  }

  void _startDepositPolling() {
    _depositPollTimer?.cancel();
    final intent = state.activeIntent;
    if (intent == null) return;
    unawaited(_pollDeposit(intent, autoAdvance: true));
    _depositPollTimer = Timer.periodic(_depositPollInterval, (_) {
      final current = state.activeIntent;
      if (current == null || state.step != SwapUiStep.deposit) {
        _stopDepositPolling();
        return;
      }
      unawaited(_pollDeposit(current, autoAdvance: true));
    });
  }

  void _stopDepositPolling() {
    _depositPollTimer?.cancel();
    _depositPollTimer = null;
  }

  /// Manual "Check now" action from the deposit screen.
  Future<void> recheckDeposit() async {
    final intent = state.activeIntent;
    if (intent == null || state.step != SwapUiStep.deposit) return;
    await _pollDeposit(intent, autoAdvance: true);
  }

  Future<void> _pollDeposit(
    SwapIntent intent, {
    bool autoAdvance = false,
  }) async {
    if (state.isExecuting) return;
    try {
      final balance = await _orchestrator.currentRelDepositBalance(
        intent.walletId,
        pair: intent.pair,
      );
      if (state.activeIntent?.id != intent.id ||
          state.step != SwapUiStep.deposit) {
        return;
      }

      final requiredAmount = Decimal.parse(
        intent.journal['fundingRequired']?.toString() ??
            intent.requestedPayAmount.toString(),
      );
      final detected = balance >= requiredAmount;
      final message = detected
          ? 'Deposit detected. Review the current quote and final costs.'.tr
          : balance > Decimal.zero
          ? 'Detected {detected} {ticker} so far. Waiting for {remaining} {ticker} more...'
                .trArgs({
                  'detected': formatSwapAmount(balance, fractionDigits: 8),
                  'remaining': formatSwapAmount(
                    requiredAmount - balance,
                    fractionDigits: 8,
                  ),
                  'ticker': intent.pair.relTicker,
                })
          : 'No confirmed {ticker} detected yet. Once funded, review the current quote before trading.'
                .trArgs({'ticker': intent.pair.relTicker});

      state = state.copyWith(
        progressMessage: message,
        depositDetected: detected,
      );

      if (detected && autoAdvance && !state.isExecuting) {
        _stopDepositPolling();
        await confirmDepositAndExecute();
      }
    } catch (_) {
      if (state.activeIntent?.id == intent.id &&
          state.step == SwapUiStep.deposit) {
        state = state.copyWith(
          progressMessage: "Couldn't check the {ticker} funding balance right now. Retrying shortly..."
              .trArgs({'ticker': intent.pair.relTicker}),
        );
      }
    }
  }

  /// Fills the pay field with the wallet's spendable ARRR (sell side only).
  void useMaxSellAmount() {
    unawaited(usePayBalancePortion(100));
  }

  /// A percentage selects an all-in budget including service and network fees.
  Future<void> usePayBalancePortion(int percent) async {
    final replacesUnaffordableAmount = state.swapBalanceShortfall != null;
    if (percent <= 0 ||
        percent > 100 ||
        state.step != SwapUiStep.compose ||
        state.isExecuting ||
        _confirming ||
        (state.isQuoting &&
            state.pendingQuickAmount == null &&
            !replacesUnaffordableAmount) ||
        state.fundingSource == SwapFundingSource.externalDeposit) {
      return;
    }
    final walletId = ref.read(activeWalletProvider);
    if (walletId == null) return;
    _seedLimitPrice();
    final limit = _limit;
    if (limit && !_hasPositiveLimitPrice()) {
      state = state.copyWith(
        clearErrors: true,
        limitPriceError: 'Enter a limit price first.'.tr,
      );
      return;
    }

    final snapshot = state;
    // The two engines may see the same Sapling notes. Keep one funding source.
    final nativeBalance = snapshot.fundingSource == SwapFundingSource.wallet
        ? ref.read(balanceStreamProvider).asData?.value?.spendable
        : null;
    final available = snapshot.fundingSource == SwapFundingSource.wallet
        ? arrrFromZatoshis(nativeBalance ?? BigInt.zero)
        : snapshot.paySwapBalance ?? Decimal.zero;
    final budget = _balancePortionBudget(available, percent, snapshot.payAsset);
    if (budget <= Decimal.zero) return;

    final orchestrator = _orchestrator;
    // Native funding previews build wallet-specific transactions. Only warm
    // the read-only KDF quotes used by the simple Swap balance flow.
    final useQuickQuotes =
        !_advanced &&
        snapshot.fundingSource == SwapFundingSource.swapBalance &&
        const {25, 50, 75, 100}.contains(percent);
    _invalidateQuote(keepQuickAmounts: useQuickQuotes);
    final generation = _quoteGeneration;
    final walletGeneration = _walletGeneration;
    final batch = useQuickQuotes
        ? _quickQuotesFor(walletId, orchestrator, snapshot, available)
        : null;
    final cached = batch?.ready(percent);
    bool current() =>
        _sameWallet(walletId, walletGeneration) &&
        generation == _quoteGeneration &&
        state.step == SwapUiStep.compose;
    state = state.copyWith(
      isQuoting: true,
      pendingQuickAmount:
          (!_advanced || replacesUnaffordableAmount) && cached == null
          ? _quickAmountPreview(percent, budget, batch)
          : null,
      receiveAmountText: !_advanced || replacesUnaffordableAmount ? '' : null,
      clearQuote: true,
      clearErrors: true,
      clearCapNotice: true,
    );
    if (cached == null) {
      _startQuoteDeadline(generation);
      if (batch != null) unawaited(_loadQuickAmountMarket(batch));
    }
    try {
      _BalancePortionQuote result;
      try {
        result =
            cached ??
            (batch == null
                ? await _solveBalancePortion(
                    walletId,
                    orchestrator,
                    snapshot,
                    limit,
                    budget,
                    current,
                  )
                : await _quoteQuickAmount(batch, percent, snapshot));
      } on _SupersededQuickAmount {
        if (batch == null || !current()) return;
        // This tap joined work that was stopping for an earlier selection.
        result = await _quoteQuickAmount(batch, percent, snapshot);
      }
      if (!current()) return;
      if (batch != null) {
        _requireCurrentPortion(() => _quickQuotesAreCurrent(batch));
      }
      if (snapshot.fundingSource == SwapFundingSource.swapBalance &&
          state.paySwapBalance != available) {
        throw SwapQuoteUnavailableException(
          'Swap conditions changed. Select an amount again.'.tr,
        );
      }
      final quote = result.quote;
      if (quote.isExpired(DateTime.now().toUtc())) {
        state = state.copyWith(
          isQuoting: false,
          quoteError: 'The quote expired. Select an amount again.'.tr,
        );
        return;
      }
      if (result.cappedByLiquidity) {
        state = state.copyWith(
          isQuoting: false,
          amountInputMode: SwapAmountInputMode.pay,
          payAmountText: formatSwapAmount(budget),
          receiveAmountText: '',
          clearQuote: true,
          capNotice: (
            payAmount: quote.plan.marketPayAmount,
            fullAmountLimitPercent: result.fullAmountLimitPercent,
            balancePercent: percent,
          ),
        );
        return;
      }
      state = state.copyWith(
        isQuoting: false,
        amountInputMode: SwapAmountInputMode.pay,
        payAmountText: formatSwapAmount(
          quote.plan.feeAssessment!.executedPayAmount,
        ),
        receiveAmountText: formatSwapAmount(quote.plan.expectedReceiveAmount),
        quote: quote,
        appliedMaxBalance:
            percent == 100 &&
                !limit &&
                snapshot.fundingSource == SwapFundingSource.swapBalance
            ? available
            : null,
        quoteExpiresAt: quote.expiresAt,
        minReceiveAmountText: formatSwapAmount(quote.minimumReceiveAmount),
        fundingNetworkFee: result.fundingFee,
        clearCapNotice: true,
      );
      if (batch != null) unawaited(_warmQuickAmounts(batch, percent, snapshot));
    } catch (error) {
      if (current()) {
        state = state.copyWith(
          isQuoting: false,
          quoteError: batch != null && !_quickQuotesAreCurrent(batch)
              ? 'Swap conditions changed. Select an amount again.'.tr
              : friendlySwapError(error),
        );
      }
    } finally {
      _finishQuoteDeadline(generation);
    }
  }

  Decimal _balancePortionBudget(
    Decimal balance,
    int percent,
    SwapAsset asset,
  ) => (balance * Decimal.fromInt(percent) / Decimal.fromInt(100))
      .toDecimal(scaleOnInfinitePrecision: asset.decimals)
      .floor(scale: asset.decimals);

  _QuickAmountContext _quickAmountContext(
    String walletId,
    SwapOrchestrator orchestrator,
    SwapViewModelState snapshot,
    Decimal balance,
  ) => (
    walletId: walletId,
    orchestrator: orchestrator,
    pair: snapshot.pair,
    side: snapshot.side,
    balance: balance,
    slippage: snapshot.slippagePercent,
    keepReceivedBalance: snapshot.useSwapReceivingAddress,
    destination: snapshot.isBuy || snapshot.useSwapReceivingAddress
        ? ''
        : snapshot.ltcPayoutAddress,
  );

  _QuickAmountQuotes _quickQuotesFor(
    String walletId,
    SwapOrchestrator orchestrator,
    SwapViewModelState snapshot,
    Decimal balance,
  ) {
    final context = _quickAmountContext(
      walletId,
      orchestrator,
      snapshot,
      balance,
    );
    final current = _quickAmountQuotes;
    if (current != null &&
        current.context == context &&
        current.age.elapsed < const Duration(minutes: 1)) {
      return current;
    }
    return _quickAmountQuotes = _QuickAmountQuotes(context)
      ..market = _warmup.recentOrderbook(walletId, snapshot.pair);
  }

  bool _quickQuotesAreCurrent(_QuickAmountQuotes batch) =>
      !_disposed &&
      identical(_quickAmountQuotes, batch) &&
      state.step == SwapUiStep.compose &&
      state.fundingSource == SwapFundingSource.swapBalance &&
      ref.read(activeWalletProvider) == batch.context.walletId &&
      _quickAmountContext(
            batch.context.walletId,
            _orchestrator,
            state,
            state.paySwapBalance ?? Decimal.zero,
          ) ==
          batch.context;

  KdfOrderbook? _recentQuickAmountBook(_QuickAmountQuotes? batch) {
    final market = batch?.market;
    if (market == null) return null;
    final age = DateTime.now().toUtc().difference(market.updatedAt);
    return age.isNegative || age >= const Duration(seconds: 15)
        ? null
        : market.book;
  }

  SwapQuickAmountPreview _quickAmountPreview(
    int percent,
    Decimal budget,
    _QuickAmountQuotes? batch,
  ) {
    final book = _recentQuickAmountBook(batch);
    Decimal? grossReceive;
    if (book != null && batch != null) {
      final context = batch.context;
      final planner = ref.read(swapQuoteEngineProvider);
      final slippage = Decimal.parse(
        (context.slippage / 100).toStringAsFixed(4),
      );
      // This preview is deliberately before fees. It never becomes a quote.
      try {
        final buy = context.side == SwapSide.buyArrr;
        final plan = buy
            ? planner.planBuyArrr(
                relAmount: budget,
                asks: book.asks,
                pair: context.pair,
                slippageCap: slippage,
              )
            : planner.planSellArrr(
                arrrAmount: budget,
                bids: book.bids,
                pair: context.pair,
                slippageCap: slippage,
              );
        if (plan.hasMarketFill && !plan.hasLimitRemainder) {
          grossReceive = buy ? plan.marketArrrAmount : plan.marketRelAmount;
        }
      } on SwapQuoteUnavailableException {
        // An unavailable indicative estimate leaves the live quote in charge.
      }
    }
    return (percent: percent, budget: budget, grossReceive: grossReceive);
  }

  Future<void> _loadQuickAmountMarket(_QuickAmountQuotes batch) async {
    if (batch.requestedBook || _recentQuickAmountBook(batch) != null) return;
    batch.requestedBook = true;
    try {
      final context = batch.context;
      final book = await context.orchestrator.loadOrderbook(
        context.walletId,
        pair: context.pair,
      );
      if (!_quickQuotesAreCurrent(batch)) return;
      batch.market = (
        book: KdfOrderbook(asks: book.asks, bids: book.bids),
        updatedAt: DateTime.now().toUtc(),
      );
      final pending = state.pendingQuickAmount;
      if (pending != null) {
        state = state.copyWith(
          pendingQuickAmount: _quickAmountPreview(
            pending.percent,
            pending.budget,
            batch,
          ),
        );
      }
    } catch (_) {
      // A display-only market read cannot prevent a fee-checked quote.
    }
  }

  Future<_BalancePortionQuote> _quoteQuickAmount(
    _QuickAmountQuotes batch,
    int percent,
    SwapViewModelState snapshot,
  ) => batch.obtain(percent, () async {
    final context = batch.context;
    var superseded = false;
    bool current() {
      if (!_quickQuotesAreCurrent(batch)) return false;
      if (state.isQuoting && state.pendingQuickAmount?.percent != percent) {
        superseded = true;
      }
      return !superseded;
    }

    try {
      return await _solveBalancePortion(
        context.walletId,
        context.orchestrator,
        snapshot,
        false,
        _balancePortionBudget(context.balance, percent, snapshot.payAsset),
        current,
      );
    } catch (_) {
      if (superseded) throw const _SupersededQuickAmount();
      rethrow;
    }
  });

  Future<void> _warmQuickAmounts(
    _QuickAmountQuotes batch,
    int selected,
    SwapViewModelState snapshot,
  ) async {
    batch.warmed.add(selected);
    if (batch.isWarming) return;
    batch.isWarming = true;
    try {
      final remaining = [25, 50, 75, 100]
        ..sort((a, b) => (a - selected).abs().compareTo((b - selected).abs()));
      for (final percent in remaining) {
        if (!_quickQuotesAreCurrent(batch) ||
            state.isQuoting ||
            batch.age.elapsed >= const Duration(minutes: 1)) {
          break;
        }
        if (!batch.warmed.add(percent)) continue;
        try {
          await _quoteQuickAmount(batch, percent, snapshot);
        } catch (_) {
          // An unavailable preview never changes the current selection.
          // A tap can retry the size against the live market.
        }
      }
    } finally {
      batch.isWarming = false;
    }
  }

  Future<_BalancePortionQuote> _solveBalancePortion(
    String walletId,
    SwapOrchestrator orchestrator,
    SwapViewModelState snapshot,
    bool limit,
    Decimal budget,
    bool Function() current,
  ) async {
    final pay = snapshot.payAsset;
    final cap = Decimal.parse(
      (snapshot.slippagePercent / 100).toStringAsFixed(4),
    );
    // Start at the requested budget so a lower guess cannot miss the maker's
    // minimum. Every candidate that changes the principal needs its own fees.
    var principal = budget;
    var marketCeiling = budget;
    Decimal? fullAmountLimitPercent;
    ({SwapQuote quote, Decimal fundingFee, Decimal total})? approved;
    var checkingBoundary = false;
    // Allow for an initial depth check, five fee estimates, and one final
    // quote if the fee changes at a maker boundary.
    for (var attempt = 0; attempt < 7; attempt++) {
      _requireCurrentPortion(current);
      final quote = limit
          ? await orchestrator.quoteLimit(
              walletId: walletId,
              side: snapshot.side,
              pair: snapshot.pair,
              amount: principal,
              price: _parseDecimal(snapshot.limitPriceText),
              keepRelInSwapBalance:
                  !snapshot.isBuy && snapshot.useSwapReceivingAddress,
              shouldContinue: current,
            )
          : snapshot.isBuy
          ? await orchestrator.quoteBuy(
              walletId: walletId,
              pair: snapshot.pair,
              ltcAmount: principal,
              slippageCap: cap,
              shouldContinue: current,
            )
          : await orchestrator.quoteSell(
              walletId: walletId,
              pair: snapshot.pair,
              arrrAmount: principal,
              keepRelInSwapBalance: snapshot.useSwapReceivingAddress,
              slippageCap: cap,
              shouldContinue: current,
            );
      _requireCurrentPortion(current);
      if (!limit && quote.plan.hasLimitRemainder) {
        if (checkingBoundary) break;
        final fillable = quote.plan.marketPayAmount.floor(scale: pay.decimals);
        if (fillable <= Decimal.zero || fillable >= principal) {
          throw const SwapOrchestratorException(
            'No matching liquidity is available.',
          );
        }
        // A market order must not carry a remainder into review.
        marketCeiling = fillable;
        fullAmountLimitPercent = quote.fullAmountLimitPercent;
        principal = fillable;
        approved = null;
        continue;
      }
      final required = await orchestrator.fundingRequirement(quote);
      _requireCurrentPortion(current);
      final fundingFee = snapshot.fundingSource == SwapFundingSource.wallet
          ? (await orchestrator.previewNativeFunding(quote)).networkFee
          : Decimal.zero;
      _requireCurrentPortion(current);
      final total = required + fundingFee;
      final affordable = (principal + budget - total).floor(
        scale: pay.decimals,
      );
      final next = affordable < marketCeiling ? affordable : marketCeiling;
      if (next <= Decimal.zero) {
        throw StateError('This balance does not cover the blockchain costs.');
      }
      if (quote.plan.hasCurrentFeeAssessment &&
          total <= budget &&
          (approved == null ||
              quote.plan.plannedPayAmount >
                  approved.quote.plan.plannedPayAmount)) {
        approved = (quote: quote, fundingFee: fundingFee, total: total);
      }
      if (checkingBoundary || next == principal) break;
      // The higher fee can send the next estimate back to a payment we
      // already know fits. Try the last amount before the extra fill, using
      // the same quote and funding checks as every other candidate.
      if (!limit &&
          total > budget &&
          approved != null &&
          next <= approved.quote.plan.marketPayAmount &&
          quote.plan.fills.length > approved.quote.plan.fills.length) {
        final book = await orchestrator.loadOrderbook(
          walletId,
          pair: snapshot.pair,
        );
        _requireCurrentPortion(current);
        final boundary = ref
            .read(swapQuoteEngineProvider)
            .marketCapacityForMakers(
              quote.plan,
              approved.quote.plan.fills,
              snapshot.isBuy ? book.asks : book.bids,
            );
        if (boundary <= approved.quote.plan.marketPayAmount ||
            boundary >= principal) {
          break;
        }
        checkingBoundary = true;
        principal = boundary;
        continue;
      }
      principal = next;
    }
    if (approved == null) {
      throw StateError(
        'A fee-aware maximum is unavailable. Enter a smaller amount and review its costs.',
      );
    }
    return (
      quote: approved.quote,
      fundingFee: approved.fundingFee,
      // Only unused budget may be rounded away. Never permit an overspend.
      cappedByLiquidity:
          marketCeiling < budget &&
          approved.quote.plan.marketPayAmount == marketCeiling &&
          budget - approved.total > Decimal.one.shift(-pay.decimals),
      fullAmountLimitPercent: fullAmountLimitPercent,
    );
  }

  void _requireCurrentPortion(bool Function() current) {
    if (!current()) {
      throw const SwapOrchestratorException('The quote was cancelled.');
    }
  }

  void _scheduleQuote() {
    _quoteDebounce?.cancel();
    if (state.step != SwapUiStep.compose) return;
    _quoteDebounce = Timer(const Duration(milliseconds: 450), () {
      unawaited(_refreshQuote());
    });
  }

  Future<void> retryQuote() async {
    if (state.step == SwapUiStep.compose &&
        !state.isQuoting &&
        !state.isExecuting &&
        !_confirming) {
      final walletId = ref.read(activeWalletProvider);
      if (walletId != null &&
          ref.read(swapKeychainAccessProvider).allowRetry(walletId)) {
        unawaited(_bootstrapForWallet(walletId));
      }
      await _refreshQuote();
    }
  }

  Future<void> _refreshQuote() async {
    _invalidateQuote();
    final request = _quoteGeneration;
    final walletGeneration = _walletGeneration;
    final walletId = ref.read(activeWalletProvider);
    final snapshot = state;
    final limit = _limit;
    final text = snapshot.amountInputMode == SwapAmountInputMode.pay
        ? snapshot.payAmountText.trim()
        : snapshot.receiveAmountText.trim();
    if (walletId == null || text.isEmpty) {
      state = state.copyWith(clearQuote: true, isQuoting: false);
      return;
    }
    bool current() =>
        _sameWallet(walletId, walletGeneration) &&
        request == _quoteGeneration &&
        state.pair == snapshot.pair &&
        state.side == snapshot.side &&
        state.fundingSource == snapshot.fundingSource;
    try {
      final amount = _parseDecimal(text);
      if (amount <= Decimal.zero) {
        throw const FormatException('Enter a positive amount.');
      }
      state = state.copyWith(isQuoting: true, clearErrors: true);
      _startQuoteDeadline(request);
      final cap = Decimal.parse(
        (snapshot.slippagePercent / 100).toStringAsFixed(4),
      );
      Future<SwapQuote> quotePay(Decimal principal) => snapshot.isBuy
          ? _orchestrator.quoteBuy(
              walletId: walletId,
              ltcAmount: principal,
              slippageCap: cap,
              pair: snapshot.pair,
              shouldContinue: current,
            )
          : _orchestrator.quoteSell(
              walletId: walletId,
              arrrAmount: principal,
              keepRelInSwapBalance: snapshot.useSwapReceivingAddress,
              slippageCap: cap,
              shouldContinue: current,
              pair: snapshot.pair,
            );
      late SwapQuote quote;
      if (limit) {
        if (!_hasPositiveLimitPrice()) {
          state = state.copyWith(
            isQuoting: false,
            limitPriceError: 'Enter a limit price first.'.tr,
          );
          return;
        }
        quote = await _orchestrator.quoteLimit(
          walletId: walletId,
          side: snapshot.side,
          pair: snapshot.pair,
          amount: amount,
          price: _parseDecimal(snapshot.limitPriceText),
          keepRelInSwapBalance:
              !snapshot.isBuy && snapshot.useSwapReceivingAddress,
          shouldContinue: current,
        );
      } else if (snapshot.amountInputMode == SwapAmountInputMode.pay) {
        quote = await quotePay(amount);
      } else {
        final book = await _orchestrator.loadOrderbook(
          walletId,
          pair: snapshot.pair,
        );
        if (!current()) return;
        final levels = (snapshot.isBuy ? book.asks : book.bids).toList()
          ..sort(
            (a, b) => snapshot.isBuy
                ? a.priceRelPerArrr.compareTo(b.priceRelPerArrr)
                : b.priceRelPerArrr.compareTo(a.priceRelPerArrr),
          );
        if (levels.isEmpty) {
          throw const SwapOrchestratorException(
            'No matching liquidity is available.',
          );
        }
        var remaining = amount;
        var principal = Decimal.zero;
        for (final level in levels) {
          if (remaining <= Decimal.zero) break;
          final available = snapshot.isBuy ? level.arrrAmount : level.relAmount;
          final take = remaining < available ? remaining : available;
          principal += snapshot.isBuy
              ? take * level.priceRelPerArrr
              : (take / level.priceRelPerArrr).toDecimal(
                  scaleOnInfinitePrecision: 8,
                );
          remaining -= take;
        }
        if (remaining > Decimal.parse('0.00000001')) {
          throw const SwapOrchestratorException(
            'Not enough liquidity for this receive amount. Try a smaller amount or a limit order.',
          );
        }
        quote = await quotePay(
          principal.ceil(scale: snapshot.payAsset.decimals),
        );
        // Account for the receiving-chain reserve without subtracting the
        // taker service fee from the wrong asset.
        for (
          var attempt = 0;
          attempt < 3 &&
              quote.plan.feeAssessment != null &&
              quote.plan.expectedReceiveAmount > Decimal.zero &&
              quote.plan.expectedReceiveAmount < amount &&
              !quote.plan.hasLimitRemainder;
          attempt++
        ) {
          final ratio = (amount / quote.plan.expectedReceiveAmount).toDecimal(
            scaleOnInfinitePrecision: 16,
          );
          principal = (principal * ratio).ceil(
            scale: snapshot.payAsset.decimals,
          );
          quote = await quotePay(principal);
        }
        // A moving book can exhaust the estimates without reaching the
        // requested credit. Never replace that input with a smaller quote.
        if (!quote.plan.hasLimitRemainder &&
            quote.plan.expectedReceiveAmount < amount) {
          throw SwapQuoteUnavailableException(
            'Swap conditions changed. Select an amount again.'.tr,
          );
        }
      }
      if (!current()) return;
      if (!limit && quote.plan.hasLimitRemainder) {
        final available = quote.plan.marketPayAmount;
        // Keep the requested side. The previous estimate no longer describes
        // a trade we can quote at this price.
        final payRequested =
            snapshot.amountInputMode == SwapAmountInputMode.pay;
        state = state.copyWith(
          payAmountText: payRequested ? snapshot.payAmountText : '',
          receiveAmountText: payRequested ? '' : snapshot.receiveAmountText,
          clearQuote: true,
          isQuoting: false,
          capNotice: (
            payAmount: available,
            fullAmountLimitPercent: quote.fullAmountLimitPercent,
            balancePercent: null,
          ),
        );
        return;
      }
      state = state.copyWith(
        quote: quote,
        isQuoting: false,
        quoteExpiresAt: quote.expiresAt,
        minReceiveAmountText: formatSwapAmount(quote.minimumReceiveAmount),
        payAmountText: snapshot.amountInputMode == SwapAmountInputMode.receive
            ? formatSwapAmount(quote.plan.marketPayAmount)
            : snapshot.payAmountText,
        receiveAmountText: formatSwapAmount(quote.plan.expectedReceiveAmount),
        clearCapNotice: true,
      );
    } catch (error) {
      if (!current()) return;
      state = state.copyWith(
        isQuoting: false,
        payAmountText: snapshot.amountInputMode == SwapAmountInputMode.receive
            ? ''
            : null,
        receiveAmountText: snapshot.amountInputMode == SwapAmountInputMode.pay
            ? ''
            : null,
        quoteError: friendlySwapError(error),
        clearQuote: true,
      );
    } finally {
      _finishQuoteDeadline(request);
    }
  }

  /// Whether the current limit inputs are complete enough to place an order.
  bool get hasValidLimitInputs {
    if (!_limit) return false;
    try {
      final amount = _parseDecimal(state.payAmountText);
      final price = _parseDecimal(state.limitPriceText);
      return amount > Decimal.zero && price > Decimal.zero;
    } catch (_) {
      return false;
    }
  }

  bool _hasPositiveLimitPrice() {
    final price = Decimal.tryParse(state.limitPriceText.trim());
    return price != null && price > Decimal.zero;
  }

  Decimal _parseDecimal(String value) => Decimal.parse(value.trim());

  Future<SignedTx> _signForWallet(String walletId, PendingTx pending) async {
    if (_disposed ||
        ref.read(activeWalletProvider) != walletId ||
        _executionWalletId != walletId) {
      throw const SwapOrchestratorException(
        'Return to the original wallet before approving its funding transaction.',
      );
    }
    return FfiBridge.signTx(walletId, pending);
  }

  void _onProgress(SwapIntent intent, int generation, SwapProgress progress) {
    if (!_sameWallet(intent.walletId, generation) ||
        !_isShowingOrder(intent) ||
        state.step != SwapUiStep.executing ||
        progress.intentId != intent.id) {
      return;
    }
    state = state.copyWith(
      progress: progress.stage,
      progressMessage: progress.message,
    );
  }
}

final swapViewModelProvider =
    NotifierProvider.autoDispose<SwapViewModel, SwapViewModelState>(
      SwapViewModel.new,
    );

final swapUsesAdvancedUiProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(swapViewModelProvider.select((state) => state.isAdvanced)),
);

final swapWalletBalanceProvider = Provider<String?>((ref) {
  final balance = ref.watch(balanceStreamProvider).asData?.value;
  if (balance == null) return null;
  return formatSwapAmount(
    arrrFromZatoshis(balance.spendable),
    fractionDigits: 4,
  );
});
