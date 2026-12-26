import 'dart:math' as math;

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../data/visits.dart';
import 'visit_text.dart';

/// Seven days side by side, with the visits and the doctor's busy times at
/// their hours.
class WeekGrid extends StatelessWidget {
  const WeekGrid({
    super.key,
    required this.monday,
    required this.now,
    required this.week,
    required this.isLoading,
    required this.onOpen,
  });

  /// The hours that are always shown. A visit outside them adds more.
  static const _firstHour = 8;
  static const _lastHour = 18;

  final DateTime monday;
  final DateTime now;
  final VisitWeek week;
  final bool isLoading;
  final ValueChanged<ClinicVisit> onOpen;

  /// Hours from the start of [day], within it.
  static double _hours(DateTime day, DateTime instant) {
    final local = instant.toLocal();
    if (local.isBefore(day)) return 0;
    if (!isSameDay(local, day)) return 24;
    return local.hour + local.minute / 60;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final hour = scaler.scale(72);
    final gutter = scaler.scale(52);
    var first = _firstHour;
    var last = _lastHour;
    for (final visit in week.visits) {
      final start = visit.startsAt.toLocal();
      final day = DateTime(start.year, start.month, start.day);
      first = math.min(first, start.hour);
      last = math.max(last, _hours(day, visit.endsAt).ceil());
    }
    final days = [for (var i = 0; i < 7; i++) addDays(monday, i)];
    final hourFormat = MediaQuery.alwaysUse24HourFormatOf(context)
        ? DateFormat.Hm()
        : DateFormat.j();

    return ContentCard(
      padding: const EdgeInsets.fromLTRB(4, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              SizedBox(
                width: gutter,
                child: isLoading ? const CupertinoActivityIndicator() : null,
              ),
              for (final day in days)
                Expanded(
                  child: _DayTitle(day: day, isToday: isSameDay(day, now)),
                ),
            ],
          ),
          SizedBox(
            // Room for the last hour's label below its line.
            height: (last - first) * hour + scaler.scale(16),
            child: Stack(
              children: [
                for (var i = first; i <= last; i++)
                  Positioned(
                    top: (i - first) * hour,
                    left: 0,
                    right: 0,
                    child: ExcludeSemantics(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: gutter,
                            child: Text(
                              hourFormat.format(DateTime(2024, 1, 1, i)),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: tokens.inkMuted,
                              ),
                            ),
                          ),
                          Expanded(
                            child: ColoredBox(
                              color: tokens.hairline,
                              child: const SizedBox(height: 1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Positioned(
                  left: gutter,
                  right: 0,
                  top: 0,
                  height: (last - first) * hour,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final day in days)
                        Expanded(
                          child: FocusTraversalGroup(
                            child: _column(context, day, first, last, hour),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _column(
    BuildContext context,
    DateTime day,
    int first,
    int last,
    double hour,
  ) {
    final tokens = DocMeTokens.of(context);
    final least = MediaQuery.textScalerOf(context).scale(17);
    final visits = [
      for (final visit in week.visits)
        if (isSameDay(visit.startsAt.toLocal(), day)) visit,
    ];
    // Null when all of it is outside the hours shown.
    Widget? at(
      DateTime from,
      DateTime to,
      double leastHeight,
      Widget Function(double height) child,
    ) {
      final top = math.max(_hours(day, from), first.toDouble());
      final bottom = math.min(_hours(day, to), last.toDouble());
      if (bottom <= top) return null;
      final height = math.max((bottom - top) * hour - 2, leastHeight);
      return Positioned(
        top: (top - first) * hour + 1,
        left: 3,
        right: 2,
        height: height,
        child: child(height),
      );
    }

    final hoursNow = isSameDay(day, now) ? _hours(day, now) : -1.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: tokens.hairline)),
      ),
      child: Stack(
        children: [
          for (final span in week.busy)
            ?at(
              span.startsAt,
              span.endsAt,
              0,
              (height) => _BusyBlock(span: span, height: height),
            ),
          // Below the others: its time may be somebody else's by now.
          for (final cancelled in [true, false])
            for (final visit in visits)
              if (visit.isCancelled == cancelled)
                ?at(
                  visit.startsAt,
                  visit.endsAt,
                  least,
                  (height) => _VisitBlock(
                    visit: visit,
                    height: height,
                    onTap: () => onOpen(visit),
                  ),
                ),
          if (hoursNow >= first && hoursNow < last)
            Positioned(
              top: (hoursNow - first) * hour,
              left: 0,
              right: 0,
              height: 2,
              child: IgnorePointer(
                child: ColoredBox(color: tokens.accent(DocMeAccent.emergency)),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayTitle extends StatelessWidget {
  const _DayTitle({required this.day, required this.isToday});

  final DateTime day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Semantics(
      label:
          '${isToday ? 'Today, ' : ''}'
          '${DateFormat('EEEE d MMMM').format(day)}',
      header: true,
      excludeSemantics: true,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: isToday ? tokens.action : null,
            borderRadius: const BorderRadius.all(Radius.circular(14)),
          ),
          child: Text(
            DateFormat('E d').format(day),
            maxLines: 1,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isToday ? tokens.onAction : tokens.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _BusyBlock extends StatelessWidget {
  const _BusyBlock({required this.span, required this.height});

  final BusySpan span;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Semantics(
      container: true,
      label:
          'Busy in your own calendar, '
          '${formatSpan(context, span.startsAt, span.endsAt)}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: tokens.inkMuted.withValues(alpha: 0.12),
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        child: height < MediaQuery.textScalerOf(context).scale(24)
            ? null
            : Text(
                'Busy',
                style: TextStyle(fontSize: 11.5, color: tokens.inkMuted),
              ),
      ),
    );
  }
}

class _VisitBlock extends StatelessWidget {
  const _VisitBlock({
    required this.visit,
    required this.height,
    required this.onTap,
  });

  final ClinicVisit visit;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(8));
    final cancelled = visit.isCancelled;
    final color = cancelled ? tokens.inkMuted : tokens.accent(visit.accent);
    final time = formatTime(context, visit.startsAt);
    final roomy = height >= MediaQuery.textScalerOf(context).scale(32);
    final name = TextStyle(
      fontSize: 12.5,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: cancelled ? tokens.inkMuted : tokens.ink,
      decoration: cancelled ? TextDecoration.lineThrough : null,
    );
    return Pressable(
      onTap: onTap,
      borderRadius: radius,
      semanticLabel:
          '${visit.patientName}, '
          '${formatSpan(context, visit.startsAt, visit.endsAt)}, '
          '${visit.visitMode.label}, ${visit.statusLabel}',
      child: Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          color: cancelled
              ? tokens.surfaceMuted
              : tokens.accentFill(visit.accent),
          borderRadius: radius,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(color: color, child: const SizedBox(width: 3)),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: roomy ? 1 : 0,
                ),
                child: roomy
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            visit.patientName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: name,
                          ),
                          Text(
                            visit.status == AppointmentStatus.confirmed
                                ? time
                                : '$time · ${visit.statusLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.2,
                              color: color,
                            ),
                          ),
                        ],
                      )
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          visit.patientName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: name,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
