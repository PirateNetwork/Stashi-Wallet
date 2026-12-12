import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../core/swaps/swap_market_snapshot.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/themes/wallet_palette.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/atoms/p_input.dart';
import '../swap_viewmodel.dart';

import 'swap_orderbook_depth.dart';
import 'swap_orderbook_panel.dart';
import 'swap_asset_icon.dart';
import 'swap_balance_portion.dart';
import 'swap_dropdown.dart';
import 'swap_market_chart.dart';
import 'swap_market_colors.dart';
import 'swap_receiving_address.dart';
import 'swap_execution_summary.dart';

export 'swap_orderbook_depth.dart';
export 'swap_orderbook_panel.dart' show SwapOrderBookPanel, OrderBookViewMode;

class SwapAdvancedPanel extends StatefulWidget {
  const SwapAdvancedPanel({
    required this.state,
    required this.walletBalance,
    required this.onPayAmountChanged,
    required this.onLtcAddressChanged,
    required this.onSlippageChanged,
    required this.onLimitPriceChanged,
    required this.onOrderTypeChanged,
    required this.onSideChanged,
    required this.onOrderbookLevelSelected,
    this.tradeRateLabel,
    this.onMax,
    this.tradeAction,
    this.feeLabel,
    this.updatedAt,
    this.marketError,
    this.onRefreshMarket,
    this.onRetryQuote,
    this.fundingControl,
    this.fundingStatus,
    this.totalDebitLabel,
    this.paymentTotalTitle,
    this.onBalancePortion,
    this.onUseSwapReceivingAddressChanged,
    super.key,
  });
  final SwapViewModelState state;
  final String? walletBalance;
  final ValueChanged<String> onPayAmountChanged;
  final ValueChanged<String> onLtcAddressChanged;
  final ValueChanged<double> onSlippageChanged;
  final ValueChanged<String> onLimitPriceChanged;
  final ValueChanged<SwapAdvancedOrderType> onOrderTypeChanged;
  final ValueChanged<SwapSide> onSideChanged;
  final ValueChanged<SwapOrderbookSelection> onOrderbookLevelSelected;
  final String? tradeRateLabel;
  final VoidCallback? onMax;
  final Widget? tradeAction;
  final String? feeLabel;
  final DateTime? updatedAt;
  final String? marketError;
  final VoidCallback? onRefreshMarket;
  final VoidCallback? onRetryQuote;
  final Widget? fundingControl;
  final Widget? fundingStatus;
  final String? totalDebitLabel;
  final String? paymentTotalTitle;
  final ValueChanged<int>? onBalancePortion;
  final ValueChanged<bool>? onUseSwapReceivingAddressChanged;
  @override
  State<SwapAdvancedPanel> createState() => _SwapAdvancedPanelState();
}

