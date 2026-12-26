import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider_app/data/backend.dart';

/// Answers a request with JSON, or throws a [Refusal].
typedef Answer = Object? Function(http.Request request);

class Refusal implements Exception {
  const Refusal(this.status, this.detail);

  final int status;
  final String detail;
}

/// A server made of the answers a test gives it. Requests nobody answers fail with
/// 404 and are listed in [unanswered].
class FakeServer {
  /// Keys such as `GET /api/provider/`.
  final Map<String, Answer> answers = {};
  final List<http.Request> requests = [];
  final List<String> unanswered = [];

  late final ApiClient api = ApiClient(
    config: const ApiConfig(baseUrl: 'http://server.test'),
    client: MockClient(_handle),
  );

  late final Backend backend = Backend(api: api);

  void on(String key, Answer answer) => answers[key] = answer;

  Iterable<http.Request> sent(String key) =>
      requests.where((request) => _key(request) == key);

  static String _key(http.Request request) =>
      '${request.method} ${request.url.path}';

  Future<http.Response> _handle(http.Request request) async {
    requests.add(request);
    final answer = answers[_key(request)];
    if (answer == null) {
      unanswered.add(_key(request));
      return _json(404, {'detail': 'Not found.'});
    }
    try {
      final body = answer(request);
      return body == null ? http.Response('', 204) : _json(200, body);
    } on Refusal catch (refusal) {
      return _json(refusal.status, {'detail': refusal.detail});
    }
  }

  static http.Response _json(int status, Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );
}
