import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../failure.dart';

class ApiConfig {
  const ApiConfig({
    required this.baseUrl,
    this.timeout = const Duration(seconds: 30),
    this.requireHttps = false,
  });

  /// `DOCME_API_BASE_URL` wins when set. Otherwise the development server on
  /// [defaultHost], which the app picks per device: the Android emulator, for
  /// one, reaches its host machine at `10.0.2.2` rather than `localhost`.
  factory ApiConfig.fromEnvironment({
    String defaultHost = 'localhost',
    int defaultTimeoutSeconds = 30,
  }) {
    const baseUrl = String.fromEnvironment('DOCME_API_BASE_URL');
    return ApiConfig(
      baseUrl: baseUrl.isNotEmpty ? baseUrl : 'http://$defaultHost:8000',
      timeout: Duration(
        seconds: const bool.hasEnvironment('DOCME_API_TIMEOUT_SECONDS')
            ? const int.fromEnvironment('DOCME_API_TIMEOUT_SECONDS')
            : defaultTimeoutSeconds,
      ),
      requireHttps: const bool.fromEnvironment('dart.vm.product'),
    );
  }

  final String baseUrl;
  final Duration timeout;

  /// Refuse to send anything unencrypted. On in release builds, because requests
  /// carry passwords and health data.
  final bool requireHttps;
}

class ApiClient {
  ApiClient({
    ApiConfig? config,
    http.Client? client,
  })  : _config = config ?? ApiConfig.fromEnvironment(),
        _client = client ?? http.Client();

  final ApiConfig _config;
  final http.Client _client;

  /// Called with the token the server just rejected.
  void Function(String token)? onUnauthorized;

  Future<Map<String, String>> _headers({String? token}) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  /// The full address of a [path] the server sent, such as that of a photo.
  Uri resolve(String path) => _buildUri(path);

  Uri _buildUri(String path, [Map<String, dynamic>? queryParams]) {
    final base = _config.baseUrl.endsWith('/')
        ? _config.baseUrl.substring(0, _config.baseUrl.length - 1)
        : _config.baseUrl;
    final query = <String, List<String>>{
      for (final MapEntry(:key, :value) in (queryParams ?? const {}).entries)
        if (value is Iterable && value.isNotEmpty)
          key: [for (final item in value) '$item']
        else if (value != null && value is! Iterable)
          key: ['$value'],
    };
    // An empty map would still append a bare '?'.
    return Uri.parse(base + path)
        .replace(queryParameters: query.isEmpty ? null : query);
  }

