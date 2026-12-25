import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/text_field.dart';
import 'package:patient_app/data/backend.dart';
import 'package:patient_app/data/record_controller.dart';
import 'package:patient_app/features/profile/profile_screen.dart';
import 'package:patient_app/features/records/history.dart';
import 'package:patient_app/features/records/identity_page.dart';
import 'package:patient_app/features/records/medical_file_page.dart';
import 'package:patient_app/features/records/records_screen.dart';

import 'fake_server.dart';

/// The specimen card on cnie.ma, not a real person.
Map<String, Object?> specimen() => {
  'country': 'MAR',
  'id_number': 'U1234567',
  'surname': 'EL ALAMI',
  'given_names': 'ZAINEB',
  'birth_date': '1983-12-05',
  'sex': 'F',
  'birth_place': 'OUARZAZATE',
  'address': '',
  'father_name': '',
  'mother_name': '',
  'card_expires_on': '2029-07-22',
};

const front = [
  'ROYAUME DU MAROC',
  'EL ALAMI',
  'ZAINEB',
  'Née le 05/12/1983',
  'à OUARZAZATE',
  'N° U1234567',
  'Valable jusqu\'au 22/07/2029',
];
const back = [
  'N° U1234567 N° état civil 1234/5678/1983',
  'Sexe F',
  'Fille de LARBI BEN MOHAMMED',
  'Et de SARA BENT M\'BAREK',
  'Adresse AV MOULAY YOUSSEF OUJDA',
  'I<MARVSI99998<5U1234567<<<<<<<',
  '8312055F2907228MAR<<<<<<<<<<<8',
  'EL<ALAMI<<ZAINEB<<<<<<<<<<<<<<',
];

Map<String, Object?> entry(String kind, String title, int? year) => {
  'id': title,
  'kind': kind,
  'title': title,
  'notes': '',
  'year': year,
  'created_at': '2026-01-01T00:00:00Z',
};

Future<Account> loaded(FakeServer server, {FakePhotos? photos}) async {
  final account = accountFor(server, photos: photos);
  await account.refresh();
  return account;
}

