import 'dart:convert';
import 'dart:typed_data';

import 'package:docme_core/docme_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final _session = AuthSession(
  userId: '7',
  email: 'a@b.com',
  token: 'tok',
  issuedAt: DateTime.utc(2026),
);

/// Every request made, answered with [answer].
({ProviderRepository repository, List<http.Request> requests}) _server(
  Object? answer, {
  int status = 200,
}) {
  final requests = <http.Request>[];
  final api = ApiClient(
    config: const ApiConfig(baseUrl: 'http://api.test'),
    client: MockClient((request) async {
      requests.add(request);
      return http.Response(answer == null ? '' : jsonEncode(answer), status);
    }),
  );
  return (repository: ProviderRepository(api: api), requests: requests);
}

String _line(http.Request request) => '${request.method} ${request.url.path}';

const _listing = {
  'is_listed': false,
  'google_reviews': 4,
  'reviews_needed': 6,
};

const _visit = {
  'id': 'v1',
  'status': 'requested',
  'visit_mode': 'in_person',
  'patient_name': 'Ann Example',
  'patient_phone': '+256700000000',
  'reason': 'Headache',
  'address': '',
  'service_id': 's1',
  'service_name': 'Visit',
  'starts_at': '2027-01-04T09:00:00Z',
  'ends_at': '2027-01-04T09:30:00Z',
  'price': '60.00',
  'currency': 'USD',
  'created_at': '2027-01-01T09:00:00Z',
  'cancelled_by': '',
  'clinic_note': '',
  'overlaps_calendar': true,
};

const _service = {
  'id': 's1',
  'provider_id': 'p1',
  'name': 'Visit',
  'description': '',
  'price': '60.00',
  'currency': 'USD',
  'duration_min': 30,
  'visit_mode': 'in_person',
  'weekdays': [1],
  'is_published': false,
  'opening_times': [
    {'weekday': 1, 'time': '09:00'},
  ],
};

const _calendars = {
  'results': [
    {
      'id': 'c1',
      'kind': 'link',
      'name': 'Home',
      'adds_visits': false,
      'synced_at': null,
      'problem': 'This link did not answer.',
    },
  ],
  'feed_path': '/api/calendar-feed/secret.ics',
};

