import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/care.dart';

/// The signed-in patient's appointments.
class AppointmentRepository {
  AppointmentRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  Future<Result<List<Appointment>>> list(
    AuthSession session, {
    bool upcoming = false,
  }) => _api.getList(
    '/api/appointments/',
    queryParams: upcoming ? {'upcoming': 'true'} : null,
    token: session.token,
    fromRow: Appointment.fromRow,
  );

  /// Fails with [DocMeFailureKind.conflict] when [startsAt] has just been taken.
  /// The clinic reads [reason], the problem in the patient's words. [address] is
  /// required for a home visit, and [phone] for the others: the clinic calls it to
  /// confirm.
  Future<Result<Appointment>> request(
    AuthSession session, {
    required ServiceOffering service,
    required DateTime startsAt,
    required String reason,
    String? address,
    String? phone,
  }) => _api.post(
    '/api/appointments/',
    body: {
      'service_id': service.id,
      'starts_at': startsAt.toUtc().toIso8601String(),
      'reason': reason,
      'address': ?address,
      'phone': ?phone,
    },
    token: session.token,
    mapper: Appointment.fromRow,
  );

  Future<Result<Appointment>> cancel(
    AuthSession session,
    Appointment appointment,
  ) => _api.post(
    '/api/appointments/${appointment.id}/cancel/',
    token: session.token,
    mapper: Appointment.fromRow,
  );
}
