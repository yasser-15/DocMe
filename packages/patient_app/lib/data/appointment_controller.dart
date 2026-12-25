import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

/// The signed-in user's upcoming appointments.
class AppointmentController extends ChangeNotifier {
  AppointmentController(
    this._repository,
    this._session, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppointmentRepository _repository;
  final AuthSession _session;
  final DateTime Function() _clock;

  List<Appointment>? _appointments;
  DocMeFailure? _failure;
  bool _disposed = false;

  DateTime get now => _clock();

  bool get isLoaded => _appointments != null;

  /// Why the last load failed, if it did.
  DocMeFailure? get failure => _failure;

  /// Appointments that have not finished, soonest first.
  List<Appointment> get upcoming =>
      [...?_appointments?.where((a) => a.endsAt!.isAfter(now))]
        ..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));

  Future<void> load() async {
    final result = await _repository.list(_session, upcoming: true);
    if (_disposed) return;
    switch (result) {
      case Ok(:final value):
        _appointments = value;
        _failure = null;
      case Err(:final failure):
        // Keeps showing what was loaded before.
        _failure = failure;
    }
    notifyListeners();
  }

  Future<Result<Appointment>> request(
    ServiceOffering service,
    DateTime start, {
    required String reason,
    String? address,
  }) async => _apply(
    await _repository.request(
      _session,
      service: service,
      startsAt: start,
      reason: reason,
      address: address,
    ),
  );

  Future<Result<Appointment>> cancel(Appointment appointment) async =>
      _apply(await _repository.cancel(_session, appointment));

  Future<Result<Appointment>> _apply(Result<Appointment> result) async {
    if (_disposed) return result;
    switch (result) {
      case Ok(value: final changed):
        _appointments = [
          ...?_appointments?.where((a) => a.id != changed.id),
          if (changed.status.isActive) changed,
        ];
        notifyListeners();
      case Err():
        // The server may have done it even though the answer was lost, or know
        // something this list does not.
        await load();
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
