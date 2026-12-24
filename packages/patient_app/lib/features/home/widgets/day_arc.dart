import 'dart:ui' as ui;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../app/formats.dart';
import '../../../data/medicine_controller.dart';

/// The day from midnight to midnight as an arc, with a point for each dose:
/// filled when taken, crossed when skipped, open when still to come. The arc is
/// solid up to the current time.
class DayArc extends StatelessWidget {
  const DayArc({super.key, required this.doses, required this.now});

  /// Earliest first.
  final List<Dose> doses;
  final DateTime now;

  static double _fraction(DateTime instant) {
    final local = instant.toLocal();
    return (local.hour * 60 + local.minute) / (24 * 60);
  }

  @override
  Widget build(BuildContext context) {
    final taken = doses.where((d) => d.isTaken).length;
    return Semantics(
      label: '$taken of ${doses.length} doses taken today',
      child: RepaintBoundary(
        child: CustomPaint(
          size: const Size(double.infinity, 92),
          painter: _DayArcPainter(
            now: _fraction(now),
            points: [
              for (final d in doses)
                (
                  at: _fraction(d.dueAt),
                  label: formatTime(context, d.dueAt),
                  taken: d.isTaken,
                  skipped: d.isSkipped,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Point = ({double at, String label, bool taken, bool skipped});

class _DayArcPainter extends CustomPainter {
  const _DayArcPainter({required this.now, required this.points});

  final double now;
  final List<_Point> points;

  static const _ink = DocMeSunrise.ink;

  @override
  void paint(Canvas canvas, Size size) {
    const baseline = 62.0;
    const peak = 8.0;

    // A parabola over the day, highest at noon.
    Offset at(double t) {
      final rise = 4 * t * (1 - t);
      return Offset(t * size.width, baseline - (baseline - peak) * rise);
    }

    const steps = 72;
    final past = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i <= steps; i++) {
      final p = at(now * i / steps);
      past.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      past,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = _ink,
    );

    canvas.drawPoints(
      ui.PointMode.points,
      [
        for (var i = 0; i <= steps; i++)
          if (i / steps > now + 0.01) at(i / steps),
      ],
      Paint()
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = _ink.withValues(alpha: 0.45),
    );

    var labelsEnd = double.negativeInfinity;
    for (final point in points) {
      final centre = at(point.at);
      canvas.drawCircle(centre, 8, Paint()..color = DocMeSunrise.onInk);
      canvas.drawCircle(
        centre,
        point.taken ? 8 : 7,
        Paint()
          ..style = point.taken ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = _ink,
      );
      if (point.skipped) {
        canvas.drawLine(
          centre + const Offset(-4, 4),
          centre + const Offset(4, -4),
          Paint()
            ..strokeWidth = 2.5
            ..color = _ink,
        );
      }
      labelsEnd = _label(canvas, size, point.label, centre.dx, labelsEnd);
    }
  }

  /// Left out when it would run into the label before it, which ends at
  /// [after]. Returns where the last label ends.
  double _label(Canvas canvas, Size size, String text, double x, double after) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: _ink,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final left = (x - painter.width / 2).clamp(0.0, size.width - painter.width);
    final fits = left > after + 6;
    final end = fits ? left + painter.width : after;
    if (fits) {
      painter.paint(canvas, Offset(left, size.height - painter.height));
    }
    painter.dispose();
    return end;
  }

  @override
  bool shouldRepaint(_DayArcPainter old) =>
      old.now != now || !_samePoints(old.points, points);

  static bool _samePoints(List<_Point> a, List<_Point> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
