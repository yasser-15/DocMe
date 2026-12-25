import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

/// The signed-in user's medical file, history and past visits.
class RecordController extends ChangeNotifier {
  RecordController(
    this._repository,
    this._appointments,
    this._session, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final RecordRepository _repository;
  final AppointmentRepository _appointments;
  final AuthSession _session;
  final DateTime Function() _clock;

  MedicalRecord? _record;
  List<Appointment> _visits = const [];
  DocMeFailure? _failure;

  /// Counts the user's changes, so a slower [load] cannot undo them.
  int _changes = 0;
  bool _disposed = false;

  DateTime get now => _clock();

  bool get isLoaded => _record != null;

  /// Why the last load failed, if it did.
  DocMeFailure? get failure => _failure;

  /// Null until the user has added their identity card.
  MedicalFile? get file => _record?.file;

  /// Latest first, and last the ones without a year.
  List<HistoryEntry> history(HistoryKind kind) => [
    ...?_record?.history.where((entry) => entry.kind == kind),
  ];

  /// Visits the clinic marked as completed, latest first.
  List<Appointment> get visits => _visits;

  /// Keeps what was loaded before when it fails.
  Future<void> load() async {
    final changes = _changes;
    final (record, appointments) = await (
      _repository.load(_session),
      _appointments.list(_session),
    ).wait;
    if (_disposed) return;
    _failure = record.failureOrNull ?? appointments.failureOrNull;
    if (_failure == null) {
      if (changes == _changes) _record = record.valueOrNull;
      _visits = [
        for (final a in appointments.valueOrNull!)
          if (a.status == AppointmentStatus.completed && a.startsAt != null) a,
      ]..sort((a, b) => b.startsAt!.compareTo(a.startsAt!));
    }
    notifyListeners();
  }

  /// Null when it was saved.
  Future<DocMeFailure?> saveFile(MedicalFile file) async => _apply(
    await _repository.saveFile(_session, file),
    (saved, history) => (file: saved, history: history),
  );

  Future<DocMeFailure?> removeFile() async => _apply(
    await _repository.removeFile(_session),
    (_, history) => (file: null, history: history),
  );

  Future<DocMeFailure?> add({
    required HistoryKind kind,
    required String title,
    required String notes,
    required int? year,
  }) async => _apply(
    await _repository.add(
      _session,
      kind: kind,
      title: title,
      notes: notes,
      year: year,
    ),
    (added, history) {
      // Where the server would put it.
      final at = history.indexWhere((e) => (e.year ?? 0) <= (added.year ?? 0));
      return (
        file: file,
        history: [...history]..insert(at < 0 ? history.length : at, added),
      );
    },
  );

  Future<DocMeFailure?> remove(HistoryEntry entry) async => _apply(
    await _repository.remove(_session, entry),
    (_, history) => (
      file: file,
      history: [
        for (final e in history)
          if (e.id != entry.id) e,
      ],
    ),
  );

  DocMeFailure? _apply<T>(
    Result<T> result,
    MedicalRecord Function(T value, List<HistoryEntry> history) change,
  ) {
    if (!_disposed) {
      if (result case Ok(:final value)) {
        _changes++;
        _record = change(value, _record?.history ?? const []);
        notifyListeners();
      }
    }
    return result.failureOrNull;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