  Result<T> _handleResponse<T>(
    http.Response response,
    T Function(Map<String, dynamic> data)? mapper,
  ) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        if (mapper == null) {
          return Ok(response.body as T);
        }
        // 204, or a 200 with nothing in it: a success that carries no data.
        if (response.body.trim().isEmpty) {
          return Ok(mapper(<String, dynamic>{}));
        }
        final data = jsonDecode(response.body);
        if (data is List<dynamic>) {
          return Ok(mapper({'results': data}));
        }
        return Ok(mapper(data as Map<String, dynamic>));
      } catch (e) {
        return Err(DocMeFailure(
          kind: DocMeFailureKind.server,
          message: 'The server sent an unexpected response. '
              'Please try again later.',
          cause: e,
        ));
      }
    }

    final kind = response.statusCode == 401
        ? DocMeFailureKind.unauthorized
        : response.statusCode == 403
            ? DocMeFailureKind.permissionDenied
        : response.statusCode == 404
            ? DocMeFailureKind.notFound
        : response.statusCode == 409
            ? DocMeFailureKind.conflict
        : response.statusCode >= 400 && response.statusCode < 500
            ? DocMeFailureKind.validation
        : DocMeFailureKind.server;

    return Err(DocMeFailure(
      kind: kind,
      message: _errorMessage(response, kind),
      code: response.statusCode.toString(),
    ));
  }

  /// The server's own explanation when it wrote one for the user, else a plain
  /// fallback. A server fault describes internals, so its body is never used.
  static String _errorMessage(http.Response response, DocMeFailureKind kind) {
    if (kind == DocMeFailureKind.server) {
      return 'The server had a problem. Please try again later.';
    }
    String? text;
    try {
      text = _errorText(jsonDecode(response.body));
    } catch (_) {
      // Not JSON, so nothing in it was written for the user.
    }
    return text ?? 'The request could not be completed.';
  }

  /// Flattens the shapes Django REST Framework uses for errors: a string, a list
  /// of them, `{"detail": ...}`, or `{"field": ["problem", ...]}`.
  static String? _errorText(Object? error) {
    if (error is String) {
      final text = error.trim();
      return text.isEmpty ? null : text;
    }
    if (error is List) {
      final lines = error.map(_errorText).nonNulls;
      return lines.isEmpty ? null : lines.join('\n');
    }
    if (error is Map<String, dynamic>) {
      for (final key in ['detail', 'message', 'error', 'non_field_errors']) {
        final text = _errorText(error[key]);
        if (text != null) return text;
      }
      final lines = <String>[];
      for (final MapEntry(key: field, :value) in error.entries) {
        final text = _errorText(value);
        if (text != null) lines.add('${_fieldLabel(field)}: $text');
      }
      return lines.isEmpty ? null : lines.join('\n');
    }
    return null;
  }

  /// `full_name` -> `Full name`.
  static String _fieldLabel(String field) {
    final words = field.replaceAll('_', ' ').trim();
    return words.isEmpty ? field : words[0].toUpperCase() + words.substring(1);
  }

  Future<Result<T>> _send<T>(
    Future<http.Response> Function() request,
    T Function(Map<String, dynamic>)? mapper, {
    String? token,
  }) async {
    if (_config.requireHttps && !_config.baseUrl.startsWith('https://')) {
      return const Err(DocMeFailure(
        kind: DocMeFailureKind.server,
        message: 'This version of the app has no secure server address.',
      ));
    }
    final http.Response response;
    try {
      response = await request().timeout(_config.timeout);
    } catch (e) {
      // Without a response, any Exception is a transport failure: a
      // ClientException, a TimeoutException, or a dart:io one such as
      // SocketException, which cannot be named here because this library also
      // runs on the web. A FormatException (bad base URL) or an Error (body that
      // cannot be encoded) means the request was never sendable.
      final isNetwork = e is Exception && e is! FormatException;
      return Err(DocMeFailure(
        kind: isNetwork ? DocMeFailureKind.network : DocMeFailureKind.server,
        message: isNetwork
            ? 'Could not reach the server. '
                'Check your connection and try again.'
            : 'The request could not be sent.',
        cause: e,
      ));
    }
    if (response.statusCode == 401 && token != null) {
      onUnauthorized?.call(token);
    }
    return _handleResponse(response, mapper);
  }

  Future<Result<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParams,
    String? token,
    T Function(Map<String, dynamic>)? mapper,
  }) =>
      _send(
        () async => _client.get(
          _buildUri(path, queryParams),
          headers: await _headers(token: token),
        ),
        mapper,
        token: token,
      );

  /// Reads `{"results": [...]}`, or a bare list. One unreadable item fails the
  /// whole call rather than going missing without a word.
  Future<Result<List<T>>> getList<T>(
    String path, {
    Map<String, dynamic>? queryParams,
    String? token,
    required T Function(Map<String, dynamic>) fromRow,
  }) =>
      get(
        path,
        queryParams: queryParams,
        token: token,
        mapper: (data) => [
          for (final row in data['results']! as List)
            fromRow(row as Map<String, dynamic>),
        ],
      );

  Future<Result<T>> post<T>(
    String path, {
    Map<String, dynamic>? body,
    String? token,
    T Function(Map<String, dynamic>)? mapper,
  }) =>
      _send(
        () async => _client.post(
          _buildUri(path),
          headers: await _headers(token: token),
          body: body != null ? jsonEncode(body) : null,
        ),
        mapper,
        token: token,
      );

  Future<Result<T>> put<T>(
    String path, {
    required Map<String, dynamic> body,
    required String token,
    required T Function(Map<String, dynamic>) mapper,
  }) =>
      _send(
        () async => _client.put(
          _buildUri(path),
          headers: await _headers(token: token),
          body: jsonEncode(body),
        ),
        mapper,
        token: token,
      );

  Future<Result<T>> patch<T>(
    String path, {
    required Map<String, dynamic> body,
    required String token,
    required T Function(Map<String, dynamic>) mapper,
  }) =>
      _send(
        () async => _client.patch(
          _buildUri(path),
          headers: await _headers(token: token),
          body: jsonEncode(body),
        ),
        mapper,
        token: token,
      );

  Future<Result<void>> delete(String path, {required String token}) => _send(
        () async => _client.delete(
          _buildUri(path),
          headers: await _headers(token: token),
        ),
        (_) {},
        token: token,
      );

  void dispose() {
    _client.close();
  }
}
