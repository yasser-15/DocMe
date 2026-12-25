import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/data/alert_controller.dart';
import 'package:patient_app/data/alerts.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/data/device_alerts.dart';
import 'package:patient_app/data/medicine_controller.dart';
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
      server = FakeServer()..orders.add(demoOrder());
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

  group('in the app', () {
    testWidgets('plans reminders again only when something changed', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      await pumpScreen(tester, shellFor(FakeServer(), alerts: alerts));
      expect(alerts.planned.single, hasLength(3));
      expect(alerts.watching, isFalse);

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(alerts.planned, hasLength(1));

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
    });

    testWidgets('keeps the reminders when the server cannot be reached', (
      tester,
    ) async {
      final alerts = FakeAlerts();
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('offline');
      await pumpScreen(tester, shellFor(server, alerts: alerts));
      expect(alerts.planned, isEmpty);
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
        ..doses.clear();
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
      await tester.tap(find.text('Doses and pharmacy orders'));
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
    late bool exact;
    late DeviceAlerts alerts;

    setUp(() {
      calls = [];
      pending = [];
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
                {'id': id, 'title': '', 'body': '', 'payload': ''},
            ];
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
          expect(arguments['matchDateTimeComponents'], isNotNull);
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

    test('still plans when reminders cannot be exact', () async {
      exact = false;
      await alerts.remind([reminder(1, DoseState.ahead)]);
      expect(calls.last.$2, ('Africa/Casablanca', 'inexactAllowWhileIdle'));
    });
  });
}