void main() {
  test('an account without a profile', () async {
    final server = _server({'profile': null, 'listing': _listing});
    final account = (await server.repository.account(_session)).valueOrNull!;
    expect(account.profile, isNull);
    expect(account.isListed, isFalse);
    expect(account.googleReviews, 4);
    expect(account.reviewsNeeded, 6);
    expect(_line(server.requests.single), 'GET /api/provider/');
    expect(server.requests.single.headers['Authorization'], 'Bearer tok');
  });

  test('saving the profile sends only the changes', () async {
    final server = _server({
      'profile': {
        'id': 'p1',
        'full_name': 'Dr. One',
        'specialty_id': 'cardio',
        'specialty_name': 'Cardiology',
        'specialty_slug': 'cardiology',
        'clinic': 'Clinic',
        'bio': '',
        'years_experience': 3,
        'languages': ['English'],
        'phone': '0700',
        'address': '1 Road',
        'city': '',
        'region': '',
        'latitude': null,
        'longitude': null,
        'timezone': 'Africa/Kampala',
        'is_verified': false,
        'average_rating': null,
        'review_count': 0,
        'google_rating': 4.8,
        'google_review_count': 128,
        'photos': [
          {'id': 'f1', 'path': '/api/photos/f1/', 'source': 'google'},
        ],
      },
      'listing': _listing,
    });
    final result = await server.repository.saveProfile(_session, {
      'clinic': 'Clinic',
    });
    final profile = result.valueOrNull!.profile!;
    expect(_line(server.requests.single), 'PATCH /api/provider/');
    expect(jsonDecode(server.requests.single.body), {'clinic': 'Clinic'});
    expect(profile.timezone, 'Africa/Kampala');
    expect(profile.specialtyId, 'cardio');
    expect(profile.provider.phone, '0700');
    expect(profile.provider.address, '1 Road');
    expect(profile.provider.averageRating, isNull);
    expect(profile.provider.googleRating, 4.8);
    expect(profile.provider.googleReviewCount, 128);
    final photo = profile.provider.photos.single;
    expect(photo.isFromGoogle, isTrue);
    expect(
      server.repository.resolve(photo.path),
      Uri.parse('http://api.test/api/photos/f1/'),
    );
  });

  test('photos are sent as base64 and ordered by id', () async {
    const row = {'id': 'f1', 'path': '/api/photos/f1/', 'source': 'upload'};
    final one = _server(row);
    final photo = (await one.repository.addPhoto(
      _session,
      Uint8List.fromList([1, 2, 3]),
    )).valueOrNull!;
    expect(photo.isFromGoogle, isFalse);
    expect(jsonDecode(one.requests.single.body), {'image': 'AQID'});

    final all = _server({
      'results': [row],
    });
    final ordered = await all.repository.orderPhotos(_session, [photo]);
    expect(ordered.valueOrNull!.single.id, 'f1');
    expect(jsonDecode(all.requests.single.body), {
      'ids': ['f1'],
    });
  });

  test('a service is added without an id and changed with one', () async {
    final server = _server(_service);
    final added = await server.repository.saveService(_session, {'name': 'V'});
    await server.repository.saveService(_session, {'name': 'V'}, id: 's1');
    expect(server.requests.map(_line), [
      'POST /api/provider/services/',
      'PATCH /api/provider/services/s1/',
    ]);
    final service = added.valueOrNull!;
    expect(service.isPublished, isFalse);
    expect(service.openingTimes, [(weekday: 1, time: '09:00')]);
    expect(service.offering.price, 60);
  });

  test('a visit as the clinic sees it', () async {
    final visit = ClinicVisit.fromRow(_visit);
    expect(visit.status, AppointmentStatus.requested);
    expect(visit.patientPhone, '+256700000000');
    expect(visit.startsAt, DateTime.utc(2027, 1, 4, 9));
    expect(visit.overlapsCalendar, isTrue);
    expect(visit.cancelledByClinic, isFalse);
    expect(
      ClinicVisit.fromRow({..._visit, 'cancelled_by': 'clinic'})
          .cancelledByClinic,
      isTrue,
    );
  });

  test('visits are asked for in UTC', () async {
    final server = _server({
      'results': [_visit],
    });
    await server.repository.visits(
      _session,
      from: DateTime.utc(2027, 1, 4),
      to: DateTime.utc(2027, 1, 11),
    );
    await server.repository.requests(_session);
    expect(server.requests.first.url.queryParameters, {
      'from': '2027-01-04T00:00:00.000Z',
      'to': '2027-01-11T00:00:00.000Z',
    });
    expect(server.requests.last.url.queryParameters, {'status': 'requested'});
  });

  test('each thing done to a visit has its own address', () async {
    final server = _server(_visit);
    final repository = server.repository;
    await repository.confirm(_session, 'v1');
    await repository.cancel(_session, 'v1', note: 'Closed that day');
    await repository.reschedule(_session, 'v1', DateTime.utc(2027, 1, 5, 9));
    await repository.complete(_session, 'v1');
    await repository.markNoShow(_session, 'v1');
    expect(server.requests.map(_line), [
      for (final action in [
        'confirm',
        'cancel',
        'reschedule',
        'complete',
        'no-show',
      ])
        'POST /api/provider/appointments/v1/$action/',
    ]);
    expect(jsonDecode(server.requests[1].body), {'note': 'Closed that day'});
    expect(jsonDecode(server.requests[2].body), {
      'starts_at': '2027-01-05T09:00:00.000Z',
      'note': '',
    });
  });

  test('a refusal keeps the sentence of the server', () async {
    final server = _server({'detail': 'This visit has started.'}, status: 409);
    final result = await server.repository.confirm(_session, 'v1');
    final failure = (result as Err<ClinicVisit>).failure;
    expect(failure.kind, DocMeFailureKind.conflict);
    expect(failure.message, 'This visit has started.');
  });

  test('calendars and the address of the feed', () async {
    final server = _server(_calendars);
    final all = (await server.repository.calendars(_session)).valueOrNull!;
    expect(all.calendars.single.kind, CalendarKind.link);
    expect(all.calendars.single.syncedAt, isNull);
    expect(all.calendars.single.problem, 'This link did not answer.');
    expect(all.feedPath, '/api/calendar-feed/secret.ics');
  });

  test('an account is connected in two steps', () async {
    final start = _server({'url': 'https://accounts.test/?a=b'});
    final page = await start.repository.startConnection(
      _session,
      OutsideService.googleCalendar,
    );
    expect(page.valueOrNull, Uri.parse('https://accounts.test/?a=b'));
    expect(jsonDecode(start.requests.single.body), {
      'service': 'google_calendar',
    });

    final finish = _server({'service': 'google_calendar', 'account': 'a@b.c'});
    final service = await finish.repository.finishConnection(
      _session,
      state: 's',
      code: 'c',
    );
    expect(service.valueOrNull, OutsideService.googleCalendar);
    expect(jsonDecode(finish.requests.single.body), {'state': 's', 'code': 'c'});
  });

  test('no clinic on Google until one is chosen', () async {
    final none = _server({'clinic': null});
    final result = await none.repository.googleClinic(_session);
    expect(result, isA<Ok<GoogleClinic?>>());
    expect(result.valueOrNull, isNull);

    final some = _server({
      'clinic': {
        'id': 'accounts/1/locations/2',
        'name': 'Clinic',
        'review_count': 12,
        'average_rating': 4.5,
        'imported_at': '2027-01-01T09:00:00Z',
        'problem': '',
      },
    });
    final clinic = (await some.repository.importGoogleClinic(
      _session,
      const OutsideChoice(id: 'accounts/1/locations/2', name: 'Clinic'),
      details: true,
    )).valueOrNull!;
    expect(clinic.id, 'accounts/1/locations/2');
    expect(clinic.reviewCount, 12);
    expect(jsonDecode(some.requests.single.body), {
      'location': 'accounts/1/locations/2',
      'details': true,
    });
  });

  test('a doctor signs up as one, a patient sends no role', () async {
    final requests = <http.Request>[];
    final auth = AuthRepository(
      api: ApiClient(
        config: const ApiConfig(baseUrl: 'http://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"token":"tok"}', 200);
        }),
      ),
    );
    for (final role in UserRole.values) {
      await auth.signUp(
        email: 'a@b.com',
        password: 'x',
        fullName: 'A',
        countryCode: 'UG',
        role: role,
      );
    }
    expect(
      requests.map((r) => (jsonDecode(r.body) as Map)['role']),
      unorderedEquals([null, 'provider']),
    );
  });

  test('what a patient sees after the clinic answered', () {
    final appointment = Appointment.fromRow({
      'id': 'v1',
      'patient_id': '7',
      'provider_id': 'p1',
      'status': 'cancelled',
      'visit_mode': 'in_person',
      'created_at': '2027-01-01T09:00:00Z',
      'cancelled_by': 'clinic',
      'clinic_note': 'Closed that day',
    });
    expect(appointment.cancelledByClinic, isTrue);
    expect(appointment.clinicNote, 'Closed that day');
    expect(
      appointment
          .copyWith(price: 10)
          .clinicNote,
      'Closed that day',
    );
  });
}
