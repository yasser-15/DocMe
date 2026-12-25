import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/home_shell.dart';
import 'package:patient_app/app/formats.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/features/provider/provider_page.dart';
import 'package:patient_app/features/settings/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

// Tuesday. Dr. Osei: in person Mon to Fri, video Mon/Wed/Fri, home Tue/Sat.
final _osei = ProviderListing.fromRow(providers.first);

/// Opens [page] on top of a first page, as the app does.
Future<void> _open(
  WidgetTester tester,
  Widget page, {
  AppSettings? settings,
}) async {
  settings ??= await settingsWith();
  await tester.pumpWidget(
    SettingsScope(
      settings: settings,
      child: CupertinoApp(
        home: Builder(
          builder: (context) => Center(
            child: CupertinoButton(
              onPressed: () =>
                  Navigator.of(context)
                      .push(CupertinoPageRoute<void>(builder: (_) => page)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Finder _day(String label) => find.bySemanticsLabel(label);

/// The time format puts a narrow no-break space before AM and PM.
Finder _time(String label) => find.text(label.replaceFirst(' ', '\u202f'));

/// Scrolls [finder] to the middle, clear of the bars at the top and bottom.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
}

void main() {
  test('formats', () {
    expect(formatWeekdays({1, 2, 3, 4, 5}), 'Mon to Fri');
    expect(formatWeekdays({5, 1, 3}), 'Mon, Wed and Fri');
    expect(formatWeekdays({2, 6}), 'Tue and Sat');
    expect(formatWeekdays({5}), 'Fri');
    expect(formatPrice(120, 'USD'), r'$120');
    expect(formatPrice(9.5, 'USD'), r'$9.50');
    expect(formatDistance(1.2, DistanceUnit.kilometres), '1.2 km');
    expect(formatDistance(15092.3, DistanceUnit.kilometres), '15,092 km');
    expect(formatDistance(1.609344, DistanceUnit.miles), '1.0 mi');
  });

  group('ProviderPage', () {
    Future<FakeServer> open(
      WidgetTester tester, {
      AppSettings? settings,
      String? problem = 'Palpitations',
    }) async {
      resize(tester, const Size(390, 3000));
      final server = FakeServer();
      await _open(
        tester,
        ProviderPage(listing: _osei, account: accountFor(server)),
        settings: settings,
      );
      if (problem != null) {
        await tester.tap(find.text(problem));
        await tester.pumpAndSettle();
      }
      return server;
    }

    String sent(FakeServer server) =>
        Appointment.fromRow(server.appointments.last).reason!;

    testWidgets('asks for the problem before anything is sent', (tester) async {
      final server = await open(tester, problem: null);
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      expect(find.text('Request appointment'), findsNothing);

      // How long, or spaces, say nothing about the problem.
      await tester.tap(find.text('A few days'));
      await tester.enterText(find.byType(CupertinoTextField), '  ');
      await tester.pumpAndSettle();
      expect(find.text('Say what the problem is'), findsOneWidget);
      expect(find.textContaining('nothing from your medical file'), findsOne);

      await tester.tap(find.text('Chest pain'));
      await tester.tap(find.text('Swollen legs'));
      await tester.tap(find.text('Palpitations'));
      await tester.tap(find.text('Swollen legs'));
      await tester.enterText(find.byType(CupertinoTextField), 'On stairs');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(
        sent(server),
        'Chest pain, Palpitations\nOn stairs\nHow long: A few days',
      );
    });

    testWidgets('own words are enough, and can be taken back', (tester) async {
      final server = await open(tester, problem: null);
      await tester.tap(_time('2:00 PM'));
      await tester.enterText(find.byType(CupertinoTextField), 'Tired');
      await tester.pumpAndSettle();
      expect(find.text('Request appointment'), findsOneWidget);
      await tester.enterText(find.byType(CupertinoTextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Request appointment'), findsNothing);
      await tester.enterText(find.byType(CupertinoTextField), 'Very tired');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(sent(server), 'Very tired');
    });

    testWidgets('the problems are those of the specialty', (tester) async {
      resize(tester, const Size(390, 3000));
      await _open(
        tester,
        ProviderPage(
          listing: ProviderListing.fromRow(providers.last),
          account: accountFor(FakeServer()),
        ),
      );
      expect(find.text('Headache or migraine'), findsOneWidget);
      expect(find.text('Check-up'), findsOneWidget);
      expect(find.text('Chest pain'), findsNothing);
    });

    testWidgets('sends nothing from the medical file', (tester) async {
      final server = await open(tester);
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      final request = server.requests.singleWhere(
        (r) => r.method == 'POST' && r.url.path == '/api/appointments/',
      );
      expect((jsonDecode(request.body) as Map).keys, {
        'service_id',
        'starts_at',
        'reason',
      });
    });

    testWidgets('shows who the provider is and what patients say', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Dr. Amara Osei'), findsOneWidget);
      expect(find.text('14 years’ experience'), findsOneWidget);
      expect(find.text('English, Luganda'), findsOneWidget);
      expect(find.text(_osei.provider.bio!), findsOneWidget);
      expect(find.text('4.7 (3)'), findsOneWidget);
      for (final review in reviews['osei']!) {
        expect(find.text('${review['review']}'), findsOneWidget);
      }
      expect(
        find.bySemanticsLabel(RegExp('5 out of 5 stars')),
        findsNWidgets(2),
      );
      expect(find.bySemanticsLabel(RegExp('4 out of 5 stars')), findsOneWidget);
    });

    testWidgets('shows which days each visit type is available', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('In person: Mon to Fri'), findsOneWidget);
      expect(_day('Thursday 17 September'), findsOneWidget);
      expect(_day('Saturday 19 September, not available'), findsOneWidget);

      await tester.tap(find.text('Video call'));
      await tester.pumpAndSettle();
      expect(find.text('Video call: Mon, Wed and Fri'), findsOneWidget);
      expect(_day('Thursday 17 September, not available'), findsOneWidget);
      // Moves to the first day that has a time.
      expect(find.text('Time on Wed 16 Sep'), findsOneWidget);
    });

    testWidgets('an unavailable day cannot be picked', (tester) async {
      await open(tester);
      await tester.tap(_day('Saturday 19 September, not available'));
      await tester.pumpAndSettle();
      expect(find.text('Time on Tue 15 Sep'), findsOneWidget);
    });

    testWidgets('moves between weeks', (tester) async {
      await open(tester);
      expect(find.text('15 Sep to 21 Sep'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Next week'));
      await tester.pumpAndSettle();
      expect(find.text('22 Sep to 28 Sep'), findsOneWidget);
      await tester.tap(_day('Friday 25 September'));
      await tester.pumpAndSettle();
      expect(find.text('Time on Fri 25 Sep'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Previous week'));
      await tester.pumpAndSettle();
      expect(find.text('15 Sep to 21 Sep'), findsOneWidget);
    });

    testWidgets('requests a clinic visit, and says it is not confirmed yet', (
      tester,
    ) async {
      final server = await open(tester);
      expect(find.text('Request appointment'), findsNothing);
      await tester.tap(_day('Thursday 17 September'));
      await tester.pumpAndSettle();
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();

      final booked = Appointment.fromRow(server.appointments.last);
      expect(booked.startsAt!.toLocal(), DateTime(2026, 9, 17, 14));
      expect(booked.visitMode, VisitMode.inPerson);
      expect(booked.status, AppointmentStatus.requested);
      expect(booked.address, isEmpty);
      expect(find.text('Request sent'), findsOneWidget);
      expect(find.textContaining('still has to confirm'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderPage), findsNothing);
    });

    testWidgets('requests a video call', (tester) async {
      final server = await open(tester);
      await tester.tap(find.text('Video call'));
      await tester.pumpAndSettle();
      await tester.tap(_time('12:30 PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      final booked = Appointment.fromRow(server.appointments.last);
      expect(booked.visitMode, VisitMode.video);
      expect(booked.startsAt!.toLocal(), DateTime(2026, 9, 16, 12, 30));
    });

    testWidgets('a home visit needs an address first', (tester) async {
      final settings = await settingsWith();
      final server = await open(tester, settings: settings);
      await tester.tap(find.text('Home visit'));
      await tester.pumpAndSettle();
      await tester.tap(_time('4:00 PM'));
      await tester.pumpAndSettle();
      expect(find.text('Request appointment'), findsNothing);

      await tester.tap(find.text('Add your address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(CupertinoTextField).last,
        ' 5 Acacia Ave ',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(settings.homeAddress, '5 Acacia Ave');
      expect(find.text('5 Acacia Ave'), findsOneWidget);

      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      final booked = Appointment.fromRow(server.appointments.last);
      expect(booked.visitMode, VisitMode.homeVisit);
      expect(booked.address, '5 Acacia Ave');
      expect(tester.takeException(), isNull);
    });

    testWidgets('changing the day or type clears the chosen time', (
      tester,
    ) async {
      await open(tester);
      for (final change in [
        _day('Thursday 17 September'),
        find.text('Video call'),
      ]) {
        await tester.tap(_time('2:00 PM'));
        await tester.pumpAndSettle();
        expect(find.text('Request appointment'), findsOneWidget);
        await tester.tap(change);
        await tester.pumpAndSettle();
        expect(find.text('Request appointment'), findsNothing);
      }
    });

    testWidgets('a time someone else just took is explained, and gone', (
      tester,
    ) async {
      final server = await open(tester);
      await tester.tap(_time('9:45 AM'));
      await tester.pumpAndSettle();
      server.appointments.add({
        ...server.appointments.first,
        'id': 'other',
        'starts_at': DateTime(2026, 9, 15, 9, 45).toUtc().toIso8601String(),
        'ends_at': DateTime(2026, 9, 15, 10, 15).toUtc().toIso8601String(),
      });
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(find.text('That time is no longer open'), findsOneWidget);
      expect(find.text('Someone just took that time.'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_time('9:45 AM'), findsNothing);
      expect(_time('9:00 AM'), findsOneWidget);
      // The problem does not have to be given again.
      await tester.tap(_time('9:00 AM'));
      await tester.pumpAndSettle();
      expect(find.text('Request appointment'), findsOneWidget);
      await tester.tap(_day('Thursday 17 September'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a time'), findsOneWidget);
    });

    testWidgets('offline, keeps the choice so it can be sent again', (
      tester,
    ) async {
      final server = await open(tester);
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      server.intercept = (_) => throw http.ClientException('down');
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(find.text('Not sent'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      server.intercept = null;
      await tester.tap(find.text('Request appointment'));
      await tester.pumpAndSettle();
      expect(find.text('Request sent'), findsOneWidget);
      expect(server.appointments, hasLength(2));
    });

    testWidgets('a double tap sends one request', (tester) async {
      final server = await open(tester);
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      final button = tester.getCenter(find.text('Request appointment'));
      await tester.tapAt(button);
      await tester.pump(Duration.zero);
      await tester.tapAt(button);
      await tester.pumpAndSettle();
      expect(
        server.requests.where(
          (r) => r.method == 'POST' && r.url.path == '/api/appointments/',
        ),
        hasLength(1),
      );
    });

    testWidgets('says so when there are no reviews', (tester) async {
      resize(tester, const Size(390, 2400));
      await _open(
        tester,
        ProviderPage(
          listing: ProviderListing.fromRow(providers.last),
          account: accountFor(FakeServer()),
        ),
      );
      expect(find.text('No reviews yet'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
    });

    testWidgets('"Choose a time" scrolls to the problem, then to the times', (
      tester,
    ) async {
      resize(tester, const Size(390, 844));
      await _open(
        tester,
        ProviderPage(listing: _osei, account: accountFor(FakeServer())),
      );
      expect(find.text('What is the problem?').hitTestable(), findsNothing);
      expect(find.text('Type of visit').hitTestable(), findsNothing);
      await tester.tap(find.text('Choose a time'));
      await tester.pumpAndSettle();
      expect(find.text('What is the problem?').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Chest pain'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a time'));
      await tester.pumpAndSettle();
      expect(find.text('Type of visit').hitTestable(), findsOneWidget);
    });

    testWidgets('with two columns the button waits for a time', (tester) async {
      resize(tester, const Size(820, 1180));
      await _open(
        tester,
        ProviderPage(listing: _osei, account: accountFor(FakeServer())),
      );
      DocMeButton button() => tester.widget(find.byType(DocMeButton));
      expect(find.text('Type of visit').hitTestable(), findsOneWidget);
      expect(button().onTap, isNull);
      await _scrollTo(tester, _time('2:00 PM'));
      await tester.tap(_time('2:00 PM'));
      await tester.pumpAndSettle();
      expect(button().label, 'Say what the problem is');
      await tester.tap(find.byType(DocMeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chest pain'));
      await tester.pumpAndSettle();
      expect(button().label, 'Request appointment');
      expect(button().onTap, isNotNull);
    });
  });

  group('in the app', () {
    Future<FakeServer> pumpShell(WidgetTester tester) async {
      resize(tester, const Size(390, 1900));
      final server = FakeServer();
      await pumpScreen(tester, shellFor(server));
      return server;
    }

    Map<String, Object?> homeVisit(FakeServer server) => {
      ...server.appointments.first,
      'id': 'home',
      'status': 'requested',
      'visit_mode': 'home_visit',
      'address': '5 Acacia Ave',
      'starts_at': DateTime(2026, 9, 15, 16).toUtc().toIso8601String(),
      'ends_at': DateTime(2026, 9, 15, 16, 45).toUtc().toIso8601String(),
    };

    void resume(WidgetTester tester) {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    testWidgets('Today refreshes when reopened, and can cancel', (
      tester,
    ) async {
      final server = await pumpShell(tester);
      expect(find.text('Confirmed'), findsOneWidget);
      server.appointments.add({...homeVisit(server), 'reason': 'Chest pain'});
      resume(tester);
      await tester.pumpAndSettle();
      expect(find.text('Home visit, 5 Acacia Ave'), findsOneWidget);
      expect(find.text('Awaiting confirmation'), findsOneWidget);

      expect(find.textContaining('Chest pain'), findsNothing);
      await tester.tap(find.text('Home visit, 5 Acacia Ave'));
      await tester.pumpAndSettle();
      expect(find.text('You told the clinic:\nChest pain'), findsOneWidget);
      expect(find.text('Cancel appointment'), findsNWidgets(2));
      await tester.tap(find.text('Cancel appointment').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(server.appointments, hasLength(2));

      await tester.tap(find.text('Cancel appointment').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel it'));
      await tester.pumpAndSettle();
      expect(server.appointments.single['visit_mode'], 'in_person');
      expect(find.text('Cancel appointment'), findsOneWidget);
    });

    testWidgets('a cancellation that fails is not shown as done', (
      tester,
    ) async {
      final server = await pumpShell(tester);
      await tester.tap(find.text('Confirmed'));
      await tester.pumpAndSettle();
      server.intercept = (_) => throw http.ClientException('down');
      await tester.tap(find.text('Cancel appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel it'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t cancel'), findsOneWidget);
      expect(find.text('Cancel appointment'), findsOneWidget);
    });

    testWidgets('Today says so when nothing is booked', (tester) async {
      final server = await pumpShell(tester);
      server.appointments.clear();
      resume(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('No upcoming appointments'));
      await tester.pumpAndSettle();
      expect(find.text('3 results'), findsOneWidget);
    });

    testWidgets('Today does not claim an empty diary when offline', (
      tester,
    ) async {
      resize(tester, const Size(390, 1900));
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('down');
      await pumpScreen(tester, shellFor(server));
      expect(find.text('No upcoming appointments'), findsNothing);
      server.intercept = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('Good morning, Joseph'), findsOneWidget);
    });

    testWidgets('Settings opens from Profile, and distance applies in '
        'Discover', (tester) async {
      resize(tester, const Size(390, 1900));
      await pumpScreen(
        tester,
        HomeShell(
          backend: backendFor(
            FakeServer(),
            locate: ({required ask}) async =>
                (latitude: 0.3036, longitude: 32.5811),
          ),
          session: session,
          clock: morning,
        ),
      );
      await tester.tap(find.text('Discover').last);
      await tester.pumpAndSettle();
      expect(find.text('1.1 km'), findsNWidgets(3));

      await tester.tap(find.text('Profile').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Miles'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discover').last);
      await tester.pumpAndSettle();
      expect(find.text('0.7 mi'), findsNWidgets(3));
    });
  });

  group('settings', () {
    testWidgets('every choice is saved', (tester) async {
      resize(tester, const Size(390, 1400));
      final settings = await settingsWith();
      await _open(
        tester,
        SettingsPage(alerts: FakeAlerts(), calendar: FakeCalendar()),
        settings: settings,
      );
      await tester.tap(find.text('Dark'));
      await tester.tap(find.text('24-hour'));
      await tester.tap(find.text('Miles'));
      await tester.tap(find.text('Home address'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), '5 Acacia Ave');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // A second instance reads what the first one stored.
      final reloaded = AppSettings(await SharedPreferences.getInstance());
      addTearDown(reloaded.dispose);
      expect(reloaded.appearance, Appearance.dark);
      expect(reloaded.clockStyle, ClockStyle.twentyFourHour);
      expect(reloaded.distanceUnit, DistanceUnit.miles);
      expect(reloaded.homeAddress, '5 Acacia Ave');
    });

    testWidgets('cancelling the address dialog keeps the old one', (
      tester,
    ) async {
      resize(tester, const Size(390, 1400));
      final settings = await settingsWith({'docme.home_address': 'Old'});
      await _open(
        tester,
        SettingsPage(alerts: FakeAlerts(), calendar: FakeCalendar()),
        settings: settings,
      );
      await tester.tap(find.text('Home address'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'New');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(settings.homeAddress, 'Old');
    });

    test('ignores a saved value it does not know', () async {
      final settings = await settingsWith({'docme.appearance': 'sepia'});
      expect(settings.appearance, Appearance.device);
    });
  });

  // Any overflow or layout error fails these.
  group('new pages lay out cleanly', () {
    const sizes = {
      'small phone': Size(320, 568),
      'phone': Size(390, 844),
      'phone, sideways': Size(667, 375),
      'foldable, open': Size(673, 841),
      'tablet': Size(820, 1180),
      'desktop': Size(1440, 900),
    };
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$name at ${scale}x text', (tester) async {
          resize(tester, size);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          for (final page in [
            ProviderPage(listing: _osei, account: accountFor(FakeServer())),
            SettingsPage(alerts: FakeAlerts(), calendar: FakeCalendar()),
          ]) {
            // Start from a fresh app, not on top of the previous page.
            await tester.pumpWidget(const SizedBox());
            await _open(tester, page);
            await tester.drag(find.byType(ListView), const Offset(0, -4000));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            if (page is! ProviderPage) continue;

            // The tallest state: a home visit with a time chosen.
            await _scrollTo(tester, find.text('Home visit'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Home visit'));
            await tester.pumpAndSettle();
            await _scrollTo(tester, _time('4:00 PM'));
            await tester.pumpAndSettle();
            await tester.tap(_time('4:00 PM'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.tap(find.text('Say what the problem is'));
            await tester.pumpAndSettle();
            await _scrollTo(tester, find.text('Chest pain'));
            await tester.tap(find.text('Chest pain'));
            await tester.pumpAndSettle();
            expect(find.text('Add your address'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  });
}