class _SwapAdvancedPanelState extends State<SwapAdvancedPanel> {
  int _mobileSection = 0;
  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final book = SwapOrderBookPanel(
      pair: state.pair,
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
      isLoading: state.isLoadingOrderbook,
      updatedAt: widget.updatedAt,
      error: widget.marketError,
      onRefresh: widget.onRefreshMarket,
      onLevelSelected: widget.onOrderbookLevelSelected,
      embedded: true,
    );
    final chart = SwapMarketChart(
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
      pair: state.pair,
      embedded: true,
      updatedAt: state.orderbookUpdatedAt,
      error: widget.marketError,
    );
    final ticket = _TradeForm(widget: widget);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
        if (constraints.maxWidth >= 1280 && !largeText) {
          return _TerminalSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MarketHeader(state: state),
                Divider(height: 1, color: AppColors.of(context).borderSubtle),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: chart),
                    SizedBox(
                      width: 400,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: AppColors.of(context).borderSubtle,
                            ),
                          ),
                        ),
                        child: book,
                      ),
                    ),
                    SizedBox(
                      width: 360,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: AppColors.of(context).borderSubtle,
                            ),
                          ),
                        ),
                        child: ticket,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }
        if (constraints.maxWidth >= 800 && !largeText) {
          return _TerminalSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MarketHeader(state: state),
                Divider(height: 1, color: AppColors.of(context).borderSubtle),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          chart,
                          Divider(
                            height: 1,
                            color: AppColors.of(context).borderSubtle,
                          ),
                          book,
                        ],
                      ),
                    ),
                    SizedBox(width: 360, child: ticket),
                  ],
                ),
              ],
            ),
          );
        }
        return _TerminalSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TerminalTabs(
                labels: ['Order'.tr, 'Order book'.tr, 'Chart'.tr],
                selected: _mobileSection,
                onSelected: (value) => setState(() => _mobileSection = value),
              ),
              Divider(height: 1, color: AppColors.of(context).borderSubtle),
              if (_mobileSection == 0)
                ticket
              else if (_mobileSection == 1)
                book,
              Visibility(
                visible: _mobileSection == 2,
                maintainState: true,
                child: chart,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TerminalSurface extends StatelessWidget {
  const _TerminalSurface({
    required this.child,
    this.embedded = false,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final bool embedded;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Material(
    color: embedded
        ? Colors.transparent
        : AppColors.of(context).backgroundSurface,
    shape: embedded
        ? null
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppColors.of(context).borderSubtle),
          ),
    clipBehavior: embedded ? Clip.none : Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class _TerminalTabs extends StatelessWidget {
  const _TerminalTabs({
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.tradingSide = false,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final bool tradingSide;
  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tabs = [
      for (var index = 0; index < labels.length; index++)
        Semantics(
          selected: index == selected,
          child: TextButton(
            onPressed: () => onSelected(index),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              foregroundColor: index != selected
                  ? colors.textSecondary
                  : tradingSide
                  ? (index == 0
                        ? SwapMarketColors.of(context).buy
                        : SwapMarketColors.of(context).sell)
                  : colors.textPrimary,
              backgroundColor: tradingSide && index == selected
                  ? (index == 0
                            ? SwapMarketColors.of(context).buy
                            : SwapMarketColors.of(context).sell)
                        .withValues(alpha: 0.10)
                  : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              side: BorderSide.none,
            ),
            child: Container(
              padding: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    width: 2,
                    color: index != selected
                        ? Colors.transparent
                        : tradingSide
                        ? (index == 0
                              ? SwapMarketColors.of(context).buy
                              : SwapMarketColors.of(context).sell)
                        : colors.textPrimary,
                  ),
                ),
              ),
              child: Text(
                labels[index],
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
    ];
    if (tradingSide) {
      return Row(children: [for (final tab in tabs) Expanded(child: tab)]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Wrap(children: tabs),
    );
  }
}

class _MarketHeader extends StatelessWidget {
  const _MarketHeader({required this.state});
  final SwapViewModelState state;
  @override
  Widget build(BuildContext context) {
    final market = SwapMarketSnapshot.fromLevels(
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: Wrap(
        spacing: 36,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwapPairIcons(pair: state.pair),
              const SizedBox(width: PSpacing.sm),
              Text(
                state.pair.displayName,
                style: PTypography.titleMedium(
                  color: AppColors.of(context).textPrimary,
                ),
              ),
            ],
          ),
          for (final entry in [
            if (market.midPrice != null)
              (
                'Mid-price'.tr,
                market.midPrice,
                AppColors.of(context).textPrimary,
              ),
            ('Best bid'.tr, market.bestBid, SwapMarketColors.of(context).buy),
            ('Best ask'.tr, market.bestAsk, SwapMarketColors.of(context).sell),
          ])
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.$1,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  entry.$2 == null ? '—' : swapMarketNumber(entry.$2!),
                  style: PTypography.bodyMedium(color: entry.$3).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TradeForm extends StatelessWidget {
  const _TradeForm({required this.widget});
  final SwapAdvancedPanel widget;
  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final shortfall = state.swapBalanceShortfall;
    final marketColors = SwapMarketColors.of(context);
    final actionColor = state.isBuy ? marketColors.buy : marketColors.sell;
    final theme = Theme.of(context);
    final tradeAction = widget.tradeAction == null || shortfall != null
        ? widget.tradeAction
        : Theme(
            data: theme.copyWith(
              extensions: [
                ...theme.extensions.values.where(
                  (value) => value is! WalletPalette,
                ),
                AppColors.of(context).copyWith(
                  gradientAStart: actionColor,
                  gradientAEnd: actionColor,
                  textOnAccent: marketColors.actionForeground,
                ),
              ],
            ),
            child: widget.tradeAction!,
          );
    final isLimit = state.advancedOrderType == SwapAdvancedOrderType.limit;
    final payAsset = state.isBuy ? state.pair.relTicker : 'ARRR';
    final receiveAsset = state.isBuy ? 'ARRR' : state.pair.relTicker;
    final protection = SwapPriceProtection(
      percent: state.slippagePercent,
      onChanged: widget.onSlippageChanged,
      notice: state.capNotice,
      payAsset: payAsset,
      onPayAmountChanged: widget.onPayAmountChanged,
      compact: true,
    );
    final availableLabel = switch (state.fundingSource) {
      SwapFundingSource.wallet when widget.walletBalance != null =>
        'Wallet {balance} ARRR'.trArgs({'balance': widget.walletBalance}),
      SwapFundingSource.swapBalance when state.paySwapBalance != null =>
        'Available for swaps: {amount} {ticker}'.trArgs({
          'amount': formatSwapAmount(state.paySwapBalance!),
          'ticker': payAsset,
        }),
      _ => null,
    };
    final compactTicket =
        MediaQuery.sizeOf(context).width < 800 &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final feeAssessment = state.quote?.plan.feeAssessment;
    final showFees =
        shortfall == null &&
        (widget.feeLabel != null ||
            state.isQuoting ||
            state.payAmountText.trim().isNotEmpty);
    final receiveAmount = shortfall != null || state.receiveAmountText.isEmpty
        ? '—'
        : state.receiveAmountText;
    final warningBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: AppColors.of(context).warning),
    );
    final amountInput = PInput(
      label: 'Amount'.tr,
      suffixIcon: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          payAsset,
          style: PTypography.labelSmall(
            color: AppColors.of(context).textSecondary,
          ),
        ),
      ),
      hint: '0',
      value: state.payAmountText,
      onChanged: widget.onPayAmountChanged,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,8}')),
      ],
    );
    final sideTabs = _TerminalTabs(
      labels: ['Buy'.tr, 'Sell'.tr],
      selected: state.isBuy ? 0 : 1,
      tradingSide: true,
      onSelected: (index) => widget.onSideChanged(
        index == 0 ? SwapSide.buyArrr : SwapSide.sellArrr,
      ),
    );
    final orderType = SwapDropdown<SwapAdvancedOrderType>(
      label: 'Order type'.tr,
      value: state.advancedOrderType,
      items: [
        for (final type in SwapAdvancedOrderType.values)
          DropdownMenuItem(
            value: type,
            child: Text(
              type == SwapAdvancedOrderType.market ? 'Market'.tr : 'Limit'.tr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PTypography.labelMedium(
                color: AppColors.of(context).textPrimary,
              ),
            ),
          ),
      ],
      onChanged: widget.onOrderTypeChanged,
    );
    return _TerminalSurface(
      embedded: true,
      padding: const EdgeInsets.all(20),
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.of(context).borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.of(context).borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.of(context).focusRing),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (MediaQuery.textScalerOf(context).scale(1) > 1.3) ...[
              sideTabs,
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(width: 132, child: orderType),
              ),
            ] else
              Row(
                children: [
                  Expanded(child: sideTabs),
                  const SizedBox(width: 20),
                  SizedBox(width: 104, child: orderType),
                ],
              ),
            const SizedBox(height: 20),
            if (isLimit) ...[
              PInput(
                label: 'Price'.tr,
                suffixIcon: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    '${state.pair.relTicker}/ARRR',
                    style: PTypography.labelSmall(
                      color: AppColors.of(context).textTertiary,
                    ),
                  ),
                ),
                value: state.limitPriceText,
                hint: '0',
                errorText: state.limitPriceError,
                onChanged: widget.onLimitPriceChanged,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(
                    RegExp('^\\d*\\.?\\d{0,$swapLimitPriceDecimals}'),
                  ),
                ],
              ),
              const SizedBox(height: PSpacing.md),
            ],
            Builder(
              builder: (context) {
                final inputTheme = Theme.of(context);
                return Theme(
                  data: shortfall == null
                      ? inputTheme
                      : inputTheme.copyWith(
                          inputDecorationTheme: inputTheme.inputDecorationTheme
                              .copyWith(
                                enabledBorder: warningBorder,
                                focusedBorder: warningBorder,
                              ),
                        ),
                  child: amountInput,
                );
              },
            ),
            const SizedBox(height: 8),
            if (isLimit && state.quote != null) ...[
              SwapExecutionSummary(plan: state.quote!.plan),
              const SizedBox(height: 8),
            ],
            if (state.fundingSource != SwapFundingSource.externalDeposit)
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns =
                      MediaQuery.textScalerOf(context).scale(1) > 1.3 ? 2 : 4;
                  final width =
                      (constraints.maxWidth - 8 * (columns - 1)) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final portion in [25, 50, 75, 100])
                        SizedBox(
                          width: width,
                          child: SwapBalancePortionButton(
                            percent: portion,
                            pending:
                                state.pendingQuickAmount?.percent == portion,
                            suggested: shortfall != null && portion == 100,
                            selected: state.isMaxApplied && portion == 100,
                            onPressed:
                                (state.isQuoting && shortfall == null) ||
                                    state.isExecuting
                                ? null
                                : widget.onBalancePortion == null
                                ? (portion == 100 ? widget.onMax : null)
                                : () => widget.onBalancePortion!(portion),
                          ),
                        ),
                    ],
                  );
                },
              ),
            if (shortfall != null) ...[
              const SizedBox(height: PSpacing.xs),
              SwapBalanceShortfallNotice(shortfall: shortfall),
              const SizedBox(height: PSpacing.xs),
            ],
            if (availableLabel != null)
              Text(
                availableLabel,
                style: PTypography.bodySmall(
                  color: AppColors.of(context).textSecondary,
                ),
              ),
            if (!state.isBuy) ...[
              const SizedBox(height: 12),
              SwapReceivingAddress(
                asset: state.pair.relAsset,
                useSwapBalance: state.useSwapReceivingAddress,
                address: state.ltcPayoutAddress,
                enabled: !state.isExecuting,
                onUseSwapBalanceChanged:
                    widget.onUseSwapReceivingAddressChanged ?? (_) {},
                onAddressChanged: widget.onLtcAddressChanged,
              ),
            ],
            const SizedBox(height: 18),
            Text(
              'You receive'.tr,
              style: PTypography.bodySmall(
                color: AppColors.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            if (largeText) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(
                  receiveAmount,
                  softWrap: false,
                  style:
                      PTypography.heading4(
                        color: AppColors.of(context).textPrimary,
                      ).copyWith(
                        fontSize: receiveAmount.length > 10 ? 20 : 30,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                receiveAsset,
                style: PTypography.bodyMedium(
                  color: AppColors.of(context).textSecondary,
                ),
              ),
            ] else
              Text(
                '$receiveAmount $receiveAsset',
                style: PTypography.heading4(
                  color: AppColors.of(context).textPrimary,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            if (widget.fundingStatus != null) widget.fundingStatus!,
            if (!isLimit && state.capNotice != null) protection,
            if (compactTicket) ...[
              const SizedBox(height: 14),
              if (widget.totalDebitLabel != null)
                _TicketValue(
                  label: widget.paymentTotalTitle ?? 'Total you pay'.tr,
                  value: widget.totalDebitLabel!,
                ),
              const SizedBox(height: 18),
              ?tradeAction,
            ],
            const SizedBox(height: 18),
            Divider(height: 1, color: AppColors.of(context).borderSubtle),
            if (widget.fundingControl != null) widget.fundingControl!,
            if (!isLimit && state.capNotice == null) protection,
            if (showFees)
              ExpansionTile(
                key: PageStorageKey(
                  'trade-fees-${state.pair.name}-${state.side.name}',
                ),
                maintainState: true,
                enabled: widget.feeLabel != null || state.isQuoting,
                dense: true,
                tilePadding: EdgeInsets.zero,
                title: _TicketValue(
                  label: feeAssessment == null ? 'Fees'.tr : 'Service fee'.tr,
                  value: state.isQuoting
                      ? 'Estimating…'.tr
                      : state.quote == null
                      ? (state.quoteError == null ? '—' : 'Unavailable'.tr)
                      : feeAssessment == null
                      ? 'After funding'.tr
                      : '${formatSwapAmount(feeAssessment.totalServiceFee.amount)} $payAsset',
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: state.isQuoting
                          ? const LinearProgressIndicator(minHeight: 2)
                          : widget.feeLabel == null
                          ? null
                          : Text(
                              widget.feeLabel!,
                              style: PTypography.bodySmall(
                                color: AppColors.of(context).textSecondary,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            if (!compactTicket && widget.totalDebitLabel != null) ...[
              const SizedBox(height: 12),
              _TicketValue(
                label: widget.paymentTotalTitle ?? 'Total you pay'.tr,
                value: widget.totalDebitLabel!,
              ),
            ],
            if (widget.tradeRateLabel != null) ...[
              const SizedBox(height: 8),
              _TicketValue(
                label: isLimit ? 'Limit price'.tr : 'Estimated rate'.tr,
                value: widget.tradeRateLabel!,
              ),
            ],
            if (state.quoteError != null) ...[
              const SizedBox(height: 12),
              Text(
                state.quoteError!,
                style: PTypography.bodySmall(
                  color: AppColors.of(context).error,
                ),
              ),
            ],
            if (state.quoteError != null &&
                state.quote == null &&
                !state.isQuoting &&
                state.payAmountText.trim().isNotEmpty &&
                widget.onRetryQuote != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: widget.onRetryQuote,
                  child: Text('Retry'.tr),
                ),
              ),
            if (!compactTicket) ...[
              const SizedBox(height: PSpacing.lg),
              ?tradeAction,
            ],
          ],
        ),
      ),
    );
  }
}

class _TicketValue extends StatelessWidget {
  const _TicketValue({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelText = Text(
        label,
        style: PTypography.bodySmall(
          color: AppColors.of(context).textSecondary,
        ),
      );
      final valueText = Text(
        value,
        textAlign: TextAlign.right,
        style: PTypography.bodySmall(color: AppColors.of(context).textPrimary)
            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      );
      if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [labelText, const SizedBox(height: 4), valueText],
        );
      }
      return Row(
        children: [
          Expanded(child: labelText),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: valueText),
        ],
      );
    },
  );
}

