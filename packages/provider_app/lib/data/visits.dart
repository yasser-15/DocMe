import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

/// Midnight of the Monday before [day], in local time.
DateTime mondayOf(DateTime day) =>
    DateTime(day.year, day.month, day.day - (day.weekday - 1));

/// [count] calendar days later. A local day is not always 24 hours long.
DateTime addDays(DateTime day, int count) =>
    DateTime(day.year, day.month, day.day + count);

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

typedef VisitWeek = ({List<ClinicVisit> visits, List<BusySpan> busy});

/// The requests that wait for an answer, and one week of visits.
class VisitsController extends ChangeNotifier {
  VisitsController(this._provider, this._session, this._clock);

  final ProviderRepository _provider;
  final AuthSession _session;
  final DateTime Function() _clock;

  DateTime get now => _clock();

  /// Soonest first. Null until loaded.
  List<ClinicVisit>? requests;

  /// The day that is shown where there is no room for its whole [week].
  late DateTime day = now;

  /// The Monday of the week that is shown.
  DateTime get week => mondayOf(day);

  /// Null until loaded.
  VisitWeek? get shown => _weeks[week];

  /// Why the last refresh failed. What was loaded before stays.
  DocMeFailure? failure;
  DateTime? refreshedAt;

  /// Whether patients have something to book. Null until loaded.
  bool? hasPublishedService;

  final _weeks = <DateTime, VisitWeek>{};
  final _byId = <String, ClinicVisit>{};
  final _sending = <String>{};
  int _latest = 0;
  bool _loading = false;
  bool _disposed = false;

  bool get isLoading => _loading;

  bool isSending(ClinicVisit visit) => _sending.contains(visit.id);

  /// [visit] as the server last described it.
  ClinicVisit latest(ClinicVisit visit) => _byId[visit.id] ?? visit;

  void show(DateTime day) {
    final before = week;
    this.day = day;
    _notify();
    if (week != before) unawaited(refresh());
  }

  Future<void> refresh() async {
    final request = ++_latest;
    final from = week;
    final to = addDays(from, 7);
    _loading = true;
    final (requested, visits, busy) = await (
      _provider.requests(_session),
      _provider.visits(_session, from: from, to: to),
      _provider.busy(_session, from: from, to: to),
    ).wait;
    // An older answer must not undo what was done since.
    if (request != _latest) return;
    _loading = false;
    if (requested case Ok(:final value)) {
      requests = value;
      _remember(value);
    }
    if (visits case Ok(:final value)) {
      _weeks[from] = (
        visits: value,
        busy: busy.valueOrNull ?? _weeks[from]?.busy ?? const [],
      );
      _remember(value);
    }
    failure =
        requested.failureOrNull ?? visits.failureOrNull ?? busy.failureOrNull;
    if (failure == null) refreshedAt = now;
    _notify();
  }

  Future<void> loadServices() async {
    if (await _provider.services(_session) case Ok(:final value)) {
      hasPublishedService = value.any((service) => service.isPublished);
      _notify();
    }
  }

  Future<DocMeFailure?> confirm(ClinicVisit visit) =>
      _act(visit, () => _provider.confirm(_session, visit.id));

  Future<DocMeFailure?> cancel(ClinicVisit visit, String note) =>
      _act(visit, () => _provider.cancel(_session, visit.id, note: note));

  Future<DocMeFailure?> move(ClinicVisit visit, DateTime start, String note) =>
      _act(
        visit,
        () => _provider.reschedule(_session, visit.id, start, note: note),
      );

  Future<DocMeFailure?> complete(ClinicVisit visit) =>
      _act(visit, () => _provider.complete(_session, visit.id));

  Future<DocMeFailure?> markNoShow(ClinicVisit visit) =>
      _act(visit, () => _provider.markNoShow(_session, visit.id));

  Future<Result<List<DateTime>>> openTimes(ClinicVisit visit) =>
      _provider.openTimes(_session, visit.id);

  Future<DocMeFailure?> _act(
    ClinicVisit visit,
    Future<Result<ClinicVisit>> Function() send,
  ) async {
    _sending.add(visit.id);
    _notify();
    final result = await send();
    _sending.remove(visit.id);
    if (result case Ok(:final value)) _replace(value);
    _notify();
    // After a refusal too: the visit is not what was on the screen.
    if (!_disposed) unawaited(refresh());
    return result.failureOrNull;
  }

  void _remember(List<ClinicVisit> visits) {
    for (final visit in visits) {
      _byId[visit.id] = visit;
    }
  }

  void _replace(ClinicVisit visit) {
    _byId[visit.id] = visit;
    requests = [
      for (final other in requests ?? const <ClinicVisit>[])
        if (other.id != visit.id) other,
    ];
    final home = mondayOf(visit.startsAt.toLocal());
    for (final MapEntry(key: monday, value: week) in [..._weeks.entries]) {
      _weeks[monday] = (
        visits: [
          for (final other in week.visits)
            if (other.id != visit.id) other,
          if (monday == home) visit,
        ],
        busy: week.busy,
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
