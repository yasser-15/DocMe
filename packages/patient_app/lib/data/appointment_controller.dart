import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

/// Requested or confirmed, and not over yet, soonest first.
List<Appointment> upcomingVisits(List<Appointment> visits, DateTime now) => [
  for (final visit in visits)
    if (visit.status.isActive && visit.endsAt!.isAfter(now)) visit,
]..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));

/// The signed-in user's appointments.
class AppointmentController extends ChangeNotifier {
  AppointmentController(
    this._repository,
    this._session, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppointmentRepository _repository;
  final AuthSession _session;
  final DateTime Function() _clock;

  List<Appointment>? _visits;
  DocMeFailure? _failure;

  /// Counts loads and changes, so that a slower load cannot undo a later one.
  int _turn = 0;
  int _shownTurn = 0;
  bool _disposed = false;

  DateTime get now => _clock();

  bool get isLoaded => _visits != null;

  /// Why the last load failed, if it did.
  DocMeFailure? get failure => _failure;

  /// Every one there is, also those that are over or cancelled. Null until
  /// loaded.
  List<Appointment>? get visits => _visits;

  /// When the server was asked for [visits].
  DateTime get asked => _asked;
  late DateTime _asked = now;

  List<Appointment> get upcoming => upcomingVisits(_visits ?? const [], now);

  /// Those the clinic cancelled, until their time has passed.
  List<Appointment> get cancelled => [
    for (final visit in _visits ?? const <Appointment>[])
      if (visit.status == AppointmentStatus.cancelled &&
          visit.cancelledByClinic &&
          visit.endsAt!.isAfter(now))
        visit,
  ]..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));

  Future<void> load() async {
    final turn = ++_turn;
    final asked = now;
    // With the cancelled ones, or a visit the clinic cancelled would be gone
    // without a word.
    final result = await _repository.list(_session);
    if (_disposed || turn < _shownTurn) return;
    _shownTurn = turn;
    switch (result) {
      case Ok(:final value):
        _visits = value;
        _asked = asked;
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
    String? phone,
  }) async => _apply(
    await _repository.request(
      _session,
      service: service,
      startsAt: start,
      reason: reason,
      address: address,
      phone: phone,
    ),
  );

  Future<Result<Appointment>> cancel(Appointment appointment) async =>
      _apply(await _repository.cancel(_session, appointment));

  Future<Result<Appointment>> _apply(Result<Appointment> result) async {
    if (_disposed) return result;
    switch (result) {
      case Ok(value: final changed):
        _shownTurn = ++_turn;
        _visits = [...?_visits?.where((a) => a.id != changed.id), changed];
        notifyListeners();
        // The rest of the list may be out of date.
        unawaited(load());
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
