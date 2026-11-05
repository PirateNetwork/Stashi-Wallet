import 'dart:async';
import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_icon.dart';
import 'swap_orderbook_depth.dart';
import 'swap_orderbook_preferences.dart';

enum OrderBookViewMode { both, bidsOnly, asksOnly }

typedef OrderbookDepthSelectionCallback = void Function({
  required SwapSide side,
  required Decimal priceRelPerArrr,
  required Decimal payAmount,
});

class SwapOrderBookPanel extends StatefulWidget {
  const SwapOrderBookPanel({
    required this.pair,
    required this.asks,
    required this.bids,
    required this.isLoading,
    this.onDepthSelected,
    this.relUsdPrice,
    this.updatedAt,
    this.error,
    this.onUseDepthAmount,
    this.embedded = false,
    this.preferenceStore,
    super.key,
  });
  final SwapPair pair;
  final List<SwapOrderbookLevel> asks;
  final List<SwapOrderbookLevel> bids;
  final bool isLoading;
  final OrderbookDepthSelectionCallback? onDepthSelected;
  final double? relUsdPrice;
  final DateTime? updatedAt;
  final String? error;
  final OrderbookDepthSelectionCallback? onUseDepthAmount;
  final bool embedded;
  final SwapOrderbookPreferenceStore? preferenceStore;
  @override
  State<SwapOrderBookPanel> createState() => _SwapOrderBookPanelState();
}

class _SwapOrderBookPanelState extends State<SwapOrderBookPanel> {
  Decimal? _preferredTick;
  late SwapOrderbookPreferenceStore _preferences;
  var _preferenceGeneration = 0;
  OrderBookViewMode _mode = OrderBookViewMode.both;
  ({SwapDepthLevel row, bool bid})? _selectedDepth;

  @override
  void initState() {
    super.initState();
    _preferences = widget.preferenceStore ?? swapOrderbookPreferenceStore;
    unawaited(_restoreGrouping());
  }

  Future<void> _restoreGrouping() async {
    final generation = ++_preferenceGeneration;
    final pair = widget.pair;
    try {
      final saved = await _preferences.read(pair);
      if (!mounted ||
          generation != _preferenceGeneration ||
          widget.pair != pair) {
        return;
      }
      setState(() {
        _preferredTick = saved;
        _selectedDepth = null;
      });
    } catch (_) {
      // Display preferences never prevent opening or using the order book.
    }
  }

  void _selectGrouping(Decimal tick) {
    ++_preferenceGeneration;
    Tooltip.dismissAllToolTips();
    setState(() {
      _preferredTick = tick;
      _selectedDepth = null;
    });
    unawaited(_preferences.write(widget.pair, tick).catchError((Object _) {}));
  }

