import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../data/backend.dart';
import '../../data/visits.dart';
import '../connections/parts.dart';
import 'day_button.dart';
import 'visit_details.dart';
import 'visit_text.dart';
import 'week_grid.dart';

/// One week of visits: a grid where there is room for it, else day by day.
class WeekSection extends StatelessWidget {
  const WeekSection({super.key, required this.office});

  final Office office;

  /// The room seven columns need, at the normal text size.
  static const _gridWidth = 720.0;

  @override
  Widget build(BuildContext context) {
    final show = office.visits.show;
    final shownDay = office.visits.day;
    final monday = office.visits.week;
    final week = office.visits.shown;
    final failed = office.visits.failure != null && !office.visits.isLoading;
    final sunday = addDays(monday, 6);
    final from = monday.month == sunday.month
        ? '${monday.day}'
        : DateFormat('d MMM').format(monday);
    void open(ClinicVisit visit) => showVisit(context, office, visit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: SectionHeader(
                '$from to ${DateFormat('d MMM').format(sunday)}',
              ),
            ),
            IconAction(
              icon: CupertinoIcons.chevron_back,
              label: 'Previous week',
              onTap: () => show(addDays(shownDay, -7)),
            ),
            Pressable(
              onTap: () => show(office.now),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      'Today',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: DocMeTokens.of(context).ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconAction(
              icon: CupertinoIcons.chevron_forward,
              label: 'Next week',
              onTap: () => show(addDays(shownDay, 7)),
            ),
          ],
        ),
        if (week == null && failed)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: MutedText('This week could not be loaded.'),
          )
        else
          // Also while loading, so that the page does not jump.
          LayoutBuilder(
            builder: (context, constraints) {
              final room =
                  constraints.maxWidth /
                  MediaQuery.textScalerOf(context).scale(1);
              return room >= _gridWidth
                  ? WeekGrid(
                      monday: monday,
                      now: office.now,
                      week: week ?? (visits: const [], busy: const []),
                      isLoading: week == null,
                      onOpen: open,
                    )
                  : _DayList(
                      monday: monday,
                      day: shownDay,
                      week: week,
                      onDay: show,
                      onOpen: open,
                    );
            },
          ),
      ],
    );
  }
}

class _DayList extends StatelessWidget {
  const _DayList({
    required this.monday,
    required this.day,
    required this.week,
    required this.onDay,
    required this.onOpen,
  });

  final DateTime monday;
  final DateTime day;

  /// Null while it loads.
  final VisitWeek? week;
  final ValueChanged<DateTime> onDay;
  final ValueChanged<ClinicVisit> onOpen;

  List<ClinicVisit> _visitsOn(DateTime day) => [
    for (final visit in week?.visits ?? const <ClinicVisit>[])
      if (isSameDay(visit.startsAt.toLocal(), day)) visit,
  ];

  @override
  Widget build(BuildContext context) {
    final midnight = DateTime(day.year, day.month, day.day);
    final next = addDays(midnight, 1);
    DateTime within(DateTime instant) => instant.isBefore(midnight)
        ? midnight
        : instant.isAfter(next)
        ? next
        : instant;
    final rows = [
      for (final visit in _visitsOn(day))
        (
          visit.startsAt,
          ContentTile(
            icon: visit.icon,
            accent: visit.accent,
            title: visit.patientName,
            subtitle:
                '${formatSpan(context, visit.startsAt, visit.endsAt)}\n'
                '${visit.statusLabel}',
            onTap: () => onOpen(visit),
          ),
        ),
      for (final span in week?.busy ?? const <BusySpan>[])
        if (span.startsAt.isBefore(next) && span.endsAt.isAfter(midnight))
          (
            span.startsAt,
            ContentTile(
              icon: CupertinoIcons.calendar,
              accent: DocMeAccent.neutral,
              title: 'Busy',
              subtitle:
                  '${formatSpan(context, within(span.startsAt), within(span.endsAt))}'
                  '\nIn your own calendar',
            ),
          ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          spacing: 4,
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: DayButton(
                  day: addDays(monday, i),
                  selected: isSameDay(addDays(monday, i), day),
                  marked: _visitsOn(addDays(monday, i))
                      .any((visit) => !visit.isCancelled),
                  markLabel: 'has visits',
                  onTap: () => onDay(addDays(monday, i)),
                ),
              ),
          ],
        ),
        if (week == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: CupertinoActivityIndicator(),
          )
        else if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: MutedText('No visits on ${formatDay(day)}.'),
          )
        else
          ContentGroup(children: [for (final (_, row) in rows) row]),
      ],
    );
  }
}
