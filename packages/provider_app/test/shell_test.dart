import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider_app/app/connection_answer.dart';
import 'package:provider_app/app/count_badge.dart';
import 'package:provider_app/app/provider_app.dart';
import 'package:provider_app/features/account/sign_in_page.dart';
import 'package:provider_app/features/calendars/calendars_screen.dart';
import 'package:provider_app/features/profile/profile_screen.dart';
import 'package:provider_app/features/services/services_screen.dart';
import 'package:provider_app/features/setup/setup_page.dart';
import 'package:provider_app/features/visits/visits_screen.dart';

import 'office_samples.dart';
import 'samples.dart';

const _finish = 'POST /api/provider/connections/finish/';
final _home = Uri.parse('https://doctors.test/#/');

void main() {
  late VisitServer server;
  setUp(() {
    server = VisitServer();
    server.listing['is_listed'] = true;
    server.services = [serviceRow('s1')];
    for (final path in ['login', 'register']) {
      server.on(
        'POST /api/auth/$path/',
        (request) => {
          'user_id': 'u1',
          'email': bodyOf(request)['email'],
          'token': 'made-up',
        },
      );
    }
    server.on('POST /api/auth/logout/', (_) => null);
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    bool signedIn = true,
    Uri? openedAt,
    Size size = laptop,
    bool dark = false,
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    if (signedIn) {
      await server.backend.auth.signIn(
        email: 'ann@example.test',
        password: 'made-up',
      );
    }
    await tester.pumpWidget(
      ProviderApp(
        backend: server.backend,
        openedAt: openedAt ?? _home,
        clock: () => officeNow,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> signIn(WidgetTester tester) async {
    await tester.enterText(find.byType(CupertinoTextField).at(0), 'a@b.test');
    await tester.enterText(find.byType(CupertinoTextField).at(1), 'made-up');
    // Enter in the last field.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  int refreshes() => server
      .sent('GET /api/provider/appointments/')
      .where((r) => r.url.queryParameters['status'] == 'requested')
      .length;

  group('signing in', () {
    testWidgets('opens the visits', (tester) async {
      await pumpApp(tester, signedIn: false);
      expect(find.byType(SignInPage), findsOneWidget);
      await signIn(tester);
      expect(find.byType(VisitsScreen), findsOneWidget);
      expect(server.unanswered, isEmpty);
    });

    testWidgets('a new account is a doctor’s', (tester) async {
      await pumpApp(tester, signedIn: false);
      await tapText(tester, 'Create an account');
      await tester.enterText(find.byType(CupertinoTextField).at(0), 'Ann E.');
      await tester.enterText(find.byType(CupertinoTextField).at(1), 'a@b.test');
      await tester.enterText(find.byType(CupertinoTextField).at(2), 'made-up');
      await tapText(tester, 'Create account');
      expect(
        server.bodies('POST /api/auth/register/').single['role'],
        'provider',
      );
      expect(find.byType(VisitsScreen), findsOneWidget);
    });

    testWidgets('with a patient’s account says so and offers to sign out', (
      tester,
    ) async {
      server.on('GET /api/provider/', (_) => refuse(403, 'Not a doctor.'));
      await pumpApp(tester);
      expect(find.text('This is a patient’s account'), findsOneWidget);
      expect(find.textContaining('ann@example.test'), findsOneWidget);
      expect(find.byType(VisitsScreen), findsNothing);
      await tapText(tester, 'Sign out');
      expect(find.byType(SignInPage), findsOneWidget);
    });

    testWidgets('a failure can be tried again', (tester) async {
      server.on('GET /api/provider/', (_) => refuse(500, ''));
      await pumpApp(tester);
      expect(find.text('Couldn’t load this'), findsOneWidget);
      server.on('GET /api/provider/', (_) => server.account);
      await tapText(tester, 'Try again');
      expect(find.byType(VisitsScreen), findsOneWidget);
    });
  });

  group('the first time', () {
    var hasProfile = false;
    setUp(() {
      hasProfile = false;
      Map<String, Object?> account() => {
        'profile': hasProfile ? server.profile : null,
        'listing': server.listing,
      };
      server.on('GET /api/provider/', (_) => account());
      server.on('PATCH /api/provider/', (request) {
        hasProfile = true;
        server.profile.addAll(bodyOf(request));
        return account();
      });
    });

    testWidgets('asks for the profile, then opens the app', (tester) async {
      useFakeBrowser();
      setDeviceZone(tester, 'Africa/Casablanca');
      await pumpApp(tester);
      expect(find.byType(SetupPage), findsOneWidget);
      expect(server.sent('GET /api/provider/appointments/'), isEmpty);
      expect(fieldText(tester, 'Full name'), 'Ann Example');
      expect(find.text('Africa/Casablanca'), findsOneWidget);

      await tapText(tester, 'Continue');
      expect(find.text('Choose your specialty.'), findsOneWidget);
      await tapText(tester, 'Choose your specialty');
      await tapText(tester, 'Dermatology');
      await tapText(tester, 'Continue');
      expect(find.text('Fill in the name of the clinic.'), findsOneWidget);
      expect(server.sent('PATCH /api/provider/'), isEmpty);

      await tester.enterText(field('Clinic'), ' Example Clinic ');
      await tester.enterText(field('City (optional)'), 'Rabat');
      await tapText(tester, 'Africa/Casablanca');
      await tapText(tester, 'Europe/Paris');
      await tester.enterText(
        field('Phone of the clinic (optional)'),
        '+212500000000',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(server.bodies('PATCH /api/provider/').single, {
        'full_name': 'Ann Example',
        'specialty_id': 's2',
        'clinic': 'Example Clinic',
        'city': 'Rabat',
        'phone': '+212500000000',
        'timezone': 'Europe/Paris',
      });
      expect(find.byType(SetupPage), findsNothing);
      expect(find.byType(VisitsScreen), findsOneWidget);
      expect(server.sent('GET /api/provider/appointments/'), isNotEmpty);
    });

    testWidgets('keeps what was filled in when it is refused', (tester) async {
      setDeviceZone(tester, 'Africa/Casablanca');
      server.on('PATCH /api/provider/', (_) => refuse(400, 'Use fewer words.'));
      await pumpApp(tester);
      await tapText(tester, 'Choose your specialty');
      await tapText(tester, 'Cardiology');
      await tester.enterText(field('Clinic'), 'Example Clinic');
      await tapText(tester, 'Continue');
      expect(find.text('Use fewer words.'), findsOneWidget);
      expect(fieldText(tester, 'Clinic'), 'Example Clinic');
      expect(button('Continue'), findsOneWidget);
    });

    testWidgets('asks for the time zone the device does not say', (
      tester,
    ) async {
      await pumpApp(tester);
      expect(find.text('Choose your time zone'), findsOneWidget);
    });
  });

  group('coming back from Google or Microsoft', () {
    final back = Uri.parse('https://doctors.test/?state=st&code=co');

    test('is recognised by the address', () {
      expect(connectionAnswer(_home), isNull);
      expect(connectionAnswer(Uri.parse('https://doctors.test/?a=1')), isNull);
      expect(connectionAnswer(back), (state: 'st', code: 'co'));
      expect(
        connectionAnswer(
          Uri.parse('https://doctors.test/?error=access_denied&state=st'),
        ),
        (state: 'st', code: null),
      );
    });

    testWidgets('finishes and opens the calendars', (tester) async {
      server.on(_finish, (_) => {'service': 'google_calendar', 'account': ''});
      await pumpApp(tester, openedAt: back);
      expect(server.bodies(_finish), [
        {'state': 'st', 'code': 'co'},
      ]);
      expect(find.byType(CalendarsScreen), findsOneWidget);
      expect(find.text('Not connected'), findsNothing);
    });

    testWidgets('finishes and opens the profile for Google Business', (
      tester,
    ) async {
      server.on(_finish, (_) => {'service': 'google_business', 'account': ''});
      await pumpApp(tester, openedAt: back);
      expect(find.byType(ProfileScreen), findsOneWidget);
    });

    testWidgets('says why it failed', (tester) async {
      server.on(_finish, (_) => refuse(409, 'This link is too old.'));
      await pumpApp(tester, openedAt: back);
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('This link is too old.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarsScreen), findsOneWidget);
    });

    testWidgets('says that access was refused', (tester) async {
      await pumpApp(
        tester,
        openedAt: Uri.parse('https://doctors.test/?error=denied&state=st'),
      );
      expect(server.sent(_finish), isEmpty);
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.textContaining('did not give DocMe access'), findsOneWidget);
    });

    testWidgets('waits for the sign-in, and happens once', (tester) async {
      server.on(_finish, (_) => {'service': 'google_calendar', 'account': ''});
      await pumpApp(tester, signedIn: false, openedAt: back);
      expect(server.sent(_finish), isEmpty);
      await signIn(tester);
      expect(server.sent(_finish), hasLength(1));
      expect(find.byType(CalendarsScreen), findsOneWidget);

      await server.backend.auth.signOut();
      await tester.pumpAndSettle();
      await signIn(tester);
      expect(server.sent(_finish), hasLength(1));
      expect(find.byType(VisitsScreen), findsOneWidget);
    });
  });

  group('waiting requests', () {
    String? title(List<MethodCall> calls) =>
        (calls
                    .lastWhere(
                      (c) =>
                          c.method ==
                          'SystemChrome.setApplicationSwitcherDescription',
                    )
                    .arguments
                as Map)['label']
            as String?;

    testWidgets('are counted on the tab and in the title', (tester) async {
      final calls = watchPlatform(tester);
      server.add('a', at: day(1, 10));
      server.add('b', at: day(2, 10));
      await pumpApp(tester);
      expect(title(calls), '(2) DocMe for doctors');
      expect(tester.widget<NavRail>(find.byType(NavRail)).badges, {0: 2});

      await tapOn(tester, button('Confirm').first);
      expect(title(calls), '(1) DocMe for doctors');

      await server.backend.auth.signOut();
      await tester.pumpAndSettle();
      expect(title(calls), 'DocMe for doctors');
    });

    testWidgets('are counted in the bottom bar too', (tester) async {
      server.add('a', at: day(1, 10));
      await pumpApp(tester, size: phone);
      expect(find.byType(CountBadge), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('Visits, 1 waiting')), findsWidgets);
      await tapOn(tester, button('Confirm'));
      expect(find.byType(CountBadge), findsNothing);
    });

    testWidgets('come in by themselves, also in a background tab', (
      tester,
    ) async {
      final calls = watchPlatform(tester);
      final binding = tester.binding;
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await pumpApp(tester);
      expect(find.text('No requests right now.'), findsOneWidget);
      final before = refreshes();
      server.add('a', at: day(1, 10));
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(refreshes(), before + 1);
      expect(find.text('No requests right now.'), findsNothing);

      // In view, but another window has the focus.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 30));
      expect(refreshes(), before + 2);

      // Nothing is drawn there, so only the title can tell.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      server.add('b', at: day(2, 10));
      await tester.pump(const Duration(seconds: 30));
      expect(refreshes(), before + 3);
      expect(title(calls), '(2) DocMe for doctors');

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(refreshes(), before + 4);
    });

    testWidgets('a refresh shows no spinner and keeps the place', (
      tester,
    ) async {
      setUpFullOffice(server);
      await pumpApp(tester, size: phone);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      page.jumpTo(400);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(page.pixels, 400);
    });
  });

  testWidgets('the steps to be found open their tabs', (tester) async {
    server.listing['is_listed'] = false;
    server.services = [];
    await pumpApp(tester);
    await tapText(tester, 'Add a service');
    expect(find.byType(ServicesScreen), findsOneWidget);

    // Done meanwhile: the step is ticked on the way back.
    server.services = [serviceRow('s1')];
    server.listing['is_listed'] = true;
    await tapText(tester, 'Visits');
    expect(find.text('Get found by patients'), findsNothing);
  });

  group('lays out', () {
    void onScreens(
      String name,
      Future<void> Function(
        WidgetTester tester,
        Future<void> Function({bool signedIn}) pump,
      )
      body,
    ) {
      for (final size in [phone, laptop, desktop]) {
        for (final dark in [false, true]) {
          for (final scale in [1.0, 2.0]) {
            testWidgets('$name, ${size.width} wide, dark: $dark, ${scale}x', (
              tester,
            ) async {
              useFakeBrowser();
              await body(
                tester,
                ({bool signedIn = true}) => pumpApp(
                  tester,
                  signedIn: signedIn,
                  size: size,
                  dark: dark,
                  textScale: scale,
                ),
              );
              expect(tester.takeException(), isNull);
            });
          }
        }
      }
    }

    onScreens('the sign-in', (tester, pump) async {
      await pump(signedIn: false);
      await scrollThrough(tester);
      await tapText(tester, 'Create an account');
      await scrollThrough(tester);
    });

    onScreens('the set-up', (tester, pump) async {
      server.on(
        'GET /api/provider/',
        (_) => {'profile': null, 'listing': server.listing},
      );
      await pump();
      await scrollToAndTap(tester, button('Continue'));
      await scrollThrough(tester);
    });

    onScreens('a patient’s account', (tester, pump) async {
      server.on('GET /api/provider/', (_) => refuse(403, 'Not a doctor.'));
      await pump();
      await scrollThrough(tester);
    });

    onScreens('the tabs with the visits', (tester, pump) async {
      setUpFullOffice(server);
      await pump();
      await scrollThrough(tester);
    });
  });

  test('requests carry the token', () async {
    await server.backend.auth.signIn(email: 'a@b.test', password: 'made-up');
    await server.backend.provider.account(server.backend.auth.current!);
    final http.Request request = server.sent('GET /api/provider/').single;
    expect(request.headers['Authorization'], 'Bearer made-up');
  });
}
