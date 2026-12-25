import 'package:device_calendar_plus_android/device_calendar_plus_android.dart'; // ignore: depend_on_referenced_packages
import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/data/alerts.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/data/device_alerts.dart';
import 'package:patient_app/data/device_calendar.dart';
import 'package:patient_app/data/phone_calendar.dart';
import 'package:patient_app/features/provider/provider_page.dart';
import 'package:patient_app/features/settings/calendar_tile.dart';

import 'fake_server.dart';

const _on = {'docme.calendar_on': true};
const _question = 'Add visits to your calendar?';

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
  // The visit the server starts with is tomorrow, the 16th, at 09:00.
  final now = morning();

  /// The visit the server starts with, changed by [changes].
  Appointment visit([Map<String, Object?> changes = const {}]) =>
      Appointment.fromRow({...FakeServer().appointments.single, ...changes});

  group('an entry', () {
    test('has the doctor, the place and the time', () {
      final entry = calendarEntry(visit(), now);
      expect(entry.title, 'Appointment with Dr. Amara Osei');
      expect(entry.place, visit().clinic);
      expect(entry.start.toLocal(), DateTime(2026, 9, 16, 9));
      expect(entry.end, visit().endsAt);
    });

    test('says nothing about the problem or the specialty', () {
      for (final mode in VisitMode.values) {
        final booked = visit({
          'reason': 'Chest pain',
          'visit_mode': mode.toDb,
          'address': '5 Acacia Ave',
        });
        final entry = calendarEntry(booked, now);
        expect(entry.place, switch (mode) {
          VisitMode.inPerson => booked.clinic,
          VisitMode.video => 'Video call',
          VisitMode.homeVisit => '5 Acacia Ave',
        });
        for (final secret in [
          'Chest pain',
          booked.specialtyName!,
          booked.serviceName!,
        ]) {
          expect('${entry.title} ${entry.place}', isNot(contains(secret)));
        }
      }
    });

    test('reminds a day and an hour before, when that is still to come', () {
      List<Duration> at(DateTime now) => calendarEntry(visit(), now).reminders;
      const day = Duration(days: 1);
      const hour = Duration(hours: 1);
      expect(at(DateTime(2026, 9, 15, 8)), [day, hour]);
      expect(at(DateTime(2026, 9, 15, 10)), [hour]);
      expect(at(DateTime(2026, 9, 16, 8, 30)), isEmpty);
    });
  });

  group('keeping up', () {
    late FakeCalendar calendar;
    late AppSettings settings;

    setUp(() async {
      calendar = FakeCalendar(granted: CalendarAccess.on);
      settings = await settingsWith(_on);
    });

    Future<void> sync(List<Appointment> visits, {DateTime? at}) =>
        syncCalendar(calendar, settings, visits, at ?? now);

    test('adds a visit once, when the clinic has confirmed it', () async {
      await sync([
        visit({'status': 'requested'}),
      ]);
      expect(calendar.entries, isNull);
      await sync([visit()]);
      await sync([visit()]);
      expect(calendar.entries!.values.single.title, contains('Osei'));
    });

    test('removes a cancelled visit and keeps the others', () async {
      await sync([
        visit(),
        visit({'id': 'b'}),
      ]);
      expect(calendar.entries, hasLength(2));
      await sync([
        visit({'id': 'b'}),
      ]);
      expect(calendar.entries!.keys, ['e2']);
    });

    test('leaves a visit that took place', () async {
      await sync([visit()]);
      await sync([], at: DateTime(2026, 9, 16, 12));
      expect(calendar.entries, hasLength(1));
      expect(await settings.readCalendarEntries(), isEmpty);
    });

    test('does not bring back what the user deleted', () async {
      await sync([visit()]);
      calendar.entries!.clear();
      await sync([visit()]);
      expect(calendar.entries, isEmpty);
      await sync([]);
      expect(await settings.readCalendarEntries(), isEmpty);
    });

    test('adds nothing when it is off or not allowed', () async {
      for (final on in [null, false]) {
        settings.calendarOn = on;
        await sync([visit()]);
      }
      settings.calendarOn = true;
      calendar.granted = CalendarAccess.off;
      await sync([visit()]);
      expect(calendar.entries, isNull);
      // Allowed later.
      calendar.granted = CalendarAccess.on;
      await sync([visit()]);
      expect(calendar.entries, hasLength(1));
    });

    test('starts again after it was turned off', () async {
      await sync([visit()]);
      await leaveCalendar(calendar, settings, on: false);
      expect(calendar.entries, isNull);
      settings.calendarOn = true;
      await sync([visit()]);
      expect(calendar.entries, hasLength(1));
    });
  });

  group('checking in the background', () {
    late FakeServer server;
    late FakeAlerts alerts;
    late FakeCalendar calendar;

    setUp(() {
      server = FakeServer();
      alerts = FakeAlerts()..watching = true;
      calendar = FakeCalendar(granted: CalendarAccess.on);
    });

    Future<void> check(AppSettings settings) async {
      final store = InMemorySessionStore();
      await store.write(session);
      await checkServer(
        backendFor(server, alerts: alerts, calendar: calendar, store: store),
        settings,
        now: now,
      );
    }

    test('follows a visit from request to cancellation', () async {
      final settings = await settingsWith(_on);
      server.appointments.single['status'] = 'requested';
      await check(settings);
      expect(calendar.entries, isNull);
      expect(alerts.watching, isTrue);

      server.appointments.single['status'] = 'confirmed';
      await check(settings);
      expect(calendar.entries, hasLength(1));
      expect(alerts.watching, isTrue);

      server.appointments.clear();
      await check(settings);
      expect(calendar.entries, isEmpty);
      expect(alerts.watching, isFalse);
    });

    test('removes nothing when the server cannot be reached', () async {
      final settings = await settingsWith(_on);
      await check(settings);
      server.intercept = (_) => throw http.ClientException('offline');
      await check(settings);
      expect(calendar.entries, hasLength(1));
      expect(alerts.watching, isTrue);
    });

    test('does not ask about visits while the calendar is off', () async {
      await check(await settingsWith({'docme.calendar_on': false}));
      expect(
        server.requests.map((r) => r.url.path),
        isNot(contains('/api/appointments/')),
      );
      expect(alerts.watching, isFalse);
    });
  });

  group('in the app', () {
    testWidgets('asks once, then adds the visit', (tester) async {
      final settings = await settingsWith();
      final calendar = FakeCalendar();
      final alerts = FakeAlerts();
      final shell = shellFor(FakeServer(), alerts: alerts, calendar: calendar);
      await pumpScreen(tester, shell, settings: settings);
      expect(find.text(_question), findsOneWidget);
      expect(calendar.asked, isEmpty);
      expect(alerts.watching, isFalse);

      await tester.tap(find.text('Add them'));
      await tester.pumpAndSettle();
      expect(calendar.asked, ['allow']);
      expect(calendar.entries, hasLength(1));
      // The clinic may still cancel it.
      expect(alerts.watching, isTrue);

      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.text(_question), findsNothing);
      expect(calendar.entries, hasLength(1));
    });

    testWidgets('takes no for an answer', (tester) async {
      final settings = await settingsWith();
      final calendar = FakeCalendar();
      for (var launch = 0; launch < 2; launch++) {
        await tester.pumpWidget(const SizedBox());
        await pumpScreen(
          tester,
          shellFor(FakeServer(), calendar: calendar),
          settings: settings,
        );
        expect(
          find.text(_question),
          launch == 0 ? findsOneWidget : findsNothing,
        );
        if (launch > 0) continue;
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
      }
      expect(calendar.asked, isEmpty);
      expect(calendar.entries, isNull);
    });

    testWidgets('asks nothing without a visit', (tester) async {
      await pumpScreen(
        tester,
        shellFor(FakeServer()..appointments.clear(), calendar: FakeCalendar()),
      );
      expect(find.text(_question), findsNothing);
    });

    testWidgets('waits for the question about notifications', (tester) async {
      final alerts = FakeAlerts(
        granted: AlertAccess.off,
        onRequest: AlertAccess.late,
      );
      await pumpScreen(
        tester,
        shellFor(FakeServer(), alerts: alerts, calendar: FakeCalendar()),
      );
      expect(find.text('Get reminders on time?'), findsOneWidget);
      expect(find.text(_question), findsNothing);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text(_question), findsOneWidget);
    });

    testWidgets('asks after a request was sent', (tester) async {
      resize(tester, const Size(390, 3000));
      final settings = await settingsWith();
      final server = FakeServer()..appointments.clear();
      final calendar = FakeCalendar();
      await pumpScreen(
        tester,
        ProviderPage(
          listing: ProviderListing.fromRow(providers.first),
          account: accountFor(server, calendar: calendar),
        ),
        settings: settings,
      );
      await tester.tap(find.text('Palpitations'));
      await tester.tap(find.text('2:00\u202fPM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(find.text(_question), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add them'));
      await tester.pumpAndSettle();
      expect(settings.calendarOn, isTrue);
      expect(calendar.asked, ['allow']);
    });
  });

  group('the setting', () {
    Future<void> tap(WidgetTester tester) async {
      await tester.tap(find.text('Confirmed visits'));
      await tester.pumpAndSettle();
    }

    testWidgets('turns it on, and off again after asking', (tester) async {
      final settings = await settingsWith();
      final calendar = FakeCalendar();
      await pumpScreen(
        tester,
        CalendarTile(calendar: calendar),
        settings: settings,
      );
      await tap(tester);
      expect(find.textContaining('On, with reminders'), findsOneWidget);
      expect(settings.calendarOn, isTrue);

      await calendar.prepare();
      await tap(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(settings.calendarOn, isTrue);
      await tap(tester);
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(find.text('Off. Tap to turn on'), findsOneWidget);
      expect(settings.calendarOn, isFalse);
      expect(calendar.entries, isNull);
    });

    testWidgets('opens the system settings when the phone no longer asks', (
      tester,
    ) async {
      final calendar = FakeCalendar(onRequest: CalendarAccess.off);
      await pumpScreen(tester, CalendarTile(calendar: calendar));
      await tap(tester);
      expect(calendar.asked, ['allow', 'settings']);
      calendar.granted = CalendarAccess.on;
      _comeBack(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('On, with reminders'), findsOneWidget);
    });

    testWidgets('says so on a device without a calendar', (tester) async {
      final calendar = FakeCalendar(granted: CalendarAccess.unsupported);
      await pumpScreen(tester, CalendarTile(calendar: calendar));
      expect(find.text('Not available on this device'), findsOneWidget);
      await tap(tester);
      expect(calendar.asked, isEmpty);
    });
  });

  group('on an Android phone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('device_calendar_plus_android');

    late List<Map<String, Object?>> calendars;
    late List<(String, Map<Object?, Object?>)> calls;
    late String access;
    late DevicePhoneCalendar calendar;

    Map<String, Object?> row(String id, String name, String account) => {
      'id': id,
      'name': name,
      'accountName': account,
      'accountType': 'LOCAL',
    };

    setUp(() async {
      await settingsWith();
      calendars = [row('1', 'DocMe', 'me@example.com')];
      calls = [];
      access = 'granted';
      DeviceCalendarPlusAndroid.registerWith();
      calendar = DevicePhoneCalendar();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final arguments = call.arguments as Map? ?? {};
        switch (call.method) {
          case 'hasPermissions':
            return access;
          case 'listCalendars':
            return calendars;
        }
        calls.add((call.method, arguments));
        switch (call.method) {
          case 'createCalendar':
            final id = '${10 + calls.length}';
            calendars.add(row(id, arguments['name'], arguments['accountName']));
            return id;
          case 'deleteCalendar':
            calendars.removeWhere((c) => c['id'] == arguments['calendarId']);
          case 'createEvent':
            return '77';
          case 'deleteEvent':
            throw PlatformException(code: 'NOT_FOUND');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Iterable<Object?> ids() => calendars.map((c) => c['id']);

    test('adds to a calendar of its own', () async {
      expect(await calendar.prepare(), isTrue);
      expect(await calendar.prepare(), isFalse);
      expect(await calendar.add(calendarEntry(visit(), now)), '77');
      final (_, event) = calls.last;
      expect(event['calendarId'], ids().last);
      expect(event['title'], 'Appointment with Dr. Amara Osei');
      expect(
        event['startDate'],
        DateTime(2026, 9, 16, 9).millisecondsSinceEpoch,
      );
      expect(
        event['reminders'],
        calendarEntry(visit(), now).reminders.map((r) => r.inMinutes),
      );
      expect(event['description'], isNull);
    });

    test('never adds to another calendar', () async {
      await expectLater(
        calendar.add(calendarEntry(visit(), now)),
        throwsA(anything),
      );
      expect(calls, isEmpty);
    });

    test('replaces the one an earlier install left', () async {
      calendars.add(row('2', 'DocMe', 'DocMe'));
      expect(await calendar.prepare(), isTrue);
      expect(ids(), hasLength(2));
      // The user's own calendar, whatever its name.
      expect(ids(), contains('1'));
      expect(ids(), isNot(contains('2')));
    });

    test('an entry the user deleted is fine', () async {
      await calendar.remove('77');
      expect(calls.single.$1, 'deleteEvent');
    });

    test('clears its own calendar only', () async {
      await calendar.clear();
      expect(calls, isEmpty);
      await calendar.prepare();
      await calendar.clear();
      expect(ids(), ['1']);
    });

    test('without access, clears before the next one', () async {
      await calendar.prepare();
      final old = ids().last;
      access = 'denied';
      await calendar.clear();
      expect(ids(), contains(old));
      access = 'granted';
      expect(await calendar.prepare(), isTrue);
      expect(ids(), isNot(contains(old)));
    });
  });
}
