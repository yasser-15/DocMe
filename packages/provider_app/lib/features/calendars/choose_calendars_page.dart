import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';

/// Which calendars of an account to read, and which one gets the visits. Closes
/// with true when something changed.
class ChooseCalendarsPage extends StatefulWidget {
  const ChooseCalendarsPage({
    super.key,
    required this.office,
    required this.service,
    required this.calendars,
  });

  final Office office;
  final OutsideService service;

  /// Those of this account that DocMe reads already.
  final List<OwnCalendar> calendars;

  @override
  State<ChooseCalendarsPage> createState() => _ChooseCalendarsPageState();
}

class _ChooseCalendarsPageState extends State<ChooseCalendarsPage> {
  late final List<OwnCalendar> _calendars = [...widget.calendars];

  /// What can still be added, once loaded.
  List<OutsideChoice>? _choices;
  DocMeFailure? _failure;

  /// Ids of [_choices].
  final Set<String> _chosen = {};

  /// Either an [OwnCalendar] or an [OutsideChoice]. Null for none.
  late Object? _target = _calendars.where((c) => c.addsVisits).firstOrNull;

  /// The doctor said so, also when they said none.
  late bool _targetIsSet = _calendars.isNotEmpty;
  bool _changed = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final office = widget.office;
    final result = await office.provider.calendarChoices(
      office.session,
      widget.service,
    );
    if (!mounted) return;
    setState(() {
      _choices = result.valueOrNull;
      _failure = result.failureOrNull;
    });
  }

  static bool _isReadOnly(OutsideChoice choice) => choice.detail == 'Read only';

  /// The first calendar one can write to, until the doctor says otherwise.
  void _toggle(OutsideChoice choice) => setState(() {
    if (_chosen.remove(choice.id)) {
      if (_target == choice) _target = null;
    } else {
      _chosen.add(choice.id);
      if (!_targetIsSet && _target == null && !_isReadOnly(choice)) {
        _target = choice;
      }
    }
  });

  void _setTarget(Object? target) => setState(() {
    _target = target;
    _targetIsSet = true;
  });

  Future<void> _save() async {
    final ChooseCalendarsPage(:office, :service) = widget;
    setState(() => _problem = null);
    for (final choice in [..._choices!]) {
      if (!_chosen.contains(choice.id)) continue;
      final result = await office.provider.addCalendar(
        office.session,
        service,
        choice,
        addsVisits: choice == _target,
      );
      if (!_keep(result, replaces: choice)) return;
    }
    for (final calendar in [..._calendars]) {
      final adds = calendar == _target;
      if (calendar.addsVisits == adds) continue;
      final result = await office.provider.setAddsVisits(
        office.session,
        calendar,
        adds,
      );
      if (!_keep(result, replaces: calendar)) return;
    }
    if (mounted) Navigator.of(context).pop(_changed);
  }

  /// Notes what is done, so that trying again after a problem does only the rest.
  bool _keep(Result<OwnCalendar> result, {required Object replaces}) {
    if (!mounted) return false;
    switch (result) {
      case Ok(:final value):
        setState(() {
          _changed = true;
          if (replaces is OutsideChoice) {
            _choices!.remove(replaces);
            _chosen.remove(replaces.id);
          } else {
            _calendars.remove(replaces);
          }
          _calendars.add(value);
          if (_target == replaces) _target = value;
        });
        return true;
      case Err(:final failure):
        setState(() => _problem = failure.message);
        return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    return PopScope(
      canPop: !_changed,
      // Part of it was saved before a problem.
      onPopInvokedWithResult: (popped, _) {
        if (!popped) Navigator.of(context).pop(true);
      },
      child: DetailPage(
        title: widget.service.label,
        actionBar: choices == null
            ? null
            : SaveBar(label: 'Save', problem: _problem, onTap: _save),
        children: [
          if (_failure case final failure?)
            LoadFailure(
              failure: failure,
              onRetry: () {
                setState(() => _failure = null);
                _load();
              },
            )
          else if (choices == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CupertinoActivityIndicator(),
            )
          else ...[
            const SectionHeader('Keep my busy times free'),
            if (choices.isEmpty)
              const MutedText('DocMe already reads every calendar you have.')
            else
              ContentCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final choice in choices)
                      ChoiceRow(
                        title: choice.name,
                        detail: choice.detail,
                        selected: _chosen.contains(choice.id),
                        onTap: () => _toggle(choice),
                      ),
                  ],
                ),
              ),
            if (_calendars.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                child: MutedText(
                  'Already read: ${_calendars.map((c) => c.name).join(', ')}.',
                ),
              ),
            const SectionHeader('Add confirmed visits to'),
            ContentCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final calendar in _calendars)
                    ChoiceRow(
                      title: calendar.name,
                      selected: calendar == _target,
                      onTap: () => _setTarget(calendar),
                    ),
                  for (final choice in choices)
                    if (_chosen.contains(choice.id) && !_isReadOnly(choice))
                      ChoiceRow(
                        title: choice.name,
                        selected: choice == _target,
                        onTap: () => _setTarget(choice),
                      ),
                  ChoiceRow(
                    title: 'None of them',
                    selected: _target == null,
                    onTap: () => _setTarget(null),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: MutedText(
                'DocMe writes the patient’s name and the kind of visit. Anyone '
                'who can see this calendar sees that too.',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
