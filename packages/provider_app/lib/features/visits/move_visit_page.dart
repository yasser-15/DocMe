import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../data/backend.dart';
import '../../data/visits.dart';
import '../connections/parts.dart';
import 'day_button.dart';
import 'visit_details.dart';

Future<void> openMoveVisit(
  BuildContext context,
  Office office,
  ClinicVisit visit,
) => Navigator.of(context).push(
  CupertinoPageRoute<void>(
    builder: (_) => MoveVisitPage(office: office, visit: visit),
  ),
);

/// Reads "14:30", "14h30", "9", "2:30 pm". Null when it is not a time.
({int hour, int minute})? parseTime(String text) {
  final match = RegExp(
    r'^(\d{1,2})(?:[:.h]\s?(\d{2})?)?\s*([ap])?\.?(?:m\.?)?$',
  ).firstMatch(text.trim().toLowerCase());
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final minute = int.parse(match[2] ?? '0');
  if (match[3] case final half?) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  }
  return hour < 24 && minute < 60 ? (hour: hour, minute: minute) : null;
}

/// A new time for a visit: one from the opening times, or any that was agreed on
/// by phone.
class MoveVisitPage extends StatefulWidget {
  const MoveVisitPage({super.key, required this.office, required this.visit});

  final Office office;
  final ClinicVisit visit;

  @override
  State<MoveVisitPage> createState() => _MoveVisitPageState();
}

class _MoveVisitPageState extends State<MoveVisitPage> {
  final _time = TextEditingController();
  final _note = TextEditingController();

  /// In local time. Null until loaded.
  Result<List<DateTime>>? _open;
  DateTime? _picked;
  late DateTime _day = _dayOf(widget.visit.startsAt.toLocal());
  late DateTime _month = DateTime(_day.year, _day.month);
  String? _problem;

  /// Whether the day still follows the first free time.
  bool _dayIsOpen = true;

  static DateTime _dayOf(DateTime instant) =>
      DateTime(instant.year, instant.month, instant.day);

  @override
  void initState() {
    super.initState();
    _time.addListener(_typed);
    _load();
  }

  @override
  void dispose() {
    _time.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final open = (await widget.office.visits.openTimes(widget.visit))
        .map((times) => [for (final time in times) time.toLocal()]);
    if (!mounted) return;
    setState(() {
      _open = open;
      final first = open.valueOrNull?.firstOrNull;
      if (!_dayIsOpen || first == null) return;
      if (_timesOn(_day).isEmpty) _show(_dayOf(first));
      _dayIsOpen = false;
    });
  }

  void _show(DateTime day) {
    _day = day;
    _month = DateTime(day.year, day.month);
  }

  void _typed() => setState(() {
    if (_time.text.isNotEmpty) _picked = null;
    _problem = null;
  });

  List<DateTime> _timesOn(DateTime day) => [
    for (final time in _open?.valueOrNull ?? const <DateTime>[])
      if (isSameDay(time, day)) time,
  ];

  /// The time that was picked, or the one that was typed.
  DateTime? get _start {
    if (_time.text.trim().isEmpty) return _picked;
    final time = parseTime(_time.text);
    return time == null
        ? null
        : DateTime(_day.year, _day.month, _day.day, time.hour, time.minute);
  }

  void _pick(DateTime time) {
    _time.clear();
    setState(() => _picked = time);
  }

