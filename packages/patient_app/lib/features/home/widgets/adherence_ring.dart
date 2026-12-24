import 'dart:math' as math;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// Circular adherence meter with the percentage inside.
class AdherenceRing extends StatelessWidget {
  const AdherenceRing({super.key, required this.value, this.size = 92});

  /// 0.0 – 1.0
  final double value;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Clamp once here so the label and the arc can never disagree.
    final fraction = value.clamp(0.0, 1.0);
    final tokens = DocMeTokens.of(context);

    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RingPainter(
          value: fraction,
          track: tokens.surfaceMuted,
          arc: tokens.accent(DocMeAccent.primary),
        ),
        child: Padding(
          padding: EdgeInsets.all(size * 0.18),
          // Shrinks rather than spills out when the text size is large.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${(fraction * 100).round()}%',
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.8,
                color: tokens.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.value,
    required this.track,
    required this.arc,
  });

  final double value;
  final Color track;
  final Color arc;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.1;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawOval(rect, paint..color = track);
    // A round cap would otherwise draw a dot at 0%.
    if (value > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        paint..color = arc,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.arc != arc || old.track != track;
}
