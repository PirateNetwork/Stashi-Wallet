import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/providers/wallet_providers.dart';
import '../../core/swaps/kdf_arrr_activation_progress.dart';
import '../../core/swaps/ltc_address.dart';
import '../../core/swaps/swap_amount_utils.dart';
import '../../core/swaps/swap_execution_journal.dart';
import '../../core/swaps/swap_models.dart';
import '../../core/swaps/swap_order_progress.dart';
import '../../core/swaps/swap_candle_providers.dart';
import '../../core/swaps/swap_providers.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_icon.dart';
import '../../ui/molecules/connection_status_indicator.dart';
import '../../ui/molecules/watch_only_banner.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/organisms/primary_action_dock.dart';
import 'swap_order_pause.dart';
import 'swap_viewmodel.dart';
import 'widgets/swap_advanced_panel.dart';
import 'widgets/swap_asset_icon.dart';
import 'widgets/swap_dropdown.dart';
import 'widgets/swap_compose_card.dart';
import 'widgets/swap_deposit_panel.dart';
import 'widgets/swap_fill_timeline.dart';
import 'widgets/swap_funding_balance_card.dart';
import 'widgets/swap_open_orders.dart';
import 'widgets/swap_progress_view.dart';
import 'widgets/swap_review_sheet.dart';
import 'widgets/swap_execution_summary.dart';

class SwapScreen extends ConsumerStatefulWidget {
  const SwapScreen({super.key});

  @override
  ConsumerState<SwapScreen> createState() => _SwapScreenState();
}

class _SwapScreenState extends ConsumerState<SwapScreen> {
  static const _orderbookRefreshInterval = Duration(seconds: 15);
  static const _fundingBalanceRefreshInterval = Duration(seconds: 30);