  @override
  void didUpdateWidget(SwapOrderBookPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pair != widget.pair ||
        oldWidget.preferenceStore != widget.preferenceStore) {
      _preferredTick = null;
      _preferences = widget.preferenceStore ?? swapOrderbookPreferenceStore;
      unawaited(_restoreGrouping());
    }
    if (oldWidget.pair != widget.pair ||
        oldWidget.asks != widget.asks ||
        oldWidget.bids != widget.bids) {
      _selectedDepth = null;
      Tooltip.dismissAllToolTips();
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = swapOrderbookGroupingSteps(
      asks: widget.asks,
      bids: widget.bids,
    );
    final preferred = _preferredTick ?? Decimal.parse('0.000001');
    final tick = steps.lastWhere(
      (step) => step <= preferred,
      orElse: () => steps.first,
    );
    final asks = aggregateSwapDepth(widget.asks, tick, isBid: false);
    final bids = aggregateSwapDepth(widget.bids, tick, isBid: true);
    final visibleAsks = asks.take(20).toList().reversed.toList();
    final visibleBids = bids.take(20).toList();
    final stale =
        widget.error != null ||
        (widget.updatedAt != null &&
            DateTime.now().toUtc().difference(widget.updatedAt!.toUtc()) >
                const Duration(seconds: 45));
    final selectedRows = switch (_mode) {
      OrderBookViewMode.both => [...visibleAsks, ...visibleBids],
      OrderBookViewMode.asksOnly => visibleAsks,
      OrderBookViewMode.bidsOnly => visibleBids,
    };
    final maxDepth = selectedRows.fold<Decimal>(
      Decimal.zero,
      (value, row) =>
          row.cumulativeAmount > value ? row.cumulativeAmount : value,
    );
    final bestAsk = widget.asks
        .where(
          (level) =>
              level.priceRelPerArrr > Decimal.zero &&
              level.arrrAmount > Decimal.zero,
        )
        .fold<Decimal?>(
          null,
          (price, row) => price == null || row.priceRelPerArrr < price
              ? row.priceRelPerArrr
              : price,
        );
    final bestBid = widget.bids
        .where(
          (level) =>
              level.priceRelPerArrr > Decimal.zero &&
              level.arrrAmount > Decimal.zero,
        )
        .fold<Decimal?>(
          null,
          (price, row) => price == null || row.priceRelPerArrr > price
              ? row.priceRelPerArrr
              : price,
        );
    final mid = bestAsk != null && bestBid != null
        ? ((bestAsk + bestBid) / Decimal.fromInt(2)).toDecimal(
            scaleOnInfinitePrecision: 16,
          )
        : null;
    return _OrderBookSurface(
      embedded: widget.embedded,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _controls(context, tick, steps, stale),
          if (widget.isLoading) const LinearProgressIndicator(minHeight: 2),
          if (widget.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                widget.error!,
                style: PTypography.bodySmall(color: AppColors.warning),
              ),
            ),
          const SizedBox(height: 8),
          _columnHeaders(),
          const SizedBox(height: 8),
          if (asks.isEmpty && bids.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(
                widget.isLoading
                    ? 'Loading orders…'.tr
                    : 'No available orders'.tr,
                textAlign: TextAlign.center,
                style: PTypography.bodyMedium(color: AppColors.textSecondary),
              ),
            )
          else ...[
            if (_mode != OrderBookViewMode.bidsOnly)
              _rows(visibleAsks, false, maxDepth, stale),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        mid == null ? '—' : swapMarketNumber(mid),
                        style:
                            PTypography.titleMedium(
                              color: AppColors.textPrimary,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                      Text(
                        'Mid-price'.tr,
                        style: PTypography.bodySmall(
                          color: AppColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                  if (bestAsk != null && bestBid != null)
                    Text(
                      'Spread {amount} {ticker}'.trArgs({
                        'amount': swapMarketNumber(bestAsk - bestBid),
                        'ticker': widget.pair.relTicker,
                      }),
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            if (_mode != OrderBookViewMode.asksOnly)
              _rows(visibleBids, true, maxDepth, stale),
          ],
          const SizedBox(height: 8),
          if (_selectedDepth != null) ...[
            const SizedBox(height: 12),
            _depthDetails(_selectedDepth!.row, _selectedDepth!.bid, stale),
          ],
        ],
      ),
    );
  }

  Widget _controls(
    BuildContext context,
    Decimal tick,
    List<Decimal> steps,
    bool stale,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked =
          constraints.maxWidth < 240 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final title = Text(
        'Order book'.tr,
        style: PTypography.titleMedium(color: AppColors.textPrimary),
      );
      final status = Text(
        stale
            ? 'Market data is stale'.tr
            : widget.isLoading
            ? 'Refreshing…'.tr
            : widget.updatedAt == null
            ? 'Snapshot'.tr
            : 'Updated {time}'.trArgs({
                'time': TimeOfDay.fromDateTime(widget.updatedAt!.toLocal())
                    .format(context),
              }),
        style: PTypography.bodySmall(
          color: stale ? AppColors.warning : AppColors.textTertiary,
        ),
      );
      final sides = Tooltip(
        message: 'Order book sides'.tr,
        child: DropdownButton<OrderBookViewMode>(
          value: _mode,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          icon: const PIcon(Icons.expand_more, size: 16),
          items: [
            for (final mode in OrderBookViewMode.values)
              DropdownMenuItem(
                value: mode,
                child: Text(switch (mode) {
                  OrderBookViewMode.both => 'Both sides'.tr,
                  OrderBookViewMode.bidsOnly => 'Bids'.tr,
                  OrderBookViewMode.asksOnly => 'Asks'.tr,
                }, style: PTypography.labelSmall()),
              ),
          ],
          onChanged: (mode) {
            if (mode == null) return;
            Tooltip.dismissAllToolTips();
            setState(() {
              _mode = mode;
              _selectedDepth = null;
            });
          },
        ),
      );
      final grouping = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Price grouping'.tr,
            style: PTypography.labelSmall(color: AppColors.textSecondary),
          ),
          Semantics(
            label: 'Price grouping'.tr,
            child: DropdownButton<Decimal>(
              key: const ValueKey('swap-orderbook-grouping'),
              value: tick,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              icon: const PIcon(Icons.expand_more, size: 16),
              items: [
                for (final step in steps)
                  DropdownMenuItem(
                    value: step,
                    child: Text(
                      step.toString(),
                      style: PTypography.labelSmall().copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
              onChanged: (step) {
                if (step != null) _selectGrouping(step);
              },
            ),
          ),
        ],
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 6),
            sides,
            const SizedBox(height: 6),
            grouping,
            const SizedBox(height: 8),
            status,
            const SizedBox(height: 12),
          ],
        );
      }
      return Column(
        children: [
          Row(
            children: [
              Expanded(child: title),
              const SizedBox(width: 12),
              SizedBox(width: 104, child: sides),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: status,
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(width: 124, child: grouping),
            ],
          ),
        ],
      );
    },
  );

  String _rowPrice(SwapDepthLevel row) => row.zeroBucketUpperBound == null
      ? swapMarketNumber(row.price)
      : '< ${swapMarketNumber(row.zeroBucketUpperBound!)}';

  Widget _rows(
    List<SwapDepthLevel> rows,
    bool bid,
    Decimal maxDepth,
    bool stale,
  ) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight:
          MediaQuery.sizeOf(context).width >= 900 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.3
          ? 216
          : 240,
    ),
    child: ListView(
      shrinkWrap: true,
      primary: false,
      reverse: !bid,
      children: [
        for (final row in (bid ? rows : rows.reversed))
          _OrderDepthTooltip(
            row: row,
            pair: widget.pair,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey(
                  'swap-orderbook-${bid ? 'bid' : 'ask'}-${row.price}',
                ),
                onTap: stale
                    ? null
                    : () {
                        setState(() => _selectedDepth = (row: row, bid: bid));
                        widget.onDepthSelected?.call(
                          side: bid ? SwapSide.sellArrr : SwapSide.buyArrr,
                          priceRelPerArrr: row.price,
                          payAmount: bid
                              ? row.cumulativeAmount
                              : row.cumulativeCost,
                        );
                      },
                child: Semantics(
                  label: '{side} {price} {ticker}, {amount} ARRR'.trArgs({
                    'side': bid ? 'Bid'.tr : 'Ask'.tr,
                    'price': _rowPrice(row),
                    'ticker': widget.pair.relTicker,
                    'amount': row.amount.toString(),
                  }),
                  button: !stale,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FractionallySizedBox(
                            widthFactor: maxDepth > Decimal.zero
                                ? (row.cumulativeAmount / maxDepth)
                                      .toDouble()
                                      .clamp(0, 1)
                                : 0,
                            child: ColoredBox(
                              color: (bid ? AppColors.success : AppColors.error)
                                  .withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight:
                              MediaQuery.sizeOf(context).width >= 900 &&
                                  MediaQuery.textScalerOf(context).scale(1) <=
                                      1.3
                              ? 36
                              : 48,
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: MediaQuery.sizeOf(context).width >= 900
                                ? 6
                                : 10,
                            horizontal: 4,
                          ),
                          child: _BookRowValues(
                            row: row,
                            pair: widget.pair,
                            bid: bid,
                            price: _rowPrice(row),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _columnHeaders() {
    final labels = _bookColumnLabels(widget.pair);
    final style = PTypography.labelSmall(color: AppColors.textTertiary);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columnWidth = (constraints.maxWidth - 12) / 3;
          if (!_bookLabelsFit(context, labels, columnWidth)) {
            return const SizedBox.shrink();
          }
          return Row(
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                if (i != 0) const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    labels[i],
                    textAlign: TextAlign.end,
                    style: style,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _depthDetails(SwapDepthLevel row, bool bid, bool stale) {
    final average = row.cumulativeAveragePrice;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.backgroundElevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Selected depth'.tr,
              style: PTypography.labelMedium(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            _OrderDepthSummary(row: row, pair: widget.pair),
            if (widget.relUsdPrice != null && widget.relUsdPrice! > 0)
              Text(
                '≈ USD ${(average.toDouble() * widget.relUsdPrice!).toStringAsFixed(6)} / ARRR',
                style: PTypography.bodySmall(color: AppColors.textTertiary),
              ),
            if (widget.onUseDepthAmount != null)
              TextButton(
                onPressed: stale
                    ? null
                    : () async {
                        final side = bid ? SwapSide.sellArrr : SwapSide.buyArrr;
                        final amount = bid
                            ? row.cumulativeAmount
                            : row.cumulativeCost;
                        final asset = bid ? 'ARRR' : widget.pair.relTicker;
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text('Use this depth amount?'.tr),
                            content: Text(
                              '${'{side} ARRR: {amount} {ticker}.'.trArgs({'side': bid ? 'Sell'.tr : 'Buy'.tr, 'amount': swapMarketNumber(amount), 'ticker': asset})} ${'This replaces the amount in the matching trade direction. Available depth can change.'.tr}',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: Text('Cancel'.tr),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: Text('Use amount'.tr),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          widget.onUseDepthAmount!(
                            side: side,
                            priceRelPerArrr: row.price,
                            payAmount: amount,
                          );
                        }
                      },
                child: Text('Use cumulative amount'.tr),
              ),
          ],
        ),
      ),
    );
  }
}

class _BookRowValues extends StatelessWidget {
  const _BookRowValues({
    required this.row,
    required this.pair,
    required this.bid,
    required this.price,
  });
  final SwapDepthLevel row;
  final SwapPair pair;
  final bool bid;
  final String price;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final values = [
        price,
        swapMarketNumber(row.amount),
        swapMarketNumber(row.cumulativeCost),
      ];
      final colors = [
        if (bid) AppColors.success else AppColors.error,
        AppColors.textPrimary,
        AppColors.textSecondary,
      ];
      final styles = [
        for (final color in colors)
          PTypography.labelSmall(color: color)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ];
      final widths = [
        for (var i = 0; i < values.length; i++)
          _marketTextWidth(context, values[i], styles[i]),
      ];
      final columnWidth = (constraints.maxWidth - 12) / 3;
      final labels = _bookColumnLabels(pair);
      if (widths.every((width) => width <= columnWidth) &&
          _bookLabelsFit(context, labels, columnWidth)) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < values.length; i++) ...[
              if (i != 0) const SizedBox(width: 6),
              Expanded(
                child: Text(
                  values[i],
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.end,
                  style: styles[i],
                ),
              ),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < values.length; i++) ...[
            if (i != 0) const SizedBox(height: 10),
            _BookStackedValue(
              label: labels[i],
              value: values[i],
              style: styles[i],
            ),
          ],
        ],
      );
    },
  );
}

