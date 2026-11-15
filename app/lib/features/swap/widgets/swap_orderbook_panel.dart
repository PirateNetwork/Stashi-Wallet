import 'dart:async';
import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../core/swaps/swap_market_snapshot.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import 'swap_orderbook_depth.dart';
import 'swap_market_colors.dart';
import 'swap_book_format.dart';
import 'swap_dropdown.dart';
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
    this.onRefresh,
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
  final VoidCallback? onRefresh;
  final OrderbookDepthSelectionCallback? onUseDepthAmount;
  final bool embedded;
  final SwapOrderbookPreferenceStore? preferenceStore;
  @override
  State<SwapOrderBookPanel> createState() => _SwapOrderBookPanelState();
}

class _SwapOrderBookPanelState extends State<SwapOrderBookPanel> {
  // The desktop scrollbar can grow to 6 px on hover and sits 4 px from
  // the edge. Keep the remaining 4 px as breathing room for the table.
  static const _scrollbarGutter = 14.0;
  final _tableScrollController = ScrollController();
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

  @override
  void dispose() {
    _tableScrollController.dispose();
    super.dispose();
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
    final market = SwapMarketSnapshot.fromLevels(
      asks: widget.asks,
      bids: widget.bids,
    );
    final mid = market.midPrice;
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
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      widget.error!,
                      style: PTypography.bodySmall(
                        color: AppColors.of(context).warning,
                      ),
                    ),
                  ),
                  if (widget.onRefresh != null)
                    TextButton(
                      onPressed: widget.isLoading ? null : widget.onRefresh,
                      child: Text('Retry'.tr),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final minWidth = 300 * MediaQuery.textScalerOf(context).scale(1);
              final table = SingleChildScrollView(
                controller: _tableScrollController,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(constraints.maxWidth, minWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _columnHeaders(),
                      const SizedBox(height: 8),
                      if (selectedRows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 48),
                          child: Text(
                            widget.isLoading
                                ? 'Loading orders…'.tr
                                : widget.error != null
                                ? 'Orders unavailable'.tr
                                : widget.updatedAt == null
                                ? 'Waiting for orders…'.tr
                                : switch (_mode) {
                                    OrderBookViewMode.both =>
                                      'No available orders'.tr,
                                    OrderBookViewMode.bidsOnly =>
                                      'No buy orders'.tr,
                                    OrderBookViewMode.asksOnly =>
                                      'No sell orders'.tr,
                                  },
                            textAlign: TextAlign.center,
                            style: PTypography.bodyMedium(
                              color: AppColors.of(context).textSecondary,
                            ),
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
                                  if (mid != null)
                                    Text(
                                      swapMarketNumber(mid),
                                      style:
                                          PTypography.titleMedium(
                                            color: AppColors.of(context)
                                                .textPrimary,
                                          ).copyWith(
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  Text(
                                    market.isCrossed
                                        ? 'Buy and sell prices overlap'.tr
                                        : mid == null
                                        ? 'One-sided book'.tr
                                        : 'Mid-price'.tr,
                                    style: PTypography.bodySmall(
                                      color: market.isCrossed
                                          ? AppColors.of(context).warning
                                          : AppColors.of(context).textTertiary,
                                    ),
                                  ),
                                ],
                              ),
                              if (market.spread != null)
                                Text(
                                  'Spread {amount} {ticker}'.trArgs({
                                    'amount': swapMarketNumber(market.spread!),
                                    'ticker': widget.pair.relTicker,
                                  }),
                                  style: PTypography.bodySmall(
                                    color: AppColors.of(context).textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (_mode != OrderBookViewMode.asksOnly)
                          _rows(visibleBids, true, maxDepth, stale),
                      ],
                    ],
                  ),
                ),
              );
              if (constraints.maxWidth >= minWidth ||
                  (asks.isEmpty && bids.isEmpty)) {
                return table;
              }
              return Scrollbar(
                controller: _tableScrollController,
                scrollbarOrientation: ScrollbarOrientation.top,
                thumbVisibility: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: table,
                ),
              );
            },
          ),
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
        style: PTypography.titleMedium(
          color: AppColors.of(context).textPrimary,
        ),
      );
      final status = Text(
        widget.error != null && widget.updatedAt == null
            ? 'Market unavailable'.tr
            : stale
            ? 'Market data is stale'.tr
            : widget.isLoading
            ? 'Refreshing…'.tr
            : widget.updatedAt == null
            ? 'Connecting'.tr
            : 'Updated {time}'.trArgs({
                'time': TimeOfDay.fromDateTime(widget.updatedAt!.toLocal())
                    .format(context),
              }),
        style: PTypography.bodySmall(
          color: stale
              ? AppColors.of(context).warning
              : AppColors.of(context).textTertiary,
        ),
      );
      final sides = _BookSideSelector(
        selected: _mode,
        onSelected: (mode) {
          if (mode == _mode) return;
          Tooltip.dismissAllToolTips();
          setState(() {
            _mode = mode;
            _selectedDepth = null;
          });
        },
      );
      final grouping = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Price grouping'.tr,
            style: PTypography.labelSmall(
              color: AppColors.of(context).textSecondary,
            ),
          ),
          Semantics(
            label: 'Price grouping'.tr,
            child: SwapDropdown<Decimal>(
              label: 'Price grouping'.tr,
              key: const ValueKey('swap-orderbook-grouping'),
              value: tick,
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
              onChanged: _selectGrouping,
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
            Align(alignment: AlignmentDirectional.centerStart, child: sides),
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
              sides,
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
      padding: const EdgeInsetsDirectional.only(end: _scrollbarGutter),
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
                            heightFactor: 1,
                            widthFactor: maxDepth > Decimal.zero
                                ? (row.cumulativeAmount / maxDepth)
                                      .toDouble()
                                      .clamp(0, 1)
                                : 0,
                            child: ColoredBox(
                              color:
                                  (bid
                                          ? SwapMarketColors.of(context).buy
                                          : SwapMarketColors.of(context).sell)
                                      .withValues(alpha: 0.13),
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
    final style = PTypography.labelSmall(
      color: AppColors.of(context).textTertiary,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        4,
        0,
        4 + _scrollbarGutter,
        0,
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i != 0) const SizedBox(width: 6),
            Expanded(
              child: Text(labels[i], textAlign: TextAlign.end, style: style),
            ),
          ],
        ],
      ),
    );
  }

  Widget _depthDetails(SwapDepthLevel row, bool bid, bool stale) {
    final average = row.cumulativeAveragePrice;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.of(context).backgroundElevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Selected depth'.tr,
              style: PTypography.labelMedium(
                color: AppColors.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            _OrderDepthSummary(row: row, pair: widget.pair),
            if (widget.relUsdPrice != null && widget.relUsdPrice! > 0)
              Text(
                '≈ USD ${(average.toDouble() * widget.relUsdPrice!).toStringAsFixed(6)} / ARRR',
                style: PTypography.bodySmall(
                  color: AppColors.of(context).textTertiary,
                ),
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

class _BookSideSelector extends StatelessWidget {
  const _BookSideSelector({required this.selected, required this.onSelected});

  final OrderBookViewMode selected;
  final ValueChanged<OrderBookViewMode> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      container: true,
      label: 'Order book sides'.tr,
      explicitChildNodes: true,
      child: Wrap(
        spacing: 4,
        children: [
          for (final mode in OrderBookViewMode.values)
            Semantics(
              inMutuallyExclusiveGroup: true,
              child: IconButton(
                isSelected: mode == selected,
                tooltip: switch (mode) {
                  OrderBookViewMode.both => 'Both sides'.tr,
                  OrderBookViewMode.bidsOnly => 'Buy orders'.tr,
                  OrderBookViewMode.asksOnly => 'Sell orders'.tr,
                },
                onPressed: () => onSelected(mode),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(44),
                  minimumSize: const Size.square(44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: mode == selected
                      ? colors.selectedBackground
                      : Colors.transparent,
                  side: BorderSide(
                    color: mode == selected
                        ? colors.borderSubtle
                        : Colors.transparent,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: SizedBox(
                  width: 16,
                  height: 14,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var index = 0; index < 4; index++)
                        Container(
                          width: const [16.0, 12.0, 16.0, 12.0][index],
                          height: 2,
                          decoration: BoxDecoration(
                            color: switch (mode) {
                              OrderBookViewMode.both =>
                                index < 2
                                    ? SwapMarketColors.of(context).sell
                                    : SwapMarketColors.of(context).buy,
                              OrderBookViewMode.bidsOnly => SwapMarketColors.of(
                                context,
                              ).buy,
                              OrderBookViewMode.asksOnly => SwapMarketColors.of(
                                context,
                              ).sell,
                            },
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BookRowValues extends StatelessWidget {
  const _BookRowValues({
    required this.row,
    required this.bid,
    required this.price,
  });
  final SwapDepthLevel row;
  final bool bid;
  final String price;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final values = [
      price,
      swapBookQuantity(row.amount),
      swapBookQuantity(row.cumulativeCost),
    ];
    return Row(
      children: [
        for (var i = 0; i < values.length; i++) ...[
          if (i != 0) const SizedBox(width: 6),
          Expanded(
            child: Text(
              values[i],
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.end,
              style: PTypography.labelSmall(
                color: i == 0
                    ? (bid
                          ? SwapMarketColors.of(context).buy
                          : SwapMarketColors.of(context).sell)
                    : i == 1
                    ? colors.textPrimary
                    : colors.textSecondary,
              ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ],
    );
  }
}

List<String> _bookColumnLabels(SwapPair pair) => [
  'Price ({ticker})'.trArgs({'ticker': pair.relTicker}),
  'ARRR'.tr,
  'Total ({ticker})'.trArgs({'ticker': pair.relTicker}),
];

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
        style: PTypography.bodySmall(
          color: AppColors.of(context).textSecondary,
        ),
      );
      final valueText = Text(
        value,
        key: ValueKey(valueKey),
        textAlign: TextAlign.end,
        style: PTypography.bodySmall(color: AppColors.of(context).textPrimary)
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
          color: AppColors.of(context).backgroundSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppColors.of(context).borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        );
}