void main() {
  Map<String, Object?> sent(FakeServer server, String method) =>
      jsonDecode(server.requests.lastWhere((r) => r.method == method).body)
          as Map<String, Object?>;

  Finder field(String label) =>
      find.byWidgetPredicate((w) => w is DocMeTextField && w.label == label);
  String textIn(WidgetTester tester, String label) =>
      tester.widget<DocMeTextField>(field(label)).controller.text;

  group('RecordController', () {
    test('puts a new entry where the server would', () async {
      final server = FakeServer()
        ..history.addAll([
          entry('allergy', 'Peanuts', 2015),
          entry('allergy', 'Dust', null),
        ]);
      final record = (await loaded(server)).record;
      for (final (title, year) in [
        ('Penicillin', 2019),
        ('Cats', 2015),
        ('Bees', 2001),
        ('Soap', null),
      ]) {
        final failure = await record.add(
          kind: HistoryKind.allergy,
          title: title,
          notes: '',
          year: year,
        );
        expect(failure, isNull);
      }
      expect(record.history(HistoryKind.allergy).map((e) => e.title), [
        'Penicillin',
        'Cats',
        'Peanuts',
        'Bees',
        'Soap',
        'Dust',
      ]);
      expect(record.history(HistoryKind.condition), isEmpty);
    });

    test('a slower load does not undo a change', () async {
      final server = FakeServer();
      final record = (await loaded(server)).record;
      final loading = record.load();
      await record.saveFile(MedicalFile.fromRow(specimen()));
      server.file = null;
      await loading;
      expect(record.file?.idNumber, 'U1234567');
    });

    test('keeps what it has when offline, and says what went wrong', () async {
      final server = FakeServer()..file = specimen();
      final record = (await loaded(server)).record;
      server.intercept = (_) => throw http.ClientException('down');
      await record.load();
      expect(record.failure, isNotNull);
      expect(record.file, isNotNull);
      expect(await record.removeFile(), isNotNull);
      expect(record.file, isNotNull);
    });

    test('visits are the completed ones, latest first', () async {
      final server = FakeServer();
      final first = server.appointments.single;
      for (final (id, day, status) in [
        ('old', '01', 'completed'),
        ('missed', '02', 'no_show'),
        ('new', '03', 'completed'),
        ('gone', '04', 'cancelled'),
      ]) {
        server.appointments.add({
          ...first,
          'id': id,
          'status': status,
          'starts_at': '2026-08-${day}T09:00:00Z',
        });
      }
      final RecordController record = (await loaded(server)).record;
      expect(record.visits.map((v) => v.id), ['new', 'old']);
    });
  });

  group('IdentityPage', () {
    Future<(FakeServer, Account, FakePhotos)> open(
      WidgetTester tester, {
      Map<String, Object?>? file,
    }) async {
      resize(tester, const Size(420, 2600));
      final server = FakeServer()..file = file;
      final photos = FakePhotos();
      final account = await loaded(server, photos: photos);
      await pumpScreen(
        tester,
        Builder(
          builder: (context) => GestureDetector(
            onTap: () => editIdentity(context, account.record, photos),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return (server, account, photos);
    }

    Future<void> photograph(
      WidgetTester tester,
      FakePhotos photos,
      List<String> lines, {
      required bool isFront,
    }) async {
      photos.lines = lines;
      final buttons = find.text('Add a photo');
      await tester.tap(isFront ? buttons.first : buttons.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take a photo'));
      await tester.pumpAndSettle();
    }

    testWidgets('both sides of the card create the file', (tester) async {
      final (server, account, photos) = await open(tester);
      await photograph(tester, photos, front, isFront: true);
      expect(textIn(tester, 'Identity number'), 'U1234567');
      expect(textIn(tester, 'Surname'), 'EL ALAMI');
      expect(find.text('5 December 1983'), findsOneWidget);
      expect(find.textContaining('Add the back too'), findsOneWidget);
      expect(find.textContaining('Check every field'), findsOneWidget);

      await photograph(tester, photos, back, isFront: false);
      expect(textIn(tester, 'Address'), 'AV MOULAY YOUSSEF OUJDA');
      expect(find.textContaining('Add the back too'), findsNothing);
      // Nothing leaves the phone before the user has checked it.
      expect(server.requests.where((r) => r.method != 'GET'), isEmpty);

      await tester.tap(find.text('Create my medical file'));
      await tester.pumpAndSettle();
      expect(sent(server, 'PUT'), {
        ...specimen(),
        'address': 'AV MOULAY YOUSSEF OUJDA',
        'father_name': 'LARBI BEN MOHAMMED',
        'mother_name': 'SARA BENT M\'BAREK',
      });
      expect(find.byType(IdentityPage), findsNothing);
      expect(account.record.file!.fullName, 'ZAINEB EL ALAMI');
    });

    testWidgets('the second photo keeps what the user corrected', (
      tester,
    ) async {
      final (_, _, photos) = await open(tester);
      await photograph(tester, photos, front, isFront: true);
      await tester.enterText(field('Surname'), 'El Alami');
      await photograph(tester, photos, back, isFront: false);
      expect(textIn(tester, 'Surname'), 'El Alami');
      expect(textIn(tester, 'Father’s name'), 'LARBI BEN MOHAMMED');
    });

    testWidgets('says so when nothing could be read', (tester) async {
      final (_, _, photos) = await open(tester);
      await photograph(tester, photos, ['blurry'], isFront: true);
      expect(find.textContaining('Nothing could be read'), findsOneWidget);
      expect(textIn(tester, 'Identity number'), isEmpty);
    });

    testWidgets('warns about cards that change number', (tester) async {
      final (_, _, photos) = await open(tester);
      await photograph(tester, photos, [
        'I<UTOD231458907<<<<<<<<<<<<<<<',
        '7408122F1204159UTO<<<<<<<<<<<6',
        'ERIKSSON<<ANNA<MARIA<<<<<<<<<<',
      ], isFront: false);
      expect(find.textContaining('stays the same when you'), findsOneWidget);
      expect(textIn(tester, 'Country code on the card, such as MAR'), 'UTO');
    });

    testWidgets('typed in: says what is missing, then saves', (tester) async {
      final (server, _, _) = await open(tester);
      await tester.tap(find.text('Create my medical file'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Still missing: the identity number, the surname, the given names, '
          'the date of birth.',
        ),
        findsOneWidget,
      );
      expect(server.requests.where((r) => r.method == 'PUT'), isEmpty);

      await tester.enterText(field('Identity number'), 'AB12345');
      await tester.enterText(field('Surname'), 'Kato');
      await tester.enterText(field('Given names'), 'Joseph');
      await tester.tap(find.text('Date of birth'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Male'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create my medical file'));
      await tester.pumpAndSettle();
      expect(sent(server, 'PUT'), {
        ...specimen(),
        'id_number': 'AB12345',
        'surname': 'Kato',
        'given_names': 'Joseph',
        'birth_date': '1996-01-01',
        'sex': 'M',
        'birth_place': '',
        'card_expires_on': null,
      });
    });

    testWidgets('a number in use is refused and the page stays', (
      tester,
    ) async {
      final (_, account, _) = await open(tester, file: specimen());
      expect(textIn(tester, 'Identity number'), 'U1234567');
      await tester.enterText(field('Identity number'), takenNumber);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already uses this'), findsOneWidget);
      expect(account.record.file!.idNumber, 'U1234567');
    });
  });

  group('Profile', () {
    Future<Account> open(WidgetTester tester, FakeServer server) async {
      resize(tester, const Size(420, 1600));
      final account = await loaded(server);
      await pumpScreen(
        tester,
        ProfileScreen(
          account: account,
          health: await healthFor(await settingsWith()),
        ),
      );
      return account;
    }

    testWidgets('offers to create the file, then shows it', (tester) async {
      final account = await open(tester, FakeServer());
      await tester.tap(find.text('Create your medical file'));
      await tester.pumpAndSettle();
      expect(find.byType(IdentityPage), findsOneWidget);
      await account.record.saveFile(MedicalFile.fromRow(specimen()));
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.text('ZAINEB EL ALAMI'), findsOneWidget);
      await tester.tap(find.text('Number U1234567, 42 years old'));
      await tester.pumpAndSettle();
      expect(find.byType(MedicalFilePage), findsOneWidget);
    });

    testWidgets('can try again when the file did not load', (tester) async {
      final server = FakeServer()
        ..file = specimen()
        ..intercept = (_) => throw http.ClientException('down');
      await open(tester, server);
      expect(find.text('Create your medical file'), findsNothing);
      server.intercept = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('ZAINEB EL ALAMI'), findsOneWidget);
    });
  });

  group('RecordsScreen', () {
    Future<(FakeServer, Account)> open(
      WidgetTester tester, {
      Map<String, Object?>? file,
      List<Map<String, Object?>> history = const [],
    }) async {
      resize(tester, const Size(420, 1600));
      final server = FakeServer()
        ..file = file
        ..history.addAll(history);
      final account = await loaded(server);
      await pumpScreen(tester, RecordsScreen(account: account));
      return (server, account);
    }

    testWidgets('leaves the file itself to Profile', (tester) async {
      await open(tester, file: specimen());
      expect(find.text('ZAINEB EL ALAMI'), findsNothing);
      expect(find.text('Create your medical file'), findsNothing);
      await tester.tap(find.text('Conditions'));
      await tester.pumpAndSettle();
      expect(find.textContaining('in Profile'), findsOneWidget);
    });

    testWidgets('adds and deletes an allergy', (tester) async {
      final (server, _) = await open(tester);
      await tester.ensureVisible(find.text('Allergies'));
      await tester.tap(find.text('Allergies'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here yet'), findsOneWidget);
      await tester.tap(find.text('Add an allergy'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a name.'), findsOneWidget);
      await tester.enterText(
        field(HistoryKind.allergy.example),
        ' Penicillin ',
      );
      for (final year in ['19', '2027', 'x']) {
        await tester.enterText(field('Year, if you know it'), year);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.textContaining('from 1900 to 2026'), findsOneWidget);
      }
      await tester.enterText(field('Year, if you know it'), '2019');
      await tester.enterText(field('Notes, optional'), 'Hives');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(sent(server, 'POST'), {
        'kind': 'allergy',
        'title': 'Penicillin',
        'notes': 'Hives',
        'year': 2019,
      });
      expect(find.text('2019, Hives'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Delete Penicillin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Penicillin'), findsNothing);
      expect(server.history, isEmpty);
    });

    testWidgets('every kind opens its own form', (tester) async {
      await open(tester);
      for (final kind in HistoryKind.values) {
        await tester.ensureVisible(find.text(kind.plural));
        await tester.tap(find.text(kind.plural));
        await tester.pumpAndSettle();
        await tester.tap(find.text(kind.addLabel));
        await tester.pumpAndSettle();
        expect(field(kind.example), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Back'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows nothing made up', (tester) async {
      await open(tester);
      for (final filter in ['Conditions', 'Allergies', 'Visits']) {
        await tester.ensureVisible(find.text(filter));
        await tester.tap(find.text(filter));
        await tester.pumpAndSettle();
        expect(find.textContaining('yet'), findsOneWidget);
        expect(find.textContaining('Example'), findsNothing);
      }
    });

    testWidgets('can try again when it did not load', (tester) async {
      resize(tester, const Size(420, 1600));
      final server = FakeServer()
        ..history.add(entry('condition', 'Asthma', 1990))
        ..intercept = (_) => throw http.ClientException('down');
      final account = await loaded(server);
      await pumpScreen(tester, RecordsScreen(account: account));
      await tester.tap(find.text('Conditions'));
      await tester.pumpAndSettle();
      server.intercept = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Asthma'), findsOneWidget);
    });
  });

  group('MedicalFilePage', () {
    Future<(FakeServer, Account)> open(
      WidgetTester tester, {
      Size size = const Size(420, 2600),
      Map<String, Object?> changes = const {},
    }) async {
      resize(tester, size);
      final server = FakeServer()
        ..file = {...specimen(), ...changes}
        ..history.addAll([
          entry('condition', 'Asthma', 1990),
          entry('allergy', 'Penicillin', null),
        ]);
      final account = await loaded(server);
      await pumpScreen(tester, MedicalFilePage(account: account));
      return (server, account);
    }

    testWidgets('has the person, the history and the medicines', (
      tester,
    ) async {
      final (_, account) = await open(tester);
      for (final text in [
        'ZAINEB EL ALAMI',
        'U1234567 (MAR)',
        '42 years old',
        '5 December 1983',
        'Female',
        'OUARZAZATE',
        'Card valid until',
        'Asthma',
        'Penicillin',
        'Metformin 500 mg',
        'Amlodipine 5 mg',
        'No completed visits yet.',
        'Entered by the patient. Not checked by a doctor or the state.',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // Not known, so not shown.
      expect(find.text('Address'), findsNothing);
      // Operations, vaccinations and stopped medicines.
      expect(find.text('Nothing added.'), findsNWidgets(3));

      await account.medicines.stop(account.medicines.byId('metformin')!);
      await tester.pumpAndSettle();
      expect(find.textContaining('stopped 15 September 2026'), findsOneWidget);
    });

    testWidgets('says when the card has expired', (tester) async {
      await open(tester, changes: {'card_expires_on': '2026-09-14'});
      expect(find.text('Card expired on'), findsOneWidget);
    });

    testWidgets('is valid on its last day', (tester) async {
      await open(tester, changes: {'card_expires_on': '2026-09-15'});
      expect(find.text('Card valid until'), findsOneWidget);
    });

    testWidgets('removes the card details after asking', (tester) async {
      final (server, account) = await open(tester);
      await tester.tap(find.text('Remove card details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(server.file, isNotNull);
      await tester.tap(find.text('Remove card details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(server.file, isNull);
      expect(account.record.history(HistoryKind.condition), hasLength(1));
    });

    testWidgets('fits a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: const Size(320, 6000));
      expect(tester.takeException(), isNull);
    });
  });
}
