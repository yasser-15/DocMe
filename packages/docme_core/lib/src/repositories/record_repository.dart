import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/record.dart';

/// The signed-in patient's medical file and history.
class RecordRepository {
  RecordRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  Future<Result<MedicalRecord>> load(AuthSession session) => _api.get(
    '/api/record/',
    token: session.token,
    mapper: (row) => (
      file: switch (row['file']) {
        null => null,
        final file => MedicalFile.fromRow(file as Map<String, dynamic>),
      },
      history: [
        for (final entry in row['history']! as List)
          HistoryEntry.fromRow(entry as Map<String, dynamic>),
      ],
    ),
  );

  /// Creates the file or replaces what is in it. Fails with
  /// [DocMeFailureKind.conflict] when another account has the number.
  Future<Result<MedicalFile>> saveFile(AuthSession session, MedicalFile file) =>
      _api.put(
        '/api/record/file/',
        body: file.toRow(),
        token: session.token,
        mapper: MedicalFile.fromRow,
      );

  /// Forgets the identity. The history and the medicines stay.
  Future<Result<void>> removeFile(AuthSession session) =>
      _api.delete('/api/record/file/', token: session.token);

  Future<Result<HistoryEntry>> add(
    AuthSession session, {
    required HistoryKind kind,
    required String title,
    String notes = '',
    int? year,
  }) => _api.post(
    '/api/record/history/',
    body: {'kind': kind.name, 'title': title, 'notes': notes, 'year': year},
    token: session.token,
    mapper: HistoryEntry.fromRow,
  );

  Future<Result<void>> remove(AuthSession session, HistoryEntry entry) =>
      _api.delete('/api/record/history/${entry.id}/', token: session.token);
}
