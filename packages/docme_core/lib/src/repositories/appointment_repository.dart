import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';

/// Appointment repository for Django backend.
class AppointmentRepository {
  AppointmentRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  Future<Result<List<Map<String, dynamic>>>> list(
    AuthSession session, {
    bool upcoming = false,
  }) async {
    return _api.get<List<Map<String, dynamic>>>(
      '/api/appointments/',
      queryParams: upcoming ? {'upcoming': 'true'} : null,
      token: session.token,
      // Cast inside the mapper so a malformed item becomes an Err.
      mapper: (data) {
        final results = data['results'] as List<dynamic>? ?? [];
        return results.map((e) => e as Map<String, dynamic>).toList();
      },
    );
  }
}
