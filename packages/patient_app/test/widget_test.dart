import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/home_shell.dart';
import 'package:patient_app/app/patient_app.dart';
import 'package:patient_app/data/app_settings.dart';
import 'package:patient_app/data/backend.dart';
import 'package:patient_app/data/phone_calendar.dart';
import 'package:patient_app/features/account/sign_in_page.dart';
import 'package:patient_app/features/home/home_screen.dart';
import 'package:patient_app/features/settings/settings_page.dart';

import 'fake_server.dart';

void main() {
  /// Starts the whole app the way `main` does, signed in or not.
  Future<(AppSettings, InMemorySessionStore)> pumpApp(
    WidgetTester tester, {
    FakeServer? server,
    bool signedIn = true,
    Map<String, Object> saved = const {},
    FakeAlerts? alerts,
    FakeCalendar? calendar,
  }) async {
    final settings = await settingsWith(saved);
    final store = InMemorySessionStore();
    if (signedIn) await store.write(session);
    final backend = Backend(
      api: (server ?? FakeServer()).api,
      store: store,
      locate: ({required ask}) async => null,
      health: FakeHealth.full(),
      alerts: alerts ?? FakeAlerts(),
      calendar: calendar ?? FakeCalendar(granted: CalendarAccess.unsupported),
    );
    await backend.auth.restore();
    await tester.pumpWidget(PatientApp(settings: settings, backend: backend));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return (settings, store);
  }

  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is CupertinoTextField && w.placeholder == label,
  );

  group('signing in', () {
    testWidgets('a returning user goes straight to Today', (tester) async {
      await pumpApp(tester);
      expect(find.byType(HomeShell), findsOneWidget);
    });

    testWidgets('explains a wrong password, then signs in', (tester) async {
      final (_, store) = await pumpApp(tester, signedIn: false);
      expect(find.byType(HomeShell), findsNothing);
      await tester.enterText(field('Email'), ' a@b.com ');
      await tester.enterText(field('Password'), 'wrong');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Wrong email or password.'), findsOneWidget);

      await tester.enterText(field('Password'), 'right');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeShell), findsOneWidget);
      expect((await store.read())!.token, 'tok');
    });

    testWidgets('creates an account', (tester) async {
      final server = FakeServer();
      await pumpApp(tester, server: server, signedIn: false);
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Fill in every field.'), findsOneWidget);
      expect(server.requests, isEmpty);

      await tester.enterText(field('Full name'), 'Ada B');
      await tester.enterText(field('Email'), 'a@b.com');
      await tester.enterText(field('Password'), 'long-enough-1');
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(server.requests.first.url.path, '/api/auth/register/');
      expect(server.requests.first.body, contains('"full_name":"Ada B"'));
      expect(find.byType(HomeShell), findsOneWidget);
    });

    testWidgets('says so when the server cannot be reached', (tester) async {
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('down');
      await pumpApp(tester, server: server, signedIn: false);
      await tester.enterText(field('Email'), 'a@b.com');
      await tester.enterText(field('Password'), 'right');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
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
          await pumpApp(tester, signedIn: false);
          final toggle = find.text('Create an account');
          await tester.scrollUntilVisible(
            toggle,
            100,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('signing out', () {
    testWidgets(
      'returns to sign-in and forgets the address, health app, reminders and visits',
      (tester) async {
        resize(tester, const Size(390, 1900));
        final alerts = FakeAlerts();
        final calendar = FakeCalendar(granted: CalendarAccess.on);
        final (settings, store) = await pumpApp(
          tester,
          server: FakeServer()..orders.add(demoOrder()),
          alerts: alerts,
          calendar: calendar,
          saved: {
            'docme.calendar_on': true,
            // Has not taken place yet, whatever day the test runs.
            'docme.calendar_entries': ['a9 4102444800000 e9'],
            'docme.home_address': '5 Acacia Ave',
            'docme.health_connected': true,
          },
        );
        await tester.tap(find.text('Profile').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign out'));
        await tester.pumpAndSettle();
        expect(find.byType(SignInPage), findsOneWidget);
        expect(find.byType(HomeShell), findsNothing);
        expect(settings.homeAddress, isEmpty);
        expect(settings.healthConnected, isFalse);
        expect(alerts.cleared, 1);
        expect(calendar.entries, isNull);
        expect(settings.calendarOn, isNull);
        expect(await settings.readCalendarEntries(), isEmpty);
        expect(await settings.readOrderStatuses(), isEmpty);
        expect(await store.read(), isNull);
      },
    );

    testWidgets('happens when the token is rejected, from any page', (
      tester,
    ) async {
      resize(tester, const Size(390, 1900));
      final server = FakeServer();
      await pumpApp(tester, server: server);
      await tester.tap(find.text('Profile').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      server.intercept = (_) => http.Response('{"detail":"Expired."}', 401);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsNothing);
      expect(find.byType(SignInPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('appearance overrides the device, and back again', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    final (settings, _) = await pumpApp(tester);
    BuildContext context() => tester.element(find.byType(HomeScreen));
    expect(DocMeTokens.of(context()), DocMeTokens.light);

    settings.appearance = Appearance.dark;
    await tester.pumpAndSettle();
    expect(DocMeTokens.of(context()), DocMeTokens.dark);
    expect(MediaQuery.platformBrightnessOf(context()), Brightness.dark);

    settings.appearance = Appearance.device;
    await tester.pumpAndSettle();
    expect(DocMeTokens.of(context()), DocMeTokens.light);
  });

  testWidgets('time format overrides the device, and back again', (
    tester,
  ) async {
    final (settings, _) = await pumpApp(tester);
    bool use24() => MediaQuery.alwaysUse24HourFormatOf(
      tester.element(find.byType(HomeScreen)),
    );
    expect(use24(), isFalse);

    settings.clockStyle = ClockStyle.twentyFourHour;
    await tester.pumpAndSettle();
    expect(use24(), isTrue);

    settings.clockStyle = ClockStyle.device;
    await tester.pumpAndSettle();
    expect(use24(), isFalse);
  });
}