class SwapPriceProtection extends StatelessWidget {
  const SwapPriceProtection({
    required this.percent,
    required this.onChanged,
    this.notice,
    required this.payAsset,
    required this.onPayAmountChanged,
    this.compact = false,
    super.key,
  });
  final double percent;
  final ValueChanged<double> onChanged;
  final bool compact;
  final SwapDepthNotice? notice;
  final String payAsset;
  final ValueChanged<String> onPayAmountChanged;

  Future<void> _edit(BuildContext context) async {
    final value = await showDialog<double>(
      context: context,
      builder: (context) => _PriceProtectionDialog(
        percent: percent,
        nextOffer: notice?.fullAmountLimitPercent?.toDouble(),
      ),
    );
    if (context.mounted && value != null) onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final depth = notice;
    final limit = percent.toStringAsFixed(1);
    if (depth == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _edit(context),
          icon: const PIcon(Icons.tune_rounded, size: 16),
          label: Text(
            (compact
                    ? 'Slippage · {percent}%'
                    : 'Price protection · {percent}%')
                .trArgs({'percent': limit}),
          ),
        ),
      );
    }

    final colors = AppColors.of(context);
    final amount = formatSwapAmount(depth.payAmount);
    final next = depth.fullAmountLimitPercent;
    return Container(
      margin: const EdgeInsets.only(top: PSpacing.md),
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: colors.selectedBackground,
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PIcon(Icons.tune_rounded, size: 18, color: colors.textPrimary),
              const SizedBox(width: PSpacing.sm),
              Expanded(
                child: Text(
                  '{amount} within your {percent}% limit'.trArgs({
                    'amount': '$amount $payAsset',
                    'percent': limit,
                  }),
                  style: PTypography.bodyMedium(color: colors.textPrimary)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: PSpacing.sm),
          Text(
            next != null
                ? 'The next offer needs a {percent}% limit. A higher limit can mean a worse price.'
                      .trArgs({'percent': next.toStringAsFixed(1)})
                : depth.balancePercent != null
                ? 'Amount reduced to what the order book can fill within your slippage limit.'
                      .tr
                : 'Current offers cannot fill the full amount. Try a smaller swap or a limit order.'
                      .tr,
            style: PTypography.bodySmall(color: colors.textSecondary),
          ),
          const SizedBox(height: PSpacing.md),
          Wrap(
            spacing: PSpacing.sm,
            runSpacing: PSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (depth.balancePercent == null)
                PButton(
                  size: PButtonSize.small,
                  onPressed: () => onPayAmountChanged(amount),
                  text: 'Use available amount'.tr,
                ),
              PButton(
                size: PButtonSize.small,
                variant: PButtonVariant.outline,
                onPressed: () => _edit(context),
                text: 'Adjust limit'.tr,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PriceProtectionDialog extends StatefulWidget {
  const _PriceProtectionDialog({required this.percent, this.nextOffer});
  final double? nextOffer;
  final double percent;
  @override
  State<_PriceProtectionDialog> createState() => _PriceProtectionDialogState();
}

class _PriceProtectionDialogState extends State<_PriceProtectionDialog> {
  late final _controller = TextEditingController(
    text: widget.percent.toStringAsFixed(1),
  );
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    title: Text('Price protection'.tr),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Maximum price movement you allow before matching. A higher limit can result in a worse price.'
                .tr,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final value in (<double>{
                0.5,
                1,
                2,
                5,
                ?widget.nextOffer,
              }.toList()..sort()))
                PButton(
                  text: '$value%',
                  variant: value == double.tryParse(_controller.text)
                      ? PButtonVariant.soft
                      : PButtonVariant.outline,
                  onPressed: () {
                    setState(() {
                      _controller.text = value.toStringAsFixed(1);
                      _error = null;
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Current limit: {percent}%'.trArgs({
              'percent': widget.percent.toStringAsFixed(1),
            }),
            style: PTypography.bodySmall(
              color: AppColors.of(context).textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            onChanged: (_) => setState(() => _error = null),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Custom limit (%)'.tr,
              errorText: _error,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,1}')),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Large limits expose you to worse execution prices. Consider a limit order instead.'
                .tr,
            style: PTypography.bodySmall(color: AppColors.of(context).warning),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text('Cancel'.tr),
      ),
      TextButton(
        onPressed: () {
          final value = double.tryParse(_controller.text);
          if (value == null ||
              !value.isFinite ||
              value < 0.5 ||
              value > maxSwapSlippagePercent) {
            setState(() => _error = 'Enter a value from 0.5 to 25.'.tr);
            return;
          }
          Navigator.pop(context, value);
        },
        child: Text('Apply limit'.tr),
      ),
    ],
  );
}
