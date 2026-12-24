import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/formats.dart';
import 'package:patient_app/data/days.dart';
import 'package:patient_app/data/medicine_controller.dart';
import 'package:patient_app/features/medicines/add_medicine_page.dart';
import 'package:patient_app/features/medicines/dose_history.dart';
import 'package:patient_app/features/medicines/medicine_page.dart';

import 'fake_server.dart';

Future<MedicineController> loaded(FakeServer server) async {
  final medicines = accountFor(server).medicines;
  await medicines.load();
  return medicines;
}

http.Response? Function(http.Request) get offline =>
    (_) => throw http.ClientException('down');

void main() {
  group('MedicineController', () {
    test('counts each medicine, and each of its times, on its own', () async {
      final m = await loaded(FakeServer());
      final metformin = m.byId('metformin')!;
      // 29 whole days; today's doses have no answer yet and do not count.
      expect(m.adherence(), (taken: 85, due: 87));
      expect(m.adherence(medicine: metformin), (taken: 57, due: 58));
      expect(m.adherence(medicine: metformin, time: '08:00'), (
        taken: 29,
        due: 29,
      ));
      expect(m.adherence(medicine: metformin, time: '20:00'), (
        taken: 28,
        due: 29,
      ));
      expect(m.adherence(medicine: m.byId('amlodipine')), (taken: 28, due: 29));
    });

    test('a streak ends at a skipped dose, and today adds to it', () async {
      final m = await loaded(FakeServer());
      expect(m.streak, 4);
      for (final dose in m.today) {
        await m.log(dose, skipped: false);
      }
      expect(m.streak, 5);
      await m.log(m.today.last, skipped: true);
      expect(m.streak, 0);
    });

    test('nothing is due before a medicine starts or after it stops', () async {
      var now = DateTime(2026, 9, 15, 14);
      final m = await loaded(FakeServer(clock: () => now));
      await m.add(
        name: 'Ibuprofen',
        strength: '',
        dosage: '',
        times: ['08:00', '18:00'],
      );
      final added = m.medicines.firstWhere((x) => x.name == 'Ibuprofen');
      expect(m.dosesOn(now, medicine: added).map((d) => d.time), ['18:00']);

      now = DateTime(2026, 9, 16, 12);
      m.tick();
      expect(m.dosesOn(now, medicine: added), hasLength(2));
      await m.stop(added);
      final stopped = m.stopped.single;
      expect(m.dosesOn(now, medicine: stopped).map((d) => d.time), ['08:00']);
      expect(m.medicines, isNot(contains(stopped)));
    });

    test('takes an answer back when it could not be saved', () async {
      final server = FakeServer();
      final m = await loaded(server);
      server.intercept = offline;
      final saving = m.log(m.next!, skipped: false);
      expect(m.today.first.isTaken, isTrue);
      expect(await saving, isNotNull);
      expect(m.today.first.isPending, isTrue);
      expect(m.lastLogged, isNull);
    });

    test('a slow load does not undo an answer given meanwhile', () async {
      final m = await loaded(FakeServer());
      final loading = m.load();
      await m.log(m.next!, skipped: false);
      await loading;
      expect(m.today.first.isTaken, isTrue);
    });

    test('keeps showing the medicines when a later load fails', () async {
      final server = FakeServer();
      final m = await loaded(server);
      server.intercept = offline;
      await m.load();
      expect(m.failure, isNotNull);
      expect(m.medicines, hasLength(2));
    });
  });

  test('days are calendar days', () {
    expect(lastDays(DateTime(2026, 3, 1, 9), 2), [
      DateTime(2026, 2, 28),
      DateTime(2026, 3, 1),
    ]);
  });

  group('on Today', () {
    testWidgets('every medicine shows its own progress', (tester) async {
      resize(tester, const Size(390, 2200));
      final server = FakeServer();
      await pumpScreen(tester, shellFor(server));
      expect(find.text('Your medicines'), findsOneWidget);
      expect(
        find.text(
          '0 of 1 taken today\n'
          'Next at ${formatClock(tester.element(find.text('Your medicines')), '13:00')}',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Taken'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 of 2 taken today'), findsOneWidget);
      expect(server.doses.last['medicine_id'], 'metformin');
      expect(server.doses.last['skipped'], isFalse);
    });

    testWidgets('says when an answer could not be saved', (tester) async {
      resize(tester, const Size(390, 2200));
      final server = FakeServer();
      await pumpScreen(tester, shellFor(server));
      server.intercept = offline;
      await tester.tap(find.text('Taken'));
      await tester.pumpAndSettle();
      expect(find.text('Not saved'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.textContaining('0 of 2 taken today'), findsOneWidget);
    });

    testWidgets('starts by asking for the medicines', (tester) async {
      resize(tester, const Size(390, 2200));
      final server = FakeServer()
        ..medicines.clear()
        ..doses.clear();
      await pumpScreen(tester, shellFor(server));
      expect(find.text('Your medicines'), findsNothing);
      expect(find.textContaining('days in a row'), findsNothing);
      await tester.tap(find.text('Add a medicine'));
      await tester.pumpAndSettle();
      expect(find.byType(AddMedicinePage), findsOneWidget);
    });
  });

  group('MedicinePage', () {
    Future<MedicineController> pump(
      WidgetTester tester,
      FakeServer server,
    ) async {
      final medicines = await loaded(server);
      await pumpScreen(
        tester,
        Builder(
          builder: (context) => CupertinoButton(
            onPressed: () =>
                openMedicine(context, medicines, medicines.byId('metformin')!),
            child: const Text('Open'),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      return medicines;
    }

    testWidgets('shows a month per time of day', (tester) async {
      resize(tester, const Size(390, 1600));
      await pump(tester, FakeServer());
      expect(find.text('98%'), findsOneWidget);
      expect(find.text('29 of 29 taken'), findsOneWidget);
      expect(find.text('28 of 29 taken'), findsOneWidget);
    });

    testWidgets('a forgotten dose can still be logged', (tester) async {
      resize(tester, const Size(390, 1600));
      final server = FakeServer();
      await pump(tester, server);
      final strip = tester.getRect(
        find
            .descendant(
              of: find.byType(DoseHistory),
              matching: find.byType(GestureDetector),
            )
            .last,
      );
      // Nine days ago is the 21st of 30.
      await tester.tapAt(
        Offset(strip.left + strip.width * 20.5 / 30, strip.center.dy),
      );
      await tester.pumpAndSettle();
      expect(find.text(formatDay(DateTime(2026, 9, 6))), findsOneWidget);
      // One in the legend, one for the dose.
      expect(find.text('Not logged'), findsNWidgets(2));

      // "Taken" is also in the legend and on the morning dose.
      await tester.tap(find.widgetWithText(DocMeButton, 'Taken'));
      await tester.pumpAndSettle();
      expect(server.doses.last['day'], '2026-09-06');
      expect(server.doses.last['time'], '20:00');
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets('the arrows reach every day', (tester) async {
      resize(tester, const Size(390, 1600));
      await pump(tester, FakeServer());
      await tester.tap(find.bySemanticsLabel('Previous day'));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Next day'));
      await tester.tap(find.bySemanticsLabel('Next day'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stops and deletes only after asking', (tester) async {
      resize(tester, const Size(390, 1600));
      final server = FakeServer();
      final medicines = await pump(tester, server);
      await tester.tap(find.text('Stop taking it'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(medicines.stopped, isEmpty);

      await tester.tap(find.text('Stop taking it'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop taking'));
      await tester.pumpAndSettle();
      expect(medicines.stopped.single.name, 'Metformin');
      expect(find.text('Stop taking it'), findsNothing);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.byType(MedicinePage), findsNothing);
      expect(server.medicines.single['id'], 'amlodipine');
      expect(tester.takeException(), isNull);
    });

    for (final size in const [
      Size(320, 568),
      Size(667, 375),
      Size(1440, 900),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('lays out at $size, ${scale}x text', (tester) async {
          resize(tester, size);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pump(tester, FakeServer());
          await tester.drag(find.byType(ListView), const Offset(0, -4000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('AddMedicinePage', () {
    Finder field(String start) => find.byWidgetPredicate(
      (w) => w is CupertinoTextField && (w.placeholder ?? '').startsWith(start),
    );

    Future<void> pump(WidgetTester tester, FakeServer server) async =>
        pumpScreen(
          tester,
          AddMedicinePage(
            medicines: await loaded(server),
            photos: FakePhotos(),
          ),
        );

    testWidgets('saves the name, strength and times', (tester) async {
      resize(tester, const Size(390, 1200));
      final server = FakeServer();
      await pump(tester, server);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the name of the medicine.'), findsOneWidget);

      await tester.enterText(field('Name'), ' Ibuprofen ');
      await tester.enterText(field('Strength'), '200 mg');
      await tester.tap(find.text('Add a time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump();
      expect(server.medicines.last['name'], 'Ibuprofen');
      expect(server.medicines.last['strength'], '200 mg');
      expect(server.medicines.last['times'], ['08:00', '20:00']);
    });

    testWidgets('keeps what was typed when saving fails', (tester) async {
      resize(tester, const Size(390, 1200));
      final server = FakeServer();
      await pump(tester, server);
      server.intercept = offline;
      await tester.enterText(field('Name'), 'Ibuprofen');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      expect(find.text('Ibuprofen'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    for (final size in const [
      Size(320, 568),
      Size(667, 375),
      Size(1440, 900),
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('lays out at $size, ${scale}x text', (tester) async {
          resize(tester, size);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pump(tester, FakeServer());
          await tester.drag(find.byType(ListView), const Offset(0, -4000));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Add a time'));
          await tester.pumpAndSettle();
          expect(find.text('Done'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
