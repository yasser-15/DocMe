import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'days.dart';

/// One dose of one medicine on one day.
class Dose {
  const Dose({
    required this.medicine,
    required this.dueAt,
    required this.time,
    this.log,
  });

  final Medicine medicine;

  /// Local time.
  final DateTime dueAt;

  /// The entry in [Medicine.times].
  final String time;

  /// Null until the user says whether they took it.
  final MedicineLog? log;

  bool get isPending => log == null;
  bool get isTaken => log?.skipped == false;
  bool get isSkipped => log?.skipped == true;
}

/// Doses taken out of those that should have been.
typedef Adherence = ({int taken, int due});

/// The signed-in user's medicines and the last [historyDays] days of doses.
class MedicineController extends ChangeNotifier {
  MedicineController(
    this._repository,
    this._session, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _now = _clock();
  }

  /// Today included.
  static const historyDays = 30;

  final MedicineRepository _repository;
  final AuthSession _session;
  final DateTime Function() _clock;

  late DateTime _now;
  List<Medicine>? _medicines;
  Map<_DoseKey, MedicineLog> _logs = {};
  DocMeFailure? _failure;
  _DoseKey? _lastLogged;

  /// Counts the user's changes, so a slower [load] cannot undo them.
  int _changes = 0;
  bool _disposed = false;

  /// Local time as of the last [tick].
  DateTime get now => _now;

  DateTime get _today => DateTime(_now.year, _now.month, _now.day);

  bool get isLoaded => _medicines != null;

  /// Why the last load failed, if it did.
  DocMeFailure? get failure => _failure;

  /// What the user takes now, by name.
  List<Medicine> get medicines => [
    ...?_medicines?.where((m) => m.stoppedAt == null),
  ];

  /// What the user used to take, by name.
  List<Medicine> get stopped => [
    ...?_medicines?.where((m) => m.stoppedAt != null),
  ];

  /// The medicine as it is now, or null once it was deleted.
  Medicine? byId(String id) => _medicines?.where((m) => m.id == id).firstOrNull;

  /// Earliest first. Only [medicine]'s when given.
  List<Dose> dosesOn(DateTime day, {Medicine? medicine}) => [
    for (final m in medicine == null ? [...?_medicines] : [medicine])
      for (final time in m.times) ?_dose(m, day, time),
  ]..sort((a, b) => a.dueAt.compareTo(b.dueAt));

  /// Null when [medicine] was not being taken at that moment.
  Dose? _dose(Medicine medicine, DateTime day, String time) {
    final [hour, minute] = time.split(':').map(int.parse).toList();
    final dueAt = DateTime(day.year, day.month, day.day, hour, minute);
    final log = _logs[(medicine.id, _dayText(day), time)];
    final taking =
        !dueAt.isBefore(medicine.startedAt) &&
        (medicine.stoppedAt == null || dueAt.isBefore(medicine.stoppedAt!));
    // Something logged always counts, even just before a medicine was added.
    if (!taking && log == null) return null;
    return Dose(medicine: medicine, dueAt: dueAt, time: time, log: log);
  }

  List<Dose> get today => dosesOn(_now);

  Dose? get firstTomorrow =>
      dosesOn(DateTime(_now.year, _now.month, _now.day + 1)).firstOrNull;

  /// The earliest dose of today without an answer. May be overdue.
  Dose? get next => today.where((d) => d.isPending).firstOrNull;

  /// The dose most recently logged, while it can still be undone.
  Dose? get lastLogged =>
      today.where((d) => _keyOf(d) == _lastLogged && !d.isPending).firstOrNull;

  /// Not taken and too late to be: a day has gone by without an answer.
  bool isMissed(Dose dose) => dose.isPending && dose.dueAt.isBefore(_today);

  /// Over [historyDays] days. Doses of today without an answer do not count
  /// yet, so nobody starts the day behind.
  Adherence adherence({Medicine? medicine, String? time}) {
    var taken = 0;
    var due = 0;
    for (final day in lastDays(_now, historyDays)) {
      for (final dose in dosesOn(day, medicine: medicine)) {
        if (time != null && dose.time != time) continue;
        if (dose.isPending && !isMissed(dose)) continue;
        due++;
        if (dose.isTaken) taken++;
      }
    }
    return (taken: taken, due: due);
  }

