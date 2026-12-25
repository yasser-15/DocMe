import 'dart:async';
import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

ApiClient _api(Object? body, {int status = 200}) => ApiClient(
  config: const ApiConfig(baseUrl: 'http://api.test'),
  client: MockClient((_) async => http.Response(jsonEncode(body), status)),
);

DocMeFailure _failure<T>(Result<T> result) => switch (result) {
  Ok<T>() => fail('expected Err, got Ok'),
  Err<T>(:final failure) => failure,
};

final _session = AuthSession(
  userId: '7',
  email: 'a@b.com',
  token: 'tok',
  issuedAt: DateTime.utc(2026),
);

/// Holds each write open until [gate] completes.
class _GatedStore extends InMemorySessionStore {
  final gate = Completer<void>();

  @override
  Future<void> write(AuthSession session) async {
    await gate.future;
    await super.write(session);
  }
}

class _BrokenStore extends InMemorySessionStore {
  @override
  Future<void> write(AuthSession session) async =>
      throw Exception('keystore locked');
}

typedef _Authenticate = Future<Result<AuthSession>> Function(AuthRepository);

final _authenticators = <String, _Authenticate>{
  'signIn': (r) => r.signIn(email: 'a@b.com', password: 'hunter2'),
  'signUp': (r) => r.signUp(
    email: 'a@b.com',
    password: 'hunter2',
    fullName: 'Ada B',
    countryCode: 'UG',
  ),
};

