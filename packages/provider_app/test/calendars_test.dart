import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider_app/features/calendars/calendars_screen.dart';
import 'package:provider_app/features/calendars/choose_calendars_page.dart';

import 'fake_server.dart';
import 'office_samples.dart';

const _choices = {
  'results': [
    {'id': 'g-work', 'name': 'Work', 'detail': ''},
    {'id': 'g-home', 'name': 'Home', 'detail': ''},
    {'id': 'g-days', 'name': 'Holidays', 'detail': 'Read only'},
  ],
};

void main() {
  late OfficeServer server;
  setUp(() => server = OfficeServer());

  Future<void> open(WidgetTester tester) =>
      pumpOffice(tester, CalendarsScreen(office: server.office));

  void connectGoogle({bool needsSignIn = false}) => server.connections = [
    connectionRow('google_calendar', connected: true, needsSignIn: needsSignIn),
    connectionRow('microsoft_calendar', configured: false),
  ];

  group('an account', () {
    testWidgets('is connected in the same tab', (tester) async {
      final browser = useFakeBrowser();
      server.on(
        'POST /api/provider/connections/',
        (_) => {'url': 'https://login.example.test/'},
      );
      await open(tester);
      expect(find.text('Connect'), findsNWidgets(2));
      await tapText(tester, 'Connect');
      expect(server.bodies('POST /api/provider/connections/'), [
        {'service': 'microsoft_calendar'},
      ]);
      expect(browser.opened.single, (
        link: Uri.parse('https://login.example.test/'),
        sameTab: true,
      ));
    });

    testWidgets('says when it could not be connected', (tester) async {
      useFakeBrowser().opens = false;
      server.on(
        'POST /api/provider/connections/',
        (_) => throw const Refusal(409, 'This connection is not set up yet.'),
      );
      await open(tester);
      await tapText(tester, 'Connect');
      expect(find.text('This connection is not set up yet.'), findsOneWidget);
      await tapText(tester, 'OK');
      server.on(
        'POST /api/provider/connections/',
        (_) => {'url': 'https://login.example.test/'},
      );
      await tapText(tester, 'Connect');
      expect(find.text('Couldn’t open the page'), findsOneWidget);
    });

    testWidgets('has no button before DocMe is registered', (tester) async {
      server.connections = [
        connectionRow('google_calendar', configured: false),
        connectionRow('microsoft_calendar', configured: false),
      ];
      await open(tester);
      expect(find.textContaining('registered with Google.'), findsOneWidget);
      expect(find.textContaining('registered with Microsoft.'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
    });

    testWidgets('that needs a new sign-in still shows its calendars', (
      tester,
    ) async {
      connectGoogle(needsSignIn: true);
      server.calendars = [calendarRow('1')];
      await open(tester);
      expect(find.text('Connect again'), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);
      expect(find.text('Choose calendars'), findsNothing);
    });

    testWidgets('is disconnected after asking', (tester) async {
      connectGoogle();
      server.on('DELETE /api/provider/connections/google_calendar/', (_) {
        server.connections = [
          connectionRow('google_calendar'),
          connectionRow('microsoft_calendar', configured: false),
        ];
        return null;
      });
      await open(tester);
      await tapText(tester, 'Disconnect');
      await tapText(tester, 'Cancel');
      expect(find.text('Disconnect'), findsOneWidget);
      await tapText(tester, 'Disconnect');
      await tapText(tester, 'Disconnect');
      expect(find.text('Disconnect'), findsNothing);
      expect(find.text('Connect'), findsOneWidget);
    });
  });

  group('choosing calendars', () {
    setUp(() {
      connectGoogle();
      server
        ..on('GET /api/provider/calendars/choices/', (_) => _choices)
        ..on('POST /api/provider/calendars/', (request) {
          final body = bodyOf(request);
          final id = body['external_id']! as String;
          final row = calendarRow(
            id,
            name: 'Added $id',
            addsVisits: body['adds_visits']! as bool,
          );
          server.calendars = [...server.calendars, row];
          return row;
        });
    });

    testWidgets('the first one gets the visits', (tester) async {
      await open(tester);
      expect(find.textContaining('Now choose which calendars'), findsOneWidget);
      await tapText(tester, 'Choose calendars');
      // One that is read only cannot get them.
      await tapText(tester, 'Holidays');
      await tapText(tester, 'Work');
      await tapText(tester, 'Home');
      await tapText(tester, 'Save');
      expect(server.bodies('POST /api/provider/calendars/'), [
        {
          'service': 'google_calendar',
          'external_id': 'g-work',
          'adds_visits': true,
        },
        {
          'service': 'google_calendar',
          'external_id': 'g-home',
          'adds_visits': false,
        },
        {
          'service': 'google_calendar',
          'external_id': 'g-days',
          'adds_visits': false,
        },
      ]);
      expect(find.byType(ChooseCalendarsPage), findsNothing);
      expect(find.text('Visits are added here'), findsOneWidget);
    });

    testWidgets('the visits move to another one', (tester) async {
      server.calendars = [
        calendarRow('1', name: 'Clinic', addsVisits: true),
        calendarRow('2', name: 'Private'),
      ];
      for (final id in ['1', '2']) {
        server.on(
          'PATCH /api/provider/calendars/$id/',
          (request) => calendarRow(
            id,
            addsVisits: bodyOf(request)['adds_visits']! as bool,
          ),
        );
      }
      await open(tester);
      await tapText(tester, 'Choose calendars');
      await tapText(tester, 'Private');
      await tapText(tester, 'Save');
      expect(server.bodies('PATCH /api/provider/calendars/1/'), [
        {'adds_visits': false},
      ]);
      expect(server.bodies('PATCH /api/provider/calendars/2/'), [
        {'adds_visits': true},
      ]);
      expect(server.sent('POST /api/provider/calendars/'), isEmpty);
    });

    testWidgets('after a problem only the rest is sent again', (tester) async {
      final add = server.answers['POST /api/provider/calendars/']!;
      server.on('POST /api/provider/calendars/', (request) {
        if (bodyOf(request)['external_id'] == 'g-home') {
          throw const Refusal(409, 'You have ten calendars already.');
        }
        return add(request);
      });
      await open(tester);
      await tapText(tester, 'Choose calendars');
      await tapText(tester, 'Work');
      await tapText(tester, 'Home');
      await tapText(tester, 'Save');
      expect(find.text('You have ten calendars already.'), findsOneWidget);
      server.on('POST /api/provider/calendars/', add);
      await tapText(tester, 'Save');
      expect(
        [
          for (final body in server.bodies('POST /api/provider/calendars/'))
            body['external_id'],
        ],
        ['g-work', 'g-home', 'g-home'],
      );
      expect(find.text('Added g-home'), findsOneWidget);
    });

    testWidgets('going back after half of it was saved shows that half', (
      tester,
    ) async {
      final add = server.answers['POST /api/provider/calendars/']!;
      server.on('POST /api/provider/calendars/', (request) {
        if (bodyOf(request)['external_id'] == 'g-home') {
          throw const Refusal(409, 'No.');
        }
        return add(request);
      });
      await open(tester);
      await tapText(tester, 'Choose calendars');
      await tapText(tester, 'Work');
      await tapText(tester, 'Home');
      await tapText(tester, 'Save');
      await tester.tap(find.byIcon(CupertinoIcons.chevron_back));
      await tester.pumpAndSettle();
      expect(find.byType(ChooseCalendarsPage), findsNothing);
      expect(find.text('Added g-work'), findsOneWidget);
    });
  });

  group('each calendar', () {
    setUp(connectGoogle);

    testWidgets('says when it was read and what is wrong', (tester) async {
      server.calendars = [
        calendarRow('1', problem: 'Google did not answer.'),
        calendarRow('2', name: 'New one', syncedAt: null),
      ];
      await open(tester);
      expect(find.textContaining('Last read: Today, '), findsOneWidget);
      expect(find.text('Google did not answer.'), findsOneWidget);
      expect(find.text('Not read yet'), findsOneWidget);
    });

    testWidgets('is removed after asking', (tester) async {
      server.calendars = [calendarRow('1', addsVisits: true)];
      server.on('DELETE /api/provider/calendars/1/', (_) {
        server.calendars = [];
        return null;
      });
      await open(tester);
      await tapOn(tester, iconAction('Remove Work'));
      expect(find.textContaining('are taken out'), findsOneWidget);
      await tapText(tester, 'Remove');
      expect(find.text('Work'), findsNothing);
    });

    testWidgets('are synced now', (tester) async {
      server.calendars = [calendarRow('1', problem: 'Old problem.')];
      server.on('POST /api/provider/calendars/sync/', (_) {
        server.calendars = [calendarRow('1')];
        return server.ownCalendars;
      });
      await open(tester);
      await tapText(tester, 'Sync now');
      expect(find.text('Old problem.'), findsNothing);
      server.on(
        'POST /api/provider/calendars/sync/',
        (_) => throw const Refusal(409, 'Wait a minute.'),
      );
      await tapText(tester, 'Sync now');
      expect(find.text('Wait a minute.'), findsOneWidget);
    });
  });

  group('a link', () {
    testWidgets('is added as it was pasted', (tester) async {
      server.on('POST /api/provider/calendars/', (request) {
        server.calendars = [
          calendarRow('9', kind: 'link', name: '${bodyOf(request)['name']}'),
        ];
        return server.calendars.single;
      });
      await open(tester);
      await tester.enterText(field('Link of the calendar'), 'my calendar');
      await tapText(tester, 'Add this calendar');
      expect(find.textContaining('Paste the whole link'), findsOneWidget);
      expect(server.sent('POST /api/provider/calendars/'), isEmpty);

      const link = 'webcal://example.test/shifts.ics?key=1';
      await tester.enterText(field('Link of the calendar'), ' $link ');
      await tester.enterText(
        field('Name, so that you recognise it'),
        'Hospital shifts',
      );
      await tapText(tester, 'Add this calendar');
      expect(server.bodies('POST /api/provider/calendars/'), [
        {'url': link, 'name': 'Hospital shifts'},
      ]);
      expect(find.text('Hospital shifts'), findsOneWidget);
      expect(fieldText(tester, 'Link of the calendar'), isEmpty);
    });

    testWidgets('stays when it cannot be read', (tester) async {
      server.on(
        'POST /api/provider/calendars/',
        (_) => throw const Refusal(400, 'There is no calendar at this link.'),
      );
      await open(tester);
      await tester.enterText(
        field('Link of the calendar'),
        'https://example.test/a.ics',
      );
      await tapText(tester, 'Add this calendar');
      expect(find.text('There is no calendar at this link.'), findsOneWidget);
      expect(
        fieldText(tester, 'Link of the calendar'),
        'https://example.test/a.ics',
      );
    });

    testWidgets('comes with where to find it', (tester) async {
      await open(tester);
      for (final app in ['Google Calendar', 'Outlook', 'Apple Calendar']) {
        await tapText(tester, 'Where is the link in $app?');
      }
      expect(find.textContaining('Secret address in iCal'), findsOneWidget);
      expect(find.textContaining('ICS link'), findsOneWidget);
      expect(find.textContaining('Public Calendar'), findsOneWidget);
    });
  });

  group('the link of DocMe', () {
    late List<String> copied;

    void watchClipboard(WidgetTester tester, {bool allowed = true}) {
      copied = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            if (!allowed) throw PlatformException(code: 'no');
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
    }

    testWidgets('is copied, and replaced after asking', (tester) async {
      watchClipboard(tester);
      server.on('POST /api/provider/calendars/feed/reset/', (_) {
        server.feedPath = '/api/calendar-feed/secret-two.ics';
        return server.ownCalendars;
      });
      await open(tester);
      expect(
        find.textContaining('can see the names of your patients'),
        findsOneWidget,
      );
      expect(find.textContaining('take hours'), findsOneWidget);
      await tapText(tester, 'Copy the link');
      expect(copied, ['http://server.test/api/calendar-feed/secret-one.ics']);
      expect(find.text('Copied'), findsOneWidget);

      await tapText(tester, 'Make a new link');
      expect(server.sent('POST /api/provider/calendars/feed/reset/'), isEmpty);
      await tapText(tester, 'Make a new link');
      expect(find.textContaining('secret-two'), findsOneWidget);
      // The new one was not copied yet.
      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('can be copied by hand when the browser refuses', (
      tester,
    ) async {
      watchClipboard(tester, allowed: false);
      await open(tester);
      await tapText(tester, 'Copy the link');
      expect(find.textContaining('Select the link'), findsOneWidget);
    });
  });

  testWidgets('a problem can be tried again', (tester) async {
    server.on(
      'GET /api/provider/calendars/',
      (_) => throw const Refusal(500, ''),
    );
    await open(tester);
    server.on('GET /api/provider/calendars/', (_) => server.ownCalendars);
    await tapText(tester, 'Try again');
    expect(find.text('Copy the link'), findsOneWidget);
  });

  onEveryScreen('fits', (tester, pump) async {
    connectGoogle();
    server
      ..calendars = [
        calendarRow('1', addsVisits: true, problem: 'Google did not answer.'),
        calendarRow('2', kind: 'link', name: 'Hospital shifts of the month'),
      ]
      ..on('GET /api/provider/calendars/choices/', (_) => _choices);
    await pump(CalendarsScreen(office: server.office));
    await tapText(tester, 'Where is the link in Outlook?');
    await tapText(tester, 'Add it to Apple Calendar');
    await scrollThrough(tester);
    await tapText(tester, 'Choose calendars');
    expect(find.byType(DetailPage), findsOneWidget);
    await scrollThrough(tester);
  });
}
