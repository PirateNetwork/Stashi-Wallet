import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_market_snapshot.dart';
import '../../../core/swaps/swap_candle_history.dart';
import '../../../core/swaps/swap_candle_providers.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import 'swap_book_format.dart';
import 'swap_orderbook_depth.dart';
import 'swap_candlestick_chart.dart';

enum _MarketChartView { price, quotes, depth }

/// Keeps exchange history separate from the selected DEX market's quotes/depth.
/// The reference chart is display-only and never supplies execution prices.
class SwapMarketChart extends ConsumerStatefulWidget {
  const SwapMarketChart({
    required this.asks,
    required this.bids,
    required this.pair,
    required this.updatedAt,
    this.error,
    this.embedded = false,
    super.key,
  });

  final List<SwapOrderbookLevel> asks;
  final List<SwapOrderbookLevel> bids;
  final SwapPair pair;
  final DateTime? updatedAt;
  final String? error;
  final bool embedded;

  @override
  ConsumerState<SwapMarketChart> createState() => _SwapMarketChartState();
}

class _SwapMarketChartState extends ConsumerState<SwapMarketChart> {
  static const _axisWidth = 92.0;
  static const _axisGap = 12.0;

  List<SwapQuoteObservation> _observations = const [];
  _MarketChartView _view = _MarketChartView.price;
  SwapCandleInterval _interval = SwapCandleInterval.day1;
  bool get _showDepth => _view == _MarketChartView.depth;
  bool _fullRange = false;
  int? _selectedObservation;
  bool _hasQuoteGap = false;

  SwapMarketSnapshot get _market =>
      SwapMarketSnapshot.fromLevels(asks: widget.asks, bids: widget.bids);

  @override
  void initState() {
    super.initState();
    _recordSnapshot();
  }

