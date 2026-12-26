import 'package:device_calendar_plus/device_calendar_plus.dart';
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

  final later = {
    'starts_at': DateTime(2026, 9, 17, 14).toUtc().toIso8601String(),
    'ends_at': DateTime(2026, 9, 17, 14, 30).toUtc().toIso8601String(),
  };

  group('an entry', () {
    test('has the doctor, the place and the time', () {
      final entry = calendarEntry(visit());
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
        final entry = calendarEntry(booked);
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
      // Nor when the clinic moves it.
      await sync([visit(later)]);
      await sync([visit(later)]);
      expect(calendar.entries, isEmpty);
      await sync([]);
      expect(await settings.readCalendarEntries(), isEmpty);
    });

    test(
      'moves a visit the clinic moved, and keeps the user’s edits',
      () async {
        await sync([
          visit(),
          visit({'id': 'b'}),
        ]);
        // Typed over by the user, with a time of their own.
        final other = calendar.entries!['e2'];
        calendar.entries!['e1'] = (
          title: 'Heart check',
          place: 'Door 4',
          start: DateTime(2026, 9, 16, 8),
          end: DateTime(2026, 9, 16, 11),
        );
        await sync([
          visit(),
          visit({'id': 'b'}),
        ]);
        expect(calendar.entries!['e1']!.start, DateTime(2026, 9, 16, 8));

        await sync([
          visit(later),
          visit({'id': 'b'}),
        ]);
        final entry = calendar.entries!['e1']!;
        expect((entry.title, entry.place), ('Heart check', 'Door 4'));
        expect(entry.start.toLocal(), DateTime(2026, 9, 17, 14));
        expect(entry.end.toLocal(), DateTime(2026, 9, 17, 14, 30));
        expect(calendar.entries!['e2'], other);
        expect(calendar.entries, hasLength(2));

        // Cancelled after that.
        await sync([
          visit({'id': 'b'}),
        ]);
        expect(calendar.entries!.keys, ['e2']);
      },
    );

    test('takes the old reminders out of earlier entries once', () async {
      // As the version before left it.
      final start = visit().startsAt!.millisecondsSinceEpoch;
      final id = visit().id;
      settings = await settingsWith({
        ..._on,
        'docme.calendar_entries': ['$id $start e7'],
      });
      calendar.entries = {'e7': calendarEntry(visit())};
      calendar.granted = CalendarAccess.off;
      await sync([visit()]);
      expect(calendar.quieted, isEmpty);
      calendar.granted = CalendarAccess.on;
      await sync([visit()]);
      await sync([visit()]);
      expect(calendar.quieted, ['e7']);
      expect(calendar.entries, hasLength(1));
    });

    test('leaves the reminders the user adds to a new entry', () async {
      await sync([visit()]);
      await sync([visit()]);
      expect(calendar.quieted, isEmpty);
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

      server.clinicConfirms();
      await check(settings);
      expect(calendar.entries, hasLength(1));
      expect(alerts.watching, isTrue);

      server.clinicMoves(DateTime(2026, 9, 17, 14));
      await check(settings);
      expect(
        calendar.entries!.values.single.start.toLocal(),
        DateTime(2026, 9, 17, 14),
      );
      expect(alerts.watching, isTrue);

      server.clinicCancels();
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

    test('does not ask about visits while the calendar and notifications are '
        'off', () async {
      alerts.granted = AlertAccess.off;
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
      final alerts = FakeAlerts(
        granted: AlertAccess.off,
        onRequest: AlertAccess.off,
      );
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
      expect(find.text('On. The reminders come from DocMe'), findsOneWidget);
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
      expect(find.text('On. The reminders come from DocMe'), findsOneWidget);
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

    /// Minutes before the start, of the entry that is there.
    late List<int>? reminders;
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
      reminders = null;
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
          case 'getEvent':
            return arguments['eventId'] == '77'
                ? {
                    'eventId': '77',
                    'instanceId': '77',
                    'calendarId': '11',
                    'title': 'Heart check',
                    'startDate': 0,
                    'endDate': 0,
                    'isAllDay': false,
                    'availability': 'busy',
                    'status': 'none',
                    'reminders': reminders,
                  }
                : null;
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
          case 'updateEvent' when arguments['eventId'] != '77':
            throw PlatformException(code: '${arguments['eventId']}');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Iterable<Object?> ids() => calendars.map((c) => c['id']);

    test('adds to a calendar of its own', () async {
      expect(await calendar.prepare(), isTrue);
      expect(await calendar.prepare(), isFalse);
      expect(await calendar.add(calendarEntry(visit())), '77');
      final (_, event) = calls.last;
      expect(event['calendarId'], ids().last);
      expect(event['title'], 'Appointment with Dr. Amara Osei');
      expect(
        event['startDate'],
        DateTime(2026, 9, 16, 9).millisecondsSinceEpoch,
      );
      expect(event['reminders'], isNull);
      expect(event['description'], isNull);
    });

    test('never adds to another calendar', () async {
      await expectLater(
        calendar.add(calendarEntry(visit())),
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

    test('moves an entry and changes nothing else', () async {
      final start = DateTime(2026, 9, 17, 14);
      final end = DateTime(2026, 9, 17, 14, 30);
      await calendar.move('77', start, end);
      final (method, change) = calls.single;
      expect(method, 'updateEvent');
      expect({...change}..removeWhere((_, value) => value == null), {
        'eventId': '77',
        'startDate': start.millisecondsSinceEpoch,
        'endDate': end.millisecondsSinceEpoch,
        'isAllDay': false,
        'clearedFields': <String>[],
      });
    });

    test('leaves one the user deleted or made to repeat', () async {
      final at = DateTime(2026, 9, 17, 14);
      await calendar.move('NOT_FOUND', at, at);
      await calendar.move('INVALID_ARGUMENTS', at, at);
      await calendar.removeReminders('NOT_FOUND');
      await expectLater(
        calendar.move('OPERATION_FAILED', at, at),
        throwsA(isA<DeviceCalendarException>()),
      );
    });

    test('takes out its own old reminders, not those of the user', () async {
      for (final (before, change) in [
        (
          [1440, 60],
          {
            'clearedFields': ['reminders'],
          },
        ),
        (
          [60],
          {
            'clearedFields': ['reminders'],
          },
        ),
        (
          [1440, 30, 60],
          {
            'reminders': [30],
            'clearedFields': <String>[],
          },
        ),
      ]) {
        calls.clear();
        reminders = before;
        await calendar.removeReminders('77');
        expect({...calls.single.$2}..removeWhere((_, value) => value == null), {
          'eventId': '77',
          ...change,
        });
      }
      calls.clear();
      for (final before in [
        null,
        [30],
      ]) {
        reminders = before;
        await calendar.removeReminders('77');
      }
      expect(calls, isEmpty);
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
