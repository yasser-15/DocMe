import 'dart:convert';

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

const _row = {
  'id': 'm1',
  'name': 'Metformin',
  'strength': '500 mg',
  'dosage': '1 tablet',
  'times': ['08:00', '20:00'],
  'started_at': '2026-09-01T06:00:00Z',
  'stopped_at': null,
  'created_at': '2026-09-01T06:00:00Z',
};
const _logRow = {
  'medicine_id': 'm1',
  'day': '2026-09-14',
  'time': '08:00',
  'skipped': false,
  'logged_at': '2026-09-14T06:02:00Z',
};
const _medicineLog = MedicineLog(
  medicineId: 'm1',
  day: '2026-09-14',
  time: '08:00',
  skipped: true,
);

void main() {
  final sent = <http.Request>[];
  MedicineRepository repository(Object? body, {int status = 200}) {
    sent.clear();
    return MedicineRepository(
      api: ApiClient(
        config: const ApiConfig(baseUrl: 'http://api.test'),
        client: MockClient((request) async {
          sent.add(request);
          return http.Response(body == null ? '' : jsonEncode(body), status);
        }),
      ),
    );
  }

  tearDown(() {
    expect(sent.single.headers['Authorization'], 'Bearer tok');
  });

  test('list reads every field', () async {
    final result = await repository({
      'results': [_row],
    }).list(_session);
    final medicine = result.valueOrNull!.single;
    expect(medicine.label, 'Metformin 500 mg');
    expect(medicine.dosage, '1 tablet');
    expect(medicine.times, ['08:00', '20:00']);
    expect(medicine.startedAt, DateTime.utc(2026, 9, 1, 6));
    expect(medicine.stoppedAt, isNull);
  });

  test('a medicine without a strength is just its name', () {
    expect(Medicine.fromRow({..._row, 'strength': ''}).label, 'Metformin');
  });

  test('add posts what was entered', () async {
    await repository(
      _row,
      status: 201,
    ).add(_session, name: 'Metformin', strength: '500 mg', times: ['08:00']);
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, '/api/medicines/');
    expect(jsonDecode(sent.single.body), {
      'name': 'Metformin',
      'strength': '500 mg',
      'dosage': '',
      'times': ['08:00'],
    });
  });

  test('stop and remove address one medicine', () async {
    final medicine = Medicine.fromRow(_row);
    final stopped = await repository({
      ..._row,
      'stopped_at': '2026-09-20T06:00:00Z',
    }).stop(_session, medicine);
    expect(sent.single.url.path, '/api/medicines/m1/stop/');
    expect(stopped.valueOrNull!.stoppedAt, DateTime.utc(2026, 9, 20, 6));

    final removed = await repository(
      null,
      status: 204,
    ).remove(_session, medicine);
    expect(sent.single.method, 'DELETE');
    expect(sent.single.url.path, '/api/medicines/m1/');
    expect(removed, isA<Ok<void>>());
  });

  test('logs asks for a period', () async {
    final result = await repository({
      'results': [_logRow],
    }).logs(_session, since: '2026-08-17');
    expect(sent.single.url.queryParameters, {'since': '2026-08-17'});
    final log = result.valueOrNull!.single;
    expect(
      (log.medicineId, log.day, log.time, log.skipped),
      ('m1', '2026-09-14', '08:00', false),
    );
  });

  test('a dose is saved and cleared at its own address', () async {
    await repository({..._logRow, 'skipped': true})
        .saveLog(_session, _medicineLog);
    expect(sent.single.method, 'PUT');
    expect(sent.single.url.path, '/api/medicines/m1/doses/2026-09-14/08:00/');
    expect(jsonDecode(sent.single.body), {'skipped': true});

    await repository(null, status: 204).removeLog(_session, _medicineLog);
    expect(sent.single.method, 'DELETE');
    expect(sent.single.url.path, '/api/medicines/m1/doses/2026-09-14/08:00/');
  });

  test('a refused delete is an error', () async {
    final result = await repository({
      'detail': 'Not found.',
    }, status: 404).removeLog(_session, _medicineLog);
    expect(result, isA<Err<void>>());
  });
}
