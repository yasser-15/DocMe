import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider_app/features/services/currencies.dart';
import 'package:provider_app/features/services/service_page.dart';
import 'package:provider_app/features/services/services_screen.dart';
import 'package:provider_app/features/services/start_times.dart';

import 'fake_server.dart';
import 'office_samples.dart';

void main() {
  late OfficeServer server;
  setUp(() {
    server = OfficeServer()
      ..on('POST /api/provider/services/', (request) {
        final row = {...serviceRow('new'), ...bodyOf(request)};
        server.services = [...server.services, row];
        return row;
      });
  });

  Future<void> open(WidgetTester tester) async {
    await server.office.loadAccount();
    await pumpOffice(tester, ServicesScreen(office: server.office));
  }

  Map<String, Object?> posted() =>
      server.bodies('POST /api/provider/services/').single;

  group('start times', () {
    test('end with the last visit that is over in time', () {
      expect(startTimes(from: '09:00', to: '12:00', every: 30, duration: 45), [
        '09:00',
        '09:30',
        '10:00',
        '10:30',
        '11:00',
      ]);
      expect(
        startTimes(from: '09:00', to: '09:20', every: 30, duration: 30),
        [],
      );
      expect(startTimes(from: '23:00', to: '23:59', every: 30, duration: 29), [
        '23:00',
        '23:30',
      ]);
    });

    test('are read as people write them', () {
      expect(readTime('9'), '09:00');
      expect(readTime(' 9:30 '), '09:30');
      expect(readTime('14.05'), '14:05');
      expect(readTime('14h30'), '14:30');
      expect(readTime('2 pm'), '14:00');
      expect(readTime('12:15 AM'), '00:15');
      expect(readTime('12:15\u202fPM'), '12:15');
      for (final wrong in ['', '24:00', '9:60', '13 pm', 'nine', '9:3']) {
        expect(readTime(wrong), isNull, reason: wrong);
      }
    });
  });

  test('a country without a known currency gets dollars', () {
    expect(currencyOf('MA'), 'MAD');
    expect(currencyOf('FR'), 'EUR');
    expect(currencyOf('XX'), 'USD');
  });

  testWidgets('the list says what each service is', (tester) async {
    server.services = [
      serviceRow('a'),
      serviceRow('b', name: 'Check-up', published: false, times: const []),
    ];
    await open(tester);
    expect(find.text('First visit'), findsOneWidget);
    expect(find.textContaining('60 · 30 min · In person'), findsNWidgets(2));
    expect(find.text('Mon and Wed'), findsOneWidget);
    expect(find.text('Visible to patients'), findsOneWidget);
    expect(find.text('Hidden'), findsOneWidget);
    expect(find.textContaining('nobody can book it'), findsOneWidget);
    expect(find.textContaining('Africa/Casablanca'), findsOneWidget);
  });

  testWidgets('a week is filled in at once', (tester) async {
    await open(tester);
    await tapText(tester, 'Add a service');
    // The currency comes from the country of the account.
    expect(fieldText(tester, 'Currency'), 'MAD');
    await tester.enterText(field('Name'), 'First visit');
    await tester.enterText(field('Price'), '60,50');
    await tapText(tester, 'Video call');
    expect(find.text('Closed'), findsNWidgets(7));
    await tapText(tester, 'Set these times for Mon to Fri');
    expect(find.text('Closed'), findsNWidgets(2));
    await tapText(tester, 'Save');

    const starts = [
      '09:00', '09:30', '10:00', '10:30', '11:00', '11:30', //
      '14:00', '14:30', '15:00', '15:30', '16:00', '16:30',
    ];
    expect(posted(), {
      'name': 'First visit',
      'description': '',
      'visit_mode': 'video',
      'price': '60.50',
      'currency': 'MAD',
      'duration_min': 30,
      'is_published': true,
      'opening_times': [
        for (var day = 1; day <= 5; day++)
          for (final start in starts) {'weekday': day, 'time': start},
      ],
    });
    expect(find.byType(ServicePage), findsNothing);
    expect(find.text('Mon to Fri'), findsOneWidget);
  });

  testWidgets('single times are added and removed', (tester) async {
    server.services = [serviceRow('a')];
    server.on('PATCH /api/provider/services/a/', (request) {
      server.services = [
        {...serviceRow('a'), ...bodyOf(request)},
      ];
      return server.services.single;
    });
    await open(tester);
    await tapText(tester, 'First visit');
    await tapOn(tester, iconAction('Remove 9:30\u202fAM on Wednesday'));
    await tapOn(tester, iconAction('Add a time on Monday'));
    await tester.enterText(field('Another time on Monday'), 'noon');
    await tapText(tester, 'Add this time');
    expect(find.text('Write a time such as 9:00.'), findsOneWidget);
    for (final time in ['8:15', '9:00']) {
      await tester.enterText(field('Another time on Monday'), time);
      await tapText(tester, 'Add this time');
    }
    await tapText(tester, 'Save');
    final sent = server.bodies('PATCH /api/provider/services/a/').single;
    // 9:00 was there already, so it is there once.
    expect(sent['opening_times'], [
      {'weekday': 1, 'time': '08:15'},
      {'weekday': 1, 'time': '09:00'},
    ]);
  });

  testWidgets('filling in a day replaces only that day', (tester) async {
    server.services = [serviceRow('a')];
    server.on('PATCH /api/provider/services/a/', (_) => server.services.single);
    await open(tester);
    await tapText(tester, 'First visit');
    for (final day in ['Tue', 'Wed', 'Thu', 'Fri']) {
      await tapText(tester, day);
    }
    await tapOn(tester, iconAction('Remove these hours').last);
    await tester.enterText(field('From'), '10');
    await tester.enterText(field('To'), '11');
    await tapText(tester, 'Set these times for Mon');
    await tapText(tester, 'Save');
    final sent = server.bodies('PATCH /api/provider/services/a/').single;
    expect(sent['opening_times'], [
      {'weekday': 1, 'time': '10:00'},
      {'weekday': 1, 'time': '10:30'},
      {'weekday': 3, 'time': '09:30'},
    ]);
  });

  testWidgets('says what is wrong with the hours', (tester) async {
    await open(tester);
    await tapText(tester, 'Add a service');
    await tester.enterText(field('From').first, 'early');
    await tapText(tester, 'Set these times for Mon to Fri');
    expect(find.text('Write times such as 9:00 or 14:30.'), findsOneWidget);
    await tester.enterText(field('From').first, '11:45');
    await tapText(tester, 'Set these times for Mon to Fri');
    expect(find.textContaining('30 minutes does not fit'), findsOneWidget);
    expect(find.text('Closed'), findsNWidgets(7));
  });

  testWidgets('says what is missing before it is sent', (tester) async {
    server.services = [serviceRow('a', currency: 'UGX')];
    await open(tester);
    await tapText(tester, 'Add a service');
    // That of the other service.
    expect(fieldText(tester, 'Currency'), 'UGX');
    await tapText(tester, 'Save');
    expect(find.textContaining('Give the service a name'), findsOneWidget);
    await tester.enterText(field('Name'), 'Check-up');
    await tester.enterText(field('Price'), '1,500');
    await tapText(tester, 'Save');
    expect(find.textContaining('Write the price as a number'), findsOneWidget);
    await tester.enterText(field('Price'), '1500');
    await tester.enterText(field('Length in minutes'), '4');
    await tapText(tester, 'Save');
    expect(find.textContaining('from 5 to 480'), findsOneWidget);
    expect(server.sent('POST /api/provider/services/'), isEmpty);
  });

  testWidgets('is deleted after asking', (tester) async {
    server.services = [serviceRow('a')];
    server.on('DELETE /api/provider/services/a/', (_) {
      server.services = [];
      return null;
    });
    await open(tester);
    await tapText(tester, 'First visit');
    await tapText(tester, 'Delete this service');
    await tapText(tester, 'Delete');
    expect(find.text('No services yet'), findsOneWidget);
  });

  testWidgets('a booked one is hidden instead', (tester) async {
    server.services = [serviceRow('a')];
    server
      ..on(
        'DELETE /api/provider/services/a/',
        (_) => throw const Refusal(409, 'It was booked.'),
      )
      ..on('PATCH /api/provider/services/a/', (_) {
        server.services = [serviceRow('a', published: false)];
        return server.services.single;
      });
    await open(tester);
    await tapText(tester, 'First visit');
    await tapText(tester, 'Delete this service');
    await tapText(tester, 'Delete');
    expect(find.text('Hide it instead?'), findsOneWidget);
    await tapText(tester, 'Hide it');
    expect(server.bodies('PATCH /api/provider/services/a/'), [
      {'is_published': false},
    ]);
    expect(find.text('Hidden'), findsOneWidget);
  });

  onEveryScreen('fits', (tester, pump) async {
    server.services = [
      serviceRow('a'),
      serviceRow('b', name: 'A long name for a visit that takes some time'),
      serviceRow('c', published: false),
    ];
    await server.office.loadAccount();
    await pump(ServicesScreen(office: server.office));
    await scrollThrough(tester);
    await tapOn(tester, find.text('First visit').first);
    expect(find.byType(DetailPage), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Set these times for Mon to Fri'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(DocMePage).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapText(tester, 'Set these times for Mon to Fri');
    await tapOn(tester, iconAction('Add a time on Monday'));
    await scrollThrough(tester);
    expect(find.text('Delete this service'), findsOneWidget);
  });
}
