import 'dart:math' as math;

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../data/days.dart';
import '../../data/medicine_controller.dart';

enum _Mark {
  taken('Taken'),
  skipped('Skipped'),
  missed('Not logged'),

  /// Later today. Drawn as nothing.
  open('');

  const _Mark(this.label);
  final String label;
}

/// A month of one medicine: a row per time of day and a mark per day, told
/// apart by shape as well as colour. Tapping or dragging picks a day.
class DoseHistory extends StatelessWidget {
  const DoseHistory({
    super.key,
    required this.medicine,
    required this.medicines,
    required this.selected,
    required this.onSelected,
  });

  final Medicine medicine;
  final MedicineController medicines;
  final DateTime selected;
  final ValueChanged<DateTime> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final days = lastDays(medicines.now, MedicineController.historyDays);
    final muted = TextStyle(fontSize: 13, color: tokens.inkMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        for (final time in medicine.times)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [_heading(context, time), _strip(tokens, days, time)],
          ),
        Row(
          children: [
            Expanded(child: Text(formatDay(days.first), style: muted)),
            Text('Today', style: muted),
          ],
        ),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final mark in _Mark.values)
              if (mark.label.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    CustomPaint(
                      size: const Size(8, 18),
                      painter: _StripPainter([mark], null, tokens),
                    ),
                    Text(mark.label, style: muted),
                  ],
                ),
          ],
        ),
      ],
    );
  }

  Widget _heading(BuildContext context, String time) {
    final tokens = DocMeTokens.of(context);
    final (:taken, :due) = medicines.adherence(medicine: medicine, time: time);
    return Row(
      children: [
        Expanded(
          child: Text(
            formatClock(context, time),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          ),
        ),
        Text(
          due == 0 ? 'None due yet' : '$taken of $due taken',
          style: TextStyle(fontSize: 14, color: tokens.inkMuted),
        ),
      ],
    );
  }

  Widget _strip(DocMeTokens tokens, List<DateTime> days, String time) {
    return Builder(
      builder: (context) {
        void pick(Offset at) {
          final slot = context.size!.width / days.length;
          onSelected(days[(at.dx / slot).floor().clamp(0, days.length - 1)]);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The same days can be reached with the arrows below the chart.
          excludeFromSemantics: true,
          onTapDown: (d) => pick(d.localPosition),
          onHorizontalDragUpdate: (d) => pick(d.localPosition),
          child: RepaintBoundary(
            child: CustomPaint(
              size: const Size(double.infinity, 44),
              painter: _StripPainter(
                [for (final day in days) _mark(day, time)],
                days.indexOf(selected),
                tokens,
              ),
            ),
          ),
        );
      },
    );
  }

  _Mark? _mark(DateTime day, String time) {
    final dose = medicines
        .dosesOn(day, medicine: medicine)
        .where((d) => d.time == time)
        .firstOrNull;
    if (dose == null) return null;
    if (dose.isTaken) return _Mark.taken;
    if (dose.isSkipped) return _Mark.skipped;
    return medicines.isMissed(dose) ? _Mark.missed : _Mark.open;
  }
}

class _StripPainter extends CustomPainter {
  const _StripPainter(this.marks, this.selected, this.tokens);

  final List<_Mark?> marks;
  final int? selected;
  final DocMeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / marks.length;
    final width = marks.length == 1 ? size.width : math.min(slot - 2, 14.0);
    final height = math.min(size.height, 28.0);
    final top = (size.height - height) / 2;
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = tokens.inkMuted;

    for (final (i, mark) in marks.indexed) {
      final x = slot * (i + 0.5);
      if (i == selected) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(x, size.height / 2),
              width: math.max(slot, width + 4),
              height: size.height,
            ),
            const Radius.circular(5),
          ),
          Paint()..color = tokens.surfaceMuted,
        );
      }
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - width / 2, top, width, height),
        const Radius.circular(3),
      );
      switch (mark) {
        case _Mark.taken:
          canvas.drawRRect(
            box,
            Paint()..color = tokens.accent(DocMeAccent.primary),
          );
        case _Mark.skipped:
          canvas.drawRRect(box.deflate(0.75), ink);
          canvas.drawLine(
            Offset(x - width / 2 + 1, top + height * 0.7),
            Offset(x + width / 2 - 1, top + height * 0.3),
            ink,
          );
        case _Mark.missed:
          canvas.drawCircle(
            Offset(x, size.height / 2),
            2.5,
            Paint()..color = tokens.inkMuted,
          );
        case _Mark.open || null:
          break;
      }
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) => true;
}
