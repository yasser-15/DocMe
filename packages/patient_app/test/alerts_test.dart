import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/home_shell.dart';
import 'package:patient_app/app/patient_app.dart';
import 'package:patient_app/data/alert_controller.dart';
import 'package:patient_app/data/alerts.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/data/device_alerts.dart';
import 'package:patient_app/data/medicine_controller.dart';
import 'package:patient_app/data/phone_calendar.dart';
import 'package:patient_app/features/settings/alerts_tile.dart';

import 'fake_server.dart';

/// Title, first time and state of each reminder.
List<(String, DateTime, DoseState)> _summary(List<Reminder> reminders) => [
  for (final r in reminders) (r.title, r.at, r.today),
];

MedicineOrder _order(
  String status, {
  bool delivery = false,
  String note = '',
}) => MedicineOrder.fromRow(
  demoOrder(status: status, delivery: delivery, note: note),
);

void _comeBack(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  group('reminders', () {
    late DateTime now;
    late FakeServer server;
    late MedicineController medicines;

    /// Metformin at 08:00 and 20:00, Amlodipine at 13:00, all taken so far.
    Future<void> at(int hour, int minute) async {
      now = DateTime(2026, 9, 15, hour, minute);
      server = FakeServer(clock: () => now);
      medicines = accountFor(server).medicines;
      await medicines.load();
    }

    Dose dose(String time) =>
        medicines.today.singleWhere((dose) => dose.time == time);

    const metformin = 'Time for Metformin 500 mg';
    const amlodipine = 'Time for Amlodipine 5 mg';

    test('one for each time of each medicine', () async {
      await at(7, 18);
      final reminders = remindersFor(medicines);
      expect(_summary(reminders), [
        (metformin, DateTime(2026, 9, 15, 8), DoseState.ahead),
        (metformin, DateTime(2026, 9, 15, 20), DoseState.ahead),
        (amlodipine, DateTime(2026, 9, 15, 13), DoseState.ahead),
      ]);
      expect(reminders.first.body, '1 tablet, with food');
      expect({for (final r in reminders) r.id}, hasLength(3));
    });

    test('a dose taken early is not asked for again that day', () async {
      await at(7, 18);
      await medicines.log(dose('08:00'), skipped: false);
      expect(
        _summary(remindersFor(medicines)),
        contains((metformin, DateTime(2026, 9, 16, 8), DoseState.logged)),
      );
      await medicines.clear(dose('08:00'));
      expect(
        _summary(remindersFor(medicines)),
        contains((metformin, DateTime(2026, 9, 15, 8), DoseState.ahead)),
      );
    });

    test('a dose is due for an hour, the longest Android may wait', () async {
      await at(7, 18);
      now = DateTime(2026, 9, 15, 8);
      medicines.tick();
      expect(
        _summary(remindersFor(medicines)),
        contains((metformin, DateTime(2026, 9, 16, 8), DoseState.due)),
      );

      // Android would have shown it by now, so tomorrow's can be planned.
      now = DateTime(2026, 9, 15, 9);
      medicines.tick();
      expect(
        _summary(remindersFor(medicines)),
        contains((metformin, DateTime(2026, 9, 16, 8), DoseState.ahead)),
      );
    });

    test('a new medicine starts at its next time', () async {
      await at(10, 0);
      await medicines.add(
        name: 'Zinc',
        strength: '',
        dosage: '',
        times: ['09:00', '11:00'],
      );
      final zinc = remindersFor(medicines)
          .where((r) => r.title.contains('Zinc'));
      expect(_summary(zinc.toList()), [
        ('Time for Zinc', DateTime(2026, 9, 16, 9), DoseState.ahead),
        ('Time for Zinc', DateTime(2026, 9, 15, 11), DoseState.ahead),
      ]);
      expect(zinc.first.body, 'Tap to log this dose.');
    });

    test('none for a medicine that was stopped', () async {
      await at(7, 18);
      await medicines.stop(medicines.byId('metformin')!);
      expect(_summary(remindersFor(medicines)), [
        (amlodipine, DateTime(2026, 9, 15, 13), DoseState.ahead),
      ]);
    });
  });

  group('news about orders', () {
    test('says what to do next', () {
      expect(orderNews(_order('confirmed', note: 'UGX 20,000.')), (
        title: 'Order confirmed',
        body:
            '${_order('ready').pharmacy.name} will prepare your medicines. '
            'UGX 20,000.',
      ));
      expect(orderNews(_order('ready'))!.body, startsWith('Collect them at '));
      expect(
        orderNews(_order('ready', delivery: true))!.body,
        endsWith('will bring them to you.'),
      );
      expect(orderNews(_order('declined'))!.title, 'Order declined');
    });

    test('nothing about what the user did or already has', () {
      for (final status in ['requested', 'cancelled', 'completed']) {
        expect(orderNews(_order(status)), isNull, reason: status);
      }
    });

    test('each answer is told once', () async {
      final settings = await settingsWith();
      final alerts = FakeAlerts();
      Future<void> seen(String status) =>
          announceOrders(alerts, settings, [_order(status)]);

      await seen('requested');
      expect(alerts.shown, isEmpty);
      await seen('confirmed');
      await seen('confirmed');
      expect(alerts.shown.single.title, 'Order confirmed');
      await seen('ready');
      expect(alerts.shown.last.title, 'Your medicines are ready');
      expect(alerts.shown, hasLength(2));
    });

    test('an order seen for the first time is not news', () async {
      final alerts = FakeAlerts();
      await announceOrders(alerts, await settingsWith(), [_order('declined')]);
      expect(alerts.shown, isEmpty);
    });
  });

  group('checking orders in the background', () {
    late FakeServer server;
    late FakeAlerts alerts;
    late AppSettings settings;

    Future<void> check({bool signedIn = true}) async {
      final store = InMemorySessionStore();
      if (signedIn) await store.write(session);
      await checkServer(
        backendFor(server, alerts: alerts, store: store),
        settings,
      );
    }

    setUp(() async {
      server = FakeServer()
        ..appointments.clear()
        ..orders.add(demoOrder());
      alerts = FakeAlerts()..watching = true;
      settings = await settingsWith();
      await check();
    });

    test('tells the user, and stops once no order is open', () async {
      server.orders.first['status'] = 'ready';
      await check();
      expect(alerts.shown.single.title, 'Your medicines are ready');
      expect(alerts.watching, isTrue);

      server.orders.first['status'] = 'completed';
      await check();
      expect(alerts.shown, hasLength(1));
      expect(alerts.watching, isFalse);
    });

    test('tries again later when the server cannot be reached', () async {
      server.intercept = (_) => throw http.ClientException('offline');
      await check();
      expect(alerts.watching, isTrue);
      server
        ..intercept = null
        ..orders.first['status'] = 'confirmed';
      await check();
      expect(alerts.shown.single.title, 'Order confirmed');
    });

    test('asks nothing when nobody is signed in', () async {
      final before = server.requests.length;
      await check(signedIn: false);
      expect(server.requests, hasLength(before));
      expect(alerts.watching, isFalse);
    });
  });

  group('visits', () {
    // The one the server starts with is on the 16th at 09:00.
    final now = morning();
    final moved = DateTime(2026, 9, 17, 14);
    late FakeServer server;

    setUp(() => server = FakeServer());

    List<Appointment> visits() =>
        server.appointments.map(Appointment.fromRow).toList();

    group('news', () {
      late AppSettings settings;
      late FakeAlerts alerts;

      setUp(() async {
        settings = await settingsWith();
        alerts = FakeAlerts();
        server.appointments.single['status'] = 'requested';
      });

      Future<void> seen({DateTime? at}) => announceVisits(
        alerts,
        settings,
        visits(),
        asked: at ?? now,
        now: at ?? now,
      );

      test('each thing the clinic does is told once', () async {
        await seen();
        expect(alerts.shown, isEmpty);

        server.clinicConfirms();
        await seen();
        await seen();
        expect(alerts.shown.single, (
          title: 'Appointment confirmed',
          body:
              'The clinic confirmed your visit with Dr. Amara Osei on '
              'Wed 16 Sep at 9:00\u202fAM.',
        ));

        server.clinicMoves(moved, note: 'The doctor is away.');
        await seen();
        await seen();
        expect(alerts.shown, hasLength(2));
        expect(alerts.shown.last, (
          title: 'Appointment moved',
          body:
              'The clinic moved your visit with Dr. Amara Osei to '
              'Thu 17 Sep at 2:00\u202fPM. Tap to read its note.',
        ));

        server.clinicCancels();
        await seen();
        await seen();
        expect(alerts.shown, hasLength(3));
        expect(alerts.shown.last, (
          title: 'Appointment cancelled',
          body:
              'The clinic cancelled your visit with Dr. Amara Osei on '
              'Thu 17 Sep at 2:00\u202fPM.',
        ));
      });

      test(
        'a request that was moved at once is moved, not confirmed',
        () async {
          await seen();
          server.clinicMoves(moved);
          await seen();
          expect(alerts.shown.single.title, 'Appointment moved');
        },
      );

      test(
        'nothing the first time, by the patient, or once it is over',
        () async {
          server.clinicCancels();
          await seen();
          expect(alerts.shown, isEmpty);

          server.appointments.single.addAll({
            'status': 'confirmed',
            'cancelled_by': '',
          });
          await seen();
          server.appointments.single.addAll({
            'status': 'cancelled',
            'cancelled_by': 'patient',
          });
          await seen();
          expect(alerts.shown, isEmpty);

          server.appointments.single['status'] = 'confirmed';
          await seen();
          server.clinicCancels();
          await seen(at: DateTime(2026, 9, 16, 12));
          expect(alerts.shown, isEmpty);
        },
      );

      test('a lock screen shows the doctor and the time only', () async {
        const secrets = {
          'reason': 'Chest pain',
          'specialty_name': 'Cardiology',
          'service_name': 'Heart ultrasound',
          'clinic': 'Heart Centre',
          'address': '5 Acacia Ave',
        };
        server.appointments.single.addAll(secrets);
        await seen();
        server.clinicConfirms();
        await seen();
        server.clinicMoves(moved, note: 'Bring your ECG.');
        await seen();
        server.clinicCancels(note: 'Bring your ECG.');
        await seen();
        server.clinicConfirms();
        final texts = [
          for (final news in alerts.shown) '${news.title} ${news.body}',
          for (final r in visitRemindersFor(visits(), now, use24Hour: true))
            '${r.title} ${r.body}',
        ];
        expect(texts, hasLength(5));
        for (final secret in [...secrets.values, 'ECG']) {
          expect(texts.join(), isNot(contains(secret)));
        }
      });

      test('has the time in the style of the phone or the settings', () async {
        Future<String> confirmed() async {
          server.appointments.single['status'] = 'requested';
          await seen();
          server.clinicConfirms();
          await seen();
          return alerts.shown.last.body;
        }

        expect(await confirmed(), contains('9:00\u202fAM'));
        settings.deviceUses24Hour = true;
        expect(await confirmed(), contains('09:00.'));
        settings.clockStyle = ClockStyle.twelveHour;
        expect(await confirmed(), contains('9:00\u202fAM'));
      });
    });

    group('reminders', () {
      List<(String, DateTime)> at(DateTime now) => [
        for (final r in visitRemindersFor(visits(), now, use24Hour: true))
          (r.title, r.at.toLocal()),
      ];
      final day = ('Appointment tomorrow', DateTime(2026, 9, 15, 9));
      final hour = ('Appointment soon', DateTime(2026, 9, 16, 8));

      test('a day and an hour before a confirmed visit', () {
        expect(at(now), [day, hour]);
        expect(
          visitRemindersFor(visits(), now, use24Hour: true).first.body,
          'Dr. Amara Osei, Wed 16 Sep at 09:00',
        );
        for (final status in ['requested', 'cancelled', 'completed']) {
          server.appointments.single['status'] = status;
          expect(at(now), isEmpty, reason: status);
        }
      });

      test(
        'one that is due stays for an hour, the longest Android may wait',
        () {
          expect(at(DateTime(2026, 9, 15, 9)), [day, hour]);
          expect(at(DateTime(2026, 9, 15, 9, 59)), [day, hour]);
          expect(at(DateTime(2026, 9, 15, 10)), [hour]);
          expect(at(DateTime(2026, 9, 16, 9, 31)), isEmpty);
        },
      );

      test('others when the visit moves', () {
        final before = visitRemindersFor(visits(), now, use24Hour: true);
        server.clinicMoves(moved);
        final after = visitRemindersFor(visits(), now, use24Hour: true);
        expect({
          for (final r in [...before, ...after]) r.id,
        }, hasLength(4));
        expect(after.first.at.toLocal(), DateTime(2026, 9, 16, 14));
      });
    });

    group('checked in the background', () {
      late FakeAlerts alerts;
      late AppSettings settings;

      Future<void> check() async {
        final store = InMemorySessionStore();
        await store.write(session);
        await checkServer(
          backendFor(server, alerts: alerts, store: store),
          settings,
          now: now,
        );
      }

      setUp(() async {
        alerts = FakeAlerts()..watching = true;
        settings = await settingsWith({'docme.calendar_on': false});
        server.appointments.single['status'] = 'requested';
        await check();
      });

      test('tells and plans, without the calendar, until it is over', () async {
        expect(alerts.watching, isTrue);
        expect(alerts.plannedVisits.last, isEmpty);

        server.clinicConfirms();
        await check();
        await check();
        expect(alerts.shown.single.title, 'Appointment confirmed');
        expect(alerts.plannedVisits.last, hasLength(2));

        server.clinicMoves(moved);
        await check();
        expect(alerts.shown.last.title, 'Appointment moved');
        expect(
          alerts.plannedVisits.last.last.at.toLocal(),
          DateTime(2026, 9, 17, 13),
        );

        server.clinicCancels();
        await check();
        await check();
        expect(alerts.shown, hasLength(3));
        expect(alerts.plannedVisits.last, isEmpty);
        expect(alerts.watching, isFalse);
        // The medicines are not known here, so their reminders are left alone.
        expect(alerts.planned, isEmpty);
      });

      test('changes nothing when the server cannot be reached', () async {
        server.clinicConfirms();
        await check();
        final planned = alerts.plannedVisits.length;
        server
          ..clinicCancels()
          ..intercept = (_) => throw http.ClientException('offline');
        await check();
        expect(alerts.plannedVisits, hasLength(planned));
        expect(alerts.watching, isTrue);
        server.intercept = null;
        await check();
        expect(alerts.shown.last.title, 'Appointment cancelled');
      });

      testWidgets('is not told again by the app', (tester) async {
        server.clinicConfirms();
        await check();
        await pumpScreen(
          tester,
          shellFor(server, alerts: alerts),
          settings: settings,
        );
        expect(alerts.shown, hasLength(1));
        server.clinicMoves(moved);
        _comeBack(tester);
        await tester.pumpAndSettle();
        await check();
        expect(alerts.shown, hasLength(2));
      });
    });
  });

  testWidgets('signing out forgets the visits', (tester) async {
    final settings = await settingsWith({'docme.calendar_on': false});
    // This app has the real clock.
    final server = FakeServer(clock: DateTime.now)
      ..clinicMoves(DateTime.now().add(const Duration(days: 3)));
    final alerts = FakeAlerts();
    final backend = backendFor(
      server,
      alerts: alerts,
      store: InMemorySessionStore()..write(session),
    );
    await backend.auth.restore();
    await tester.pumpWidget(PatientApp(settings: settings, backend: backend));
    await tester.pumpAndSettle();
    expect((await settings.readVisits()).visits, hasLength(1));

    await backend.auth.signOut();
    await tester.pumpAndSettle();
    expect(alerts.cleared, 1);
    expect(alerts.plannedVisits, hasLength(1));
    final known = await settings.readVisits();
    expect(known.visits, isEmpty);
    expect(known.asked, isNull);
  });

  group('in the app', () {
    testWidgets('plans reminders again only when something changed', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      await pumpScreen(tester, shellFor(FakeServer(), alerts: alerts));
      expect(alerts.planned.single, hasLength(3));
      expect(alerts.plannedVisits.single, hasLength(2));
      // The clinic may still move or cancel the visit.
      expect(alerts.watching, isTrue);

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(alerts.planned, hasLength(1));
      expect(alerts.plannedVisits, hasLength(1));

      await tester.tap(find.text('Taken').first);
      await tester.pumpAndSettle();
      expect(alerts.planned, hasLength(2));
      expect(
        alerts.planned.last.map((r) => r.today),
        contains(DoseState.logged),
      );

      // The time zone may be another one now.
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(alerts.planned, hasLength(3));
      expect(alerts.plannedVisits, hasLength(2));
      expect(alerts.plannedVisits.last, alerts.plannedVisits.first);
    });

    testWidgets('keeps the reminders when the server cannot be reached', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('offline');
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      expect(alerts.planned, isEmpty);
      expect(alerts.plannedVisits, isEmpty);
      expect(alerts.watching, isNull);
      expect(alerts.asked, isEmpty);
    });

    testWidgets('an open order is followed while the app is open', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      final server = FakeServer()..orders.add(demoOrder());
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      expect(alerts.watching, isTrue);
      expect(alerts.shown, isEmpty);

      server.orders.first['status'] = 'ready';
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(alerts.shown.single.title, 'Your medicines are ready');
      expect(find.text('Ready'), findsOneWidget);
    });

    testWidgets('tapping a notification opens what it is about', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      final server = FakeServer()..orders.add(demoOrder());
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      alerts.open!(AlertTopic.dose);
      await tester.pumpAndSettle();
      expect(find.text('Today’s doses'), findsOneWidget);
      alerts.open!(AlertTopic.order);
      await tester.pumpAndSettle();
      expect(find.text('Medicine orders'), findsOneWidget);
      alerts.open!(AlertTopic.visit);
      await tester.pumpAndSettle();
      expect(find.text('Appointments'), findsOneWidget);
      expect(find.text('Cancel appointment'), findsOneWidget);
    });

    testWidgets('a tap that starts the app waits for the list', (tester) async {
      final alerts = FakeAlerts();
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('offline');
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      alerts.open!(AlertTopic.visit);
      await tester.pumpAndSettle();
      // Not that there are none.
      expect(find.text('No upcoming appointments'), findsNothing);
      server.intercept = null;
      await tester.tap(find.text('Try again').last);
      await tester.pumpAndSettle();
      expect(find.text('Cancel appointment'), findsOneWidget);
    });

    testWidgets('a visit is followed while the app is open', (tester) async {
      final alerts = FakeAlerts();
      final server = FakeServer();
      server.appointments.single['status'] = 'requested';
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      expect(alerts.watching, isTrue);
      expect(alerts.plannedVisits.single, isEmpty);

      Future<void> halfAMinute() async {
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
      }

      server.clinicConfirms();
      await halfAMinute();
      await halfAMinute();
      expect(alerts.shown.single.title, 'Appointment confirmed');
      expect(alerts.plannedVisits.last, hasLength(2));

      server.clinicCancels();
      await halfAMinute();
      await halfAMinute();
      expect(alerts.shown.last.title, 'Appointment cancelled');
      expect(alerts.shown, hasLength(2));
      expect(alerts.plannedVisits.last, isEmpty);
      expect(alerts.watching, isFalse);
    });

    testWidgets('says nothing about what the user did', (tester) async {
      resize(tester, const Size(390, 1900));
      final alerts = FakeAlerts();
      await pumpScreen(tester, shellFor(FakeServer(), alerts: alerts));
      await tester.tap(find.text('Confirmed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel it'));
      await tester.pumpAndSettle();
      expect(alerts.shown, isEmpty);
      expect(alerts.plannedVisits.last, isEmpty);
      expect(alerts.watching, isFalse);
    });

    testWidgets('does not follow a visit when it cannot tell', (tester) async {
      final alerts = FakeAlerts(
        granted: AlertAccess.off,
        onRequest: AlertAccess.off,
      );
      await pumpScreen(tester, shellFor(FakeServer(), alerts: alerts));
      expect(alerts.asked, ['allow']);
      expect(alerts.watching, isFalse);

      alerts.granted = AlertAccess.on;
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(alerts.watching, isTrue);
    });

    testWidgets('an older list does not undo what the background check did', (
      tester,
    ) async {
      var now = morning();
      final server = FakeServer(clock: () => now);
      final alerts = FakeAlerts();
      final calendar = FakeCalendar(granted: CalendarAccess.on);
      final settings = await settingsWith({'docme.calendar_on': true});
      final backend = backendFor(
        server,
        alerts: alerts,
        calendar: calendar,
        store: InMemorySessionStore()..write(session),
      );
      await pumpScreen(
        tester,
        HomeShell(backend: backend, session: session, clock: server.clock),
        settings: settings,
      );

      now = now.add(const Duration(minutes: 15));
      server.clinicMoves(DateTime(2026, 9, 17, 14));
      await checkServer(backend, settings, now: now);
      expect(alerts.shown.single.title, 'Appointment moved');
      final planned = alerts.plannedVisits.length;
      final reminders = alerts.plannedVisits.last;

      // Opened again without a connection, with the list from before.
      server.intercept = (_) => throw http.ClientException('offline');
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(alerts.plannedVisits, hasLength(planned));
      expect(
        calendar.entries!.values.single.start.toLocal(),
        DateTime(2026, 9, 17, 14),
      );

      server.intercept = null;
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(alerts.plannedVisits.last, reminders);
      expect(alerts.shown, hasLength(1));
      expect(calendar.entries, hasLength(1));
    });

    testWidgets('asks for permission once', (tester) async {
      final settings = await settingsWith();
      final alerts = FakeAlerts(
        granted: AlertAccess.off,
        onRequest: AlertAccess.off,
      );
      for (var launch = 0; launch < 2; launch++) {
        await tester.pumpWidget(const SizedBox());
        await pumpScreen(
          tester,
          shellFor(FakeServer(), alerts: alerts),
          settings: settings,
        );
      }
      expect(alerts.asked, ['allow']);
    });

    testWidgets('asks nothing while there is nothing to notify about', (
      tester,
    ) async {
      final alerts = FakeAlerts(granted: AlertAccess.off);
      final server = FakeServer()
        ..medicines.clear()
        ..doses.clear()
        ..appointments.clear();
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      expect(alerts.asked, isEmpty);
    });

    for (final (answer, asked) in [
      ('Continue', ['allow', 'on time']),
      ('Not now', ['allow']),
    ]) {
      testWidgets('offers reminders on time: $answer', (tester) async {
        final alerts = FakeAlerts(
          granted: AlertAccess.off,
          onRequest: AlertAccess.late,
        );
        await pumpScreen(tester, shellFor(FakeServer(), alerts: alerts));
        expect(find.text('Get reminders on time?'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        expect(alerts.asked, asked);
      });
    }
  });

  group('the setting', () {
    Future<FakeAlerts> pumpTile(WidgetTester tester, FakeAlerts alerts) async {
      await pumpScreen(tester, AlertsTile(alerts: alerts));
      return alerts;
    }

    Future<void> tap(WidgetTester tester) async {
      await tester.tap(find.text('Doses, visits and pharmacy orders'));
      await tester.pumpAndSettle();
    }

    testWidgets('turns them on', (tester) async {
      final alerts = await pumpTile(
        tester,
        FakeAlerts(granted: AlertAccess.off),
      );
      expect(find.text('Off. Tap to turn on'), findsOneWidget);
      await tap(tester);
      expect(find.text('On'), findsOneWidget);
      expect(alerts.asked, ['allow']);
    });

    testWidgets('opens the system settings when the phone no longer asks', (
      tester,
    ) async {
      final alerts = await pumpTile(
        tester,
        FakeAlerts(granted: AlertAccess.off, onRequest: AlertAccess.off),
      );
      await tap(tester);
      expect(alerts.asked, ['allow', 'settings']);
      // Allowed there.
      alerts.granted = AlertAccess.on;
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('On'), findsOneWidget);
    });

    testWidgets('fixes late reminders', (tester) async {
      final alerts = await pumpTile(
        tester,
        FakeAlerts(granted: AlertAccess.late),
      );
      expect(find.textContaining('up to an hour late'), findsOneWidget);
      await tap(tester);
      expect(alerts.asked, ['on time']);
      expect(find.text('On'), findsOneWidget);
    });
  });

  group('on an Android phone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    const timezone = MethodChannel('flutter_timezone');

    late List<(String, Object?)> calls;
    late List<int> pending;

    /// Those of [pending] that are about a visit.
    late Set<int> visits;

    /// What the app was started with a tap on.
    late String? launchedBy;
    late bool exact;
    late DeviceAlerts alerts;

    setUp(() {
      calls = [];
      pending = [];
      visits = {};
      launchedBy = null;
      exact = true;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      alerts = DeviceAlerts();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final arguments = call.arguments;
        switch (call.method) {
          case 'initialize':
            return true;
          case 'canScheduleExactNotifications':
            return exact;
          case 'pendingNotificationRequests':
            return [
              for (final id in pending)
                {
                  'id': id,
                  'title': '',
                  'body': '',
                  'payload': visits.contains(id) ? 'visit' : '',
                },
            ];
          case 'getNotificationAppLaunchDetails':
            return {
              'notificationLaunchedApp': launchedBy != null,
              if (launchedBy != null)
                'notificationResponse': {
                  'notificationId': 1,
                  'notificationResponseType': 0,
                  'payload': launchedBy,
                },
            };
        }
        calls.add((
          call.method,
          arguments is Map ? arguments['id'] : arguments,
        ));
        if (call.method == 'zonedSchedule') {
          final details = (arguments as Map)['platformSpecifics'] as Map;
          calls.add((
            arguments['scheduledDateTime'] as String,
            (arguments['timeZoneName'], details['scheduleMode']),
          ));
          // Only a medicine is every day.
          expect(
            arguments['matchDateTimeComponents'],
            arguments['payload'] == 'visit' ? isNull : isNotNull,
          );
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        timezone,
        (_) async => 'Africa/Casablanca',
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(timezone, null);
      });
    });

    Reminder reminder(int id, DoseState today) => (
      id: id,
      title: 'Time for Zinc',
      body: '',
      at: DateTime(2030, 3, 2, 8),
      today: today,
    );

    const planned = [
      ('zonedSchedule', 1),
      ('2030-03-02T08:00:00', ('Africa/Casablanca', 'exactAllowWhileIdle')),
    ];

    test('plans at the local time, and cancels what is gone', () async {
      pending = [1, 7];
      await alerts.remind([reminder(1, DoseState.ahead)]);
      expect(calls, [('cancel', 7), ...planned]);
    });

    test('takes a reminder off the screen once the dose is logged', () async {
      pending = [1];
      await alerts.remind([reminder(1, DoseState.logged)]);
      expect(calls, [('cancel', 1), ...planned]);
    });

    test('leaves a dose that is due alone', () async {
      pending = [1];
      await alerts.remind([reminder(1, DoseState.due)]);
      expect(calls, isEmpty);

      pending = [];
      await alerts.remind([reminder(1, DoseState.due)]);
      expect(calls, planned);
    });

    test(
      'plans the reminders of a visit and leaves those of medicines',
      () async {
        pending = [1, 7, 8];
        visits = {7, 8};
        final past = DateTime.now().subtract(const Duration(minutes: 5));
        await alerts.remindVisits([
          (id: 5, title: '', body: '', at: DateTime.utc(2030, 7, 2, 7)),
          // Its time has come, so Android may be about to show it.
          (id: 8, title: '', body: '', at: past),
          (id: 9, title: '', body: '', at: past),
        ]);
        expect(calls, [
          ('cancel', 7),
          ('zonedSchedule', 5),
          // In UTC: the zones known to the app and to the phone can differ.
          ('2030-07-02T07:00:00', ('Etc/UTC', 'exactAllowWhileIdle')),
        ]);
      },
    );

    test('planning medicines leaves the visits alone', () async {
      pending = [1, 7, 8];
      visits = {8};
      await alerts.remind([reminder(1, DoseState.due)]);
      expect(calls, [('cancel', 7)]);
    });

    test('a tap that started the app is reported once', () async {
      launchedBy = 'visit';
      final opened = <AlertTopic>[];
      alerts.onOpen = opened.add;
      await pumpEventQueue();
      alerts.onOpen = null;
      alerts.onOpen = opened.add;
      await pumpEventQueue();
      expect(opened, [AlertTopic.visit]);
    });

    test('a normal start opens nothing', () async {
      final opened = <AlertTopic>[];
      alerts.onOpen = opened.add;
      await pumpEventQueue();
      expect(opened, isEmpty);
    });

    test('still plans when reminders cannot be exact', () async {
      exact = false;
      await alerts.remind([reminder(1, DoseState.ahead)]);
      expect(calls.last.$2, ('Africa/Casablanca', 'inexactAllowWhileIdle'));
    });
  });
}