  Timer? _orderbookRefreshTimer;
  Timer? _fundingBalanceRefreshTimer;
  Timer? _orderProgressRefreshTimer;
  final _fundingCardKey = GlobalKey();
  final _fundingExpansion = ExpansibleController();
  final _fundingFocus = FocusNode(skipTraversal: true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(swapViewModelProvider.notifier).refreshFundingBalances(),
      );
      unawaited(ref.read(swapViewModelProvider.notifier).refreshOrders());
      _refreshOrderbookIfAdvanced();
      _orderbookRefreshTimer = Timer.periodic(_orderbookRefreshInterval, (_) {
        unawaited(ref.read(swapViewModelProvider.notifier).refreshOrders());
        _refreshOrderbookIfAdvanced();
      });
      _orderProgressRefreshTimer = Timer.periodic(const Duration(seconds: 4), (
        _,
      ) {
        unawaited(
          ref.read(swapViewModelProvider.notifier).refreshActiveOrder(),
        );
      });
      _fundingBalanceRefreshTimer = Timer.periodic(
        _fundingBalanceRefreshInterval,
        (_) => unawaited(
          ref
              .read(swapViewModelProvider.notifier)
              .refreshFundingBalances(clearMessages: false),
        ),
      );
    });
  }

  @override
  void dispose() {
    _orderbookRefreshTimer?.cancel();
    _fundingBalanceRefreshTimer?.cancel();
    _orderProgressRefreshTimer?.cancel();
    _fundingExpansion.dispose();
    _fundingFocus.dispose();
    super.dispose();
  }

  Future<void> _showFundingDetails() async {
    _fundingExpansion.expand();
    await WidgetsBinding.instance.endOfFrame;
    final target = _fundingCardKey.currentContext;
    if (target == null || !target.mounted || !_fundingExpansion.isExpanded) {
      return;
    }
    _fundingFocus.requestFocus();
    await Scrollable.ensureVisible(
      target,
      duration: MediaQuery.disableAnimationsOf(target)
          ? Duration.zero
          : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _withArrrActivation(
    SwapViewModelState state,
    Widget Function(KdfArrrActivationProgress? activation) build,
  ) {
    if (state.step != SwapUiStep.compose) return build(null);
    return Consumer(
      builder: (context, ref, child) {
        final walletId = ref.watch(activeWalletProvider);
        final engine = ref.watch(kdfSwapEngineProvider);
        return ValueListenableBuilder(
          valueListenable: engine.arrrActivationProgress,
          builder: (context, progress, child) {
            if (walletId == null || !engine.isRunningForWallet(walletId)) {
              return build(null);
            }
            // A routine check of a known balance should not replace its display.
            if (state.fundingArrrBalance != null &&
                (progress?.phase == KdfArrrActivationPhase.preparing ||
                    progress?.phase == KdfArrrActivationPhase.finishing)) {
              return build(null);
            }
            return build(progress);
          },
        );
      },
    );
  }

  void _refreshOrderbookIfAdvanced() {
    if (!mounted || !ref.read(swapUsesAdvancedUiProvider)) return;
    final state = ref.read(swapViewModelProvider);
    if (state.step != SwapUiStep.compose) return;
    unawaited(ref.read(swapViewModelProvider.notifier).refreshOrderbook());
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(swapViewModelProvider);
    final vm = ref.read(swapViewModelProvider.notifier);
    final isAdvanced = ref.watch(swapUsesAdvancedUiProvider);
    if (isAdvanced &&
        state.step == SwapUiStep.compose &&
        TickerMode.valuesOf(context).enabled) {
      ref.watch(swapCandleWarmupProvider);
    }
    final walletBalance = ref.watch(swapWalletBalanceProvider);
    final balancePortionsEnabled =
        !isAdvanced &&
        state.step == SwapUiStep.compose &&
        (!state.isQuoting ||
            state.pendingQuickAmount != null ||
            state.swapBalanceShortfall != null) &&
        !state.isExecuting &&
        (state.fundingSource == SwapFundingSource.wallet
            ? (ref.watch(balanceStreamProvider).asData?.value?.spendable ??
                      BigInt.zero) >
                  BigInt.zero
            : (state.paySwapBalance ?? Decimal.zero) > Decimal.zero);
    final walletMeta = ref.watch(activeWalletMetaProvider);
    final isWatchOnly = walletMeta?.watchOnly ?? false;
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final isMobile = PSpacing.isHandset(screenSize);
    final orderProgress = _trackedOrderProgress(state);
    final compactOrder = state.isViewingPreparedOrder && orderProgress == null;
    final maxWidth = !compactOrder && (isAdvanced || orderProgress != null)
        ? 1440.0
        : 520.0;

    final quote = state.swapBalanceShortfall == null ? state.quote : null;
    final rateLabel = quote == null ? null : _tradeRateLabel(quote);
    final feeLabel = quote == null ? null : _feeLabel(quote, state);

    return PScaffold(
      title: 'Swap'.tr,
      appBar: PAppBar(
        title: 'Swap'.tr,
        preserveLayout:
            isMobile && MediaQuery.textScalerOf(context).scale(1) > 1.3,
        showBackButton: true,
        onBack: () {
          if (state.step == SwapUiStep.compose) {
            if (context.canPop()) context.pop();
            return;
          }
          vm.backToCompose();
        },
        actions: [
          ConnectionStatusIndicator(
            full: !isMobile,
            onTap: () => context.push('/settings/privacy-shield'),
          ),
          if (!isMobile) const WalletSwitcherButton(compact: true),
        ],
      ),
      body: isWatchOnly
          ? Center(
              child: Padding(
                padding: PSpacing.screenPadding(screenWidth),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const WatchOnlyBanner(),
                    const SizedBox(height: PSpacing.lg),
                    Text(
                      'Swaps require a spendable wallet.'.tr,
                      style: Theme.of(context).textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: PPageBody(
                    maxWidth: maxWidth,
                    builder: (context, padding) => SingleChildScrollView(
                      key: ValueKey(switch (state.step) {
                        SwapUiStep.executing ||
                        SwapUiStep.complete ||
                        SwapUiStep.error => state.activeIntent?.id ?? 'status',
                        _ => state.step,
                      }),
                      padding: padding.copyWith(
                        top: PSpacing.md,
                        bottom: PSpacing.xl,
                      ),
                      child: _withArrrActivation(
                        state,
                        (activation) => _buildBody(
                          state: state,
                          vm: vm,
                          isAdvanced: isAdvanced,
                          orderProgress: orderProgress,
                          walletBalance: walletBalance,
                          balancePortionsEnabled: balancePortionsEnabled,
                          rateLabel: rateLabel,
                          feeLabel: feeLabel,
                          arrrActivation: activation,
                        ),
                      ),
                    ),
                  ),
                ),
                if (state.step == SwapUiStep.review)
                  _buildReviewDock(state, vm, isAdvanced, maxWidth),
              ],
            ),
    );
  }

  String _feeLabel(SwapQuote quote, SwapViewModelState state) {
    final assessment = quote.plan.feeAssessment;
    if (assessment == null) {
      return [
        'Final costs are confirmed after funding.'.tr,
        if (_walletFundingFee(state) case final fee?)
          '${'Wallet funding network fee'.tr}: ${formatSwapAmount(fee)} ARRR',
      ].join('\n');
    }
    final service = assessment.totalServiceFee;
    final network = <SwapAsset, Decimal>{};
    for (final fee in assessment.networkFees) {
      network.update(
        fee.asset,
        (amount) => amount + fee.amount,
        ifAbsent: () => fee.amount,
      );
    }
    final costs = <String>[
      '${formatSwapAmount(service.amount)} ${service.asset.ticker} ${assessment.isMaker ? 'maker service fee (0%)'.tr : 'service fee (0.5%)'.tr}',
      for (final entry in network.entries)
        '${formatSwapAmount(entry.value)} ${entry.key.ticker} ${'network fees'.tr}',
      if (_walletFundingFee(state) case final fee?)
        '${'Wallet funding network fee'.tr}: ${formatSwapAmount(fee)} ARRR',
    ];
    return costs.join('\n');
  }

  String? _tradeRateLabel(SwapQuote quote) {
    final plan = quote.plan;
    if (plan.hasMarketFill && plan.hasLimitRemainder) return null;
    final price = plan.hasLimitRemainder
        ? plan.limitPriceRelPerArrr
        : plan.effectiveMarketPriceRelPerArrr;
    if (price == null || price <= Decimal.zero) return null;
    final rounded = formatSwapAmount(price);
    return plan.hasLimitRemainder
        ? '1 ARRR = $price ${quote.pair.relTicker}'
        : '1 ARRR ≈ ${rounded == '0' ? price : rounded} ${quote.pair.relTicker}';
  }

  SwapOrderProgress? _trackedOrderProgress(SwapViewModelState state) {
    final intent = state.activeIntent;
    if (intent == null ||
        !const {
          SwapUiStep.executing,
          SwapUiStep.complete,
          SwapUiStep.error,
        }.contains(state.step) ||
        (intent.journal['orderDispatch'] == null &&
            intent.marketSwapUuid == null &&
            intent.limitOrderUuid == null)) {
      return null;
    }
    final progress = SwapOrderProgress.fromIntent(intent);
    return progress.fills.isEmpty ? null : progress;
  }

  Widget _buildBody({
    required SwapViewModelState state,
    required SwapViewModel vm,
    required bool isAdvanced,
    required SwapOrderProgress? orderProgress,
    required String? walletBalance,
    required bool balancePortionsEnabled,
    required String? rateLabel,
    required String? feeLabel,
    required KdfArrrActivationProgress? arrrActivation,
  }) {
    switch (state.step) {
      case SwapUiStep.deposit:
        return SwapDepositPanel(
          ltcAmount:
              state.activeIntent?.journal['fundingRequired']?.toString() ??
              state.activeIntent?.requestedPayAmount.toString() ??
              state.payAmountText,
          assetTicker: state.pair.relTicker,
          depositAddress: state.activeIntent?.ltcDepositAddress,
          depositExpiresAt: state.activeIntent?.depositExpiresAt,
          progressMessage: state.progressMessage,
          isExecuting: state.isExecuting,
          depositDetected: state.depositDetected,
          onContinue: vm.checkDepositOrStartSwap,
          onCancel: () => _confirmCancelSwap(vm),
          onExpired: vm.expireActiveDeposit,
          onRecheck: vm.recheckDeposit,
        );
      case SwapUiStep.executing:
      case SwapUiStep.complete:
      case SwapUiStep.error:
        final intent = state.activeIntent;
        final cancellation =
            intent == null ||
                (state.isExecuting &&
                    intent.status == SwapIntentStatus.prepared &&
                    !intent.hasDispatchedOrder)
            ? SwapUnfilledCancellation.unavailable
            : SwapUnfilledCancellation.forIntent(intent);
        final pauses = intent?.makerPauses;
        final paused = pauses != null && pauses.isNotEmpty;
        return SwapProgressView(
          isOrderPaused: paused,
          isPrepared: state.isViewingPreparedOrder,
          onResumePrepared: state.canEditPreparedOrder
              ? vm.editPreparedIntent
              : null,
          stage: state.progress,
          message:
              state.executionError ??
              (paused ? makerPauseMessage(pauses) : state.progressMessage),
          isError: state.step == SwapUiStep.error,
          isRecoveryWithdrawal: intent?.isRecoveryWithdrawal ?? false,
          settlementStopped: intent?.settlementStopped ?? false,
          onStopSettlement: intent != null && intent.canRequestManualSettlement
              ? () => _confirmStopSettlement(vm, intent)
              : null,
          side: intent?.side ?? state.side,
          pair: intent?.pair ?? state.pair,
          payAmount: intent?.actualPayAmount?.toString(),
          receiveAmount: intent?.actualReceiveAmount?.toString(),
          intentStatus: intent?.status,
          requestedPayAmount: intent == null
              ? null
              : formatSwapAmount(intent.plan.plannedPayAmount),
          limitPrice: intent?.plan.limitPriceRelPerArrr?.toString(),
          transactionIds: _transactionReceipts(intent),
          keepsReceivedBalance: intent?.plan.keepRelInSwapBalance ?? false,
          orderProgress: orderProgress,
          backLabel: isAdvanced ? 'Back to Trade'.tr : 'Back to Swap'.tr,
          isCancelling: state.isCancelling,
          isCheckingRecovery: state.isCheckingRecovery,
          isRecoveringFunds: state.isRecoveringFunds,
          manualRecoveryPending:
              intent?.childSwapUuids.any(
                (uuid) =>
                    intent.journal.containsKey(SwapIntent.kdfRecoveryKey(uuid)),
              ) ??
              false,
          onRecoverFunds:
              intent != null && intent.recoverableFillUuids.isNotEmpty
              ? () => _confirmRecoverFunds(vm, intent)
              : null,
          noUnfilledOrders:
              cancellation == SwapUnfilledCancellation.noneRemaining,
          onCancelUnfilled:
              intent != null &&
                  cancellation == SwapUnfilledCancellation.available
              ? () => _confirmCancelUnfilled(vm, intent)
              : null,
          onDone: vm.resetAfterComplete,
          onBack: vm.backToCompose,
          onRetry: state.step == SwapUiStep.error ? vm.retryAfterError : null,
        );
      case SwapUiStep.review:
        final quote = state.quote;
        final isCurrentRoute = ModalRoute.isCurrentOf(context) ?? true;
        void refreshQuote() {
          final lifecycle = WidgetsBinding.instance.lifecycleState;
          if (mounted &&
              isCurrentRoute &&
              (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
              quote != null) {
            unawaited(vm.refreshReviewQuote(quote));
          }
        }
        return SwapReviewSheet(
          side: state.side,
          pair: state.pair,
          payAmount:
              _totalDebitAmount(state)?.toString() ?? state.payAmountText,
          receiveAmount: state.receiveAmountText,
          rateLabel: rateLabel,
          feeLabel: feeLabel,
          destinationAddress: state.isBuy
              ? state.arrReceivingAddress ??
                    state.activeIntent?.arrReceivingAddress
              : state.ltcPayoutAddress,
          minimumReceiveLabel: state.minReceiveAmountText == null
              ? null
              : '${state.minReceiveAmountText} ${state.receiveAsset.ticker}',
          quoteExpiresAt: state.isExecuting ? null : quote?.expiresAt,
          isRefreshingQuote: state.isQuoting,
          quoteRefreshError: state.reviewRefreshError,
          updatedFields: state.updatedReviewFields,
          onQuoteExpired: state.isExecuting ? null : refreshQuote,
          onRetryQuote: refreshQuote,
          isLimit:
              isAdvanced &&
              state.advancedOrderType == SwapAdvancedOrderType.limit,
          requiresFunding: state.quote?.plan.feeAssessment == null,
          feeDetails: _feeDetails(state),
          costRows: _reviewCosts(state),
          keepsReceivedBalance: state.quote?.plan.keepRelInSwapBalance ?? false,
          executionSummary:
              isAdvanced &&
                  state.advancedOrderType == SwapAdvancedOrderType.limit &&
                  state.quote != null
              ? SwapExecutionSummary(plan: state.quote!.plan)
              : null,
        );
      case SwapUiStep.compose:
        final arrrStatus = _arrrFundingLink(state, arrrActivation);
        final arrrStatusInPayRow =
            !isAdvanced &&
            state.fundingSource == SwapFundingSource.swapBalance &&
            state.payAsset == SwapAsset.arrr;
        final fundingBalanceCard = Focus(
          key: _fundingCardKey,
          focusNode: _fundingFocus,
          child: SwapFundingBalanceCard(
            controller: _fundingExpansion,
            hasReservations: state.incompleteIntents.any(
              (order) =>
                  order.hasDispatchedOrder ||
                  order.isRecoveryWithdrawal &&
                      !order.hasUnpreparedRecoveryWithdrawal,
            ),
            ltcBalance: state.fundingLtcBalance,
            arrrBalance: state.fundingArrrBalance,
            varrrBalance: state.fundingVarrrBalance,
            heldBalances: state.heldFundingBalances,
            unavailableAssets: state.unavailableFundingAssets,
            arrrActivation: arrrActivation,
            isLoading: state.isLoadingFundingBalance,
            isActionPending: state.isFundingActionPending,
            error: state.fundingBalanceError,
            message: state.fundingActionMessage,
            onRefresh: () => unawaited(vm.retryFundingBalances()),
            onGetDepositAddress: vm.getFundingDepositAddress,
            onWithdrawAsset:
                ({required asset, required address, required amount}) =>
                    vm.withdrawFundingAsset(
                      asset: asset,
                      address: address,
                      amount: amount,
                      maxBudget: amount == null
                          ? state.fundingBalance(asset)
                          : null,
                    ),
          ),
        );
        if (isAdvanced) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final mode = ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 300),
                    child: _modeHeader(true, vm),
                  );
                  final pair = _PairDropdown(
                    state: state,
                    onChanged: vm.setPair,
                  );
                  if (constraints.maxWidth < 600 ||
                      MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        mode,
                        const SizedBox(height: PSpacing.md),
                        pair,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: pair),
                      const SizedBox(width: PSpacing.md),
                      SizedBox(width: 300, child: mode),
                    ],
                  );
                },
              ),
              const SizedBox(height: PSpacing.lg),
              SwapAdvancedPanel(
                state: state,
                walletBalance: walletBalance,
                tradeRateLabel: rateLabel,
                onPayAmountChanged: vm.updatePayAmount,
                onLtcAddressChanged: vm.updateLtcPayoutAddress,
                onUseSwapReceivingAddressChanged: (useDefault) =>
                    vm.setUseSwapReceivingAddress(useDefault: useDefault),
                onSlippageChanged: vm.updateSlippage,
                onLimitPriceChanged: vm.updateLimitPrice,
                onOrderTypeChanged: vm.setAdvancedOrderType,
                onSideChanged: vm.setSide,
                onOrderbookLevelSelected: vm.selectOrderbookLevel,
                onBalancePortion: (percent) =>
                    unawaited(vm.usePayBalancePortion(percent)),
                updatedAt: state.orderbookUpdatedAt,
                marketError: state.orderbookError,
                onRefreshMarket: () => unawaited(vm.refreshOrderbook()),
                onRetryQuote: () => unawaited(vm.retryQuote()),
                feeLabel: feeLabel,
                tradeAction: _composeAction(state, vm, true),
                fundingControl: _fundingSource(state, vm),
                fundingStatus: _fundingStatus(
                  state,
                  vm,
                  arrrStatus: arrrStatus,
                ),
                totalDebitLabel: _totalDebitLabel(state),
                paymentTotalTitle: _paymentTotalTitle(state),
              ),
              const SizedBox(height: PSpacing.lg),
              SwapOpenOrdersPanel(
                intents: state.incompleteIntents,
                onCancel: vm.cancelIntent,
                onResume: vm.resumeIntent,
              ),
              SwapHistoryPanel(
                intents: state.history,
                onResume: vm.resumeIntent,
              ),
              const SizedBox(height: PSpacing.lg),
              fundingBalanceCard,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _modeHeader(isAdvanced, vm),
            const SizedBox(height: PSpacing.lg),
            SwapComposeCard(
              pair: state.pair,
              side: state.side,
              payAmount: state.payAmountText,
              receiveAmount: state.receiveAmountText,
              isQuoting: state.isQuoting,
              pendingQuickAmount: state.pendingQuickAmount,
              balanceShortfall: state.swapBalanceShortfall,
              isMaxApplied: state.isMaxApplied,
              quoteError: state.quoteError,
              capNotice: state.capNotice,
              editingReceive:
                  state.amountInputMode == SwapAmountInputMode.receive,
              walletBalance: walletBalance,
              ltcPayoutAddress: state.ltcPayoutAddress,
              useSwapReceivingAddress: state.useSwapReceivingAddress,
              onUseSwapReceivingAddressChanged: (useDefault) =>
                  vm.setUseSwapReceivingAddress(useDefault: useDefault),
              slippagePercent: state.slippagePercent,
              onPayAmountChanged: vm.updatePayAmount,
              onReceiveAmountChanged: vm.updateReceiveAmount,
              onFlip: vm.flipSide,
              onLtcAddressChanged: vm.updateLtcPayoutAddress,
              onSlippageChanged: vm.updateSlippage,
              onBalancePortion:
                  state.fundingSource == SwapFundingSource.externalDeposit
                  ? null
                  : (percent) => unawaited(vm.usePayBalancePortion(percent)),
              balancePortionsEnabled: balancePortionsEnabled,
              onAssetSelected: vm.selectSimpleAsset,
              rateLabel: rateLabel,
              feeLabel: feeLabel,
              minimumReceiveLabel:
                  state.swapBalanceShortfall != null ||
                      state.minReceiveAmountText == null
                  ? null
                  : '${state.minReceiveAmountText} ${state.receiveAsset.ticker}',
              totalDebitLabel: _totalDebitLabel(state),
              paymentTotalTitle: _paymentTotalTitle(state),
              fundingControl: SizedBox(
                width: double.infinity,
                child: _fundingSource(
                  state,
                  vm,
                  showSpendableBalance: true,
                  arrrStatus: arrrStatusInPayRow ? arrrStatus : null,
                ),
              ),
            ),
            ?_fundingStatus(
              state,
              vm,
              arrrStatus: arrrStatusInPayRow ? null : arrrStatus,
              includeUnavailableBalance:
                  state.fundingSource != SwapFundingSource.swapBalance,
            ),
            const SizedBox(height: PSpacing.lg),
            _composeAction(state, vm, false),
            if (state.incompleteIntents.isNotEmpty) ...[
              const SizedBox(height: PSpacing.lg),
              SwapOpenOrdersPanel(
                intents: state.incompleteIntents,
                onCancel: vm.cancelIntent,
                onResume: vm.resumeIntent,
              ),
            ],
            SwapHistoryPanel(intents: state.history, onResume: vm.resumeIntent),
            const SizedBox(height: PSpacing.lg),
            fundingBalanceCard,
          ],
        );
    }
  }

  String? _totalDebitLabel(SwapViewModelState state) {
    if (state.swapBalanceShortfall != null) return null;
    final assessment = state.quote?.plan.feeAssessment;
    return assessment == null
        ? null
        : '${formatSwapAmount(_totalDebitAmount(state)!)} ${assessment.payAsset.ticker}';
  }

  Decimal? _walletFundingFee(SwapViewModelState state) =>
      state.fundingSource == SwapFundingSource.wallet
      ? state.fundingNetworkFee
      : null;

  String _paymentTotalTitle(SwapViewModelState state) =>
      state.fundingSource == SwapFundingSource.wallet &&
          state.fundingNetworkFee == null
      ? 'Swap total before transfer fees'.tr
      : 'Total you pay'.tr;

  Decimal? _totalDebitAmount(SwapViewModelState state) {
    final assessment = state.quote?.plan.feeAssessment;
    if (assessment == null) return null;
    return assessment.requiredPayAmount +
        (assessment.payAsset == SwapAsset.arrr
            ? _walletFundingFee(state) ?? Decimal.zero
            : Decimal.zero);
  }

  List<String> _feeDetails(SwapViewModelState state) {
    final assessment = state.quote?.plan.feeAssessment;
    if (assessment == null) return const [];
    final networkTotals = <({SwapAsset asset, bool isDelivery}), Decimal>{};
    for (final fee in assessment.networkFees) {
      final group = (
        asset: fee.asset,
        isDelivery: fee.kind == SwapFeeKind.withdrawal,
      );
      networkTotals.update(
        group,
        (total) => total + fee.amount,
        ifAbsent: () => fee.amount,
      );
    }
    return [
      '${'Service fee'.tr}: ${formatSwapAmount(assessment.totalServiceFee.amount)} ${assessment.totalServiceFee.asset.ticker}',
      for (final entry in networkTotals.entries)
        '${entry.key.isDelivery ? 'Delivery network fee'.tr : 'Blockchain fee'.tr}: ${formatSwapAmount(entry.value)} ${entry.key.asset.ticker}',
      if (_walletFundingFee(state) case final fee?)
        '${'Wallet funding network fee'.tr}: ${formatSwapAmount(fee)} ARRR',
    ];
  }

  List<({String label, String amount})> _reviewCosts(SwapViewModelState state) {
    final fee = state.quote?.plan.feeAssessment;
    if (fee == null) return const [];
    final network = <SwapAsset, Decimal>{};
    for (final cost in fee.networkFees) {
      network.update(
        cost.asset,
        (amount) => amount + cost.amount,
        ifAbsent: () => cost.amount,
      );
    }
    return [
      (
        label: fee.isMaker ? 'Service (0%)'.tr : 'Service (0.5%)'.tr,
        amount:
            '${formatSwapAmount(fee.totalServiceFee.amount)} ${fee.payAsset.ticker}',
      ),
      for (final entry in network.entries)
        (
          label: '{ticker} network'.trArgs({'ticker': entry.key.ticker}),
          amount: '${formatSwapAmount(entry.value)} ${entry.key.ticker}',
        ),
      if (_walletFundingFee(state) case final funding?)
        (
          label: 'Wallet funding'.tr,
          amount: '${formatSwapAmount(funding)} ARRR',
        ),
    ];
  }

  Map<String, String> _transactionReceipts(SwapIntent? intent) {
    final receipts = <String, String>{};
    if (intent == null) return receipts;
    late final fills = SwapOrderProgress.recoveryFills(intent);
    for (final uuid in intent.childSwapUuids) {
      final attempt = intent.journal[SwapIntent.kdfRecoveryKey(uuid)];
      final hash = attempt is Map ? attempt['tx_hash'] : null;
      if (hash is String && RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
        final fill = _fillLabel(fills[uuid]!.number);
        receipts['${'Recovery'.tr} · $fill'] = hash;
      }
    }
    for (final entry in intent.journal.entries) {
      final label = entry.key.startsWith('funding-')
          ? 'Funding'.tr
          : entry.key.startsWith('fee-')
          ? 'Stashi service fee'.tr
          : entry.key.startsWith('payout-')
          ? 'Delivery'.tr
          : entry.key == SwapIntent.recoveryDeliveryKey
          ? 'Withdrawal'.tr
          : null;
      if (label == null || entry.value is! Map) continue;
      final action = Map<String, dynamic>.from(entry.value as Map);
      final hash = action['txHash'];
      if ((action['broadcast'] == true ||
              (intent.isRecoveryWithdrawal &&
                  intent.status == SwapIntentStatus.completed)) &&
          hash is String &&
          RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
        receipts['$label ${receipts.length + 1}'] = hash;
      }
    }
    return receipts;
  }

  Widget _buildReviewDock(
    SwapViewModelState state,
    SwapViewModel vm,
    bool isAdvanced,
    double maxWidth,
  ) {
    final reviewed = state.quote;
    return PrimaryActionDock(
      padding: EdgeInsets.zero,
      child: PPageBody(
        maxWidth: maxWidth,
        builder: (context, padding) => Padding(
          padding: padding.copyWith(top: PSpacing.md, bottom: PSpacing.md),
          child: Align(
            heightFactor: 1,
            alignment: AlignmentDirectional.centerEnd,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final back = PButton(
                    text: 'Back'.tr,
                    variant: PButtonVariant.outline,
                    fullWidth: true,
                    onPressed: vm.backToCompose,
                  );
                  final confirm = PButton(
                    text:
                        state.quote?.plan.feeAssessment == null &&
                            state.activeIntent == null
                        ? 'Continue to funding'.tr
                        : isAdvanced &&
                              state.advancedOrderType ==
                                  SwapAdvancedOrderType.limit
                        ? 'Place order'.tr
                        : 'Confirm swap'.tr,
                    fullWidth: true,
                    loading: state.isExecuting,
                    onPressed:
                        state.isExecuting ||
                            state.isQuoting ||
                            state.reviewRefreshError != null ||
                            reviewed == null ||
                            reviewed.isExpired(DateTime.now().toUtc())
                        ? null
                        : () => unawaited(vm.confirmReviewedQuote(reviewed)),
                  );
                  if (constraints.maxWidth < 280 ||
                      (constraints.maxWidth < 400 &&
                          MediaQuery.textScalerOf(context).scale(1) > 1.2)) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        confirm,
                        const SizedBox(height: PSpacing.sm),
                        back,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: back),
                      const SizedBox(width: PSpacing.md),
                      Expanded(child: confirm),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _composeAction(
    SwapViewModelState state,
    SwapViewModel vm,
    bool advanced,
  ) {
    if (state.swapBalanceShortfall != null) {
      return PButton(
        text: 'Use Max'.tr,
        fullWidth: true,
        onPressed: () => unawaited(vm.usePayBalancePortion(100)),
      );
    }
    final isLimit =
        advanced && state.advancedOrderType == SwapAdvancedOrderType.limit;
    final assessment = state.quote?.plan.feeAssessment;
    final payBalance = state.paySwapBalance;
    final usesSwapBalance =
        state.fundingSource == SwapFundingSource.swapBalance;
    final needsFunds =
        usesSwapBalance &&
        state.quote != null &&
        payBalance != null &&
        (assessment == null || payBalance < assessment.requiredPayAmount);
    final enabled =
        !state.isQuoting &&
        !state.isExecuting &&
        (!usesSwapBalance || payBalance != null) &&
        _destinationAddressOk(state) &&
        state.quote != null &&
        state.quoteError == null &&
        state.quote!.pair == state.pair &&
        state.quote!.side == state.side &&
        (isLimit
            ? vm.hasValidLimitInputs
            : state.payAmountText.trim().isNotEmpty &&
                  !state.quote!.plan.hasLimitRemainder);
    return PButton(
      text: state.pendingQuickAmount != null
          ? 'Checking fees…'.tr
          : needsFunds ||
                state.fundingSource == SwapFundingSource.externalDeposit
          ? 'Add {ticker}'.trArgs({'ticker': state.payAsset.ticker})
          : advanced
          ? (state.isBuy ? 'Buy ARRR'.tr : 'Sell ARRR'.tr)
          : 'Review swap'.tr,
      fullWidth: true,
      loading: state.isQuoting,
      onPressed: !enabled
          ? null
          : needsFunds
          ? () => _depositPayAsset(state, vm)
          : state.fundingSource == SwapFundingSource.externalDeposit
          ? vm.prepareExternalFunding
          : vm.goToReview,
    );
  }

  Widget? _fundingStatus(
    SwapViewModelState state,
    SwapViewModel vm, {
    bool includeUnavailableBalance = true,
    Widget? arrrStatus,
  }) {
    final error =
        state.fundingBalanceError ??
        (includeUnavailableBalance &&
                state.payAsset != SwapAsset.arrr &&
                state.unavailableFundingAssets.contains(state.payAsset)
            ? swapBalanceReadError(state.payAsset)
            : null);
    if (error == null && arrrStatus == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: PSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (arrrStatus != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: arrrStatus,
            ),
          if (error != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    error,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
                const SizedBox(width: PSpacing.sm),
                _fundingRetry(state, vm),
              ],
            ),
        ],
      ),
    );
  }

  Widget? _arrrFundingLink(
    SwapViewModelState state,
    KdfArrrActivationProgress? activation,
  ) {
    if (activation == null &&
        !state.unavailableFundingAssets.contains(SwapAsset.arrr)) {
      return null;
    }
    final phase = activation?.phase;
    final colors = Theme.of(context).colorScheme;
    final failed = phase == null || phase == KdfArrrActivationPhase.failed;
    return TextButton(
      key: const ValueKey('arrr-swap-funding-status'),
      onPressed: _showFundingDetails,
      style: TextButton.styleFrom(
        foregroundColor: failed ? colors.error : colors.primary,
        padding: const EdgeInsets.symmetric(horizontal: PSpacing.xs),
        minimumSize: const Size(0, 44),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              phase == null
                  ? swapBalanceReadError(SwapAsset.arrr)
                  : arrrSwapActivationLabel(phase),
              textAlign: TextAlign.start,
            ),
          ),
          const SizedBox(width: PSpacing.xs),
          const PIcon(Icons.chevron_right, size: 18),
        ],
      ),
    );
  }

  Widget _fundingRetry(SwapViewModelState state, SwapViewModel vm) =>
      TextButton(
        key: const ValueKey('swap-funding-retry'),
        onPressed: state.isLoadingFundingBalance
            ? null
            : () => unawaited(vm.retryFundingBalances()),
        child: Text('Retry'.tr),
      );

  Widget _modeHeader(bool advanced, SwapViewModel vm) => Align(
    alignment: Alignment.centerLeft,
    child: Wrap(
      children: [
        for (final entry in [(false, 'Swap'.tr), (true, 'Trade'.tr)])
          Semantics(
            selected: advanced == entry.$1,
            button: true,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: advanced == entry.$1
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(context).colorScheme.onSurfaceVariant,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                shape: const RoundedRectangleBorder(),
                side: BorderSide.none,
              ),
              onPressed: () => vm.setTradeMode(entry.$1),
              child: Container(
                padding: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 2,
                      color: advanced == entry.$1
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                    ),
                  ),
                ),
                child: Text(
                  entry.$2,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: advanced == entry.$1
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _fundingSource(
    SwapViewModelState state,
    SwapViewModel vm, {
    bool showSpendableBalance = false,
    Widget? arrrStatus,
  }) {
    final showBalance =
        showSpendableBalance &&
        state.fundingSource == SwapFundingSource.swapBalance;
    final balance = showBalance ? state.paySwapBalance : null;
    final balanceUnavailable =
        showBalance && state.unavailableFundingAssets.contains(state.payAsset);
    final label = switch (state.fundingSource) {
      SwapFundingSource.wallet => 'Transfer from Stashi'.tr,
      SwapFundingSource.externalDeposit => 'External deposit'.tr,
      SwapFundingSource.swapBalance when balance != null =>
        '{amount} {ticker} available'.trArgs({
          'amount': formatSwapAmount(balance),
          'ticker': state.payAsset.ticker,
        }),
      SwapFundingSource.swapBalance when balanceUnavailable =>
        swapBalanceReadError(state.payAsset),
      SwapFundingSource.swapBalance when showBalance => 'Loading balance...'.tr,
      SwapFundingSource.swapBalance => 'Swap balance'.tr,
    };
    final theme = Theme.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        arrrStatus ??
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PIcon(Icons.account_balance_wallet_outlined, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: balanceUnavailable
                          ? theme.colorScheme.error
                          : balance != null
                          ? theme.colorScheme.onSurface
                          : null,
                      fontWeight: balance == null ? null : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
        if (arrrStatus == null &&
            balanceUnavailable &&
            state.fundingBalanceError == null)
          _fundingRetry(state, vm),
        TextButton(
          onPressed: state.isExecuting
              ? null
              : () => _depositPayAsset(state, vm),
          child: Text('Add {ticker}'.trArgs({'ticker': state.payAsset.ticker})),
        ),
      ],
    );
  }

  Future<void> _depositPayAsset(SwapViewModelState state, SwapViewModel vm) =>
      showSwapDepositAddressDialog(
        context,
        asset: state.payAsset,
        getAddress: () => vm.getFundingDepositAddress(state.payAsset),
      );

  String _fillLabel(int number) => 'Fill {number}'.trArgs({
    'number': MaterialLocalizations.of(context).formatDecimal(number),
  });

  Future<void> _confirmRecoverFunds(
    SwapViewModel vm,
    SwapIntent original,
  ) async {
    final eligible = original.recoverableFillUuids.toSet();
    if (eligible.isEmpty) return;
    final fills = SwapOrderProgress.recoveryFills(original);
    final candidates = fills.keys.where(eligible.contains).toList();
    String label(String uuid) => _fillLabel(fills[uuid]!.number);
    final asset = original.side == SwapSide.buyArrr
        ? original.pair.relTicker
        : original.pair.baseTicker;
    final amounts = <String, String>{
      for (final uuid in candidates)
        if (fills[uuid]?.payAmount case final amount?)
          uuid: '${formatSwapAmount(amount)} $asset',
    };
    final direction = original.side == SwapSide.buyArrr
        ? 'Buy ARRR with {ticker}'.trArgs({'ticker': original.pair.relTicker})
        : 'Sell ARRR for {ticker}'.trArgs({'ticker': original.pair.relTicker});
    final started = SwapOrderProgress.fromIntent(original).startedAt;
    Widget orderSummary(BuildContext context) {
      final colors = AppColors.of(context);
      return Row(
        children: [
          SwapPairIcons(pair: original.pair, size: 26),
          const SizedBox(width: PSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(direction, style: Theme.of(context).textTheme.titleMedium),
                Text(
                  'Started at {time}'.trArgs({
                    'time': formatSwapProgressTime(
                      context,
                      started,
                      DateTime.now(),
                    ),
                  }),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final uuid = candidates.length == 1
        ? candidates.single
        : await showDialog<String>(
            context: context,
            barrierColor: AppColors.of(context).backgroundOverlay,
            builder: (context) => AlertDialog(
              constraints: const BoxConstraints(maxWidth: 428),
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 24,
              ),
              title: Text('Recover funds'.tr),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  orderSummary(context),
                  const SizedBox(height: PSpacing.md),
                  for (final candidate in candidates)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      trailing: const PIcon(Icons.chevron_right, size: 18),
                      onTap: () => Navigator.pop(context, candidate),
                      title: Text(label(candidate)),
                      subtitle: amounts[candidate] == null
                          ? null
                          : Text(amounts[candidate]!),
                    ),
                ],
              ),
              actions: [
                PButton(
                  size: PButtonSize.small,
                  variant: PButtonVariant.ghost,
                  onPressed: () => Navigator.pop(context),
                  text: 'Cancel'.tr,
                ),
              ],
            ),
          );
    if (uuid == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.of(context).backgroundOverlay,
      builder: (context) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 428),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('Recover funds'.tr),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.of(context).selectedBackground,
                borderRadius: BorderRadius.circular(PSpacing.radiusMD),
              ),
              child: Padding(
                padding: const EdgeInsets.all(PSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    orderSummary(context),
                    const Divider(height: PSpacing.lg),
                    Text(
                      label(uuid),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (amounts[uuid] case final amount?) ...[
                      const SizedBox(height: PSpacing.xxs),
                      Text(
                        '${'Trade amount'.tr} · $amount',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: PSpacing.md),
            Text(
              'Recovery may send a blockchain transaction to claim or refund this fill. Network fees may apply.'
                  .tr,
            ),
          ],
        ),
        actions: [
          PButton(
            size: PButtonSize.small,
            variant: PButtonVariant.outline,
            onPressed: () => Navigator.pop(context, false),
            text: 'Cancel'.tr,
          ),
          PButton(
            size: PButtonSize.small,
            onPressed: () => Navigator.pop(context, true),
            text: 'Recover funds'.tr,
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final current = ref.read(swapViewModelProvider).activeIntent;
    if (current != null &&
        current.id == original.id &&
        current.walletId == original.walletId &&
        current.recoverableFillUuids.contains(uuid)) {
      await vm.recoverFill(current, uuid);
    }
  }

  Future<void> _confirmStopSettlement(
    SwapViewModel vm,
    SwapIntent intent,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Stop automatic settlement'.tr),
        constraints: const BoxConstraints(maxWidth: 480),
        content: Text(
          [
            'This permanently stops automatic delivery for this order. Completed trades cannot be reversed. Withdraw the proceeds yourself from Manage swap funds.'
                .tr,
            if (intent.plan.feeAssessment?.isMaker != true)
              'Stashi will still try to collect the approved service fee if it can verify the amount.'
                  .tr,
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Stop automatic settlement'.tr),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await vm.stopAutomaticSettlement(intent);
  }

  Future<void> _confirmCancelUnfilled(
    SwapViewModel vm,
    SwapIntent original,
  ) async {
    bool canCancel() {
      final state = ref.read(swapViewModelProvider);
      final current = state.activeIntent;
      return current != null &&
          current.id == original.id &&
          current.walletId == original.walletId &&
          !state.isCancelling &&
          !state.isCheckingRecovery &&
          !state.isRecoveringFunds &&
          SwapUnfilledCancellation.forIntent(current) ==
              SwapUnfilledCancellation.available;
    }

    if (!canCancel()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Cancel unfilled order?'.tr),
        content: Text(
          'Only the unfilled portion can be cancelled. Any matched swaps will continue settling. Unused funds remain in your swap balance.'
              .tr,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Keep order'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Cancel order'.tr),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && canCancel()) {
      await vm.cancelUnfilledOrders();
    }
  }

  bool _destinationAddressOk(SwapViewModelState state) {
    if (state.isBuy) return true;
    if (state.pair.relAsset == SwapAsset.ltc) {
      return isLikelyValidLtcAddress(state.ltcPayoutAddress);
    }
    return state.ltcPayoutAddress.trim().isNotEmpty;
  }

  /// Cancelling after funding may already have been sent: warn the user and point
  /// them to the funding balance for recovery instead of silently abandoning.
  Future<void> _confirmCancelSwap(SwapViewModel vm) async {
    final ticker = ref.read(swapViewModelProvider).pair.relTicker;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Cancel this swap?'.tr),
        content: Text(
          "If you already sent {ticker}, it won't be lost. It stays in your "
                  'swap funding balance. You can use it for another swap or '
                  'refund it from the funding card.'
              .trArgs({'ticker': ticker}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Keep waiting'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Cancel swap'.tr),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await vm.cancelSwap();
    }
  }
}

class _PairDropdown extends StatelessWidget {
  const _PairDropdown({required this.state, required this.onChanged});

  final SwapViewModelState state;
  final ValueChanged<SwapPair> onChanged;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SwapDropdown<SwapPair>(
      label: 'Trading pair'.tr,
      value: state.pair,
      items: [
        for (final pair in SwapPair.values)
          DropdownMenuItem(
            value: pair,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwapPairIcons(pair: pair),
                const SizedBox(width: PSpacing.sm),
                Flexible(child: Text(pair.displayName)),
              ],
            ),
          ),
      ],
      onChanged: state.step == SwapUiStep.compose ? onChanged : null,
    ),
  );
}