class _BookStackedValue extends StatelessWidget {
  const _BookStackedValue({
    required this.label,
    required this.value,
    required this.style,
  });
  final String label;
  final String value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelStyle = PTypography.labelSmall(color: AppColors.textTertiary);
      final valueWidth = _marketTextWidth(context, value, style);
      final labelText = Text(label, style: labelStyle);
      final valueText = Text(
        value,
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.end,
        style: style,
      );
      if (_marketTextWidth(context, label, labelStyle) + valueWidth + 12 <=
          constraints.maxWidth) {
        return Row(
          children: [
            Expanded(child: labelText),
            const SizedBox(width: 12),
            valueText,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          labelText,
          const SizedBox(height: 3),
          if (valueWidth > constraints.maxWidth)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: valueText,
            )
          else
            valueText,
        ],
      );
    },
  );
}

List<String> _bookColumnLabels(SwapPair pair) => [
  'Price ({ticker})'.trArgs({'ticker': pair.relTicker}),
  'ARRR'.tr,
  'Total ({ticker})'.trArgs({'ticker': pair.relTicker}),
];

bool _bookLabelsFit(BuildContext context, List<String> labels, double width) {
  final style = PTypography.labelSmall(color: AppColors.textTertiary);
  return labels.every(
    (label) => _marketTextWidth(context, label, style) <= width,
  );
}

