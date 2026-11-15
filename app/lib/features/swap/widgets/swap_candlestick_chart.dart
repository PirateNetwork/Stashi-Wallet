import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_candle_history.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_icon.dart';

/// A display-only view of exchange candles. Inspection never changes an order.
class SwapCandlestickChart extends StatefulWidget {
  const SwapCandlestickChart({
    required this.candles,
    required this.interval,
    required this.onIntervalChanged,
    this.marketLabel = 'ARRR/USDT',
    this.sourceLabel = 'MEXC',
    super.key,
  });

  final List<SwapCandle> candles;
  final SwapCandleInterval interval;
  final ValueChanged<SwapCandleInterval> onIntervalChanged;
  final String marketLabel;
  final String sourceLabel;

  static const canvasKey = ValueKey('swap-candle-canvas');
  static const selectedTimeKey = ValueKey('swap-candle-selected-time');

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
    if (position.dx < 0 || position.dx >= geometry.plot.right) return;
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
    final latest = widget.candles.lastOrNull;
    if (latest == null) return const SizedBox.shrink();
    final selected = _selected == null ? latest : widget.candles[_selected!];
    final up = selected.close >= selected.open;
    final direction = up ? colors.success : colors.error;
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
        final axisWidth = [lowest, highest * 1.2, latest.close]
            .map((value) {
              final axis = TextPainter(
                text: TextSpan(text: _price(value), style: priceStyle),
                textDirection: TextDirection.ltr,
                textScaler: textScaler,
              )..layout();
              return axis.width + 20;
            })
            .reduce(math.max);
        final height = constraints.maxWidth < 450 ? 310.0 : 368.0;
        final geometry = _CandleGeometry(
          Size(constraints.maxWidth, height),
          axisWidth,
          textScaler.scale(11),
        );
        final window = _window(geometry.plot.width);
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
                            key: ValueKey(
                              'candle-interval-${interval.apiValue}',
                            ),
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
                Text(
                  '${'Volume (ARRR)'.tr} ${_quantity(selected.volume)}',
                  style: PTypography.labelSmall(color: colors.textSecondary),
                ),
                Text(
                  _timestamp(selected.openTime),
                  key: SwapCandlestickChart.selectedTimeKey,
                  style: PTypography.labelSmall(color: colors.textTertiary),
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
                    '${'Volume (ARRR)'.tr} ${_quantity(selected.volume)}.',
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
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) => _zoom(
                          math.exp(event.scrollDelta.dy / 400),
                          (event.localPosition.dx / geometry.plot.width).clamp(
                            0.0,
                            1.0,
                          ),
                          geometry.plot.width,
                        ),
                      );
                    },
                    child: GestureDetector(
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
                            (details.localFocalPoint.dx / geometry.plot.width)
                                .clamp(0.0, 1.0);
                      },
                      onScaleUpdate: (details) {
                        final count = _gestureCount / details.scale;
                        final fraction =
                            (details.localFocalPoint.dx / geometry.plot.width)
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
                        height: height,
                        child: CustomPaint(
                          painter: _CandlePainter(
                            candles: widget.candles,
                            start: window.start,
                            end: window.end,
                            interval: widget.interval,
                            geometry: geometry,
                            selected: _selected,
                            pointer: _pointer,
                            up: colors.success,
                            down: colors.error,
                            grid: colors.borderSubtle,
                            foreground: colors.textSecondary,
                            background: colors.backgroundSurface,
                            selectedBackground: colors.backgroundElevated,
                            textStyle: priceStyle,
                            textScaler: textScaler,
                          ),
                        ),
                      ),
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
  _CandleGeometry(Size size, double axisWidth, double fontSize)
    : plot = Rect.fromLTWH(
        0,
        12,
        math.max(1, size.width - axisWidth),
        size.height - 112 - fontSize * 2,
      ),
      volume = Rect.fromLTWH(
        0,
        size.height - 82 - fontSize * 2,
        math.max(1, size.width - axisWidth),
        64,
      ),
      size = size;

  final Rect plot;
  final Rect volume;
  final Size size;
}

class _CandlePainter extends CustomPainter {
  _CandlePainter({
    required this.candles,
    required this.start,
    required this.end,
    required this.interval,
    required this.geometry,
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
  });

