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
  'signUp': (r) => r.signUp(email: 'a@b.com', password: 'hunter2'),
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
      for (final request in requests) {
        expect(jsonDecode(request.body), {
          'email': 'a@b.com',
          'password': 'hunter2',
        });
      }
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

  group('list repositories', () {
    final loaders =
        <
          String,
          Future<Result<List<Map<String, dynamic>>>> Function(ApiClient)
        >{
          'appointments': (api) =>
              AppointmentRepository(api: api).list(_session, upcoming: true),
          'discovery': (api) =>
              DiscoveryRepository(api: api).search(_session, query: 'gp'),
        };

    for (final MapEntry(key: name, value: load) in loaders.entries) {
      test('$name returns the items', () async {
        final items = [
          {'id': 1},
          {'id': 2},
        ];
        expect((await load(_api({'results': items}))).valueOrNull, items);
        expect((await load(_api(items))).valueOrNull, items);
        expect((await load(_api({}))).valueOrNull, isEmpty);
      });

      test('$name turns a malformed payload into an Err', () async {
        for (final body in [
          {
            'results': [
              {'id': 1},
              'oops',
            ],
          },
          {
            'results': [null],
          },
          {'results': 'oops'},
        ]) {
          final failure = _failure(await load(_api(body)));
          expect(failure.kind, DocMeFailureKind.server);
          expect(failure.cause, isNotNull);
        }
      });
    }

    test('discovery also reads a providers key', () async {
      final result = await DiscoveryRepository(
        api: _api({
          'providers': [
            {'id': 1},
          ],
        }),
      ).search(_session);
      expect(result.valueOrNull, [
        {'id': 1},
      ]);
    });
  });
}
