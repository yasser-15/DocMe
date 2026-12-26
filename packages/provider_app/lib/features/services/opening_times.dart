import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../connections/parts.dart';
import 'start_times.dart';

// 1 January 2024 was a Monday.
String _dayName(int weekday) =>
    DateFormat.EEEE().format(DateTime(2024, 1, weekday));

typedef _Span = ({TextEditingController from, TextEditingController to});

/// Makes start times for several days at once, and adds or removes single ones.
class OpeningTimesEditor extends StatefulWidget {
  const OpeningTimesEditor({
    super.key,
    required this.times,
    required this.duration,
    required this.onChanged,
  });

  final List<OpeningTime> times;

  /// Of a visit in minutes, or null while that is not a number.
  final int? Function() duration;
  final ValueChanged<Iterable<OpeningTime>> onChanged;

  @override
  State<OpeningTimesEditor> createState() => _OpeningTimesEditorState();
}

class _OpeningTimesEditorState extends State<OpeningTimesEditor> {
  Set<int> _days = {1, 2, 3, 4, 5};
  final List<_Span> _spans = [];
  final _every = TextEditingController(text: '30');
  String? _problem;

  _Span _span(String from, String to) => (
    from: TextEditingController(text: formatClock(context, from)),
    to: TextEditingController(text: formatClock(context, to)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_spans.isEmpty) {
      _spans.addAll([_span('09:00', '12:00'), _span('14:00', '17:00')]);
    }
  }

  @override
  void dispose() {
    for (final span in _spans) {
      span.from.dispose();
      span.to.dispose();
    }
    _every.dispose();
    super.dispose();
  }

  void _fill() {
    final every = int.tryParse(_every.text.trim());
    final duration = widget.duration();
    final starts = <String>{};
    String? problem;
    if (_days.isEmpty) {
      problem = 'Choose at least one day.';
    } else if (duration == null) {
      problem = 'Fill in the length of the visit first, from 5 to 480.';
    } else if (every == null || every < 5) {
      problem = 'Write how many minutes apart visits start, at least 5.';
    } else {
      for (final span in _spans) {
        final from = readTime(span.from.text);
        final to = readTime(span.to.text);
        if (from == null || to == null) {
          problem = 'Write times such as 9:00 or 14:30.';
          break;
        }
        final fitting = startTimes(
          from: from,
          to: to,
          every: every,
          duration: duration,
        );
        if (fitting.isEmpty) {
          problem =
              'A visit of $duration minutes does not fit between '
              '${formatClock(context, from)} and ${formatClock(context, to)}.';
          break;
        }
        starts.addAll(fitting);
      }
    }
    setState(() => _problem = problem);
    if (problem != null) return;
    widget.onChanged([
      ...widget.times.where((time) => !_days.contains(time.weekday)),
      for (final day in _days)
        for (final start in starts) (weekday: day, time: start),
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ContentCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            const MutedText('Fill in several days at once'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var day = 1; day <= 7; day++)
                  SelectChip(
                    label: formatWeekdays({day}),
                    selected: _days.contains(day),
                    onTap: () => setState(
                      () => _days = _days.contains(day)
                          ? _days.difference({day})
                          : {..._days, day},
                    ),
                  ),
              ],
            ),
            for (final (i, span) in _spans.indexed) _spanFields(i, span),
            Semantics(
              container: true,
              child: DocMeButton.quiet(
                context,
                label: 'Add hours',
                icon: CupertinoIcons.add,
                onTap: () =>
                    setState(() => _spans.add(_span('18:00', '20:00'))),
              ),
            ),
            LabeledField(
              controller: _every,
              label: 'A visit can start every … minutes',
              keyboard: TextInputType.number,
            ),
            if (_problem case final problem?) ProblemText(problem),
            Semantics(
              container: true,
              child: DocMeButton(
                label: _days.isEmpty
                    ? 'Set these times'
                    : 'Set these times for ${formatWeekdays(_days)}',
                onTap: _fill,
              ),
            ),
            const MutedText('Replaces the times these days have now.'),
          ],
        ),
      ),
      const SizedBox(height: 20),
      for (var day = 1; day <= 7; day++)
        _Day(
          weekday: day,
          times: [
            for (final time in widget.times)
              if (time.weekday == day) time.time,
          ],
          onAdd: (time) =>
              widget.onChanged([...widget.times, (weekday: day, time: time)]),
          onRemove: (removed) => widget.onChanged([
            for (final time in widget.times)
              if (time.weekday != day || !removed.contains(time.time)) time,
          ]),
        ),
    ],
  );

  Widget _spanFields(int index, _Span span) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: 10,
    children: [
      Expanded(
        child: LabeledField(controller: span.from, label: 'From'),
      ),
      Expanded(
        child: LabeledField(controller: span.to, label: 'To'),
      ),
      if (_spans.length > 1)
        IconAction(
          icon: CupertinoIcons.xmark,
          label: 'Remove these hours',
          onTap: () {
            setState(() => _spans.removeAt(index));
            // Its fields are still on the screen until the next frame.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              span.from.dispose();
              span.to.dispose();
            });
          },
        ),
    ],
  );
}

class _Day extends StatefulWidget {
  const _Day({
    required this.weekday,
    required this.times,
    required this.onAdd,
    required this.onRemove,
  });

  final int weekday;
  final List<String> times;
  final ValueChanged<String> onAdd;
  final ValueChanged<Set<String>> onRemove;

  @override
  State<_Day> createState() => _DayState();
}

class _DayState extends State<_Day> {
  final _time = TextEditingController();
  bool _adding = false;
  String? _problem;

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  void _add() {
    final time = readTime(_time.text);
    setState(
      () => _problem = time == null ? 'Write a time such as 9:00.' : null,
    );
    if (time == null) return;
    _time.clear();
    widget.onAdd(time);
  }

  @override
  Widget build(BuildContext context) {
    final day = _dayName(widget.weekday);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  day,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: DocMeTokens.of(context).ink,
                  ),
                ),
              ),
              if (widget.times.isNotEmpty)
                IconAction(
                  icon: CupertinoIcons.trash,
                  label: 'Remove all times on $day',
                  onTap: () => widget.onRemove({...widget.times}),
                ),
              IconAction(
                icon: _adding ? CupertinoIcons.xmark : CupertinoIcons.add,
                label: _adding
                    ? 'Stop adding times on $day'
                    : 'Add a time on $day',
                onTap: () => setState(() {
                  _adding = !_adding;
                  _problem = null;
                }),
              ),
            ],
          ),
          if (widget.times.isEmpty)
            const MutedText('Closed')
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final time in widget.times)
                  RemovableChip(
                    label: formatClock(context, time),
                    semanticLabel:
                        'Remove ${formatClock(context, time)} on $day',
                    onRemove: () => widget.onRemove({time}),
                  ),
              ],
            ),
          if (_adding) ...[
            LabeledField(
              controller: _time,
              label: 'Another time on $day',
              hint: 'Such as 9:00',
              onSubmitted: _add,
            ),
            if (_problem case final problem?) ProblemText(problem),
            DocMeButton.quiet(context, label: 'Add this time', onTap: _add),
          ],
        ],
      ),
    );
  }
}