  final List<SwapCandle> candles;
  final int start;
  final int end;
  final SwapCandleInterval interval;
  final _CandleGeometry geometry;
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

  @override
  void paint(Canvas canvas, Size size) {
    final visible = candles.sublist(start, end);
    if (visible.isEmpty) return;
    final plot = geometry.plot;
    final volume = geometry.volume;
    final low = visible.map((c) => c.low).reduce(math.min);
    final high = visible.map((c) => c.high).reduce(math.max);
    final padding = math.max(high - low, high * 0.02) * 0.1;
    final rawMinimum = math.max(0.0, low - padding);
    final rawMaximum = high + padding;
    // Use round price increments, rather than arbitrary endpoints, so the
    // vertical scale remains easy to read while panning and zooming.
    final roughStep = (rawMaximum - rawMinimum) / 4;
    final magnitude = math
        .pow(10, (math.log(roughStep) / math.ln10).floor())
        .toDouble();
    final normalizedStep = roughStep / magnitude;
    final step =
        (normalizedStep <= 1
            ? 1
            : normalizedStep <= 2
            ? 2
            : normalizedStep <= 2.5
            ? 2.5
            : normalizedStep <= 5
            ? 5
            : 10) *
        magnitude;
    final minimum = (rawMinimum / step).floor() * step;
    final maximum = (rawMaximum / step).ceil() * step;
    final range = maximum - minimum;
    final volumeMaximum = visible.map((c) => c.volume).reduce(math.max);
    final pitch = plot.width / visible.length;
    double y(double value) =>
        plot.bottom - (value - minimum) / range * plot.height;
    final line = Paint()
      ..color = grid
      ..strokeWidth = 0.65;
    final tickCount = ((maximum - minimum) / step).round();
    for (var i = 0; i <= tickCount; i++) {
      final price = minimum + step * i;
      final at = y(price);
      canvas.drawLine(Offset(plot.left, at), Offset(plot.right, at), line);
      _text(
        canvas,
        _price(price),
        Offset(plot.right + 9, at),
        verticalCenter: true,
      );
    }
    canvas.drawLine(
      Offset(volume.left, volume.top - 10),
      Offset(size.width, volume.top - 10),
      line,
    );
    for (var i = 0; i <= 4; i++) {
      final x = plot.left + plot.width * i / 4;
      canvas.drawLine(Offset(x, plot.top), Offset(x, volume.bottom), line);
    }
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(plot.left, plot.top, plot.right, volume.bottom));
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
      if (volumeMaximum > 0) {
        final height = candle.volume / volumeMaximum * volume.height;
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
    }
    canvas.restore();
    final last = candles.last;
    final lastColor = last.close >= last.open ? up : down;
    if (last.close >= minimum && last.close <= maximum) {
      final at = y(last.close);
      _dashed(canvas, Offset(plot.left, at), Offset(plot.right, at), lastColor);
      _badge(canvas, _price(last.close), Offset(plot.right + 3, at), lastColor);
    }
    _text(canvas, _quantity(volumeMaximum), Offset(plot.right + 9, volume.top));
    _text(
      canvas,
      '0',
      Offset(plot.right + 9, volume.bottom),
      verticalCenter: true,
    );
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
    final at =
        pointer?.dy.clamp(plot.top, plot.bottom) ?? y(candles[index].close);
    _dashed(canvas, Offset(x, plot.top), Offset(x, volume.bottom), foreground);
    _dashed(canvas, Offset(plot.left, at), Offset(plot.right, at), foreground);
    final value = maximum - (at - plot.top) / plot.height * range;
    _badge(
      canvas,
      _price(value),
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
      at.dy - painter.height / 2 - 4,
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
      selected != old.selected ||
      pointer != old.pointer ||
      up != old.up ||
      down != old.down ||
      grid != old.grid ||
      foreground != old.foreground ||
      background != old.background ||
      selectedBackground != old.selectedBackground ||
      textStyle != old.textStyle ||
      textScaler != old.textScaler;
}

String _price(double value) => value.toStringAsFixed(
  value == 0 || value >= 0.01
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
