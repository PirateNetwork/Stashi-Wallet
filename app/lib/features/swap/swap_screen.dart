import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/providers/price_providers.dart';
import '../../core/providers/wallet_providers.dart';
import '../../core/swaps/ltc_address.dart';
import '../../core/swaps/swap_amount_utils.dart';
import '../../core/swaps/swap_models.dart';
import '../../design/tokens/spacing.dart';
import '../../features/settings/providers/preferences_providers.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_icon.dart';
import '../../ui/molecules/connection_status_indicator.dart';
import '../../ui/molecules/watch_only_banner.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/organisms/primary_action_dock.dart';
import 'swap_viewmodel.dart';
import 'widgets/swap_advanced_panel.dart';
import 'widgets/swap_asset_icon.dart';
import 'widgets/swap_dropdown.dart';
import 'widgets/swap_compose_card.dart';
import 'widgets/swap_deposit_panel.dart';
import 'widgets/swap_funding_balance_card.dart';
import 'widgets/swap_open_orders.dart';
import 'widgets/swap_progress_view.dart';
import 'widgets/swap_review_sheet.dart';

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ref.read(swapViewModelProvider.notifier).refreshFundingBalances(),
      );
      _refreshOrderbookIfAdvanced();
      _orderbookRefreshTimer = Timer.periodic(
        _orderbookRefreshInterval,
        (_) => _refreshOrderbookIfAdvanced(),
      );
      _fundingBalanceRefreshTimer = Timer.periodic(
        _fundingBalanceRefreshInterval,
        (_) => unawaited(
          ref.read(swapViewModelProvider.notifier).refreshFundingBalances(),
        ),
      );
    });
  }

  @override
  void dispose() {
    _orderbookRefreshTimer?.cancel();
    _fundingBalanceRefreshTimer?.cancel();
    super.dispose();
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
    final walletBalance = ref.watch(swapWalletBalanceProvider);
    final walletMeta = ref.watch(activeWalletMetaProvider);
    final arrrUsdQuote = ref.watch(arrrUsdPriceQuoteProvider).asData?.value;
    final ltcUsdQuote = ref.watch(ltcUsdPriceQuoteProvider).asData?.value;
    final isWatchOnly = walletMeta?.watchOnly ?? false;
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final isMobile = PSpacing.isHandset(screenSize);
    final relUsdPrice = _relUsdPrice(
      pair: state.pair,
      arrrUsdPrice: arrrUsdQuote?.pricePerArrr,
      ltcUsdPrice: ltcUsdQuote?.pricePerUnit,
    );

    final quote = state.quote;
    final rateLabel = quote == null
        ? null
        : '1 ARRR ≈ ${formatSwapAmount(quote.plan.referencePriceLtcPerArrr, fractionDigits: 6)} ${state.pair.relTicker}';
    final feeLabel = quote == null ? null : _feeLabel(quote, state);
    final averageArrrUsdPriceLabel = quote == null
        ? null
        : _averageArrrUsdPriceLabel(quote, relUsdPrice);

    return PScaffold(
      title: 'Swap'.tr,
      appBar: PAppBar(
        title: 'Swap'.tr,
        preserveLayout:
            isMobile && MediaQuery.textScalerOf(context).scale(1) > 1.3,
        subtitle: isAdvanced
            ? 'Advanced ARRR Atomic Swaps'.tr
            : 'Simple ARRR Atomic Swaps'.tr,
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
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'toggle_mode') {
                final next = isAdvanced
                    ? SwapInterfacePreference.simple
                    : SwapInterfacePreference.advanced;
                await ref
                    .read(swapInterfacePreferenceProvider.notifier)
                    .setPreference(next);
                ref
                    .read(swapViewModelProvider.notifier)
                    .setAdvancedOverride(
                      value: next == SwapInterfacePreference.advanced,
                    );
              } else if (value == 'settings') {
                if (context.mounted) {
                  unawaited(context.push('/settings/swap-interface'));
                }
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'toggle_mode',
                child: Text(
                  isAdvanced
                      ? 'Switch to simple swap'.tr
                      : 'Switch to advanced trading'.tr,
                ),
              ),
              PopupMenuItem(
                value: 'settings',
                child: Text('Swap interface settings'.tr),
              ),
            ],
          ),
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
                    maxWidth: isAdvanced ? 1440 : 520,
                    builder: (context, padding) => SingleChildScrollView(
                      padding: padding.copyWith(
                        top: PSpacing.md,
                        bottom: PSpacing.xl,
                      ),
                      child: _buildBody(
                        state: state,
                        vm: vm,
                        isAdvanced: isAdvanced,
                        walletBalance: walletBalance,
                        rateLabel: rateLabel,
                        feeLabel: feeLabel,
                        relUsdPrice: relUsdPrice,
                        averageArrrUsdPriceLabel: averageArrrUsdPriceLabel,
                      ),
                    ),
                  ),
                ),
                if (state.step == SwapUiStep.review)
                  Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 600),
                      child: _buildDock(state, vm, isAdvanced),
                    ),
                  ),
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

  String? _averageArrrUsdPriceLabel(SwapQuote quote, double? relUsdPrice) {
    if (relUsdPrice == null || relUsdPrice <= 0) return null;
    final plan = quote.plan;
    final averageRelPerArrr = plan.effectiveMarketPriceRelPerArrr;
    if (averageRelPerArrr == null || averageRelPerArrr <= Decimal.zero) {
      return null;
    }
    final relPrice = double.tryParse(averageRelPerArrr.toString());
    if (relPrice == null || relPrice <= 0) return null;

    final averageUsd = relPrice * relUsdPrice;
    return '${ArrrPriceFormatter.formatCurrency(CurrencyPreference.usd, averageUsd, includeCode: false)} per ARRR';
  }

  double? _relUsdPrice({
    required SwapPair pair,
    required double? arrrUsdPrice,
    required double? ltcUsdPrice,
  }) {
    return switch (pair.relAsset) {
      SwapAsset.ltc => ltcUsdPrice,
      SwapAsset.varrr => null,
      SwapAsset.arrr => arrrUsdPrice,
    };
  }

  Widget _buildBody({
    required SwapViewModelState state,
    required SwapViewModel vm,
    required bool isAdvanced,
    required String? walletBalance,
    required String? rateLabel,
    required String? feeLabel,
    required double? relUsdPrice,
    required String? averageArrrUsdPriceLabel,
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
        return SwapProgressView(
          stage: state.progress,
          message: state.executionError ?? state.progressMessage,
          isError: state.step == SwapUiStep.error,
          isLimitOrder: state.completionKind == SwapCompletionKind.limitOrder,
          side: state.side,
          pair: state.pair,
          payAmount:
              state.activeIntent?.actualPayAmount?.toString() ??
              state.payAmountText,
          receiveAmount:
              state.activeIntent?.actualReceiveAmount?.toString() ??
              state.receiveAmountText,
          intentStatus: state.activeIntent?.status,
          transactionIds: _transactionReceipts(state.activeIntent),
          onDone: vm.resetAfterComplete,
          onRetry: state.step == SwapUiStep.error ? vm.retryAfterError : null,
        );
      case SwapUiStep.review:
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
          quoteExpiresAt: state.quoteExpiresAt,
          isLimit:
              isAdvanced &&
              state.advancedOrderType == SwapAdvancedOrderType.limit,
          requiresFunding: state.quote?.plan.feeAssessment == null,
          feeDetails: _feeDetails(state),
          costRows: _reviewCosts(state),
        );
      case SwapUiStep.compose:
        final fundingBalanceCard = SwapFundingBalanceCard(
          ltcBalance: state.fundingLtcBalance,
          arrrBalance: state.fundingArrrBalance,
          varrrBalance: state.fundingVarrrBalance,
          isLoading: state.isLoadingFundingBalance,
          isActionPending: state.isFundingActionPending,
          error: state.fundingBalanceError,
          message: state.fundingActionMessage,
          onRefresh: () => unawaited(vm.refreshFundingBalances()),
          onGetDepositAddress: vm.getFundingDepositAddress,
          onWithdrawAsset: vm.withdrawFundingAsset,
          onSweepArrrToWallet: vm.withdrawFundingArrrToWallet,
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
                relUsdPrice: relUsdPrice,
                averageArrrUsdPriceLabel: averageArrrUsdPriceLabel,
                onPayAmountChanged: vm.updatePayAmount,
                onLtcAddressChanged: vm.updateLtcPayoutAddress,
                onSlippageChanged: vm.updateSlippage,
                onLimitPriceChanged: vm.updateLimitPrice,
                onOrderTypeChanged: vm.setAdvancedOrderType,
                onSideChanged: vm.setSide,
                onOrderbookDepthSelected: vm.selectAdvancedOrderbookDepth,
                onUseDepthAmount: vm.applyAdvancedDepthAmount,
                onBalancePortion: (percent) =>
                    unawaited(vm.usePayBalancePortion(percent)),
                updatedAt: state.orderbookUpdatedAt,
                marketError: state.orderbookError,
                onRefreshMarket: () => unawaited(vm.refreshOrderbook()),
                feeLabel: feeLabel,
                tradeAction: _composeAction(state, vm, true),
                fundingControl: _fundingSource(state, vm, compact: true),
                fundingStatus: _fundingStatus(state, vm),
                totalDebitLabel: _totalDebitLabel(state),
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
              quoteError: state.quoteError,
              capNotice: state.capNotice,
              walletBalance: walletBalance,
              ltcPayoutAddress: state.ltcPayoutAddress,
              slippagePercent: state.slippagePercent,
              onPayAmountChanged: vm.updatePayAmount,
              onReceiveAmountChanged: vm.updateReceiveAmount,
              onFlip: vm.flipSide,
              onLtcAddressChanged: vm.updateLtcPayoutAddress,
              onSlippageChanged: vm.updateSlippage,
              onMax:
                  state.fundingSource == SwapFundingSource.externalDeposit ||
                      state.isQuoting ||
                      state.isExecuting
                  ? null
                  : () => unawaited(vm.usePayBalancePortion(100)),
              onAssetSelected: vm.selectSimpleAsset,
              rateLabel: rateLabel,
              feeLabel: feeLabel,
              averageArrrUsdPriceLabel: averageArrrUsdPriceLabel,
              minimumReceiveLabel: state.minReceiveAmountText == null
                  ? null
                  : '${state.minReceiveAmountText} ${state.receiveAsset.ticker}',
              fundingLabel: switch (state.fundingSource) {
                SwapFundingSource.wallet => 'Stashi Wallet'.tr,
                SwapFundingSource.swapBalance => 'Swap balance'.tr,
                SwapFundingSource.externalDeposit => 'Another wallet'.tr,
              },
              onUseAvailableLiquidity: state.capNotice == null
                  ? null
                  : vm.useAvailableLiquidity,
              totalDebitLabel: _totalDebitLabel(state),
              fundingControl: _fundingSource(state, vm, compact: true),
            ),
            ?_fundingStatus(state, vm),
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
    final assessment = state.quote?.plan.feeAssessment;
    return assessment == null
        ? null
        : '${formatSwapAmount(_totalDebitAmount(state)!)} ${assessment.payAsset.ticker}';
  }

  Decimal? _walletFundingFee(SwapViewModelState state) =>
      state.fundingSource == SwapFundingSource.wallet
      ? state.fundingNetworkFee
      : null;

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
    return [
      '${'Protocol fee'.tr}: ${formatSwapAmount(assessment.protocolFee.amount)} ${assessment.protocolFee.asset.ticker}',
      '${'Stashi fee'.tr}: ${formatSwapAmount(assessment.appFee.amount)} ${assessment.appFee.asset.ticker}',
      for (final fee in assessment.networkFees)
        '${fee.kind == SwapFeeKind.withdrawal ? 'Delivery network fee'.tr : 'Blockchain fee'.tr}: ${formatSwapAmount(fee.amount)} ${fee.asset.ticker}',
      if (_walletFundingFee(state) case final fee?)
        '${'Wallet funding network fee'.tr}: ${formatSwapAmount(fee)} ARRR',
      'The protocol fee is included in the service fee. Blockchain fees are additional.'
          .tr,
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
    for (final entry in intent.journal.entries) {
      final label = entry.key.startsWith('funding-')
          ? 'Funding'.tr
          : entry.key.startsWith('fee-')
          ? 'Stashi service fee'.tr
          : entry.key.startsWith('payout-')
          ? 'Delivery'.tr
          : entry.key == 'recoveryDelivery'
          ? 'Recovery'.tr
          : null;
      if (label == null || entry.value is! Map) continue;
      final action = Map<String, dynamic>.from(entry.value as Map);
      final hash = action['txHash'];
      if (action['broadcast'] == true &&
          hash is String &&
          RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
        receipts['$label ${receipts.length + 1}'] = hash;
      }
    }
    return receipts;
  }

  Widget _buildDock(
    SwapViewModelState state,
    SwapViewModel vm,
    bool isAdvanced,
  ) {
    return PrimaryActionDock(
      child: state.step == SwapUiStep.review
          ? LayoutBuilder(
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
                  onPressed: state.isExecuting || state.isQuoting
                      ? null
                      : vm.confirmSwap,
                );
                if (constraints.maxWidth < 400 &&
                    MediaQuery.textScalerOf(context).scale(1) > 1.2) {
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
            )
          : _composeAction(state, vm, isAdvanced),
    );
  }

  Widget _composeAction(
    SwapViewModelState state,
    SwapViewModel vm,
    bool advanced,
  ) {
    final isLimit =
        advanced && state.advancedOrderType == SwapAdvancedOrderType.limit;
    final enabled =
        !state.isQuoting &&
        !state.isExecuting &&
        _destinationAddressOk(state) &&
        state.quote != null &&
        state.quote!.pair == state.pair &&
        state.quote!.side == state.side &&
        (isLimit
            ? vm.hasValidLimitInputs && state.quoteError == null
            : state.payAmountText.trim().isNotEmpty && state.capNotice == null);
    return PButton(
      text: state.fundingSource == SwapFundingSource.externalDeposit
          ? 'Add {ticker}'.trArgs({'ticker': state.payAsset.ticker})
          : advanced
          ? (state.isBuy ? 'Buy ARRR'.tr : 'Sell ARRR'.tr)
          : 'Review swap'.tr,
      fullWidth: true,
      loading: state.isQuoting,
      onPressed: !enabled
          ? null
          : state.fundingSource == SwapFundingSource.externalDeposit
          ? vm.prepareExternalFunding
          : vm.goToReview,
    );
  }

  Widget? _fundingStatus(SwapViewModelState state, SwapViewModel vm) {
    final error = state.fundingBalanceError;
    if (error == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: PSpacing.md),
      child: Row(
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
          TextButton(
            key: const ValueKey('swap-funding-retry'),
            onPressed: state.isLoadingFundingBalance
                ? null
                : () => unawaited(vm.refreshFundingBalances()),
            child: Text('Retry'.tr),
          ),
        ],
      ),
    );
  }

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
              onPressed: () async {
                await ref
                    .read(swapInterfacePreferenceProvider.notifier)
                    .setPreference(
                      entry.$1
                          ? SwapInterfacePreference.advanced
                          : SwapInterfacePreference.simple,
                    );
                vm.setAdvancedOverride(value: entry.$1);
              },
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
    bool compact = false,
  }) {
    final available = state.isBuy
        ? (state.pair.relAsset == SwapAsset.ltc
              ? state.fundingLtcBalance
              : state.fundingVarrrBalance)
        : state.fundingArrrBalance;
    final sources = state.isBuy
        ? [SwapFundingSource.swapBalance, SwapFundingSource.externalDeposit]
        : [SwapFundingSource.wallet, SwapFundingSource.swapBalance];
    final selected = sources.contains(state.fundingSource)
        ? state.fundingSource
        : sources.first;
    String label(SwapFundingSource source) => switch (source) {
      SwapFundingSource.wallet => 'Stashi Wallet'.tr,
      SwapFundingSource.swapBalance => 'Swap balance'.tr,
      SwapFundingSource.externalDeposit => 'Another wallet'.tr,
    };
    final selector = TextButton(
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 44),
        alignment: Alignment.centerLeft,
      ),
      onPressed: state.isExecuting
          ? null
          : () async {
              final choice = await showModalBottomSheet<SwapFundingSource>(
                context: context,
                showDragHandle: true,
                builder: (sheetContext) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Pay from'.tr,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 16),
                        for (final source in sources)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(label(source)),
                            subtitle:
                                source == SwapFundingSource.externalDeposit
                                ? Text(
                                    'Add funds, then choose your final price.'
                                        .tr,
                                  )
                                : null,
                            trailing: source == selected
                                ? const PIcon(Icons.check, size: 20)
                                : null,
                            onTap: () => Navigator.of(sheetContext).pop(source),
                          ),
                      ],
                    ),
                  ),
                ),
              );
              if (mounted && choice != null) vm.setFundingSource(choice);
            },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PIcon(
            Icons.account_balance_wallet_outlined,
            size: 14,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label(selected),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 4),
          const PIcon(Icons.keyboard_arrow_down, size: 16),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final balance = selected == SwapFundingSource.swapBalance
            ? Text(
                '${available == null ? '—' : formatSwapAmount(available)} ${state.payAsset.ticker}',
                style: Theme.of(context).textTheme.bodySmall,
              )
            : null;
        if (constraints.maxWidth < 280 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [selector, ?balance],
          );
        }
        return Row(
          children: [
            Expanded(child: selector),
            ?balance,
          ],
        );
      },
    );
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
