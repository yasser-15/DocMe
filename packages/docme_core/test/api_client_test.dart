import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:docme_core/docme_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

ApiClient _client(
  FutureOr<http.Response> Function(http.Request request) handler, {
  String baseUrl = 'http://api.test',
  Duration timeout = const Duration(seconds: 5),
}) => ApiClient(
  config: ApiConfig(baseUrl: baseUrl, timeout: timeout),
  client: MockClient((request) async => handler(request)),
);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

DocMeFailure _failure<T>(Result<T> result) => switch (result) {
  Ok<T>() => fail('expected Err, got Ok'),
  Err<T>(:final failure) => failure,
};

Map<String, dynamic> _identity(Map<String, dynamic> data) => data;

void main() {
  group('headers', () {
    test('sends the bearer token', () async {
      final seen = <String?>[];
      final api = _client((request) {
        seen.add(request.headers['Authorization']);
        return _json({});
      });
      await api.get('/a/', token: 'abc123', mapper: _identity);
      await api.post('/a/', token: 'abc123', mapper: _identity);
      await api.get('/a/', mapper: _identity);
      await api.get('/a/', token: '', mapper: _identity);
      expect(seen, ['Bearer abc123', 'Bearer abc123', null, null]);
    });
  });

  group('error statuses', () {
    test('are Err with and without a mapper', () async {
      const kinds = {
        302: DocMeFailureKind.server,
        400: DocMeFailureKind.validation,
        401: DocMeFailureKind.unauthorized,
        403: DocMeFailureKind.permissionDenied,
        404: DocMeFailureKind.notFound,
        409: DocMeFailureKind.conflict,
        500: DocMeFailureKind.server,
      };
      for (final MapEntry(key: status, value: kind) in kinds.entries) {
        final api = _client((_) => _json({'detail': 'No.'}, status));
        final results = [
          await api.get<String>('/a/'),
          await api.post<String>('/a/'),
          await api.get('/a/', mapper: _identity),
          await api.post('/a/', mapper: _identity),
        ];
        for (final result in results) {
          final failure = _failure(result);
          expect(failure.kind, kind, reason: '$status');
          expect(failure.code, '$status');
        }
      }
    });

    test('a success without a mapper is the raw body', () async {
      final api = _client((_) => http.Response('pong', 200));
      expect((await api.get<String>('/a/')).valueOrNull, 'pong');
      expect((await api.post<String>('/a/')).valueOrNull, 'pong');
    });
  });

  group('transport failures', () {
    test('map to network with a user-safe message', () async {
      final errors = <Object>[
        const SocketException('Connection refused 10.0.2.2'),
        http.ClientException('Connection closed 10.0.2.2'),
        TimeoutException('10.0.2.2'),
        const HandshakeException('10.0.2.2'),
      ];
      for (final error in errors) {
        final api = _client((_) => throw error);
        for (final result in [
          await api.get('/a/', mapper: _identity),
          await api.post('/a/', mapper: _identity),
        ]) {
          final failure = _failure(result);
          expect(failure.kind, DocMeFailureKind.network, reason: '$error');
          expect(failure.cause, same(error));
          expect(failure.message, isNot(contains('10.0.2.2')));
          expect(failure.message, isNot(contains('Exception')));
        }
      }
    });

    test('a slow server times out as network', () async {
      final api = _client(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 10),
      );
      final failure = _failure(await api.get('/a/', mapper: _identity));
      expect(failure.kind, DocMeFailureKind.network);
      expect(failure.cause, isA<TimeoutException>());
    });

    test('a bad base URL or body is not reported as network', () async {
      final badUrl = _client((_) => _json({}), baseUrl: 'http://[bad');
      final badUrlFailure = _failure(
        await badUrl.get('/a/', mapper: _identity),
      );
      expect(badUrlFailure.kind, DocMeFailureKind.server);
      expect(badUrlFailure.message, isNot(contains('bad')));

      final badBody = _failure(
        await _client((_) => _json({}))
            .post('/a/', body: {'password': Object()}, mapper: _identity),
      );
      expect(badBody.kind, DocMeFailureKind.server);
      expect(badBody.message, isNot(contains('Object')));
    });
  });

  group('failure messages', () {
    Future<String> messageFor(Object? body, [int status = 400]) async {
      final api = _client((_) => _json(body, status));
      return _failure(await api.get('/a/', mapper: _identity)).message;
    }

    test('an unparseable success body', () async {
      final api = _client((_) => http.Response('<html>', 200));
      final failure = _failure(await api.get('/a/', mapper: _identity));
      expect(failure.kind, DocMeFailureKind.server);
      expect(failure.message, isNot(endsWith(': ')));
      expect(failure.message, isNot(contains('html')));
      expect(failure.cause, isA<FormatException>());
    });

    test('a mapper that throws', () async {
      final api = _client((_) => _json({'id': 1}));
      final failure = _failure(
        await api.get<int>('/a/', mapper: (_) => throw StateError('internal')),
      );
      expect(failure.message, isNot(contains('internal')));
      expect(failure.cause, isA<StateError>());
    });

    test('DRF detail shapes', () async {
      expect(await messageFor({'detail': 'Not allowed.'}), 'Not allowed.');
      expect(
        await messageFor({
          'detail': ['First.', 'Second.'],
        }),
        'First.\nSecond.',
      );
      expect(
        await messageFor({
          'detail': {
            'email': ['already exists'],
          },
        }),
        'Email: already exists',
      );
    });

    test('DRF field errors', () async {
      expect(
        await messageFor({
          'email': ['already exists'],
        }),
        'Email: already exists',
      );
      expect(
        await messageFor({
          'full_name': ['This field is required.'],
          'password': ['Too short.', 'Too common.'],
        }),
        'Full name: This field is required.\nPassword: Too short.\nToo common.',
      );
      expect(
        await messageFor({
          'non_field_errors': ['Passwords do not match.'],
        }),
        'Passwords do not match.',
      );
      expect(await messageFor(['Bad request.']), 'Bad request.');
    });

    test('shapes with nothing to show fall back', () async {
      final bodies = <Object?>[
        null, 42, '', <String, dynamic>{}, <dynamic>[],
        {'detail': null}, {'detail': 42}, {'detail': ''},
        {'email': <dynamic>[]},
        {
          'email': [null],
        }, //
      ];
      final fallback = await messageFor({});
      expect(fallback, isNotEmpty);
      for (final body in bodies) {
        expect(await messageFor(body), fallback, reason: '$body');
      }
    });

    test('server faults do not show internals', () async {
      final message = await messageFor({'error': 'KeyError at views.py'}, 500);
      expect(message, isNot(contains('KeyError')));
      expect(message, isNotEmpty);
    });
  });

  group('query parameters', () {
    Future<Uri> uriFor(
      Map<String, dynamic>? params, {
      String baseUrl = 'http://api.test',
    }) async {
      late Uri uri;
      final api = _client((request) {
        uri = request.url;
        return _json({});
      }, baseUrl: baseUrl);
      final result = await api.get(
        '/a/',
        queryParams: params,
        mapper: _identity,
      );
      expect(result, isA<Ok<Map<String, dynamic>>>());
      return uri;
    }

    test('stringifies values and drops nulls', () async {
      final uri = await uriFor({
        'page': 2,
        'upcoming': true,
        'q': 'a b',
        'none': null,
        'id': [1, 2],
      });
      expect(uri.queryParametersAll, {
        'page': ['2'],
        'upcoming': ['true'],
        'q': ['a b'],
        'id': ['1', '2'],
      });
    });

    test('nothing to send leaves no question mark', () async {
      for (final params in <Map<String, dynamic>?>[
        null, {}, {'q': null}, {'id': <int>[]}, //
      ]) {
        expect('${await uriFor(params)}', 'http://api.test/a/');
      }
    });

    test('a trailing slash on the base URL is not doubled', () async {
      final uri = await uriFor(null, baseUrl: 'http://api.test/');
      expect('$uri', 'http://api.test/a/');
    });
  });

  group('empty success bodies', () {
    test('reach the mapper as an empty map', () async {
      for (final response in [
        http.Response('', 204),
        http.Response(' ', 200),
      ]) {
        final result = await _client((_) => response)
            .post('/a/', mapper: _identity);
        expect(result.valueOrNull, isEmpty);
      }
    });
  });

  test('a bare JSON list is wrapped as results', () async {
    final api = _client((_) => _json([1, 2]));
    final result = await api.get('/a/', mapper: _identity);
    expect(result.valueOrNull, {
      'results': [1, 2],
    });
  });
}
