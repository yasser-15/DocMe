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

/// The specimen card on cnie.ma, not a real person.
const _file = {
  'country': 'MAR',
  'id_number': 'U1234567',
  'surname': 'EL ALAMI',
  'given_names': 'ZAINEB',
  'birth_date': '1983-12-05',
  'sex': 'F',
  'birth_place': 'OUARZAZATE',
  'address': 'AV MOULAY YOUSSEF OUJDA',
  'father_name': 'LARBI BEN MOHAMMED',
  'mother_name': "SARA BENT M'BAREK",
  'card_expires_on': '2029-07-22',
};
const _entry = {
  'id': 'h1',
  'kind': 'allergy',
  'title': 'Penicillin',
  'notes': 'Hives',
  'year': 2019,
  'created_at': '2026-09-01T06:00:00Z',
};

void main() {
  final sent = <http.Request>[];
  RecordRepository repository(Object? body, {int status = 200}) {
    sent.clear();
    return RecordRepository(
      api: ApiClient(
        config: const ApiConfig(baseUrl: 'http://api.test'),
        client: MockClient((request) async {
          sent.add(request);
          return http.Response(body == null ? '' : jsonEncode(body), status);
        }),
      ),
    );
  }

  group('requests', () {
    tearDown(() {
      expect(sent.single.headers['Authorization'], 'Bearer tok');
    });

    test('load reads the file and the history', () async {
      final result = await repository({
        'file': {..._file, 'created_at': '2026-09-01T06:00:00Z'},
        'history': [_entry],
      }).load(_session);
      final (:file, :history) = result.valueOrNull!;
      expect(sent.single.url.path, '/api/record/');
      expect(file!.fullName, 'ZAINEB EL ALAMI');
      expect(file.birthDate, DateTime(1983, 12, 5));
      expect(file.sex, Sex.female);
      expect(file.cardExpiresOn, DateTime(2029, 7, 22));
      expect(file.toRow(), _file);
      expect(history.single.kind, HistoryKind.allergy);
      expect(history.single.title, 'Penicillin');
      expect(history.single.notes, 'Hives');
      expect(history.single.year, 2019);
    });

    test('load without a card', () async {
      final result = await repository({'file': null, 'history': <Object>[]})
          .load(_session);
      expect(result.valueOrNull!.file, isNull);
    });

    test('an answer that cannot be read is a failure', () async {
      for (final body in [
        {'file': null},
        {
          'file': {..._file, 'sex': '?'},
          'history': <Object>[],
        },
        {
          'file': null,
          'history': [
            {..._entry, 'kind': 'mood'},
          ],
        },
      ]) {
        expect(
          (await repository(body).load(_session)).failureOrNull,
          isNotNull,
        );
      }
    });

    test('saveFile sends every field', () async {
      final file = MedicalFile(
        country: 'MAR',
        idNumber: 'U1',
        surname: 'A',
        givenNames: 'B',
        birthDate: DateTime(2001, 2, 3),
      );
      await repository(_file).saveFile(_session, file);
      expect(sent.single.method, 'PUT');
      expect(sent.single.url.path, '/api/record/file/');
      expect(jsonDecode(sent.single.body), {
        'country': 'MAR',
        'id_number': 'U1',
        'surname': 'A',
        'given_names': 'B',
        'birth_date': '2001-02-03',
        'sex': '',
        'birth_place': '',
        'address': '',
        'father_name': '',
        'mother_name': '',
        'card_expires_on': null,
      });
    });

    test('a number in use is a conflict with the server’s words', () async {
      final result = await repository({
        'detail': 'Another DocMe account already uses this identity number.',
      }, status: 409).saveFile(_session, MedicalFile.fromRow(_file));
      expect(result.failureOrNull!.kind, DocMeFailureKind.conflict);
      expect(result.failureOrNull!.message, startsWith('Another DocMe'));
    });

    test('removeFile', () async {
      final result = await repository(null, status: 204).removeFile(_session);
      expect(result.failureOrNull, isNull);
      expect(sent.single.method, 'DELETE');
      expect(sent.single.url.path, '/api/record/file/');
    });

    test('add and remove an entry', () async {
      final added = await repository(_entry, status: 201).add(
        _session,
        kind: HistoryKind.allergy,
        title: 'Penicillin',
        year: 2019,
      );
      expect(sent.single.url.path, '/api/record/history/');
      expect(jsonDecode(sent.single.body), {
        'kind': 'allergy',
        'title': 'Penicillin',
        'notes': '',
        'year': 2019,
      });
      await repository(null, status: 204).remove(_session, added.valueOrNull!);
      expect(sent.single.method, 'DELETE');
      expect(sent.single.url.path, '/api/record/history/h1/');
    });
  });

  test('age goes up on the birthday', () {
    final file = MedicalFile.fromRow(_file);
    expect(file.ageOn(DateTime(2026, 12, 4, 23, 59)), 42);
    expect(file.ageOn(DateTime(2026, 12, 5)), 43);
    expect(file.ageOn(DateTime(2027, 1, 1)), 43);
  });
}
