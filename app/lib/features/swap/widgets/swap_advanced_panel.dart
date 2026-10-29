import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/ltc_address.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/atoms/p_input.dart';
import '../swap_viewmodel.dart';

import 'swap_orderbook_depth.dart';
import 'swap_orderbook_panel.dart';

export 'swap_orderbook_depth.dart';
export 'swap_orderbook_panel.dart'
    show SwapOrderBookPanel, OrderBookViewMode, OrderbookDepthSelectionCallback;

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
    required this.onOrderbookDepthSelected,
    this.relUsdPrice,
    this.averageArrrUsdPriceLabel,
    this.onMax,
    this.tradeAction,
    this.feeLabel,
    this.updatedAt,
    this.marketError,
    this.fundingControl,
    this.onUseDepthAmount,
    this.totalDebitLabel,
    this.onBalancePortion,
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
  final OrderbookDepthSelectionCallback onOrderbookDepthSelected;
  final double? relUsdPrice;
  final String? averageArrrUsdPriceLabel;
  final VoidCallback? onMax;
  final Widget? tradeAction;
  final String? feeLabel;
  final DateTime? updatedAt;
  final String? marketError;
  final Widget? fundingControl;
  final OrderbookDepthSelectionCallback? onUseDepthAmount;
  final String? totalDebitLabel;
  final ValueChanged<int>? onBalancePortion;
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
      onDepthSelected: widget.onOrderbookDepthSelected,
      relUsdPrice: widget.relUsdPrice,
      onUseDepthAmount: widget.onUseDepthAmount,
      embedded: true,
    );
    final chart = SwapDepthChart(
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
      pair: state.pair,
      embedded: true,
    );
    final ticket = _TradeForm(widget: widget);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
        if (constraints.maxWidth >= 1120 && !largeText) {
          return _TerminalSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MarketHeader(state: state),
                Divider(height: 1, color: AppColors.borderSubtle),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: chart),
                    SizedBox(
                      width: 320,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(color: AppColors.borderSubtle),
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
                            left: BorderSide(color: AppColors.borderSubtle),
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
                Divider(height: 1, color: AppColors.borderSubtle),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          chart,
                          Divider(height: 1, color: AppColors.borderSubtle),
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
                labels: ['Order'.tr, 'Order book'.tr, 'Depth'.tr],
                selected: _mobileSection,
                onSelected: (value) => setState(() => _mobileSection = value),
              ),
              Divider(height: 1, color: AppColors.borderSubtle),
              if (_mobileSection == 0)
                ticket
              else if (_mobileSection == 1)
                book
              else
                chart,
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
    color: embedded ? Colors.transparent : AppColors.backgroundSurface,
    shape: embedded
        ? null
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppColors.borderSubtle),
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
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < labels.length; i++)
        Expanded(
          child: Semantics(
            selected: i == selected,
            child: TextButton(
              onPressed: () => onSelected(i),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                foregroundColor: i == selected
                    ? tradingSide
                          ? (i == 0 ? AppColors.success : AppColors.error)
                          : AppColors.textPrimary
                    : AppColors.textTertiary,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                ),
                side: BorderSide.none,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    labels[i],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 2,
                    color: i == selected
                        ? tradingSide
                              ? (i == 0 ? AppColors.success : AppColors.error)
                              : AppColors.textPrimary
                        : Colors.transparent,
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class _MarketHeader extends StatelessWidget {
  const _MarketHeader({required this.state});
  final SwapViewModelState state;
  @override
  Widget build(BuildContext context) {
    final asks =
        state.orderbookAsks
            .where(
              (e) =>
                  e.arrrAmount > Decimal.zero &&
                  e.priceRelPerArrr > Decimal.zero,
            )
            .toList()
          ..sort((a, b) => a.priceRelPerArrr.compareTo(b.priceRelPerArrr));
    final bids =
        state.orderbookBids
            .where(
              (e) =>
                  e.arrrAmount > Decimal.zero &&
                  e.priceRelPerArrr > Decimal.zero,
            )
            .toList()
          ..sort((a, b) => b.priceRelPerArrr.compareTo(a.priceRelPerArrr));
    final mid = asks.isNotEmpty && bids.isNotEmpty
        ? ((asks.first.priceRelPerArrr + bids.first.priceRelPerArrr) /
                  Decimal.fromInt(2))
              .toDecimal(scaleOnInfinitePrecision: 16)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: Wrap(
        spacing: 36,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            state.pair.displayName,
            style: PTypography.titleMedium(color: AppColors.textPrimary),
          ),
          for (final entry in [
            ('Mid-price'.tr, mid, AppColors.textPrimary),
            (
              'Best bid'.tr,
              bids.firstOrNull?.priceRelPerArrr,
              AppColors.success,
            ),
            ('Best ask'.tr, asks.firstOrNull?.priceRelPerArrr, AppColors.error),
          ])
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.$1,
                  style: PTypography.labelSmall(color: AppColors.textTertiary),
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

class SwapDepthChart extends StatelessWidget {
  const SwapDepthChart({
    required this.asks,
    required this.bids,
    required this.pair,
    this.embedded = false,
    super.key,
  });
  final List<SwapOrderbookLevel> asks;
  final List<SwapOrderbookLevel> bids;
  final SwapPair pair;
  final bool embedded;
  List<Decimal> get _prices =>
      [...asks, ...bids]
          .where(
            (row) =>
                row.priceRelPerArrr > Decimal.zero &&
                row.arrrAmount > Decimal.zero,
          )
          .map((row) => row.priceRelPerArrr)
          .toList()
        ..sort();
  @override
  Widget build(BuildContext context) => _TerminalSurface(
    embedded: embedded,
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Depth'.tr,
          style: PTypography.titleMedium(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 6),
        Text(
          'Cumulative ARRR · {ticker}'.trArgs({'ticker': pair.relTicker}),
          style: PTypography.bodySmall(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 24),
        if (asks.isEmpty && bids.isEmpty)
          SizedBox(
            height: 220,
            child: Center(
              child: Text(
                'Depth appears when orders are available.'.tr,
                style: PTypography.bodyMedium(color: AppColors.textTertiary),
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          Semantics(
            label: 'Cumulative order book depth. {bids} bid levels and {asks} ask levels. Open the order book for exact prices and amounts.'
                .trArgs({
                  'bids': bids.length.toString(),
                  'asks': asks.length.toString(),
                }),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).width >= 900 ? 300 : 220,
              child: CustomPaint(
                painter: _DepthPainter(
                  asks: asks,
                  bids: bids,
                  bidColor: AppColors.success,
                  askColor: AppColors.error,
                  gridColor: AppColors.borderSubtle,
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        if (_prices.isNotEmpty) ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(
                swapMarketNumber(_prices.first),
                style: PTypography.labelSmall(color: AppColors.textTertiary),
              ),
              Text(
                swapMarketNumber(_prices.last),
                style: PTypography.labelSmall(color: AppColors.textTertiary),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(
              'Buy orders'.tr,
              style: PTypography.labelSmall(color: AppColors.success),
            ),
            Text(
              'Sell orders'.tr,
              style: PTypography.labelSmall(color: AppColors.error),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Divider(height: 1, color: AppColors.borderSubtle),
        const SizedBox(height: 18),
        Wrap(
          spacing: 36,
          runSpacing: 14,
          children: [
            for (final side in [
              (bids, 'Bid depth'.tr, AppColors.success),
              (asks, 'Ask depth'.tr, AppColors.error),
            ])
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    side.$2,
                    style: PTypography.labelSmall(
                      color: AppColors.textTertiary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${swapMarketNumber(side.$1.where((row) => row.arrrAmount > Decimal.zero && row.priceRelPerArrr > Decimal.zero).fold(Decimal.zero, (sum, row) => sum + row.arrrAmount))} ARRR',
                    style: PTypography.titleSmall(color: side.$3),
                  ),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}

class _DepthPainter extends CustomPainter {
  _DepthPainter({
    required this.asks,
    required this.bids,
    required this.bidColor,
    required this.askColor,
    required this.gridColor,
  });
  final List<SwapOrderbookLevel> asks;
  final List<SwapOrderbookLevel> bids;
  final Color bidColor;
  final Color askColor;
  final Color gridColor;
  @override
  void paint(Canvas canvas, Size size) {
    final valid = [...asks, ...bids]
        .where(
          (level) =>
              level.priceRelPerArrr > Decimal.zero &&
              level.arrrAmount > Decimal.zero,
        )
        .toList();
    if (valid.isEmpty) return;
    final prices = valid.map((row) => row.priceRelPerArrr.toDouble());
    final minPrice = prices.reduce(math.min);
    final maxPrice = prices.reduce(math.max);
    final maxAmount = math.max(
      asks.fold<double>(0, (sum, row) => sum + row.arrrAmount.toDouble()),
      bids.fold<double>(0, (sum, row) => sum + row.arrrAmount.toDouble()),
    );
    if (maxAmount <= 0) return;
    for (var row = 1; row < 5; row++) {
      final y = size.height * row / 5;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = gridColor
          ..strokeWidth = 1,
      );
    }
    for (final isBid in [true, false]) {
      final levels =
          (isBid ? bids : asks)
              .where(
                (row) =>
                    row.arrrAmount > Decimal.zero &&
                    row.priceRelPerArrr > Decimal.zero,
              )
              .toList()
            ..sort(
              (a, b) => isBid
                  ? b.priceRelPerArrr.compareTo(a.priceRelPerArrr)
                  : a.priceRelPerArrr.compareTo(b.priceRelPerArrr),
            );
      if (levels.isEmpty) continue;
      var cumulative = 0.0;
      final path = Path();
      Offset? first;
      Offset? last;
      for (final level in levels) {
        final x = maxPrice == minPrice
            ? size.width / 2
            : ((level.priceRelPerArrr.toDouble() - minPrice) /
                  (maxPrice - minPrice) *
                  size.width);
        final priorY = size.height * (1 - cumulative / maxAmount);
        cumulative += level.arrrAmount.toDouble();
        final point = Offset(x, size.height * (1 - cumulative / maxAmount));
        if (first == null) {
          first = point;
          path.moveTo(point.dx, point.dy);
        } else {
          path
            ..lineTo(x, priorY)
            ..lineTo(point.dx, point.dy);
        }
        last = point;
      }
      final color = isBid ? bidColor : askColor;
      final fill = Path.from(path)
        ..lineTo(last!.dx, size.height)
        ..lineTo(first!.dx, size.height)
        ..close();
      canvas
        ..drawPath(fill, Paint()..color = color.withValues(alpha: 0.1))
        ..drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
    }
  }

  @override
  bool shouldRepaint(_DepthPainter old) =>
      old.asks != asks ||
      old.bids != bids ||
      old.bidColor != bidColor ||
      old.askColor != askColor ||
      old.gridColor != gridColor;
}

class _TradeForm extends StatelessWidget {
  const _TradeForm({required this.widget});
  final SwapAdvancedPanel widget;
  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final isLimit = state.advancedOrderType == SwapAdvancedOrderType.limit;
    final payAsset = state.isBuy ? state.pair.relTicker : 'ARRR';
    final receiveAsset = state.isBuy ? 'ARRR' : state.pair.relTicker;
    final compactTicket =
        MediaQuery.sizeOf(context).width < 800 &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final sideTabs = _TerminalTabs(
      labels: ['Buy'.tr, 'Sell'.tr],
      selected: state.isBuy ? 0 : 1,
      tradingSide: true,
      onSelected: (index) => widget.onSideChanged(
        index == 0 ? SwapSide.buyArrr : SwapSide.sellArrr,
      ),
    );
    final orderType = DropdownButton<SwapAdvancedOrderType>(
      value: state.advancedOrderType,
      isExpanded: true,
      underline: const SizedBox.shrink(),
      items: [
        for (final type in SwapAdvancedOrderType.values)
          DropdownMenuItem(
            value: type,
            child: Text(
              type == SwapAdvancedOrderType.market ? 'Market'.tr : 'Limit'.tr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PTypography.labelMedium(color: AppColors.textPrimary),
            ),
          ),
      ],
      onChanged: (type) {
        if (type != null) widget.onOrderTypeChanged(type);
      },
    );
    return _TerminalSurface(
      embedded: true,
      padding: const EdgeInsets.all(20),
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.focusRing),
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
                      color: AppColors.textTertiary,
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
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,8}')),
                ],
              ),
              const SizedBox(height: PSpacing.md),
            ],
            PInput(
              label: 'Amount'.tr,
              suffixIcon: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  payAsset,
                  style: PTypography.labelSmall(color: AppColors.textSecondary),
                ),
              ),
              hint: '0',
              value: state.payAmountText,
              onChanged: widget.onPayAmountChanged,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,8}')),
              ],
            ),
            const SizedBox(height: 8),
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
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(44, 44),
                            ),
                            onPressed: state.isQuoting || state.isExecuting
                                ? null
                                : widget.onBalancePortion == null
                                ? (portion == 100 ? widget.onMax : null)
                                : () => widget.onBalancePortion!(portion),
                            child: Text(
                              portion == 100 ? 'Max'.tr : '$portion%',
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            if (!state.isBuy && widget.walletBalance != null)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    'Wallet {balance} ARRR'.trArgs({
                      'balance': widget.walletBalance,
                    }),
                    style: PTypography.bodySmall(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            if (!state.isBuy) ...[
              const SizedBox(height: 12),
              PInput(
                label: '{ticker} receiving address'.trArgs({
                  'ticker': state.pair.relTicker,
                }),
                value: state.ltcPayoutAddress,
                onChanged: widget.onLtcAddressChanged,
                monospace: true,
                autocorrect: false,
                enableSuggestions: false,
                errorText:
                    state.pair.relAsset == SwapAsset.ltc &&
                        state.ltcPayoutAddress.isNotEmpty
                    ? checkLtcAddress(state.ltcPayoutAddress).error
                    : null,
                suffixIcon: IconButton(
                  tooltip: 'Paste'.tr,
                  icon: const PIcon(Icons.content_paste, size: 18),
                  onPressed: () async {
                    final pasted = (await Clipboard.getData('text/plain'))?.text
                        ?.trim();
                    if (pasted != null && pasted.isNotEmpty) {
                      widget.onLtcAddressChanged(pasted);
                    }
                  },
                ),
              ),
            ],
            const SizedBox(height: 18),
            Text(
              'You receive'.tr,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            if (largeText) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(
                  state.receiveAmountText.isEmpty
                      ? '—'
                      : state.receiveAmountText,
                  softWrap: false,
                  style: PTypography.heading4(color: AppColors.textPrimary)
                      .copyWith(
                        fontSize: state.receiveAmountText.length > 10 ? 20 : 30,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                receiveAsset,
                style: PTypography.bodyMedium(color: AppColors.textSecondary),
              ),
            ] else
              Text(
                '${state.receiveAmountText.isEmpty ? '—' : state.receiveAmountText} $receiveAsset',
                style: PTypography.heading4(
                  color: AppColors.textPrimary,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            if (compactTicket) ...[
              const SizedBox(height: 14),
              if (widget.totalDebitLabel != null)
                _TicketValue(
                  label: 'Total debit'.tr,
                  value: widget.totalDebitLabel!,
                ),
              const SizedBox(height: 18),
              if (widget.tradeAction != null) widget.tradeAction!,
            ],
            const SizedBox(height: 18),
            Divider(height: 1, color: AppColors.borderSubtle),
            if (widget.fundingControl != null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                title: _TicketValue(
                  label: 'Pay from'.tr,
                  value: switch (state.fundingSource) {
                    SwapFundingSource.wallet => 'Stashi Wallet'.tr,
                    SwapFundingSource.swapBalance => 'Swap balance'.tr,
                    SwapFundingSource.externalDeposit => 'Another wallet'.tr,
                  },
                ),
                children: [widget.fundingControl!],
              ),
            if (!isLimit)
              SwapPriceProtection(
                percent: state.slippagePercent,
                onChanged: widget.onSlippageChanged,
                compact: true,
              ),
            if (widget.feeLabel != null)
              ExpansionTile(
                dense: true,
                tilePadding: EdgeInsets.zero,
                title: _TicketValue(
                  label: state.quote?.plan.feeAssessment == null
                      ? 'Fees'.tr
                      : 'Service fee'.tr,
                  value: state.quote?.plan.feeAssessment == null
                      ? 'After funding'.tr
                      : '${formatSwapAmount(state.quote!.plan.feeAssessment!.totalServiceFee.amount)} $payAsset',
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(
                        widget.feeLabel!,
                        style: PTypography.bodySmall(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (!compactTicket && widget.totalDebitLabel != null) ...[
              const SizedBox(height: 12),
              _TicketValue(
                label: 'Total debit'.tr,
                value: widget.totalDebitLabel!,
              ),
            ],
            if (widget.averageArrrUsdPriceLabel != null) ...[
              const SizedBox(height: 8),
              Text(
                widget.averageArrrUsdPriceLabel!,
                style: PTypography.bodySmall(color: AppColors.textTertiary),
              ),
            ],
            if (state.quoteError != null || state.capNotice != null) ...[
              const SizedBox(height: 12),
              Text(
                state.quoteError ?? state.capNotice!,
                style: PTypography.bodySmall(
                  color: state.quoteError != null
                      ? AppColors.error
                      : AppColors.warning,
                ),
              ),
            ],
            if (!compactTicket) ...[
              const SizedBox(height: PSpacing.lg),
              if (widget.tradeAction != null) widget.tradeAction!,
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
        style: PTypography.bodySmall(color: AppColors.textSecondary),
      );
      final valueText = Text(
        value,
        textAlign: TextAlign.right,
        style: PTypography.bodySmall(color: AppColors.textPrimary)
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
    this.compact = false,
    super.key,
  });
  final double percent;
  final ValueChanged<double> onChanged;
  final bool compact;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () async {
        final value = await showDialog<double>(
          context: context,
          builder: (context) => _PriceProtectionDialog(percent: percent),
        );
        if (value != null) onChanged(value);
      },
      icon: const PIcon(Icons.tune_rounded, size: 16),
      label: Text(
        (compact ? 'Slippage · {percent}%' : 'Price protection · {percent}%')
            .trArgs({'percent': percent.toStringAsFixed(1)}),
      ),
    ),
  );
}

class _PriceProtectionDialog extends StatefulWidget {
  const _PriceProtectionDialog({required this.percent});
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
              for (final value in [0.5, 1.0, 2.0, 5.0])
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
            style: PTypography.bodySmall(color: AppColors.textSecondary),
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
            style: PTypography.bodySmall(color: AppColors.warning),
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
          if (value == null || !value.isFinite || value < 0.5 || value > 25) {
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