  /// Share of the day's doses that were taken, or null when none were due.
  double? shareTaken(DateTime day, {Medicine? medicine}) {
    final doses = dosesOn(day, medicine: medicine);
    if (doses.isEmpty) return null;
    return doses.where((d) => d.isTaken).length / doses.length;
  }

  /// Days in a row with every dose taken, at most [historyDays]. Today counts
  /// once it is complete, and only breaks the streak when a dose is skipped.
  int get streak {
    var days = 0;
    for (final day in lastDays(_now, historyDays).reversed) {
      final doses = dosesOn(day);
      if (doses.isEmpty) continue;
      if (doses.every((d) => d.isTaken)) {
        days++;
      } else if (day != _today || doses.any((d) => d.isSkipped)) {
        break;
      }
    }
    return days;
  }

  Future<void> load() async {
    final changes = _changes;
    final (medicines, logs) = await (
      _repository.list(_session),
      _repository.logs(
        _session,
        since: _dayText(lastDays(_now, historyDays).first),
      ),
    ).wait;
    if (_disposed) return;
    // The user logged something meanwhile, which these answers may not have.
    if (changes != _changes) return load();
    switch ((medicines, logs)) {
      case (Ok(value: final medicines), Ok(value: final logs)):
        _medicines = medicines;
        _logs = {for (final l in logs) (l.medicineId, l.day, l.time): l};
        _failure = null;
      case (Err(:final failure), _) || (_, Err(:final failure)):
        // Keeps showing what was loaded before.
        _failure = failure;
    }
    notifyListeners();
  }

  /// Shows the answer at once and takes it back when it cannot be saved.
  Future<DocMeFailure?> log(Dose dose, {required bool skipped}) {
    final (id, day, time) = _keyOf(dose);
    final log = MedicineLog(
      medicineId: id,
      day: day,
      time: time,
      skipped: skipped,
    );
    _lastLogged = _keyOf(dose);
    return _change(dose, log, () => _repository.saveLog(_session, log));
  }

  Future<DocMeFailure?> clear(Dose dose) async {
    final log = dose.log;
    if (log == null) return null;
    _lastLogged = null;
    return _change(dose, null, () => _repository.removeLog(_session, log));
  }

  Future<DocMeFailure?> _change(
    Dose dose,
    MedicineLog? log,
    Future<Result<Object?>> Function() save,
  ) async {
    final key = _keyOf(dose);
    final before = _logs[key];
    void put(MedicineLog? value) {
      _changes++;
      value == null ? _logs.remove(key) : _logs[key] = value;
      notifyListeners();
    }

    put(log);
    final failure = (await save()).failureOrNull;
    // Unless the user has answered again since.
    if (failure != null && !_disposed && identical(_logs[key], log)) {
      put(before);
    }
    return failure;
  }

  Future<DocMeFailure?> add({
    required String name,
    required String strength,
    required String dosage,
    required List<String> times,
  }) async => _apply(
    await _repository.add(
      _session,
      name: name,
      strength: strength,
      dosage: dosage,
      times: times,
    ),
  );

  Future<DocMeFailure?> stop(Medicine medicine) async =>
      _apply(await _repository.stop(_session, medicine));

  Future<DocMeFailure?> remove(Medicine medicine) async {
    final result = await _repository.remove(_session, medicine);
    if (result case Ok() when !_disposed) {
      _changes++;
      _medicines = [...?_medicines?.where((m) => m.id != medicine.id)];
      notifyListeners();
    }
    return result.failureOrNull;
  }

  DocMeFailure? _apply(Result<Medicine> result) {
    if (result case Ok(value: final changed) when !_disposed) {
      _changes++;
      _medicines = [...?_medicines?.where((m) => m.id != changed.id), changed]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return result.failureOrNull;
  }

  /// Advances the clock.
  void tick() {
    _now = _clock();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Medicine id, day and time.
typedef _DoseKey = (String, String, String);

_DoseKey _keyOf(Dose dose) =>
    (dose.medicine.id, _dayText(dose.dueAt), dose.time);

/// `YYYY-MM-DD`.
String _dayText(DateTime day) => day.toIso8601String().substring(0, 10);
