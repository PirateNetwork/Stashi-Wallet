import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_candle_history.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_icon.dart';
import 'swap_market_colors.dart';

/// A display-only view of exchange candles. Inspection never changes an order.
class SwapCandlestickChart extends StatefulWidget {
  const SwapCandlestickChart({
    required this.candles,
    required this.interval,
    required this.onIntervalChanged,
    this.marketLabel = 'ARRR/USD',
    this.sourceLabel = 'CoinGecko',
    this.referencePrice,
    super.key,
  });

  final List<SwapCandle> candles;
  final SwapCandleInterval interval;
  final ValueChanged<SwapCandleInterval> onIntervalChanged;
  final String marketLabel;
  final String sourceLabel;

  /// A separate market quote in the chart's quote currency. This positions a
  /// reference line; it never changes or extends the source's historical OHLC.
  final double? referencePrice;

  static const canvasKey = ValueKey('swap-candle-canvas');
  static const selectedTimeKey = ValueKey('swap-candle-selected-time');
  static const timeAxisKey = ValueKey('swap-candle-time-axis');
  static const priceAxisKey = ValueKey('swap-candle-price-axis');

  @override
  State<SwapCandlestickChart> createState() => _SwapCandlestickChartState();
}

class _SwapCandlestickChartState extends State<SwapCandlestickChart> {
  final _focus = FocusNode();
  final _intervalScroll = ScrollController();
  final _selectedIntervalKey = GlobalKey();
  bool _revealInterval = true;
  double? _intervalViewportWidth;
  double? _intervalTextSize;
  double _barCount = 80;
  double _rightOffset = 0;
  DateTime? _viewportEndTime;
  bool _viewportChanged = false;
  int? _selected;
  Offset? _pointer;
  double _gestureCount = 0;
  double _gestureOffset = 0;
  double _gestureFraction = 0;
  _CandlePriceScale? _manualPriceScale;
  late _CandlePriceScale _priceDragScale;
  late double _priceDragDistance;
  late double _timeDragDistance;
  bool _axisDragging = false;