  @override
  void didUpdateWidget(SwapMarketChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pair != widget.pair) {
      _observations = const [];
      _selectedObservation = null;
      _hasQuoteGap = false;
    }
    _recordSnapshot();
  }

  void _recordSnapshot() {
    final updatedAt = widget.updatedAt;
    if (widget.error != null) {
      _hasQuoteGap = true;
      return;
    }
    // These timestamps describe observed history, not executable fresh prices.
    // Freshness remains a prerequisite in the order book and trade flow.
    if (updatedAt == null) {
      return;
    }
    final observations = recordSwapQuoteObservation(
      _observations,
      snapshot: _market,
      observedAt: updatedAt,
      connectsToPrevious: !_hasQuoteGap,
    );
    if (!identical(observations, _observations)) {
      _observations = observations;
      _selectedObservation = null;
      _hasQuoteGap = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final market = _market;
    final depth = _showDepth
        ? SwapDepthChartData.fromLevels(
            asks: widget.asks,
            bids: widget.bids,
            fullRange: _fullRange,
          )
        : null;
    final selected = _selectedObservation == null
        ? null
        : _observations.elementAtOrNull(_selectedObservation!);
    final stale =
        widget.updatedAt != null &&
        DateTime.now().toUtc().difference(widget.updatedAt!.toUtc()) >
            const Duration(seconds: 45);
    final isUnavailable = widget.error != null || stale;
    final chartHeight = MediaQuery.sizeOf(context).width >= 900 ? 280.0 : 220.0;
    return Material(
      color: widget.embedded
          ? Colors.transparent
          : AppColors.of(context).backgroundSurface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      _tab(
                        'Price'.tr,
                        _view == _MarketChartView.price,
                        () => setState(() => _view = _MarketChartView.price),
                      ),
                      _tab(
                        'Quotes'.tr,
                        _view == _MarketChartView.quotes,
                        () => setState(() => _view = _MarketChartView.quotes),
                      ),
                      _tab(
                        'Depth'.tr,
                        _showDepth,
                        () => setState(() => _view = _MarketChartView.depth),
                      ),
                    ],
                  ),
                ),
                if (_showDepth)
                  TextButton(
                    onPressed: () => setState(() => _fullRange = !_fullRange),
                    child: Text(
                      _fullRange ? 'Full range'.tr : 'Near market'.tr,
                    ),
                  ),
              ],
            ),
            if (_view == _MarketChartView.price) ...[
              const SizedBox(height: 16),
              _historyPanel(),
            ] else ...[
              if (isUnavailable) ...[
                const SizedBox(height: 8),
                Text(
                  widget.updatedAt == null
                      ? 'Market unavailable'.tr
                      : 'Market data is stale'.tr,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).warning,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                _showDepth
                    ? 'Cumulative ARRR · {ticker}'.trArgs({
                        'ticker': widget.pair.relTicker,
                      })
                    : '${widget.pair.relTicker} / ARRR',
                style: PTypography.labelSmall(
                  color: AppColors.of(context).textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              if (!_showDepth)
                Wrap(
                  spacing: 28,
                  runSpacing: 12,
                  children: [
                    _quoteLabel(
                      'Best bid'.tr,
                      selected == null ? market.bestBid : selected.bestBid,
                      AppColors.of(context).success,
                    ),
                    _quoteLabel(
                      'Best ask'.tr,
                      selected == null ? market.bestAsk : selected.bestAsk,
                      AppColors.of(context).error,
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              if (depth == null || depth.hasOrders)
                Text(
                  depth != null
                      ? depth.ordersOutsideView > 0
                            ? '{count} orders outside this view'.trArgs({
                                'count': depth.ordersOutsideView.toString(),
                              })
                            : 'All orders in view'.tr
                      : selected == null
                      ? 'Best offers over time'.tr
                      : _time(context, selected.observedAt),
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
              const SizedBox(height: 20),
              if (depth != null)
                _depthPlot(context, depth, chartHeight)
              else
                _pricePlot(context, chartHeight, showWaiting: !isUnavailable),
              const SizedBox(height: 14),
              if (!_showDepth)
                Text(
                  'Prices offered during this session. Completed trade history is unavailable.'
                      .tr,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _historyPanel() {
    // Mobile retains the outer chart offstage. Subscribe to exchange history
    // only while visible and permitted; AsyncValue can retain earlier data.
    if (!TickerMode.valuesOf(context).enabled) {
      return const SizedBox(height: 360);
    }
    if (!ref.watch(swapCandleAccessProvider)) {
      return _historyPlaceholder(disabled: true);
    }
    final history = ref.watch(swapCandleHistoryProvider(_interval));
    final data = history.value;
    void refresh() => ref.invalidate(swapCandleHistoryProvider(_interval));
    if (data != null && data.candles.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwapCandlestickChart(
            candles: data.candles,
            interval: _interval,
            marketLabel: data.pairLabel,
            sourceLabel: data.sourceLabel,
            onIntervalChanged: (interval) =>
                setState(() => _interval = interval),
          ),
          const SizedBox(height: 12),
          if (history.hasError)
            Text(
              'Could not refresh the chart. Showing the last update.'.tr,
              style: PTypography.labelSmall(
                color: AppColors.of(context).warning,
              ),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'Updated {time}'.trArgs({
                  'time': _updatedTime(context, data.fetchedAt),
                }),
                style: PTypography.labelSmall(
                  color: AppColors.of(context).textTertiary,
                ),
              ),
              TextButton(
                onPressed: history.isLoading ? null : refresh,
                child: Text('Refresh'.tr),
              ),
            ],
          ),
          Text(
            'MEXC market history. Swap prices come from the order book.'.tr,
            style: PTypography.labelSmall(
              color: AppColors.of(context).textTertiary,
            ),
          ),
        ],
      );
    }
    final loading = history.isLoading;
    return _historyPlaceholder(loading: loading, onRetry: refresh);
  }

  Widget _historyPlaceholder({
    bool disabled = false,
    bool loading = false,
    VoidCallback? onRetry,
  }) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 360),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading) ...[
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(height: 16),
              ],
              Text(
                loading
                    ? 'Loading price history'.tr
                    : disabled
                    ? 'Price chart is off'.tr
                    : 'Price history unavailable'.tr,
                textAlign: TextAlign.center,
                style: PTypography.bodyMedium(
                  color: AppColors.of(context).textSecondary,
                ),
              ),
              if (disabled) ...[
                const SizedBox(height: 8),
                Text(
                  'Enable Live Price Feeds in External connections.'.tr,
                  textAlign: TextAlign.center,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
                TextButton(
                  onPressed: () => context.push('/settings/outbound-apis'),
                  child: Text('Open settings'.tr),
                ),
              ] else if (!loading)
                TextButton(onPressed: onRetry, child: Text('Retry'.tr)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(String label, bool selected, VoidCallback onPressed) =>
      TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: selected
              ? AppColors.of(context).textPrimary
              : AppColors.of(context).textTertiary,
          backgroundColor: selected
              ? AppColors.of(context).backgroundElevated
              : Colors.transparent,
          minimumSize: const Size(64, 40),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  Widget _quoteLabel(String label, Decimal? price, Color color) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: PTypography.labelSmall(color: color)),
      const SizedBox(height: 4),
      Text(
        price == null ? '—' : swapMarketNumber(price),
        style: PTypography.titleMedium(color: AppColors.of(context).textPrimary)
            .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    ],
  );

  Widget _pricePlot(
    BuildContext context,
    double height, {
    required bool showWaiting,
  }) {
    if (_observations.isEmpty) {
      return _emptyPlot(
        height,
        widget.updatedAt == null && showWaiting
            ? 'Waiting for market prices.'.tr
            : 'No market prices available.'.tr,
      );
    }
    final prices = [
      for (final sample in _observations) ...[sample.bestAsk, sample.bestBid],
    ].whereType<Decimal>().toList()..sort();
    if (prices.isEmpty) {
      return _emptyPlot(height, 'No market prices available.'.tr);
    }
    final min = prices.first;
    final max = prices.last;
    final padding = min == max
        ? min * Decimal.parse('0.005')
        : (max - min) * Decimal.parse('0.1');
    final minimum = min > padding ? min - padding : Decimal.zero;
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    void select(Offset localPosition) {
                      final span = _observations.last.observedAt
                          .difference(_observations.first.observedAt)
                          .inMilliseconds;
                      final target = bounds.maxWidth == 0
                          ? 0.0
                          : (localPosition.dx / bounds.maxWidth).clamp(
                              0.0,
                              1.0,
                            );
                      var selected = 0;
                      var nearest = double.infinity;
                      for (var i = 0; i < _observations.length; i++) {
                        final elapsed = _observations[i].observedAt
                            .difference(_observations.first.observedAt)
                            .inMilliseconds;
                        final x = span == 0 ? 0.5 : elapsed / span;
                        final distance = (x - target).abs();
                        if (distance < nearest) {
                          selected = i;
                          nearest = distance;
                        }
                      }
                      if (_selectedObservation != selected) {
                        setState(() => _selectedObservation = selected);
                      }
                    }

                    return MouseRegion(
                      onHover: (event) => select(event.localPosition),
                      onExit: (_) =>
                          setState(() => _selectedObservation = null),
                      child: GestureDetector(
                        onTapDown: (event) => select(event.localPosition),
                        child: Semantics(
                          label: 'Observed bid and ask history. Not completed trades.'
                              .tr,
                          child: CustomPaint(
                            painter: _PricePainter(
                              samples: _observations,
                              minimum: minimum,
                              maximum: max + padding,
                              selected: _selectedObservation,
                              bidColor: AppColors.of(context).success,
                              askColor: AppColors.of(context).error,
                              grid: AppColors.of(context).borderSubtle,
                            ),
                            child: _observations.length == 1 && showWaiting
                                ? Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 20,
                                      ),
                                      child: Text(
                                        'Waiting for the next quote.'.tr,
                                        style: PTypography.labelSmall(
                                          color: AppColors.of(context)
                                              .textTertiary,
                                        ),
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: _axisGap),
              _axisLabels(
                swapMarketNumber(max + padding),
                swapMarketNumber(minimum),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(right: _axisWidth + _axisGap),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  _time(context, _observations.first.observedAt),
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
                if (_observations.length > 1)
                  Text(
                    _time(context, _observations.last.observedAt),
                    style: PTypography.labelSmall(
                      color: AppColors.of(context).textTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _depthPlot(
    BuildContext context,
    SwapDepthChartData data,
    double height,
  ) {
    if (!data.hasOrders) {
      return _emptyPlot(height, 'Depth appears when orders are available.'.tr);
    }
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Semantics(
                  label: 'Cumulative order book depth. Open the order book for exact prices and amounts.'
                      .tr,
                  child: CustomPaint(
                    painter: _DepthPainter(
                      data: data,
                      bidColor: AppColors.of(context).success,
                      askColor: AppColors.of(context).error,
                      grid: AppColors.of(context).borderSubtle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _axisGap),
              _axisLabels(swapBookQuantity(data.maximumAmount), '0'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(right: _axisWidth + _axisGap),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final price in [data.minimumPrice!, data.maximumPrice!])
                  Text(
                    '${swapMarketNumber(price)} ${widget.pair.relTicker}',
                    style: PTypography.labelSmall(
                      color: AppColors.of(context).textTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text(
              'Buy orders'.tr,
              style: PTypography.labelSmall(
                color: AppColors.of(context).success,
              ),
            ),
            Text(
              'Sell orders'.tr,
              style: PTypography.labelSmall(color: AppColors.of(context).error),
            ),
          ],
        ),
      ],
    );
  }

  Widget _axisLabels(String top, String bottom) => SizedBox(
    width: _axisWidth,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final label in [top, bottom])
          Tooltip(
            message: label,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: PTypography.labelSmall(
                color: AppColors.of(context).textTertiary,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _emptyPlot(double height, String text) => SizedBox(
    height: height,
    child: Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: PTypography.bodyMedium(
          color: AppColors.of(context).textTertiary,
        ),
      ),
    ),
  );

  String _time(BuildContext context, DateTime time) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(time.toLocal()),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  String _updatedTime(BuildContext context, DateTime time) {
    final local = time.toLocal();
    final today = DateTime.now();
    final clock = _time(context, local);
    return local.year == today.year &&
            local.month == today.month &&
            local.day == today.day
        ? clock
        : '${MaterialLocalizations.of(context).formatMediumDate(local)} $clock';
  }
}

double _ratio(Decimal value, Decimal range) => range == Decimal.zero
    ? 0.5
    : (value / range)
          .toDecimal(scaleOnInfinitePrecision: 12)
          .toDouble()
          .clamp(0.0, 1.0);

void _drawGrid(Canvas canvas, Size size, Color color) {
  for (var i = 0; i <= 4; i++) {
    final y = size.height * i / 4;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = color
        ..strokeWidth = 1,
    );
  }
}

class _PricePainter extends CustomPainter {
  _PricePainter({
    required this.samples,
    required this.minimum,
    required this.maximum,
    required this.selected,
    required this.bidColor,
    required this.askColor,
    required this.grid,
  });
  final List<SwapQuoteObservation> samples;
  final Decimal minimum;
  final Decimal maximum;
  final int? selected;
  final Color bidColor;
  final Color askColor;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    _drawGrid(canvas, size, grid);
    final span = samples.last.observedAt
        .difference(samples.first.observedAt)
        .inMilliseconds;
    Offset point(SwapQuoteObservation sample, Decimal price) => Offset(
      span == 0
          ? size.width / 2
          : sample.observedAt
                    .difference(samples.first.observedAt)
                    .inMilliseconds /
                span *
                size.width,
      (1 - _ratio(price - minimum, maximum - minimum)) * size.height,
    );
    for (final isBid in [true, false]) {
      final color = isBid ? bidColor : askColor;
      final path = Path();
      var priorAvailable = false;
      for (var i = 0; i < samples.length; i++) {
        final sample = samples[i];
        final price = isBid ? sample.bestBid : sample.bestAsk;
        if (price == null) {
          priorAvailable = false;
          continue;
        }
        final p = point(sample, price);
        if (!priorAvailable ||
            !sample.connectsToPrevious ||
            sample.observedAt.difference(samples[i - 1].observedAt) >
                const Duration(seconds: 45)) {
          path.moveTo(p.dx, p.dy);
          canvas.drawCircle(p, 2, Paint()..color = color);
        } else {
          path.lineTo(p.dx, p.dy);
        }
        priorAvailable = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final sample = samples[selected ?? samples.length - 1];
      final price = isBid ? sample.bestBid : sample.bestAsk;
      if (price == null) continue;
      final highlighted = point(sample, price);
      if (selected != null) {
        canvas.drawLine(
          Offset(highlighted.dx, 0),
          Offset(highlighted.dx, size.height),
          Paint()
            ..color = grid
            ..strokeWidth = 1,
        );
      }
      canvas.drawCircle(highlighted, 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_PricePainter old) =>
      samples != old.samples ||
      selected != old.selected ||
      bidColor != old.bidColor ||
      askColor != old.askColor ||
      grid != old.grid;
}

class _DepthPainter extends CustomPainter {
  _DepthPainter({
    required this.data,
    required this.bidColor,
    required this.askColor,
    required this.grid,
  });
  final SwapDepthChartData data;
  final Color bidColor;
  final Color askColor;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    _drawGrid(canvas, size, grid);
    final minimum = data.minimumPrice!;
    final range = data.maximumPrice! - minimum;
    final maximumAmount = data.maximumAmount;
    for (final (levels, color, endX) in [
      (data.bids, bidColor, 0.0),
      (data.asks, askColor, size.width),
    ]) {
      if (levels.isEmpty) continue;
      final path = Path();
      final firstX = _ratio(levels.first.price - minimum, range) * size.width;
      path.moveTo(firstX, size.height);
      var priorAmount = Decimal.zero;
      for (final row in levels) {
        final x = _ratio(row.price - minimum, range) * size.width;
        path
          ..lineTo(x, size.height * (1 - _ratio(priorAmount, maximumAmount)))
          ..lineTo(
            x,
            size.height * (1 - _ratio(row.cumulativeAmount, maximumAmount)),
          );
        priorAmount = row.cumulativeAmount;
      }
      // The cumulative amount stays constant beyond the last visible offer.
      path.lineTo(endX, size.height * (1 - _ratio(priorAmount, maximumAmount)));
      final fill = Path.from(path)
        ..lineTo(endX, size.height)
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
      data != old.data ||
      bidColor != old.bidColor ||
      askColor != old.askColor ||
      grid != old.grid;
}
