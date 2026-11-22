import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/providers/price_providers.dart';
import '../../../core/swaps/swap_candle_history.dart';
import '../../../core/swaps/swap_candle_providers.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import 'swap_book_format.dart';
import 'swap_orderbook_depth.dart';
import 'swap_candlestick_chart.dart';
import 'swap_market_colors.dart';

enum _MarketChartView { price, depth }

/// Keeps aggregate market history separate from the selected DEX market's depth.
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

  _MarketChartView _view = _MarketChartView.price;
  SwapCandleInterval _interval = SwapCandleInterval.hour4;
  bool get _showDepth => _view == _MarketChartView.depth;
  bool _fullRange = false;

  @override
  Widget build(BuildContext context) {
    final depth = _showDepth
        ? SwapDepthChartData.fromLevels(
            asks: widget.asks,
            bids: widget.bids,
            fullRange: _fullRange,
          )
        : null;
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
                'Cumulative ARRR · {ticker}'.trArgs({
                  'ticker': widget.pair.relTicker,
                }),
                style: PTypography.labelSmall(
                  color: AppColors.of(context).textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              if (depth!.hasOrders)
                Text(
                  depth.ordersOutsideView > 0
                      ? '{count} orders outside this view'.trArgs({
                          'count': depth.ordersOutsideView.toString(),
                        })
                      : 'All orders in view'.tr,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textTertiary,
                  ),
                ),
              const SizedBox(height: 20),
              _depthPlot(context, depth, chartHeight),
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
    // The trading screen already uses this shared feed. Keep its latest known
    // aggregate quote separate from historical closes and exchange fallbacks.
    final reference = ref.watch(arrrUsdPriceQuoteProvider).value;
    final history = ref.watch(swapCandleHistoryProvider(_interval));
    final data = history.value;
    final failure =
        data?.refreshFailure ??
        (history.error is SwapCandleFailure
            ? history.error! as SwapCandleFailure
            : null);
    final rateLimited = failure?.kind == SwapCandleFailureKind.rateLimited;
    void refresh() {
      ref.read(swapCandleHistoryServiceProvider).invalidate(_interval);
      ref.invalidate(swapCandleHistoryProvider(_interval));
    }

    Widget withReference(Widget content) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (reference != null &&
            reference.pricePerArrr.isFinite &&
            reference.pricePerArrr > 0) ...[
          _referencePrice(reference),
          const SizedBox(height: 12),
        ],
        content,
      ],
    );

    if (data != null && data.candles.isNotEmpty) {
      return withReference(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwapCandlestickChart(
              candles: data.candles,
              interval: _interval,
              marketLabel: data.pairLabel,
              sourceLabel: data.sourceLabel,
              // Aggregate USD quotes cannot be plotted as an exact USDT
              // exchange price. All USD intervals share this one quote.
              referencePrice: data.source == SwapCandleSource.coinGecko
                  ? reference?.pricePerArrr
                  : null,
              onIntervalChanged: (interval) =>
                  setState(() => _interval = interval),
            ),
            const SizedBox(height: 12),
            if (history.hasError || failure != null)
              Text(
                rateLimited
                    ? 'CoinGecko is busy. Showing the last update.'.tr
                    : 'Could not refresh the chart. Showing the last update.'
                          .tr,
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
                  'History fetched {time}'.trArgs({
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
              '{source} market history. Swap prices come from the order book.'
                  .trArgs({'source': data.sourceLabel}),
              style: PTypography.labelSmall(
                color: AppColors.of(context).textTertiary,
              ),
            ),
          ],
        ),
      );
    }
    final loading = history.isLoading;
    return withReference(
      _historyPlaceholder(
        loading: loading,
        rateLimited: rateLimited,
        onRetry: refresh,
      ),
    );
  }

  Widget _referencePrice(ArrrPriceQuote quote) {
    final colors = AppColors.of(context);
    final source = switch (quote.source) {
      ArrrPriceSource.coingecko => 'CoinGecko',
      ArrrPriceSource.coinPaprika => 'CoinPaprika',
      ArrrPriceSource.coinMarketCap => 'CoinMarketCap',
    };
    return Container(
      key: const ValueKey('swap-market-reference-price'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.backgroundPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ARRR/USD reference price'.tr,
                style: PTypography.labelSmall(color: colors.textSecondary),
              ),
              const SizedBox(height: 3),
              Text(
                '\$${quote.pricePerArrr.toStringAsFixed(4)}',
                key: const ValueKey('swap-market-reference-value'),
                style: PTypography.heading4(
                  color: colors.textPrimary,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          Text(
            '$source · ${'Updated {time}'.trArgs({'time': _updatedTime(context, quote.fetchedAt)})}',
            style: PTypography.labelSmall(color: colors.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _historyPlaceholder({
    bool disabled = false,
    bool loading = false,
    bool rateLimited = false,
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
              ] else if (!loading) ...[
                if (rateLimited) ...[
                  const SizedBox(height: 8),
                  Text(
                    'CoinGecko is busy. Try again shortly.'.tr,
                    textAlign: TextAlign.center,
                    style: PTypography.labelSmall(
                      color: AppColors.of(context).textTertiary,
                    ),
                  ),
                ],
                TextButton(onPressed: onRetry, child: Text('Retry'.tr)),
              ],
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
                      bidColor: SwapMarketColors.of(context).buy,
                      askColor: SwapMarketColors.of(context).sell,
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
                color: SwapMarketColors.of(context).buy,
              ),
            ),
            Text(
              'Sell orders'.tr,
              style: PTypography.labelSmall(
                color: SwapMarketColors.of(context).sell,
              ),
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
        ..drawPath(fill, Paint()..color = color.withValues(alpha: 0.16))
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
