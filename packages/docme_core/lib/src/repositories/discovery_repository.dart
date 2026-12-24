import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/care.dart';
import '../models/identity.dart';

/// Finding a provider, and when they can be seen.
class DiscoveryRepository {
  DiscoveryRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  Future<Result<List<Specialty>>> specialties(AuthSession session) =>
      _api.getList(
        '/api/specialties/',
        token: session.token,
        fromRow: Specialty.fromRow,
      );

  /// [category] is a [Specialty.slug].
  Future<Result<List<ProviderListing>>> search(
    AuthSession session, {
    String? query,
    String? category,
  }) =>
      _api.getList(
        '/api/providers/',
        queryParams: {
          if (query != null && query.isNotEmpty) 'q': query,
          if (category != null && category.isNotEmpty) 'category': category,
        },
        token: session.token,
        fromRow: ProviderListing.fromRow,
      );

  /// The newest reviews that have text.
  Future<Result<List<Rating>>> reviews(
    AuthSession session,
    String providerId,
  ) =>
      _api.getList(
        '/api/providers/$providerId/reviews/',
        token: session.token,
        fromRow: Rating.fromRow,
      );

  /// Start times that can still be booked in the next [days] days, soonest
  /// first, in UTC.
  Future<Result<List<DateTime>>> openStarts(
    AuthSession session,
    ServiceOffering service, {
    required int days,
  }) =>
      _api.get(
        '/api/providers/${service.providerId}/slots/',
        queryParams: {'service': service.id, 'days': days},
        token: session.token,
        mapper: (data) => [
          for (final start in data['results']! as List)
            DateTime.parse(start as String),
        ],
      );
}
