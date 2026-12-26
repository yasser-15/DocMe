import 'dart:convert';
import 'dart:typed_data';

import '../api/api_client.dart';
import '../failure.dart';
import '../models/auth_session.dart';
import '../models/care.dart';
import '../models/identity.dart';
import '../models/provider_account.dart';

/// Everything the signed-in doctor manages. `docs/provider-api.md` describes the
/// endpoints.
class ProviderRepository {
  ProviderRepository({ApiClient? api}) : _api = api ?? ApiClient();

  static const _root = '/api/provider';

  final ApiClient _api;

  /// The full address of a path the server sent: a photo, or the calendar feed.
  Uri resolve(String path) => _api.resolve(path);

  // The account and its public profile.

  Future<Result<ProviderAccount>> account(AuthSession session) => _api.get(
    '$_root/',
    token: session.token,
    mapper: ProviderAccount.fromRow,
  );

  /// Creates the profile the first time. Only what is in [changes] changes after
  /// that; the keys are those of the API.
  Future<Result<ProviderAccount>> saveProfile(
    AuthSession session,
    Map<String, Object?> changes,
  ) => _api.patch(
    '$_root/',
    token: session.token,
    body: changes,
    mapper: ProviderAccount.fromRow,
  );

  Future<Result<List<Specialty>>> specialties(AuthSession session) =>
      _api.getList(
        '/api/specialties/',
        token: session.token,
        fromRow: Specialty.fromRow,
      );

  /// [image] is a JPEG, PNG or WebP. The server removes the location in it.
  Future<Result<ProviderPhoto>> addPhoto(
    AuthSession session,
    Uint8List image,
  ) => _api.post(
    '$_root/photos/',
    token: session.token,
    body: {'image': base64Encode(image)},
    mapper: ProviderPhoto.fromRow,
  );

  Future<Result<void>> deletePhoto(AuthSession session, ProviderPhoto photo) =>
      _api.delete('$_root/photos/${photo.id}/', token: session.token);

  /// The first one is the one patients see in the list of doctors.
  Future<Result<List<ProviderPhoto>>> orderPhotos(
    AuthSession session,
    List<ProviderPhoto> photos,
  ) => _api.post(
    '$_root/photos/order/',
    token: session.token,
    body: {
      'ids': [for (final photo in photos) photo.id],
    },
    mapper: (data) => [
      for (final row in data['results']! as List)
        ProviderPhoto.fromRow(row as Map<String, dynamic>),
    ],
  );

  Future<Result<List<Rating>>> reviews(AuthSession session) => _api.getList(
    '$_root/reviews/',
    token: session.token,
    fromRow: Rating.fromRow,
  );

  // Services.

  Future<Result<List<OwnService>>> services(AuthSession session) =>
      _api.getList(
        '$_root/services/',
        token: session.token,
        fromRow: OwnService.fromRow,
      );

  /// Adds a service, or changes the one with [id]. A list of opening times
  /// replaces all there were.
  Future<Result<OwnService>> saveService(
    AuthSession session,
    Map<String, Object?> fields, {
    String? id,
  }) => id == null
      ? _api.post(
          '$_root/services/',
          token: session.token,
          body: fields,
          mapper: OwnService.fromRow,
        )
      : _api.patch(
          '$_root/services/$id/',
          token: session.token,
          body: fields,
          mapper: OwnService.fromRow,
        );

  /// Fails with [DocMeFailureKind.conflict] once somebody booked it. It can still
  /// be hidden.
  Future<Result<void>> deleteService(AuthSession session, String id) =>
      _api.delete('$_root/services/$id/', token: session.token);

  // Visits.

  /// Those that start in a span of time, soonest first.
  Future<Result<List<ClinicVisit>>> visits(
    AuthSession session, {
    required DateTime from,
    required DateTime to,
  }) => _api.getList(
    '$_root/appointments/',
    queryParams: {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    },
    token: session.token,
    fromRow: ClinicVisit.fromRow,
  );

  /// Those still to come that wait for an answer, soonest first.
  Future<Result<List<ClinicVisit>>> requests(AuthSession session) =>
      _api.getList(
        '$_root/appointments/',
        queryParams: {'status': 'requested'},
        token: session.token,
        fromRow: ClinicVisit.fromRow,
      );

  Future<Result<ClinicVisit>> confirm(AuthSession session, String id) =>
      _act(session, id, 'confirm');

  /// Also declines a request. The patient reads [note].
  Future<Result<ClinicVisit>> cancel(
    AuthSession session,
    String id, {
    String note = '',
  }) => _act(session, id, 'cancel', {'note': note});

  /// To a time agreed on with the patient, so the visit is confirmed afterwards.
  Future<Result<ClinicVisit>> reschedule(
    AuthSession session,
    String id,
    DateTime startsAt, {
    String note = '',
  }) => _act(session, id, 'reschedule', {
    'starts_at': startsAt.toUtc().toIso8601String(),
    'note': note,
  });

  Future<Result<ClinicVisit>> complete(AuthSession session, String id) =>
      _act(session, id, 'complete');

  Future<Result<ClinicVisit>> markNoShow(AuthSession session, String id) =>
      _act(session, id, 'no-show');

  Future<Result<ClinicVisit>> _act(
    AuthSession session,
    String id,
    String action, [
    Map<String, Object?>? body,
  ]) => _api.post(
    '$_root/appointments/$id/$action/',
    token: session.token,
    body: body,
    mapper: ClinicVisit.fromRow,
  );

