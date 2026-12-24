import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/medicine.dart';

/// The signed-in patient's medicines and the doses they logged.
class MedicineRepository {
  MedicineRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  /// Stopped medicines included, by name.
  Future<Result<List<Medicine>>> list(AuthSession session) => _api.getList(
        '/api/medicines/',
        token: session.token,
        fromRow: Medicine.fromRow,
      );

  Future<Result<Medicine>> add(
    AuthSession session, {
    required String name,
    required List<String> times,
    String strength = '',
    String dosage = '',
  }) =>
      _api.post(
        '/api/medicines/',
        body: {
          'name': name,
          'strength': strength,
          'dosage': dosage,
          'times': times,
        },
        token: session.token,
        mapper: Medicine.fromRow,
      );

  /// Keeps the history. Use [remove] for one added by mistake.
  Future<Result<Medicine>> stop(AuthSession session, Medicine medicine) =>
      _api.post(
        '/api/medicines/${medicine.id}/stop/',
        token: session.token,
        mapper: Medicine.fromRow,
      );

  /// Deletes the medicine and every dose logged for it.
  Future<Result<void>> remove(AuthSession session, Medicine medicine) =>
      _api.delete('/api/medicines/${medicine.id}/', token: session.token);

  /// Everything logged from [since] (`YYYY-MM-DD`) on.
  Future<Result<List<MedicineLog>>> logs(
    AuthSession session, {
    required String since,
  }) =>
      _api.getList(
        '/api/doses/',
        queryParams: {'since': since},
        token: session.token,
        fromRow: MedicineLog.fromRow,
      );

  /// Saves [log], replacing what was there. Safe to repeat.
  Future<Result<MedicineLog>> saveLog(AuthSession session, MedicineLog log) =>
      _api.put(
        _logPath(log),
        body: {'skipped': log.skipped},
        token: session.token,
        mapper: MedicineLog.fromRow,
      );

  Future<Result<void>> removeLog(AuthSession session, MedicineLog log) =>
      _api.delete(_logPath(log), token: session.token);

  static String _logPath(MedicineLog log) =>
      '/api/medicines/${log.medicineId}/doses/${log.day}/${log.time}/';
}
