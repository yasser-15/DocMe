import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../app/formats.dart';
import '../../../app/not_available.dart';
import '../../../data/medicine_controller.dart';
import '../../../data/photo_reader.dart';
import '../../medicines/add_medicine_page.dart';
import 'day_arc.dart';

/// Hero surface: the next medication dose, on a sunrise that moves across the
/// card as the day goes by.
///
/// A plain gradient, not glass: this sits in a scrolling list.
class NextDoseCard extends StatelessWidget {
  const NextDoseCard({
    super.key,
    required this.medicines,
    required this.photos,
  });

  final MedicineController medicines;
  final PhotoReader photos;

  @override
  Widget build(BuildContext context) {
    final now = medicines.now;
    final today = medicines.today;
    final next = medicines.next;
    final last = medicines.lastLogged;
    final isEmpty = medicines.medicines.isEmpty && today.isEmpty;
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
              if (next != null)
                _Heading(
                  eyebrow: formatDue(next.dueAt, now),
                  title: next.medicine.label,
                  detail: next.medicine.dosage,
                )
              else if (isEmpty)
                const _Heading(
                  eyebrow: 'Medicines',
                  title: 'Add your medicines',
                  detail: 'See what to take next, and keep track of each one.',
                )
              else
                _Heading(
                  eyebrow: 'Today',
                  title: today.isEmpty ? 'No doses today' : 'All doses logged',
                  detail: _tomorrow(context),
                ),
              const SizedBox(height: 12),
              DayArc(doses: today, now: now),
              const SizedBox(height: 16),
              if (next != null) _actions(context, next),
              if (isEmpty)
                DocMeButton(
                  label: 'Add a medicine',
                  icon: CupertinoIcons.add,
                  background: DocMeSunrise.ink,
                  foreground: DocMeSunrise.onInk,
                  onTap: () => addMedicine(context, medicines, photos),
                ),
              if (last != null) _undo(context, last),
            ],
          ),
        ),
      ),
    );
  }

  /// Empty when every medicine was stopped.
  String _tomorrow(BuildContext context) => switch (medicines.firstTomorrow) {
    null => '',
    final dose =>
      'Next is ${dose.medicine.label}, tomorrow at '
          '${formatTime(context, dose.dueAt)}.',
  };

  Widget _actions(BuildContext context, Dose next) => Row(
    spacing: 10,
    children: [
      Expanded(
        flex: 3,
        child: DocMeButton(
          label: 'Taken',
          icon: CupertinoIcons.checkmark_alt,
          background: DocMeSunrise.ink,
          foreground: DocMeSunrise.onInk,
          onTap: () => saved(context, medicines.log(next, skipped: false)),
        ),
      ),
      Expanded(
        flex: 2,
        child: DocMeButton(
          label: 'Skip',
          background: const Color(0x8CFFFFFF),
          foreground: DocMeSunrise.ink,
          onTap: () => saved(context, medicines.log(next, skipped: true)),
        ),
      ),
    ],
  );

  Widget _undo(BuildContext context, Dose last) {
    final what = '${last.medicine.label} ${last.isTaken ? 'taken' : 'skipped'}';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                what,
                style: const TextStyle(fontSize: 14.5, color: DocMeSunrise.ink),
              ),
            ),
          ),
          Pressable(
            onTap: () => saved(context, medicines.clear(last)),
            semanticLabel: 'Undo, $what',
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

  /// May be empty.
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
        if (detail.isNotEmpty)
          Text(
            detail,
            style: const TextStyle(fontSize: 15, color: DocMeSunrise.ink),
          ),
      ],
    );
  }
}
