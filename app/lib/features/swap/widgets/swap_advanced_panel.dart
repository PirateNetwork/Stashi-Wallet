import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/ltc_address.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/atoms/p_input.dart';
import '../../../ui/molecules/p_card.dart';
import '../swap_viewmodel.dart';
import 'swap_orderbook_depth.dart';
import 'swap_orderbook_panel.dart';

export 'swap_orderbook_depth.dart';
export 'swap_orderbook_panel.dart'
    show OrderBookViewMode, OrderbookDepthSelectionCallback, SwapOrderBookPanel;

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
    );
    final chart = SwapDepthChart(
      asks: state.orderbookAsks,
      bids: state.orderbookBids,
      pair: state.pair,
    );
    final ticket = _TradeForm(widget: widget);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
        if (constraints.maxWidth >= 1120 && !largeText) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: chart),
              const SizedBox(width: PSpacing.md),
              SizedBox(width: 340, child: book),
              const SizedBox(width: PSpacing.md),
              SizedBox(width: 340, child: ticket),
            ],
          );
        }
        if (constraints.maxWidth >= 800 && !largeText) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    chart,
                    const SizedBox(height: PSpacing.md),
                    book,
                  ],
                ),
              ),
              const SizedBox(width: PSpacing.lg),
              SizedBox(width: 340, child: ticket),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwapSegmentedControl(
              labels: ['Trade'.tr, 'Market depth'.tr],
              selected: _mobileSection,
              onSelected: (value) => setState(() => _mobileSection = value),
            ),
            const SizedBox(height: PSpacing.md),
            if (_mobileSection == 0)
              ticket
            else ...[
              chart,
              const SizedBox(height: PSpacing.md),
              book,
            ],
          ],
        );
      },
    );
  }
}

class SwapSegmentedControl extends StatelessWidget {
  const SwapSegmentedControl({
    required this.labels,
    required this.selected,
    required this.onSelected,
    super.key,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.backgroundElevated,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (var index = 0; index < labels.length; index++)
            Expanded(
              child: Semantics(
                selected: selected == index,
                child: TextButton(
                  onPressed: () => onSelected(index),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: selected == index
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                    backgroundColor: selected == index
                        ? AppColors.backgroundSurface
                        : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    labels[index],
                    textAlign: TextAlign.center,
                    style: PTypography.labelMedium(),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class SwapDepthChart extends StatelessWidget {
  const SwapDepthChart({
    required this.asks,
    required this.bids,
    required this.pair,
    super.key,
  });
  final List<SwapOrderbookLevel> asks;
  final List<SwapOrderbookLevel> bids;
  final SwapPair pair;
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
  Widget build(BuildContext context) => PCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Market depth'.tr,
          style: PTypography.titleMedium(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 6),
        Text(
          'Available ARRR by price · {ticker}'.trArgs({
            'ticker': pair.relTicker,
          }),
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
              height: 220,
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
        const SizedBox(height: 20),
        Text(
          'Live order-book depth, not executed trades. Orders may change before a match.'
              .tr,
          style: PTypography.bodySmall(color: AppColors.textTertiary),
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
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwapSegmentedControl(
            labels: ['Buy ARRR'.tr, 'Sell ARRR'.tr],
            selected: state.isBuy ? 0 : 1,
            onSelected: (index) => widget.onSideChanged(
              index == 0 ? SwapSide.buyArrr : SwapSide.sellArrr,
            ),
          ),
          const SizedBox(height: PSpacing.lg),
          SwapSegmentedControl(
            labels: ['Market'.tr, 'Limit'.tr],
            selected: isLimit ? 1 : 0,
            onSelected: (index) => widget.onOrderTypeChanged(
              index == 0
                  ? SwapAdvancedOrderType.market
                  : SwapAdvancedOrderType.limit,
            ),
          ),
          const SizedBox(height: PSpacing.lg),
          if (widget.fundingControl != null) ...[
            widget.fundingControl!,
            const SizedBox(height: PSpacing.md),
          ],
          if (isLimit) ...[
            PInput(
              label: 'Price ({ticker} per ARRR)'.trArgs({
                'ticker': state.pair.relTicker,
              }),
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
            label: 'Trade amount ({ticker})'.trArgs({'ticker': payAsset}),
            hint: '0',
            value: state.payAmountText,
            onChanged: widget.onPayAmountChanged,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,8}')),
            ],
          ),
          const SizedBox(height: 8),
          if (state.fundingSource != SwapFundingSource.externalDeposit)
            Wrap(
              spacing: 4,
              children: [
                for (final portion in [25, 50, 75, 100])
                  TextButton(
                    onPressed: state.isQuoting || state.isExecuting
                        ? null
                        : widget.onBalancePortion == null
                        ? (portion == 100 ? widget.onMax : null)
                        : () => widget.onBalancePortion!(portion),
                    child: Text(portion == 100 ? 'Max'.tr : '$portion%'),
                  ),
              ],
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
                  style: PTypography.bodySmall(color: AppColors.textSecondary),
                ),
              ],
            ),
          if (!isLimit)
            SwapPriceProtection(
              percent: state.slippagePercent,
              onChanged: widget.onSlippageChanged,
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
          const SizedBox(height: PSpacing.lg),
          Text(
            'Estimated receive'.tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(
            '${state.receiveAmountText.isEmpty ? '—' : state.receiveAmountText} $receiveAsset',
            style: PTypography.heading4(color: AppColors.textPrimary)
                .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          if (widget.feeLabel != null) ...[
            const SizedBox(height: 12),
            Text(
              widget.feeLabel!,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ],
          if (widget.totalDebitLabel != null) ...[
            const SizedBox(height: 12),
            Text(
              '${'Total debit'.tr}: ${widget.totalDebitLabel}',
              style: PTypography.bodyMedium(color: AppColors.textPrimary),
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
          const SizedBox(height: PSpacing.lg),
          if (widget.tradeAction != null) widget.tradeAction!,
          const SizedBox(height: 12),
          Text(
            isLimit
                ? 'Matched proceeds are delivered when the order closes. Cancel the unfilled remainder to settle earlier.'
                      .tr
                : 'Matching is followed by blockchain settlement. Keep Stashi online.'
                      .tr,
            style: PTypography.bodySmall(color: AppColors.textTertiary),
          ),
        ],
      ),
    );
  }
}

class SwapPriceProtection extends StatelessWidget {
  const SwapPriceProtection({
    required this.percent,
    required this.onChanged,
    super.key,
  });
  final double percent;
  final ValueChanged<double> onChanged;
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
        'Price protection · {percent}%'.trArgs({
          'percent': percent.toStringAsFixed(1),
        }),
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
