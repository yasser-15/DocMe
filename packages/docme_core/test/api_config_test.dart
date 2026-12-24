import 'package:docme_core/docme_core.dart';
import 'package:test/test.dart';

/// Empty unless the run passes `--dart-define=DOCME_API_BASE_URL=...`, in which
/// case these tests check that it wins over every default.
const _override = String.fromEnvironment('DOCME_API_BASE_URL');

void main() {
  test('defaults to localhost unless DOCME_API_BASE_URL is set', () {
    expect(
      ApiConfig.fromEnvironment().baseUrl,
      _override.isEmpty ? 'http://localhost:8000' : _override,
    );
  });

  test('the app can choose the default host', () {
    expect(
      ApiConfig.fromEnvironment(defaultHost: '10.0.2.2').baseUrl,
      _override.isEmpty ? 'http://10.0.2.2:8000' : _override,
    );
  });
}