void main() {
  group('AuthRepository', () {
    test('signIn and signUp post the credentials to their endpoint', () async {
      final requests = <http.Request>[];
      final api = ApiClient(
        config: const ApiConfig(baseUrl: 'http://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"token":"tok"}', 200);
        }),
      );
      for (final authenticate in _authenticators.values) {
        await authenticate(AuthRepository(api: api));
      }
      expect(requests.map((r) => r.url.path), [
        '/api/auth/login/',
        '/api/auth/register/',
      ]);
      expect(requests.map((r) => jsonDecode(r.body)), [
        {'email': 'a@b.com', 'password': 'hunter2'},
        {
          'email': 'a@b.com',
          'password': 'hunter2',
          'full_name': 'Ada B',
          'country_code': 'UG',
        },
      ]);
    });

    for (final MapEntry(key: name, value: authenticate)
        in _authenticators.entries) {
      test('$name keeps the session', () async {
        final store = InMemorySessionStore();
        final repository = AuthRepository(
          api: _api({'user_id': 7, 'access': 'tok'}),
          store: store,
        );
        final emitted = repository.changes.first;
        final session = (await authenticate(repository)).valueOrNull!;
        expect(session.userId, '7');
        expect(session.email, 'a@b.com');
        expect(session.token, 'tok');
        expect(repository.current, session);
        expect(await store.read(), session);
        expect(await emitted, session);
      });

      test('$name without a token is an Err', () async {
        for (final body in [
          {'user_id': 7},
          {'user_id': 7, 'token': ''},
          {'user_id': 7, 'token': null},
        ]) {
          final store = InMemorySessionStore();
          final repository = AuthRepository(api: _api(body), store: store);
          final failure = _failure(await authenticate(repository));
          expect(failure.kind, DocMeFailureKind.server);
          expect('$failure', isNot(contains('hunter2')));
          expect(repository.isSignedIn, isFalse);
          expect(await store.read(), isNull);
        }
      });

      test('$name waits for the session to be stored', () async {
        final store = _GatedStore();
        final repository = AuthRepository(
          api: _api({'token': 'tok'}),
          store: store,
        );
        var done = false;
        final pending = authenticate(repository)
            .whenComplete(() => done = true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(done, isFalse);
        store.gate.complete();
        await pending;
        expect((await store.read())?.token, 'tok');
      });

      test('$name reports a failed store as an Err', () async {
        final repository = AuthRepository(
          api: _api({'token': 'tok'}),
          store: _BrokenStore(),
        );
        final failure = _failure(await authenticate(repository));
        expect(failure.message, isNot(contains('keystore')));
        expect('$failure', isNot(contains('tok')));
        expect(repository.isSignedIn, isFalse);
      });

      test('$name passes a rejection through', () async {
        final repository = AuthRepository(
          api: _api({'detail': 'Wrong password.'}, status: 401),
        );
        final failure = _failure(await authenticate(repository));
        expect(failure.kind, DocMeFailureKind.unauthorized);
        expect(failure.message, 'Wrong password.');
      });
    }
  });

  group('AuthRepository lifecycle', () {
    test('restore and signOut emit', () async {
      final store = InMemorySessionStore();
      await store.write(_session);
      final repository = AuthRepository(api: _api({}), store: store);
      final emitted = repository.changes.take(2).toList();
      expect(await repository.restore(), _session);
      await repository.signOut();
      expect(await emitted, [_session, null]);
      expect(await store.read(), isNull);
    });

    test('dispose closes changes, and a late sign-in does not throw', () async {
      final store = _GatedStore();
      final repository = AuthRepository(
        api: _api({'token': 'tok'}),
        store: store,
      );
      final emitted = repository.changes.toList();
      final pending = repository.signIn(email: 'a@b.com', password: 'hunter2');
      await repository.dispose();
      store.gate.complete();
      expect(await pending, isA<Ok<AuthSession>>());
      expect(await emitted, isEmpty);
    });
  });

  group('a session ends', () {
    AuthSession expiring(DateTime? at) => AuthSession(
      userId: '7',
      email: 'a@b.com',
      token: 'tok',
      issuedAt: DateTime.utc(2026),
      expiresAt: at,
    );

    test('at launch, once it has expired', () async {
      final now = DateTime.now();
      for (final (at, kept) in [
        (now.subtract(const Duration(minutes: 1)), false),
        (now.add(const Duration(days: 1)), true),
        (null, true),
      ]) {
        final store = InMemorySessionStore();
        await store.write(expiring(at));
        final repository = AuthRepository(api: _api({}), store: store);
        expect(await repository.restore(), kept ? isNotNull : isNull);
        expect(await store.read(), kept ? isNotNull : isNull);
      }
    });

    test('keeps its expiry through storage', () {
      final session = expiring(DateTime.utc(2027, 1, 2));
      final stored = AuthSession.fromJson(jsonEncode(session.toJson()));
      expect(stored!.expiresAt, DateTime.utc(2027, 1, 2));
    });

    test('when the server rejects its token', () async {
      final store = InMemorySessionStore();
      await store.write(_session);
      final api = _api({'detail': 'Invalid token.'}, status: 401);
      final repository = AuthRepository(api: api, store: store);
      await repository.restore();
      _failure(await ProfileRepository(api: api).load(_session));
      expect(repository.current, isNull);
      expect(await store.read(), isNull);
    });

    test('but not when an older token is rejected', () async {
      final store = InMemorySessionStore();
      await store.write(_session);
      final api = _api({'detail': 'Invalid token.'}, status: 401);
      final repository = AuthRepository(api: api, store: store);
      await repository.restore();
      final older = AuthSession(
        userId: '7',
        email: 'a@b.com',
        token: 'older',
        issuedAt: DateTime.utc(2025),
      );
      _failure(await ProfileRepository(api: api).load(older));
      expect(repository.current, _session);
    });

    test('on sign-out, which also revokes the token', () async {
      final requests = <http.Request>[];
      final store = InMemorySessionStore();
      await store.write(_session);
      final repository = AuthRepository(
        store: store,
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((request) async {
            requests.add(request);
            return http.Response('', 204);
          }),
        ),
      );
      await repository.restore();
      await repository.signOut();
      expect(requests.single.url.path, '/api/auth/logout/');
      expect(requests.single.headers['Authorization'], 'Bearer tok');
      expect(await store.read(), isNull);
    });

    test('on sign-out even when offline', () async {
      final store = InMemorySessionStore();
      await store.write(_session);
      final repository = AuthRepository(
        store: store,
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((_) async => throw http.ClientException('down')),
        ),
      );
      await repository.restore();
      await repository.signOut();
      expect(repository.isSignedIn, isFalse);
      expect(await store.read(), isNull);
    });
  });

  group('AuthSession', () {
    AuthSession withToken(String token) => AuthSession(
      userId: '7',
      email: 'a@b.com',
      token: token,
      issuedAt: DateTime.utc(2026),
    );

    test('a refreshed token is a different session', () {
      expect(withToken('new'), isNot(_session));
      expect(withToken('tok'), _session);
      expect(withToken('tok').hashCode, _session.hashCode);
    });

    test('toString does not reveal the token', () {
      expect('${withToken('s3cret')}', isNot(contains('s3cret')));
    });
  });

  const service = <String, Object?>{
    'id': 's1',
    'provider_id': 'p1',
    'name': 'Video call',
    'description': '',
    'price': '60.00',
    'currency': 'USD',
    'duration_min': 15,
    'visit_mode': 'video',
    'weekdays': [3, 5],
  };
  const provider = <String, Object?>{
    'id': 'p1',
    'full_name': 'Dr. Ravi Menon',
    'specialty_name': 'Dermatology',
    'average_rating': 4.5,
    'review_count': 2,
    'latitude': null,
    'longitude': null,
    'from_price': '60.00',
    'currency': 'USD',
    'services': [service],
  };
  const appointment = <String, Object?>{
    'id': 'a1',
    'patient_id': '7',
    'provider_id': 'p1',
    'service_id': 's1',
    'status': 'requested',
    'visit_mode': 'home_visit',
    'address': '5 Acacia Ave',
    'starts_at': '2027-01-05T09:00:00Z',
    'ends_at': '2027-01-05T09:15:00Z',
    'created_at': '2027-01-01T09:00:00Z',
  };
  const review = <String, Object?>{
    'id': 'r1',
    'provider_id': 'p1',
    'stars': 5,
    'review': 'Kind',
    'created_at': '2026-11-01T09:00:00Z',
  };
  final offering = ServiceOffering.fromRow(service);

  group('lists', () {
    final loaders =
        <
          String,
          (
            Map<String, Object?>,
            Future<Result<List<Object>>> Function(ApiClient),
          )
        >{
          'appointments': (
            appointment,
            (api) =>
                AppointmentRepository(api: api).list(_session, upcoming: true),
          ),
          'providers': (
            provider,
            (api) =>
                DiscoveryRepository(api: api).search(_session, query: 'gp'),
          ),
          'reviews': (
            review,
            (api) => DiscoveryRepository(api: api).reviews(_session, 'p1'),
          ),
          'specialties': (
            {'id': 'x', 'slug': 'dental', 'name': 'Dental'},
            (api) => DiscoveryRepository(api: api).specialties(_session),
          ),
        };

    for (final MapEntry(key: name, value: (row, load)) in loaders.entries) {
      test('$name returns the items', () async {
        final wrapped = await load(
          _api({
            'results': [row, row],
          }),
        );
        expect(wrapped.valueOrNull, hasLength(2));
        expect((await load(_api([row]))).valueOrNull, hasLength(1));
        expect(
          (await load(_api({'results': <Object>[]}))).valueOrNull,
          isEmpty,
        );
      });

      test('$name turns a malformed payload into an Err', () async {
        for (final body in [
          <String, Object>{},
          {'results': 'oops'},
          {
            'results': [null],
          },
          {
            'results': [row, 'oops'],
          },
          {
            'results': [
              row,
              {'id': 1},
            ],
          },
        ]) {
          final failure = _failure(await load(_api(body)));
          expect(failure.kind, DocMeFailureKind.server);
          expect(failure.cause, isNotNull);
        }
      });
    }

    test('a provider carries its services', () async {
      final listing = (await DiscoveryRepository(
        api: _api([provider]),
      ).search(_session)).valueOrNull!.single;
      expect(listing.provider.fullName, 'Dr. Ravi Menon');
      expect(listing.provider.fromPrice, 60);
      expect(listing.services.single.visitMode, VisitMode.video);
      expect(listing.services.single.weekdays, {
        DateTime.wednesday,
        DateTime.friday,
      });
    });
  });

  group('booking', () {
    test('asks for the open starts of one service', () async {
      late Uri url;
      final result = await DiscoveryRepository(
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((request) async {
            url = request.url;
            return http.Response('{"results":["2027-01-05T09:00:00Z"]}', 200);
          }),
        ),
      ).openStarts(_session, offering, days: 28);
      expect(
        '$url',
        'http://api.test/api/providers/p1/slots/?service=s1&days=28',
      );
      expect(result.valueOrNull, [DateTime.utc(2027, 1, 5, 9)]);
    });

    test('sends the start in UTC, and the address only when given', () async {
      final bodies = <Object?>[];
      final repository = AppointmentRepository(
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((request) async {
            bodies.add(jsonDecode(request.body));
            return http.Response(jsonEncode(appointment), 201);
          }),
        ),
      );
      final start = DateTime.utc(2027, 1, 5, 9);
      final booked = await repository.request(
        _session,
        service: offering,
        startsAt: start.toLocal(),
        reason: 'Chest pain',
        address: '5 Acacia Ave',
      );
      await repository.request(
        _session,
        service: offering,
        startsAt: start,
        reason: 'Check-up',
      );
      expect(bodies, [
        {
          'service_id': 's1',
          'starts_at': '2027-01-05T09:00:00.000Z',
          'reason': 'Chest pain',
          'address': '5 Acacia Ave',
        },
        {
          'service_id': 's1',
          'starts_at': '2027-01-05T09:00:00.000Z',
          'reason': 'Check-up',
        },
      ]);
      expect(booked.valueOrNull!.address, '5 Acacia Ave');
      expect(booked.valueOrNull!.startsAt, start);
    });

    test('a taken time is a conflict with the server’s words', () async {
      final failure = _failure(
        await AppointmentRepository(
          api: _api({'detail': 'That time is taken.'}, status: 409),
        ).request(
          _session,
          service: offering,
          startsAt: DateTime.utc(2027, 1, 5, 9),
          reason: 'Check-up',
        ),
      );
      expect(failure.kind, DocMeFailureKind.conflict);
      expect(failure.message, 'That time is taken.');
    });

    test('cancels by id', () async {
      late http.Request sent;
      await AppointmentRepository(
        api: ApiClient(
          config: const ApiConfig(baseUrl: 'http://api.test'),
          client: MockClient((request) async {
            sent = request;
            return http.Response(jsonEncode(appointment), 200);
          }),
        ),
      ).cancel(_session, Appointment.fromRow(appointment));
      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/appointments/a1/cancel/');
    });
  });

  test('a release build sends nothing over plain http', () async {
    var sent = 0;
    Future<Result<AuthSession>> signIn(String baseUrl) => AuthRepository(
      api: ApiClient(
        config: ApiConfig(baseUrl: baseUrl, requireHttps: true),
        client: MockClient((_) async {
          sent++;
          return http.Response('{"token":"tok"}', 200);
        }),
      ),
    ).signIn(email: 'a@b.com', password: 'hunter2');

    expect(
      _failure(await signIn('http://api.test')).message,
      contains('secure'),
    );
    expect(sent, 0);
    expect((await signIn('https://api.test')).valueOrNull, isNotNull);
    expect(sent, 1);
  });
}