double _marketTextWidth(BuildContext context, String value, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: value, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

class _OrderDepthTooltip extends StatefulWidget {
  const _OrderDepthTooltip({
    required this.row,
    required this.pair,
    required this.child,
  });
  final SwapDepthLevel row;
  final SwapPair pair;
  final Widget child;
  @override
  State<_OrderDepthTooltip> createState() => _OrderDepthTooltipState();
}

class _OrderDepthTooltipState extends State<_OrderDepthTooltip> {
  final _tooltip = GlobalKey<TooltipState>();
  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final pair = widget.pair;
    final summary =
        '${'Average price'.tr}: ${swapMarketNumber(row.cumulativeAveragePrice)} ${pair.relTicker}; '
        '${'Sum {ticker}'.trArgs({'ticker': 'ARRR'})}: ${swapMarketNumber(row.cumulativeAmount)}; '
        '${'Sum {ticker}'.trArgs({'ticker': pair.relTicker})}: ${swapMarketNumber(row.cumulativeCost)}';
    return Tooltip(
      key: _tooltip,
      excludeFromSemantics: true,
      waitDuration: const Duration(milliseconds: 250),
      richMessage: WidgetSpan(
        child: SizedBox(
          width: math.max(
            120,
            math.min(280, MediaQuery.sizeOf(context).width - 64),
          ),
          child: _OrderDepthSummary(row: row, pair: pair),
        ),
      ),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focused) {
          if (focused) {
            _tooltip.currentState?.ensureTooltipVisible();
          } else {
            Tooltip.dismissAllToolTips();
          }
        },
        child: Semantics(hint: summary, child: widget.child),
      ),
    );
  }
}