  @override
  void dispose() {
    _focus.dispose();
    _intervalScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SwapCandlestickChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interval != widget.interval ||
        oldWidget.marketLabel != widget.marketLabel ||
        oldWidget.sourceLabel != widget.sourceLabel) {
      _reset();
      _revealInterval = true;
    } else {
      final selectedTime = _selected == null
          ? null
          : oldWidget.candles.elementAtOrNull(_selected!)?.openTime;
      if (selectedTime != null) {
        final index = widget.candles.indexWhere(
          (candle) => candle.openTime == selectedTime,
        );
        _selected = index >= 0 ? index : null;
      }
      if (_selected == null) _pointer = null;
      final endTime = _viewportEndTime;
      if (endTime != null && widget.candles.isNotEmpty) {
        // A fixed-length API window can replace its oldest candle on refresh.
        // Preserve the viewed time, rather than assuming that indices survive.
        final index = widget.candles.lastIndexWhere(
          (candle) => !candle.openTime.isAfter(endTime),
        );
        _rightOffset = (widget.candles.length - index - 1.0).clamp(
          0.0,
          math.max(0.0, widget.candles.length - _barCount),
        );
      } else {
        _rightOffset = 0;
      }
    }
  }

  void _reset() {
    _viewportChanged = false;
    _rightOffset = 0;
    _viewportEndTime = null;
    _selected = null;
    _pointer = null;
    _manualPriceScale = null;
  }

  ({int start, int end, double count}) _window(double plotWidth) {
    final length = widget.candles.length;
    final count = (_viewportChanged ? _barCount : plotWidth / 7).clamp(
      math.min(12, length).toDouble(),
      length.toDouble(),
    );
    final end = (length - _rightOffset).round().clamp(1, length);
    final start = (end - count).round().clamp(0, end - 1);
    return (start: start, end: end, count: (end - start).toDouble());
  }

  void _setViewport(double count, double offset) {
    final length = widget.candles.length.toDouble();
    _barCount = count.clamp(math.min(12.0, length), length);
    _rightOffset = offset.clamp(0.0, math.max(0.0, length - _barCount));
    _viewportEndTime = _rightOffset == 0
        ? null
        : widget
              .candles[(widget.candles.length - _rightOffset).round() - 1]
              .openTime;
    _viewportChanged = true;
    _selected = null;
    _pointer = null;
  }

  void _zoom(double factor, double fraction, double plotWidth) {
    final window = _window(plotWidth);
    final count = (window.count * factor).clamp(
      math.min(12, widget.candles.length).toDouble(),
      widget.candles.length.toDouble(),
    );
    setState(() {
      _setViewport(
        count,
        _rightOffset + (window.count - count) * (1 - fraction),
      );
    });
  }

  void _inspect(Offset position, _CandleGeometry geometry) {
    if (position.dx < 0 ||
        position.dx >= geometry.plot.right ||
        position.dy < geometry.plot.top ||
        position.dy > geometry.volume.bottom) {
      return;
    }
    final window = _window(geometry.plot.width);
    final index =
        (window.start +
                (position.dx / geometry.plot.width * window.count).floor())
            .clamp(window.start, window.end - 1);
    setState(() {
      _selected = index;
      _pointer = position;
    });
  }

  KeyEventResult _onKey(KeyEvent event, double plotWidth) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      setState(() {
        _selected = null;
        _pointer = null;
      });
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final window = _window(plotWidth);
      setState(() {
        _selected =
            ((_selected ?? window.end - 1) +
                    (key == LogicalKeyboardKey.arrowLeft ? -1 : 1))
                .clamp(window.start, window.end - 1);
        _pointer = null;
      });
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoom(0.8, 0.5, plotWidth);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoom(1.25, 0.5, plotWidth);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final marketColors = SwapMarketColors.of(context);
    final latest = widget.candles.lastOrNull;
    if (latest == null) return const SizedBox.shrink();
    final reference = widget.referencePrice;
    final referencePrice =
        reference != null && reference.isFinite && reference > 0
        ? reference
        : null;
    final selected = _selected == null ? latest : widget.candles[_selected!];
    final up = selected.close >= selected.open;
    final direction = up ? marketColors.buy : marketColors.sell;
    final textScaler = MediaQuery.textScalerOf(context);
    final change = (selected.close / selected.open - 1) * 100;
    final priceStyle = PTypography.labelSmall(color: colors.textSecondary)
        .copyWith(
          fontSize: 11,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final intervalTextSize = textScaler.scale(12);
        if (_intervalViewportWidth != constraints.maxWidth ||
            _intervalTextSize != intervalTextSize) {
          _intervalViewportWidth = constraints.maxWidth;
          _intervalTextSize = intervalTextSize;
          _revealInterval = true;
        }
        if (_revealInterval) {
          _revealInterval = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_intervalScroll.hasClients) return;
            final selected = _selectedIntervalKey.currentContext
                ?.findRenderObject();
            if (selected == null) return;
            // Reveal only this horizontal strip; inspecting a timeframe must
            // not scroll the surrounding trading page away from the chart.
            unawaited(
              _intervalScroll.position.ensureVisible(selected, alignment: 0.5),
            );
          });
        }
        final highest = widget.candles.map((c) => c.high).reduce(math.max);
        final lowest = widget.candles.map((c) => c.low).reduce(math.min);
        final priceAxisWidth =
            [
                  lowest,
                  highest * 1.2,
                  latest.close,
                  ?referencePrice,
                  if (_manualPriceScale case final scale?) ...[
                    scale.minimum,
                    scale.maximum,
                  ],
                ]
                .map((value) {
                  final axis = TextPainter(
                    text: TextSpan(
                      text: _price(value, step: _manualPriceScale?.step),
                      style: priceStyle,
                    ),
                    textDirection: TextDirection.ltr,
                    textScaler: textScaler,
                  )..layout();
                  return axis.width + 20;
                })
                .reduce(math.max);
        final markerLabel = TextPainter(
          text: TextSpan(
            text: referencePrice != null ? 'Reference'.tr : 'Close'.tr,
            style: priceStyle,
          ),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout();
        final axisWidth = math.max(priceAxisWidth, markerLabel.width + 20);
        final height = constraints.maxWidth < 450 ? 310.0 : 368.0;
        final geometry = _CandleGeometry(
          Size(constraints.maxWidth, height),
          axisWidth,
          textScaler.scale(11),
          hasVolume: widget.candles.any((candle) => candle.volume != null),
        );
        final window = _window(geometry.plot.width);
        final priceScale =
            _manualPriceScale ??
            _CandlePriceScale.automatic(
              widget.candles.sublist(window.start, window.end),
              referencePrice: referencePrice,
            );
        final compact = constraints.maxWidth < 500;
        final marketHeading = Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(widget.marketLabel, style: PTypography.labelMedium()),
            Text(
              '· ${widget.interval.label} · ${widget.sourceLabel}',
              style: PTypography.labelSmall(color: colors.textSecondary),
            ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    controller: _intervalScroll,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final interval in SwapCandleInterval.values)
                          TextButton(
                            key: ValueKey('candle-interval-${interval.name}'),
                            onPressed: () => widget.onIntervalChanged(interval),
                            style: TextButton.styleFrom(
                              foregroundColor: interval == widget.interval
                                  ? colors.textPrimary
                                  : colors.textSecondary,
                              backgroundColor: interval == widget.interval
                                  ? colors.selectedBackground
                                  : Colors.transparent,
                              minimumSize: const Size(36, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                              textStyle: PTypography.labelSmall(),
                            ),
                            child: Text(
                              interval.label,
                              key: interval == widget.interval
                                  ? _selectedIntervalKey
                                  : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!compact)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _control(
                        label: 'Zoom out'.tr,
                        glyph: '−',
                        onPressed: () => _zoom(1.25, 0.5, geometry.plot.width),
                      ),
                      _control(
                        label: 'Zoom in'.tr,
                        glyph: '+',
                        onPressed: () => _zoom(0.8, 0.5, geometry.plot.width),
                      ),
                      TextButton(
                        onPressed: () => setState(_reset),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                          minimumSize: const Size(44, 40),
                          textStyle: PTypography.labelSmall(),
                        ),
                        child: Text('Reset'.tr),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (compact)
              Row(
                children: [
                  Expanded(child: marketHeading),
                  PopupMenuButton<String>(
                    key: const ValueKey('candle-chart-controls'),
                    tooltip: 'Chart controls'.tr,
                    onSelected: (value) {
                      switch (value) {
                        case 'in':
                          _zoom(0.8, 0.5, geometry.plot.width);
                        case 'out':
                          _zoom(1.25, 0.5, geometry.plot.width);
                        case 'reset':
                          setState(_reset);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'in', child: Text('Zoom in'.tr)),
                      PopupMenuItem(value: 'out', child: Text('Zoom out'.tr)),
                      PopupMenuItem(value: 'reset', child: Text('Reset'.tr)),
                    ],
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: PIcon(
                          Icons.more_horiz,
                          size: 20,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            else
              marketHeading,
            const SizedBox(height: 8),
            Text(
              'Historical candle'.tr,
              style: PTypography.labelSmall(color: colors.textSecondary),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              runSpacing: 5,
              children: [
                for (final (label, value) in [
                  ('O', selected.open),
                  ('H', selected.high),
                  ('L', selected.low),
                  ('C', selected.close),
                ])
                  Text.rich(
                    TextSpan(
                      text: '$label ',
                      children: [
                        TextSpan(
                          text: _price(value),
                          style: TextStyle(color: direction),
                        ),
                      ],
                    ),
                    style: PTypography.labelSmall(color: colors.textSecondary)
                        .copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                Text(
                  '${change >= 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                  style: PTypography.labelSmall(color: direction),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (selected.volume case final volume?)
                  Text(
                    '${'Volume (ARRR)'.tr} ${_quantity(volume)}',
                    style: PTypography.labelSmall(color: colors.textSecondary),
                  ),
                Text(
                  _timestamp(selected.openTime),
                  key: SwapCandlestickChart.selectedTimeKey,
                  style: PTypography.labelSmall(color: colors.textTertiary),
                ),
                if (selected.closeTime case final end?)
                  Text(
                    'Period ends {time}'.trArgs({'time': _timestamp(end)}),
                    key: const ValueKey('swap-candle-period-end'),
                    style: PTypography.labelSmall(color: colors.textTertiary),
                  ),
                if (selected.isClosed == false)
                  Text(
                    'In progress'.tr,
                    style: PTypography.labelSmall(color: colors.warning),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Focus(
              focusNode: _focus,
              onKeyEvent: (_, event) => _onKey(event, geometry.plot.width),
              child: Semantics(
                label:
                    '${widget.marketLabel} ${widget.sourceLabel}. '
                    '${_timestamp(selected.openTime)}. '
                    '${'Open price'.tr} ${_price(selected.open)}, '
                    '${'High price'.tr} ${_price(selected.high)}, '
                    '${'Low price'.tr} ${_price(selected.low)}, '
                    '${'Close price'.tr} ${_price(selected.close)}. '
                    '${referencePrice == null ? '' : '${'Reference'.tr} ${_price(referencePrice)}. '}'
                    '${selected.volume == null ? '' : '${'Volume (ARRR)'.tr} ${_quantity(selected.volume!)}.'}',
                child: MouseRegion(
                  cursor: SystemMouseCursors.precise,
                  onHover: (event) => _inspect(event.localPosition, geometry),
                  onExit: (_) => setState(() {
                    _selected = null;
                    _pointer = null;
                  }),
                  child: Listener(
                    onPointerDown: (event) {
                      _focus.requestFocus();
                      _inspect(event.localPosition, geometry);
                    },
                    onPointerSignal: (event) {
                      if (event is! PointerScrollEvent) return;
                      if (_axisDragging) {
                        GestureBinding.instance.pointerSignalResolver.register(
                          event,
                          (_) {},
                        );
                        return;
                      }
                      final position = event.localPosition;
                      final overPriceAxis =
                          position.dx >= geometry.plot.right &&
                          position.dy >= geometry.plot.top &&
                          position.dy <= geometry.plot.bottom;
                      final overPlotOrTimeAxis =
                          position.dx >= 0 &&
                          position.dx < geometry.plot.right &&
                          position.dy >= geometry.plot.top;
                      if (!overPriceAxis && !overPlotOrTimeAxis) return;
                      final delta = overPriceAxis
                          ? event.scrollDelta.dy
                          : event.scrollDelta.dx.abs() >
                                event.scrollDelta.dy.abs()
                          ? event.scrollDelta.dx
                          : event.scrollDelta.dy;
                      if (delta == 0) return;
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) {
                          final factor = math.exp(
                            (delta / 400).clamp(-8.0, 8.0),
                          );
                          if (overPriceAxis) {
                            setState(() {
                              // A wider price label must not change the time
                              // window while the user scales prices.
                              _setViewport(window.count, _rightOffset);
                              _manualPriceScale = priceScale.scaled(factor);
                            });
                          } else {
                            _zoom(
                              factor,
                              (position.dx / geometry.plot.width).clamp(
                                0.0,
                                1.0,
                              ),
                              geometry.plot.width,
                            );
                          }
                        },
                      );
                    },
                    child: Stack(
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: () => setState(_reset),
                          onLongPressStart: (details) =>
                              _inspect(details.localPosition, geometry),
                          onLongPressMoveUpdate: (details) =>
                              _inspect(details.localPosition, geometry),
                          onLongPressEnd: (_) => setState(() {
                            _selected = null;
                            _pointer = null;
                          }),
                          onScaleStart: (details) {
                            _gestureCount = window.count;
                            _gestureOffset = _rightOffset;
                            _gestureFraction =
                                (details.localFocalPoint.dx /
                                        geometry.plot.width)
                                    .clamp(0.0, 1.0);
                          },
                          onScaleUpdate: (details) {
                            final count = _gestureCount / details.scale;
                            final fraction =
                                (details.localFocalPoint.dx /
                                        geometry.plot.width)
                                    .clamp(0.0, 1.0);
                            setState(
                              () => _setViewport(
                                count,
                                _gestureOffset +
                                    (1 - _gestureFraction) * _gestureCount -
                                    (1 - fraction) * count,
                              ),
                            );
                          },
                          child: SizedBox(
                            key: SwapCandlestickChart.canvasKey,
                            width: double.infinity,
                            height: height,
                            child: CustomPaint(
                              painter: _CandlePainter(
                                candles: widget.candles,
                                start: window.start,
                                end: window.end,
                                interval: widget.interval,
                                geometry: geometry,
                                priceScale: priceScale,
                                selected: _selected,
                                pointer: _pointer,
                                up: marketColors.buy,
                                down: marketColors.sell,
                                grid: marketColors.chartGrid,
                                foreground: colors.textSecondary,
                                background: marketColors.chartBackground,
                                selectedBackground: colors.backgroundElevated,
                                textStyle: priceStyle,
                                textScaler: textScaler,
                                referencePrice: referencePrice,
                                referenceLabel: 'Reference'.tr,
                                closeLabel: 'Close'.tr,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: axisWidth,
                          top: geometry.volume.bottom,
                          bottom: 0,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.resizeLeftRight,
                            child: GestureDetector(
                              key: SwapCandlestickChart.timeAxisKey,
                              behavior: HitTestBehavior.opaque,
                              onDoubleTap: () => setState(_reset),
                              onHorizontalDragStart: (details) {
                                _axisDragging = true;
                                _timeDragDistance = 0;
                                _gestureCount = window.count;
                                _gestureOffset = _rightOffset;
                                setState(() {
                                  _selected = null;
                                  _pointer = null;
                                });
                              },
                              onHorizontalDragUpdate: (details) {
                                _timeDragDistance += details.primaryDelta!;
                                final factor = math.exp(
                                  (_timeDragDistance / 240).clamp(-8.0, 8.0),
                                );
                                setState(
                                  () => _setViewport(
                                    _gestureCount * factor,
                                    _gestureOffset,
                                  ),
                                );
                              },
                              onHorizontalDragEnd: (_) => _axisDragging = false,
                              onHorizontalDragCancel: () =>
                                  _axisDragging = false,
                            ),
                          ),
                        ),
                        Positioned(
                          left: geometry.plot.right,
                          right: 0,
                          top: geometry.plot.top,
                          height: geometry.plot.height,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.resizeUpDown,
                            child: GestureDetector(
                              key: SwapCandlestickChart.priceAxisKey,
                              behavior: HitTestBehavior.opaque,
                              onDoubleTap: () =>
                                  setState(() => _manualPriceScale = null),
                              onVerticalDragStart: (details) {
                                _axisDragging = true;
                                _priceDragDistance = 0;
                                _priceDragScale = priceScale;
                                // Changing label width must not also change
                                // the selected span of time.
                                setState(
                                  () =>
                                      _setViewport(window.count, _rightOffset),
                                );
                              },
                              onVerticalDragUpdate: (details) {
                                // Native trackpads supply cumulative pan and
                                // drag recognizers expose its incremental delta.
                                // Local positions can move as labels relayout.
                                _priceDragDistance += details.primaryDelta!;
                                final factor = math.exp(
                                  (_priceDragDistance / 180).clamp(-8.0, 8.0),
                                );
                                setState(
                                  () => _manualPriceScale = _priceDragScale
                                      .scaled(factor),
                                );
                              },
                              onVerticalDragEnd: (_) => _axisDragging = false,
                              onVerticalDragCancel: () => _axisDragging = false,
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
        );
      },
    );
  }

  Widget _control({
    required String label,
    required String glyph,
    required VoidCallback onPressed,
  }) => Tooltip(
    message: label,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.of(context).textSecondary,
        minimumSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        textStyle: PTypography.bodyMedium(),
      ),
      child: Text(glyph, semanticsLabel: label),
    ),
  );
}

class _CandleGeometry {
  _CandleGeometry(
    Size size,
    double axisWidth,
    double fontSize, {
    required this.hasVolume,
  }) : plot = Rect.fromLTWH(
         0,
         12,
         math.max(1, size.width - axisWidth),
         size.height - (hasVolume ? 112 : 30) - fontSize * 2,
       ),
       volume = Rect.fromLTWH(
         0,
         size.height - (hasVolume ? 82 : 18) - fontSize * 2,
         math.max(1, size.width - axisWidth),
         hasVolume ? 64 : 0,
       ),
       size = size;

  final Rect plot;
  final Rect volume;
  final Size size;
  final bool hasVolume;
}

/// The displayed range is independent of candle values. Manual zoom keeps a
/// fixed range until reset; live prices must not silently undo that choice.
class _CandlePriceScale {
  _CandlePriceScale(this.minimum, this.maximum, {double? step})
    : step = step ?? _step((maximum - minimum) / 4);

  factory _CandlePriceScale.automatic(
    List<SwapCandle> candles, {
    double? referencePrice,
  }) {
    final low = [
      ...candles.map((candle) => candle.low),
      ?referencePrice,
    ].reduce(math.min);
    final high = [
      ...candles.map((candle) => candle.high),
      ?referencePrice,
    ].reduce(math.max);
    final padding = math.max(high - low, high * 0.02) * 0.1;
    final rawMinimum = math.max(0.0, low - padding);
    final rawMaximum = high + padding;
    final step = _step((rawMaximum - rawMinimum) / 4);
    return _CandlePriceScale(
      (rawMinimum / step).floor() * step,
      (rawMaximum / step).ceil() * step,
      step: step,
    );
  }

  final double minimum;
  final double maximum;
  final double step;

  _CandlePriceScale scaled(double factor) {
    final center = (minimum + maximum) / 2;
    final span = ((maximum - minimum) * factor).clamp(
      math.max(center * 0.000001, 0.000000000001),
      math.max(center * 1000, 1.0),
    );
    final lower = math.max(0.0, center - span / 2);
    return _CandlePriceScale(lower, lower + span);
  }

  static double _step(double roughStep) {
    final magnitude = math
        .pow(10, (math.log(roughStep) / math.ln10).floor())
        .toDouble();
    final normalized = roughStep / magnitude;
    return (normalized <= 1
            ? 1
            : normalized <= 2
            ? 2
            : normalized <= 2.5
            ? 2.5
            : normalized <= 5
            ? 5
            : 10) *
        magnitude;
  }
}

class _CandlePainter extends CustomPainter {
  _CandlePainter({
    required this.candles,
    required this.start,
    required this.end,
    required this.interval,
    required this.geometry,
    required this.priceScale,
    required this.selected,
    required this.pointer,
    required this.up,
    required this.down,
    required this.grid,
    required this.foreground,
    required this.background,
    required this.selectedBackground,
    required this.textStyle,
    required this.textScaler,
    required this.referencePrice,
    required this.referenceLabel,
    required this.closeLabel,
  });

  final List<SwapCandle> candles;
  final int start;
  final int end;
  final SwapCandleInterval interval;
  final _CandleGeometry geometry;
  final _CandlePriceScale priceScale;
  final int? selected;
  final Offset? pointer;
  final Color up;
  final Color down;
  final Color grid;
  final Color foreground;
  final Color background;
  final Color selectedBackground;
  final TextStyle textStyle;
  final TextScaler textScaler;
  final double? referencePrice;
  final String referenceLabel;
  final String closeLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final visible = candles.sublist(start, end);
    if (visible.isEmpty) return;
    final plot = geometry.plot;
    final volume = geometry.volume;
    canvas.drawRect(plot, Paint()..color = background);
    if (geometry.hasVolume) {
      canvas.drawRect(volume, Paint()..color = background);
    }
    final minimum = priceScale.minimum;
    final maximum = priceScale.maximum;
    final step = priceScale.step;
    final range = maximum - minimum;
    final volumeMaximum = visible
        .map((candle) => candle.volume ?? 0)
        .reduce(math.max);
    final pitch = plot.width / visible.length;
    double y(double value) =>
        plot.bottom - (value - minimum) / range * plot.height;
    final line = Paint()
      ..color = grid
      ..strokeWidth = 0.65;
    final firstTick = (minimum / step).ceil();
    final lastTick = (maximum / step).floor();
    for (var i = firstTick; i <= lastTick; i++) {
      final price = step * i;
      final at = y(price);
      canvas.drawLine(Offset(plot.left, at), Offset(plot.right, at), line);
      _text(
        canvas,
        _price(price, step: step),
        Offset(plot.right + 9, at),
        verticalCenter: true,
      );
    }
    if (geometry.hasVolume) {
      canvas.drawLine(
        Offset(volume.left, volume.top - 10),
        Offset(size.width, volume.top - 10),
        line,
      );
    }
    for (var i = 0; i <= 4; i++) {
      final x = plot.left + plot.width * i / 4;
      canvas.drawLine(Offset(x, plot.top), Offset(x, volume.bottom), line);
    }
    canvas
      ..save()
      ..clipRect(plot);
    for (var i = 0; i < visible.length; i++) {
      final candle = visible[i];
      final x = plot.left + (i + 0.5) * pitch;
      final color = candle.close >= candle.open ? up : down;
      final bodyWidth = (pitch * 0.68).clamp(1.0, 26.0);
      canvas.drawLine(
        Offset(x, y(candle.high)),
        Offset(x, y(candle.low)),
        Paint()
          ..color = color
          ..strokeWidth = 1,
      );
      final top = y(math.max(candle.open, candle.close));
      final bottom = y(math.min(candle.open, candle.close));
      canvas.drawRect(
        Rect.fromLTWH(
          x - bodyWidth / 2,
          top,
          bodyWidth,
          math.max(1.4, bottom - top),
        ),
        Paint()..color = color,
      );
    }
    canvas.restore();
    if (geometry.hasVolume && volumeMaximum > 0) {
      canvas
        ..save()
        ..clipRect(volume);
      for (var i = 0; i < visible.length; i++) {
        final candle = visible[i];
        final x = plot.left + (i + 0.5) * pitch;
        final color = candle.close >= candle.open ? up : down;
        final bodyWidth = (pitch * 0.68).clamp(1.0, 26.0);
        final height = (candle.volume ?? 0) / volumeMaximum * volume.height;
        canvas.drawRect(
          Rect.fromLTWH(
            x - bodyWidth / 2,
            volume.bottom - height,
            bodyWidth,
            height,
          ),
          Paint()..color = color.withValues(alpha: 0.5),
        );
      }
      canvas.restore();
    }
    final last = candles.last;
    final markerPrice = referencePrice ?? last.close;
    final markerColor = referencePrice != null
        ? foreground
        : last.close >= last.open
        ? up
        : down;
    if (markerPrice >= minimum && markerPrice <= maximum) {
      final at = y(markerPrice);
      _dashed(
        canvas,
        Offset(plot.left, at),
        Offset(plot.right, at),
        markerColor,
      );
      _badge(
        canvas,
        '${_price(markerPrice, step: step)}\n${referencePrice != null ? referenceLabel : closeLabel}',
        Offset(plot.right + 3, at),
        markerColor,
      );
    }
    if (geometry.hasVolume) {
      _text(
        canvas,
        _quantity(volumeMaximum),
        Offset(plot.right + 9, volume.top),
      );
      _text(
        canvas,
        '0',
        Offset(plot.right + 9, volume.bottom),
        verticalCenter: true,
      );
    }
    final index = selected;
    final hasSelection = index != null && index >= start && index < end;
    TextPainter? selectedDateLabel;
    Rect? selectedDateRect;
    if (hasSelection) {
      final selectedTime = candles[index].openTime.toUtc();
      final stamp = interval.duration < const Duration(days: 1)
          ? '${_two(selectedTime.hour)}:${_two(selectedTime.minute)}'
          : '${_two(selectedTime.day)} ${_months[selectedTime.month - 1]}';
      selectedDateLabel = _label(stamp);
      final x = plot.left + (index - start + 0.5) * pitch;
      selectedDateRect = Rect.fromLTWH(
        (x - selectedDateLabel.width / 2 - 6).clamp(
          0.0,
          math.max(0, plot.right - selectedDateLabel.width - 12),
        ),
        volume.bottom + 7,
        selectedDateLabel.width + 12,
        selectedDateLabel.height + 8,
      );
    }
    final showTime =
        visible.last.openTime.difference(visible.first.openTime) <
        const Duration(days: 1);
    final dates = visible
        .map((candle) {
          final time = candle.openTime.toUtc();
          return showTime
              ? '${_two(time.hour)}:${_two(time.minute)}'
              : '${_two(time.day)} ${_months[time.month - 1]}';
        })
        .toList(growable: false);
    final widestDate = dates.map((date) => _label(date).width).reduce(math.max);
    // Measure scaled labels before choosing tick density. At enlarged text,
    // a narrow plot may have room only for the latest visible date.
    const dateGap = 16.0;
    final dateCount = ((plot.width + dateGap) / (widestDate + dateGap))
        .floor()
        .clamp(1, math.min(5, visible.length));
    for (var i = 0; i < dateCount; i++) {
      final candleIndex = dateCount == 1
          ? visible.length - 1
          : (i * (visible.length - 1) / (dateCount - 1)).round();
      final painter = _label(dates[candleIndex]);
      final x = dateCount == 1
          ? plot.width / 2
          : plot.width * i / (dateCount - 1);
      final dateRect = Rect.fromLTWH(
        (x - painter.width / 2).clamp(
          0.0,
          math.max(0.0, plot.width - painter.width),
        ),
        volume.bottom + 12,
        painter.width,
        painter.height,
      );
      if (selectedDateRect != null &&
          dateRect.overlaps(selectedDateRect.inflate(4))) {
        continue;
      }
      painter.paint(canvas, dateRect.topLeft);
    }
    if (index == null || index < start || index >= end) return;
    final x = plot.left + (index - start + 0.5) * pitch;
    final at = (pointer?.dy ?? y(candles[index].close)).clamp(
      plot.top,
      plot.bottom,
    );
    _dashed(canvas, Offset(x, plot.top), Offset(x, volume.bottom), foreground);
    _dashed(canvas, Offset(plot.left, at), Offset(plot.right, at), foreground);
    final value = maximum - (at - plot.top) / plot.height * range;
    _badge(
      canvas,
      _price(value, step: step),
      Offset(plot.right + 3, at),
      selectedBackground,
      textColor: foreground,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(selectedDateRect!, const Radius.circular(3)),
      Paint()..color = selectedBackground,
    );
    selectedDateLabel!.paint(
      canvas,
      Offset(selectedDateRect.left + 6, selectedDateRect.top + 4),
    );
  }

  TextPainter _label(String text, {Color? color}) => TextPainter(
    text: TextSpan(
      text: text,
      style: textStyle.copyWith(color: color ?? foreground),
    ),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();

  void _text(
    Canvas canvas,
    String text,
    Offset position, {
    bool verticalCenter = false,
  }) {
    final painter = _label(text);
    painter.paint(
      canvas,
      Offset(
        position.dx,
        position.dy - (verticalCenter ? painter.height / 2 : 0),
      ),
    );
  }

  void _badge(
    Canvas canvas,
    String text,
    Offset at,
    Color fill, {
    Color? textColor,
  }) {
    final painter = _label(text, color: textColor ?? background);
    final rect = Rect.fromLTWH(
      at.dx,
      (at.dy - painter.height / 2 - 4).clamp(
        geometry.plot.top,
        math.max(geometry.plot.top, geometry.plot.bottom - painter.height - 8),
      ),
      painter.width + 12,
      painter.height + 8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()..color = fill,
    );
    painter.paint(canvas, Offset(rect.left + 6, rect.top + 4));
  }

  void _dashed(Canvas canvas, Offset from, Offset to, Color color) {
    final distance = (to - from).distance;
    final direction = (to - from) / distance;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..strokeWidth = 0.8;
    for (double offset = 0; offset < distance; offset += 6) {
      canvas.drawLine(
        from + direction * offset,
        from + direction * math.min(offset + 3, distance),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_CandlePainter old) =>
      !identical(candles, old.candles) ||
      start != old.start ||
      end != old.end ||
      interval != old.interval ||
      geometry.size != old.geometry.size ||
      geometry.plot != old.geometry.plot ||
      priceScale.minimum != old.priceScale.minimum ||
      priceScale.maximum != old.priceScale.maximum ||
      selected != old.selected ||
      pointer != old.pointer ||
      up != old.up ||
      down != old.down ||
      grid != old.grid ||
      foreground != old.foreground ||
      background != old.background ||
      selectedBackground != old.selectedBackground ||
      textStyle != old.textStyle ||
      textScaler != old.textScaler ||
      referencePrice != old.referencePrice ||
      referenceLabel != old.referenceLabel ||
      closeLabel != old.closeLabel;
}

String _price(double value, {double? step}) => value.toStringAsFixed(
  step != null
      ? math.max(4, (-math.log(step) / math.ln10).ceil() + 1).clamp(4, 12)
      : value == 0 || value >= 0.01
      ? 4
      : value >= 0.0001
      ? 6
      : 8,
);
String _quantity(double value) => value >= 1000000
    ? '${(value / 1000000).toStringAsFixed(2)}M'
    : value >= 1000
    ? '${(value / 1000).toStringAsFixed(2)}K'
    : value.toStringAsFixed(2);
String _two(int value) => value.toString().padLeft(2, '0');
String _timestamp(DateTime time) {
  final utc = time.toUtc();
  return '${_two(utc.day)} ${_months[utc.month - 1]} ${utc.year} ${_two(utc.hour)}:${_two(utc.minute)} UTC';
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