  /// Opening times a visit could move to, in UTC.
  Future<Result<List<DateTime>>> openTimes(
    AuthSession session,
    String id, {
    int days = 28,
  }) => _api.get(
    '$_root/appointments/$id/open-times/',
    queryParams: {'days': days},
    token: session.token,
    mapper: (data) => [
      for (final start in data['results']! as List)
        DateTime.parse(start as String),
    ],
  );

  // Calendars.

  Future<Result<OwnCalendars>> calendars(AuthSession session) => _api.get(
    '$_root/calendars/',
    token: session.token,
    mapper: OwnCalendars.fromRow,
  );

  /// The calendars in a connected Google or Microsoft account.
  Future<Result<List<OutsideChoice>>> calendarChoices(
    AuthSession session,
    OutsideService service,
  ) => _api.getList(
    '$_root/calendars/choices/',
    queryParams: {'service': service.key},
    token: session.token,
    fromRow: OutsideChoice.fromRow,
  );

  Future<Result<OwnCalendar>> addCalendar(
    AuthSession session,
    OutsideService service,
    OutsideChoice choice, {
    required bool addsVisits,
  }) => _api.post(
    '$_root/calendars/',
    token: session.token,
    body: {
      'service': service.key,
      'external_id': choice.id,
      'adds_visits': addsVisits,
    },
    mapper: OwnCalendar.fromRow,
  );

  /// [url] is the iCal address any calendar app can give out.
  Future<Result<OwnCalendar>> addCalendarLink(
    AuthSession session, {
    required String url,
    required String name,
  }) => _api.post(
    '$_root/calendars/',
    token: session.token,
    body: {'url': url, 'name': name},
    mapper: OwnCalendar.fromRow,
  );

  Future<Result<OwnCalendar>> setAddsVisits(
    AuthSession session,
    OwnCalendar calendar,
    bool addsVisits,
  ) => _api.patch(
    '$_root/calendars/${calendar.id}/',
    token: session.token,
    body: {'adds_visits': addsVisits},
    mapper: OwnCalendar.fromRow,
  );

  Future<Result<void>> deleteCalendar(
    AuthSession session,
    OwnCalendar calendar,
  ) => _api.delete('$_root/calendars/${calendar.id}/', token: session.token);

  /// Reads and writes every calendar now.
  Future<Result<OwnCalendars>> syncCalendars(AuthSession session) => _api.post(
    '$_root/calendars/sync/',
    token: session.token,
    mapper: OwnCalendars.fromRow,
  );

  /// Makes a new secret address for the feed; the old one stops working.
  Future<Result<OwnCalendars>> resetFeed(AuthSession session) => _api.post(
    '$_root/calendars/feed/reset/',
    token: session.token,
    mapper: OwnCalendars.fromRow,
  );

  Future<Result<List<BusySpan>>> busy(
    AuthSession session, {
    required DateTime from,
    required DateTime to,
  }) => _api.getList(
    '$_root/calendars/busy/',
    queryParams: {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    },
    token: session.token,
    fromRow: (row) => (
      startsAt: DateTime.parse(row['starts_at']! as String),
      endsAt: DateTime.parse(row['ends_at']! as String),
    ),
  );

  // Accounts at Google and Microsoft.

  Future<Result<List<OutsideConnection>>> connections(AuthSession session) =>
      _api.getList(
        '$_root/connections/',
        token: session.token,
        fromRow: OutsideConnection.fromRow,
      );

  /// The page to send the browser to. It comes back to this app with `state` and
  /// `code` in the address, for [finishConnection].
  Future<Result<Uri>> startConnection(
    AuthSession session,
    OutsideService service,
  ) => _api.post(
    '$_root/connections/',
    token: session.token,
    body: {'service': service.key},
    mapper: (data) => Uri.parse(data['url']! as String),
  );

  Future<Result<OutsideService>> finishConnection(
    AuthSession session, {
    required String state,
    required String code,
  }) => _api.post(
    '$_root/connections/finish/',
    token: session.token,
    body: {'state': state, 'code': code},
    mapper: (data) => OutsideService.parse(data['service'] as String?),
  );

  Future<Result<void>> disconnect(
    AuthSession session,
    OutsideService service,
  ) => _api.delete(
    '$_root/connections/${service.key}/',
    token: session.token,
  );

  // Google Business.

  /// Null until the doctor chose a clinic.
  Future<Result<GoogleClinic?>> googleClinic(AuthSession session) => _api.get(
    '$_root/google-business/',
    token: session.token,
    mapper: GoogleClinic.fromAnswer,
  );

  Future<Result<List<OutsideChoice>>> googleClinicChoices(
    AuthSession session,
  ) => _api.getList(
    '$_root/google-business/locations/',
    token: session.token,
    fromRow: OutsideChoice.fromRow,
  );

  /// Copies the reviews, and with [details] also the name, address, phone, place
  /// on the map and photos.
  Future<Result<GoogleClinic?>> importGoogleClinic(
    AuthSession session,
    OutsideChoice clinic, {
    required bool details,
  }) => _api.post(
    '$_root/google-business/import/',
    token: session.token,
    body: {'location': clinic.id, 'details': details},
    mapper: GoogleClinic.fromAnswer,
  );
}
