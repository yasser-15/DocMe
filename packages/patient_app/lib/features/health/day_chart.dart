import 'dart:math' as math;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../data/health_source.dart';

/// One bar per day, from the day's lowest to its highest reading. A day with a
/// single value is a dot, and a day without readings stays empty.
class DayChart extends StatelessWidget {
  /// Small, for a card: no scale, weekday initials only.
  const DayChart.compact({
    super.key,
    required this.days,
    required this.readings,
    required this.color,
    required this.semanticLabel,
  }) : height = 68,
       axisLabel = null,
       selected = null,
       onSelected = null;

  /// With a scale, and a day that can be picked by tapping or dragging.
  const DayChart.detailed({
    super.key,
    required this.days,
    required this.readings,
    required this.color,
    required this.semanticLabel,
    required String Function(double value) this.axisLabel,
    required this.selected,
    required ValueChanged<DateTime> this.onSelected,
  }) : height = 220;

  /// Every day of the chart, oldest first.
  final List<DateTime> days;
  final List<DayReading> readings;
  final Color color;

  /// The chart in words. Its days are listed as text next to it.
  final String semanticLabel;
  final double height;
  final String Function(double value)? axisLabel;
  final DateTime? selected;
  final ValueChanged<DateTime>? onSelected;

  static const _axisWidth = 44.0;

  void _pick(Offset at, double width) {
    final slot = (width - _axisWidth) / days.length;
    final index = (at.dx / slot).floor().clamp(0, days.length - 1);
    onSelected!(days[index]);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final byDay = {for (final r in readings) r.day: r};
    final chart = RepaintBoundary(
      child: CustomPaint(
        size: Size(double.infinity, height),
        painter: _DayChartPainter(
          days: days,
          readings: [for (final day in days) byDay[day]],
          color: color,
          // Opaque, so that the grid does not show through.
          faded: Color.alphaBlend(color.withValues(alpha: 0.4), tokens.surface),
          ink: tokens.inkMuted,
          line: tokens.hairline,
          selected: selected,
          axisLabel: axisLabel,
          axisWidth: axisLabel == null ? 0 : _axisWidth,
        ),
      ),
    );
    return Semantics(
      label: semanticLabel,
      child: onSelected == null
          ? chart
          : Builder(
              builder: (context) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapDown: (d) => _pick(d.localPosition, context.size!.width),
                onHorizontalDragUpdate: (d) =>
                    _pick(d.localPosition, context.size!.width),
                child: chart,
              ),
            ),
    );
  }
}

/// Round values that enclose [low] to [high], three to six of them.
List<double> niceTicks(double low, double high) {
  final span = high > low ? high - low : math.max(high.abs() * 0.1, 1.0);
  final rough = span / 3;
  final power = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
  final step =
      [1, 2, 2.5, 5, 10].firstWhere((m) => m * power >= rough * 0.999) * power;
  final first = (low / step).floor();
  var last = (high / step).ceil();
  if (last == first) last++;
  return [for (var i = first; i <= last; i++) i * step];
}

class _DayChartPainter extends CustomPainter {
  _DayChartPainter({
    required this.days,
    required this.readings,
    required this.color,
    required this.faded,
    required this.ink,
    required this.line,
    required this.selected,
    required this.axisLabel,
    required this.axisWidth,
  });

  final List<DateTime> days;
  final List<DayReading?> readings;
  final Color color;

  /// For the days next to the selected one.
  final Color faded;
  final Color ink;
  final Color line;
  final DateTime? selected;
  final String Function(double value)? axisLabel;
  final double axisWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final present = readings.nonNulls;
    final plot = Rect.fromLTRB(0, 6, size.width - axisWidth, size.height - 20);
    final slot = plot.width / days.length;

    if (present.isNotEmpty) {
      final ticks = niceTicks(
        present.map((r) => r.low).reduce(math.min),
        present.map((r) => r.high).reduce(math.max),
      );
      final low = ticks.first;
      final range = ticks.last - low;
      double y(double value) =>
          plot.bottom - (value - low) / range * plot.height;

      if (axisLabel case final label?) {
        for (final tick in ticks) {
          canvas.drawLine(
            Offset(0, y(tick)),
            Offset(plot.right, y(tick)),
            Paint()..color = line,
          );
          _text(canvas, label(tick), Offset(plot.right + 8, y(tick) - 7));
        }
      }
      for (final (i, reading) in readings.indexed) {
        if (reading == null) continue;
        _bar(canvas, reading, plot.left + slot * (i + 0.5), slot, y);
      }
    }

    // Initials for a week, otherwise the date once a week.
    final weekly = days.length > 7;
    for (final (i, day) in days.indexed) {
      if (weekly && (days.length - 1 - i) % 7 != 0) continue;
      final text = weekly
          ? DateFormat('d MMM').format(day)
          : DateFormat.E().format(day)[0];
      _text(
        canvas,
        text,
        Offset(slot * (i + 0.5), size.height - 14),
        centredIn: size.width,
      );
    }
  }

  void _bar(
    Canvas canvas,
    DayReading reading,
    double x,
    double slot,
    double Function(double) y,
  ) {
    final width = math.min(slot * 0.62, 16.0);
    final isTotal = reading.low == 0;
    final top = y(reading.high);
    final bottom = y(reading.low);
    // Never thinner than a dot, so a single value stays visible.
    final height = math.max(bottom - top, isTotal ? 2.0 : width);
    final rect = Rect.fromLTWH(
      x - width / 2,
      isTotal ? bottom - height : (top + bottom - height) / 2,
      width,
      height,
    );
    final radius = Radius.circular(math.min(width / 2, isTotal ? 4 : 8));
    final isFaded = selected != null && reading.day != selected;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        rect,
        topLeft: radius,
        topRight: radius,
        // A total stands on its baseline, a range floats.
        bottomLeft: isTotal ? Radius.zero : radius,
        bottomRight: isTotal ? Radius.zero : radius,
      ),
      Paint()..color = isFaded ? faded : color,
    );
  }

  /// Chart labels have a fixed size: their columns cannot grow, and every value
  /// is also shown as normal text.
  void _text(Canvas canvas, String text, Offset at, {double? centredIn}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 11, color: ink),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final left = centredIn == null
        ? at.dx
        : (at.dx - painter.width / 2).clamp(0.0, centredIn - painter.width);
    painter.paint(canvas, Offset(left, at.dy));
    painter.dispose();
  }

  @override
  bool shouldRepaint(_DayChartPainter old) =>
      old.readings != readings ||
      old.selected != selected ||
      old.color != color ||
      old.ink != ink;
}
