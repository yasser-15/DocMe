import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/identity.dart';

/// The signed-in user's own profile.
class ProfileRepository {
  ProfileRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  Future<Result<Profile>> load(AuthSession session) => _api.get(
        '/api/profile/',
        token: session.token,
        mapper: Profile.fromRow,
      );
}