class _OrderDepthSummary extends StatelessWidget {
  const _OrderDepthSummary({required this.row, required this.pair});
  final SwapDepthLevel row;
  final SwapPair pair;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _DepthValue(
        label: 'Average price'.tr,
        value: swapMarketNumber(row.cumulativeAveragePrice),
        valueKey: 'orderbook-average-price',
      ),
      const SizedBox(height: 10),
      _DepthValue(
        label: 'Sum {ticker}'.trArgs({'ticker': 'ARRR'}),
        value: swapMarketNumber(row.cumulativeAmount),
        valueKey: 'orderbook-sum-ARRR',
      ),
      const SizedBox(height: 10),
      _DepthValue(
        label: 'Sum {ticker}'.trArgs({'ticker': pair.relTicker}),
        value: swapMarketNumber(row.cumulativeCost),
        valueKey: 'orderbook-sum-${pair.relTicker}',
      ),
    ],
  );
}

class _DepthValue extends StatelessWidget {
  const _DepthValue({
    required this.label,
    required this.value,
    required this.valueKey,
  });
  final String label;
  final String value;
  final String valueKey;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelText = Text(
        label,
        style: PTypography.bodySmall(color: AppColors.textSecondary),
      );
      final valueText = Text(
        value,
        key: ValueKey(valueKey),
        textAlign: TextAlign.end,
        style: PTypography.bodySmall(color: AppColors.textPrimary)
            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      );
      if (MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
          constraints.maxWidth < 240) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [labelText, const SizedBox(height: 3), valueText],
        );
      }
      return Row(
        children: [
          Expanded(child: labelText),
          const SizedBox(width: 12),
          Expanded(child: valueText),
        ],
      );
    },
  );
}

class _OrderBookSurface extends StatelessWidget {
  const _OrderBookSurface({
    required this.child,
    required this.embedded,
    required this.padding,
  });
  final Widget child;
  final bool embedded;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => embedded
      ? Padding(padding: padding, child: child)
      : Material(
          color: AppColors.backgroundSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        );
}
