import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'sample_data.dart';

/// Today's doses and what the user has logged against them.
///
/// In memory only: logs are lost on restart until this is backed by a
/// repository.
class DoseController extends ChangeNotifier {
  DoseController({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    _now = _clock();
    _doses = SampleData.dosesFor(_now);
  }

  final DateTime Function() _clock;
  late DateTime _now;
  late List<ScheduledDose> _doses;
  int? _lastLogged;

  /// Local time as of the last [tick].
  DateTime get now => _now;

  List<ScheduledDose> get doses => List.unmodifiable(_doses);

  /// The earliest dose with no log. May be overdue.
  ScheduledDose? get next => _doses.where((d) => d.isPending).firstOrNull;

  /// The dose most recently logged by the user, while it can still be undone.
  ScheduledDose? get lastLogged =>
      _lastLogged == null ? null : _doses[_lastLogged!];

  int get takenToday => _doses.where((d) => d.isTaken).length;

  AdherenceSummary get adherence {
    const past = SampleData.pastAdherence;
    return AdherenceSummary(
      taken: past.taken + takenToday,
      skipped: past.skipped + _doses.where((d) => d.isSkipped).length,
      dueCount: past.dueCount + _doses.length,
      currentStreakDays: past.currentStreakDays,
    );
  }

  void log(ScheduledDose dose, {required bool skipped}) {
    _lastLogged = _replace(
      dose,
      DoseLog(
        scheduleId: dose.schedule.id,
        takenAt: _clock().toUtc(),
        skipped: skipped,
      ),
    );
    notifyListeners();
  }

  void clear(ScheduledDose dose) {
    _replace(dose, null);
    _lastLogged = null;
    notifyListeners();
  }

  /// Advances the clock, starting a fresh list when the day changes.
  void tick() {
    final previous = _now;
    _now = _clock();
    if (previous.day != _now.day || previous.month != _now.month) {
      _doses = SampleData.dosesFor(_now);
      _lastLogged = null;
    }
    notifyListeners();
  }

  int _replace(ScheduledDose dose, DoseLog? log) {
    final index = _doses.indexWhere(
      (d) => d.schedule.id == dose.schedule.id && d.dueAt == dose.dueAt,
    );
    _doses[index] = ScheduledDose(
      schedule: dose.schedule,
      dueAt: dose.dueAt,
      log: log,
    );
    return index;
  }
}
