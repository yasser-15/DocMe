import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../app/formats.dart';
import '../../../data/dose_controller.dart';
import 'day_arc.dart';

/// Hero surface: the next medication dose, on a sunrise that moves across the
/// card as the day goes by.
///
/// A plain gradient, not glass: this sits in a scrolling list.
class NextDoseCard extends StatelessWidget {
  const NextDoseCard({super.key, required this.doses});

  final DoseController doses;

  @override
  Widget build(BuildContext context) {
    final now = doses.now;
    final next = doses.next;
    final last = doses.lastLogged;
    final dayFraction = (now.hour * 60 + now.minute) / (24 * 60);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(28)),
        gradient: RadialGradient(
          center: Alignment(dayFraction * 2 - 1, 1.5),
          radius: 1.5,
          colors: DocMeSunrise.colors.reversed.toList(),
          stops: const [0.15, 0.42, 0.68, 1],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: DocMeSunrise.ink),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (next == null)
                const _Heading(
                  eyebrow: 'Today',
                  title: 'All doses logged',
                  detail: 'Your next dose is tomorrow morning.',
                )
              else
                _Heading(
                  eyebrow: formatDue(next.dueAt, now),
                  title: next.medicationLabel,
                  detail: next.dosageLabel,
                ),
              const SizedBox(height: 12),
              DayArc(doses: doses.doses, now: now),
              const SizedBox(height: 16),
              if (next != null) _actions(next),
              if (last != null) _undo(last),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actions(ScheduledDose next) => Row(
    spacing: 10,
    children: [
      Expanded(
        flex: 3,
        child: DocMeButton(
          label: 'Taken',
          icon: CupertinoIcons.checkmark_alt,
          background: DocMeSunrise.ink,
          foreground: DocMeSunrise.onInk,
          onTap: () => doses.log(next, skipped: false),
        ),
      ),
      Expanded(
        flex: 2,
        child: DocMeButton(
          label: 'Skip',
          background: const Color(0x8CFFFFFF),
          foreground: DocMeSunrise.ink,
          onTap: () => doses.log(next, skipped: true),
        ),
      ),
    ],
  );

  Widget _undo(ScheduledDose last) {
    final verb = last.isTaken ? 'taken' : 'skipped';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                '${last.medicationLabel} $verb',
                style: const TextStyle(
                  fontSize: 14.5,
                  color: DocMeSunrise.ink,
                ),
              ),
            ),
          ),
          Pressable(
            onTap: () => doses.clear(last),
            semanticLabel: 'Undo, ${last.medicationLabel} $verb',
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 13),
              child: Text(
                'Undo',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: DocMeSunrise.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.eyebrow,
    required this.title,
    required this.detail,
  });

  final String eyebrow;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          eyebrow,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: DocMeSunrise.ink,
          ),
        ),
        Text(
          title,
          style: const TextStyle(
            fontSize: 30,
            height: 1.1,
            fontWeight: FontWeight.w600,
            letterSpacing: -1.1,
            color: DocMeSunrise.ink,
          ),
        ),
        Text(
          detail,
          style: const TextStyle(fontSize: 15, color: DocMeSunrise.ink),
        ),
      ],
    );
  }
}