  Future<void> _move() async {
    final start = _start;
    final problem = start == null
        ? _time.text.trim().isEmpty
              ? 'Choose a time, or type the one you agreed on.'
              : 'Write the time as 14:30 or 2:30 pm.'
        : !start.isAfter(widget.office.now)
        ? 'This time has passed. Choose a later one.'
        : null;
    setState(() => _problem = problem);
    if (problem != null) return;

    final failure = await widget.office.visits.move(
      widget.visit,
      start!,
      _note.text.trim(),
    );
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _problem = failure.message);
    // Something else may be at that time by now.
    if (failure.kind == DocMeFailureKind.conflict) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final visit = widget.visit;
    final start = _start;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            unawaited(Navigator.of(context).maybePop()),
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: DetailPage(
          title: 'Another time',
          maxWidth: 860,
          actionBar: SaveBar(
            label: start == null
                ? 'Move the visit'
                : 'Move to ${formatDay(start)}, ${formatTime(context, start)}',
            problem: _problem,
            onTap: _move,
          ),
          children: [
            Text(
              '${visit.patientName}, now ${formatDay(visit.startsAt)}, '
              '${formatTime(context, visit.startsAt)}',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.4,
                color: DocMeTokens.of(context).ink,
              ),
            ),
            const SizedBox(height: 6),
            const MutedText(
              'Agree on the time with the patient first. The visit is confirmed '
              'at the new time right away, and the patient sees it in DocMe.',
            ),
            const SizedBox(height: 12),
            VisitContact(visit: visit),
            TwoColumns(
              first: [
                _MonthPicker(
                  month: _month,
                  today: _dayOf(widget.office.now),
                  selected: _day,
                  hasTimes: (day) => _timesOn(day).isNotEmpty,
                  onMonth: (month) => setState(() => _month = month),
                  onDay: (day) => setState(() {
                    _show(day);
                    _dayIsOpen = false;
                    _picked = null;
                    _problem = null;
                  }),
                ),
              ],
              second: [
                SectionHeader(formatDay(_day)),
                _openTimes(),
                const SizedBox(height: 20),
                LabeledField(
                  controller: _time,
                  label: 'Or a time you agreed on',
                  hint: 'Such as 14:30',
                ),
                const SizedBox(height: 14),
                LabeledField(
                  controller: _note,
                  label: 'Note for the patient (optional)',
                  capitalization: TextCapitalization.sentences,
                  maxLength: noteLength,
                  maxLines: 4,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _openTimes() => switch (_open) {
    null => const Padding(
      padding: EdgeInsets.symmetric(vertical: 14),
      child: CupertinoActivityIndicator(),
    ),
    Err(:final failure) => LoadFailure(
      failure: failure,
      onRetry: () {
        setState(() => _open = null);
        _load();
      },
    ),
    Ok() when _timesOn(_day).isEmpty => const MutedText(
      'No opening times are free on this day.',
    ),
    Ok() => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final time in _timesOn(_day))
          SelectChip(
            label: formatTime(context, time),
            selected: time == _picked,
            onTap: () => _pick(time),
          ),
      ],
    ),
  };
}

/// One month of days. Those with a free opening time have a dot.
class _MonthPicker extends StatelessWidget {
  const _MonthPicker({
    required this.month,
    required this.today,
    required this.selected,
    required this.hasTimes,
    required this.onMonth,
    required this.onDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final bool Function(DateTime day) hasTimes;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final next = DateTime(month.year, month.month + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: SectionHeader(formatMonth(month))),
            IconAction(
              icon: CupertinoIcons.chevron_back,
              label: 'Previous month',
              onTap: month.isAfter(today)
                  ? () => onMonth(DateTime(month.year, month.month - 1))
                  : null,
            ),
            IconAction(
              icon: CupertinoIcons.chevron_forward,
              label: 'Next month',
              onTap: () => onMonth(next),
            ),
          ],
        ),
        for (
          var week = mondayOf(month);
          week.isBefore(next);
          week = addDays(week, 7)
        )
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              spacing: 4,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(child: _day(addDays(week, i))),
              ],
            ),
          ),
      ],
    );
  }

  Widget _day(DateTime day) => day.month != month.month
      ? const SizedBox.shrink()
      : DayButton(
          day: day,
          selected: day == selected,
          marked: hasTimes(day),
          markLabel: 'has free times',
          onTap: day.isBefore(today) ? null : () => onDay(day),
        );
}
