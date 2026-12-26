import 'dart:async';
import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/identity.dart';

/// Sign-up and sign-in for Django backend.
class AuthRepository {
  AuthRepository({
    ApiClient? api,
    SessionStore? store,
  })  : _api = api ?? ApiClient(),
        _store = store ?? InMemorySessionStore() {
    // Ignored for an older token, so a slow reply cannot end a newer session.
    _api.onUnauthorized = (token) {
      if (token == _session?.token) unawaited(_endSession());
    };
  }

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
    if (stored.isExpiredAt(DateTime.now())) {
      await _store.clear();
      return null;
    }
    _setSession(stored);
    return stored;
  }

  Future<Result<AuthSession>> signIn({
    required String email,
    required String password,
  }) =>
      _authenticate('/api/auth/login/', {
        'email': email,
        'password': password,
      });

  Future<Result<AuthSession>> signUp({
    required String email,
    required String password,
    required String fullName,
    required String countryCode,
    UserRole role = UserRole.patient,
  }) =>
      _authenticate('/api/auth/register/', {
        'email': email,
        'password': password,
        'full_name': fullName,
        'country_code': countryCode,
        if (role != UserRole.patient) 'role': role.toDb,
      });

  Future<Result<AuthSession>> _authenticate(
    String path,
    Map<String, String> body,
  ) async {
    final result = await _api.post<AuthSession>(
      path,
      body: body,
      mapper: (data) => AuthSession(
        userId: data['user_id']?.toString() ?? '',
        email: data['email']?.toString() ?? body['email']!,
        token: data['token']?.toString() ?? data['access']?.toString() ?? '',
        issuedAt: DateTime.now(),
        expiresAt: DateTime.tryParse(data['expires_at']?.toString() ?? ''),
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

  /// Signs out on this device straight away, and asks the server to revoke the
  /// token. Offline, the token then lives on until it expires.
  Future<void> signOut() async {
    final token = _session?.token;
    await _endSession();
    if (token != null) {
      await _api.post<void>(
        '/api/auth/logout/',
        token: token,
        mapper: (_) {},
      );
    }
  }

  Future<void> _endSession() async {
    _setSession(null);
    await _store.clear();
  }

  /// Closes [changes]. A call still in flight finishes without emitting.
  Future<void> dispose() => _changes.close();

  void _setSession(AuthSession? session) {
    _session = session;
    if (!_changes.isClosed) _changes.add(session);
  }
}
