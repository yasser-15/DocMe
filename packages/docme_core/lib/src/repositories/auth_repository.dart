import 'dart:async';
import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';

/// Sign-up and sign-in for Django backend.
class AuthRepository {
  AuthRepository({
    ApiClient? api,
    SessionStore? store,
  })  : _api = api ?? ApiClient(),
        _store = store ?? InMemorySessionStore();

  final ApiClient _api;
  final SessionStore _store;

  final StreamController<AuthSession?> _changes =
      StreamController<AuthSession?>.broadcast();

  AuthSession? _session;

  Stream<AuthSession?> get changes => _changes.stream;
  AuthSession? get current => _session;
  bool get isSignedIn => _session != null;

  Future<AuthSession?> restore() async {
    final stored = await _store.read();
    if (stored == null) return null;
    _setSession(stored);
    return stored;
  }

  Future<Result<AuthSession>> signIn({
    required String email,
    required String password,
  }) =>
      _authenticate('/api/auth/login/', email, password);

  Future<Result<AuthSession>> signUp({
    required String email,
    required String password,
  }) =>
      _authenticate('/api/auth/register/', email, password);

  Future<Result<AuthSession>> _authenticate(
    String path,
    String email,
    String password,
  ) async {
    final result = await _api.post<AuthSession>(
      path,
      body: {
        'email': email,
        'password': password,
      },
      mapper: (data) => AuthSession(
        userId: data['user_id']?.toString() ?? '',
        email: data['email']?.toString() ?? email,
        token: data['token']?.toString() ?? data['access']?.toString() ?? '',
        issuedAt: DateTime.now(),
      ),
    );
    if (result case Ok(value: final session)) {
      if (session.token.isEmpty) {
        return const Err(DocMeFailure(
          kind: DocMeFailureKind.server,
          message: 'The server did not complete the sign-in. '
              'Please try again later.',
        ));
      }
      try {
        await _store.write(session);
      } catch (e) {
        return Err(DocMeFailure(
          kind: DocMeFailureKind.server,
          message: 'Your sign-in could not be saved on this device. '
              'Please try again.',
          cause: e,
        ));
      }
      _setSession(session);
    }
    return result;
  }

  Future<void> signOut() async {
    await _store.clear();
    _setSession(null);
  }

  /// Closes [changes]. A call still in flight finishes without emitting.
  Future<void> dispose() => _changes.close();

  void _setSession(AuthSession? session) {
    _session = session;
    if (!_changes.isClosed) _changes.add(session);
  }
}
