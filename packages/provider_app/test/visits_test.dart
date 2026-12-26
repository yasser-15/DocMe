import 'dart:async';
import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider_app/data/visits.dart';
import 'package:provider_app/features/visits/day_button.dart';
import 'package:provider_app/features/visits/found_card.dart';
import 'package:provider_app/features/visits/move_visit_page.dart';
import 'package:provider_app/features/visits/visits_screen.dart';
import 'package:provider_app/features/visits/week_grid.dart';

import 'office_samples.dart';
import 'samples.dart';

const _tallLaptop = Size(1100, 3000);

void main() {
  late VisitServer server;
  late List<String> opened;
  setUp(() {
    server = VisitServer();
    server.listing['is_listed'] = true;
    server.services = [serviceRow('s1')];
    opened = [];
  });

  Widget screen() => VisitsScreen(
    office: server.office,
    onServices: () => opened.add('services'),
    onProfile: () => opened.add('profile'),
  );

  Future<void> load() async {
    await server.office.loadAccount();
    await server.office.visits.loadServices();
    await server.office.visits.refresh();
  }

  Future<void> open(WidgetTester tester, {Size size = _tallLaptop}) async {
    await load();
    await pumpOffice(tester, screen(), size: size);
  }

  String path(String id, String action) =>
      'POST /api/provider/appointments/$id/$action/';

  group('a request', () {
    testWidgets('has all that is needed to phone and answer', (tester) async {
      server.add('b', at: day(2, 9), patient: 'Ben Sample', mode: 'video');
      server.add('a', at: day(1, 10));
      server.visits.sort(
        (a, b) => '${a['starts_at']}'.compareTo('${b['starts_at']}'),
      );
      await open(tester);

      expect(find.text('Waiting for your answer'), findsOneWidget);
      expect(find.text('Ann Example'), findsWidgets);
      expect(
        tester.getTopLeft(find.text('Ann Example').first).dy,
        lessThan(tester.getTopLeft(find.text('Ben Sample').first).dy),
      );
      expect(
        find.text(clock('Tomorrow, 10:00 AM to 10:30 AM')),
        findsOneWidget,
      );
      expect(find.text('In person · Consultation'), findsOneWidget);
      expect(find.text('Video call · Consultation'), findsOneWidget);
      expect(find.text('Chest pain\nHow long: A few days'), findsNWidgets(2));
      expect(find.text('+212 600-000 001'), findsNWidgets(2));
      expect(button('Confirm'), findsNWidgets(2));
      expect(button('Another time'), findsNWidgets(2));
      expect(button('Decline'), findsNWidgets(2));
    });

    testWidgets('can be called, and the number copied', (tester) async {
      final browser = useFakeBrowser();
      final calls = watchPlatform(tester);
      server.add('a', at: day(1, 10));
      await open(tester);

      await tapOn(tester, iconAction('Call Ann Example'));
      expect('${browser.opened.single.link}', 'tel:+212600000001');
      expect(browser.opened.single.sameTab, isTrue);

      await tapOn(tester, iconAction('Copy the phone number'));
      final copied = calls.singleWhere((c) => c.method == 'Clipboard.setData');
      expect((copied.arguments as Map)['text'], '+212 600-000 001');
      expect(iconAction('Copied the phone number'), findsOneWidget);
    });

    testWidgets('for a home visit has the address and no number', (
      tester,
    ) async {
      server.add(
        'a',
        at: day(1, 10),
        mode: 'home_visit',
        address: '2 Sample Road',
        phone: '',
      );
      await open(tester);
      expect(find.text('2 Sample Road'), findsOneWidget);
      expect(iconAction('Copy the address'), findsOneWidget);
      expect(find.text('No phone number was given.'), findsOneWidget);
      expect(iconAction('Call Ann Example'), findsNothing);
    });

    testWidgets('warns only when the calendar has something else', (
      tester,
    ) async {
      server.add('a', at: day(1, 10), overlaps: true);
      server.add('b', at: day(1, 12));
      await open(tester);
      expect(
        find.text('Your calendar has something else at this time.'),
        findsOneWidget,
      );
    });

    testWidgets('is confirmed with one tap and moves to the week', (
      tester,
    ) async {
      server.add('a', at: day(1, 10));
      await open(tester);
      await tapOn(tester, button('Confirm'));
      expect(server.sent(path('a', 'confirm')), hasLength(1));
      expect(find.text('No requests right now.'), findsOneWidget);
      expect(
        dayButton(clock('Ann Example, 10:00 AM to 10:30 AM, In person')),
        findsOneWidget,
      );
      expect(server.unanswered, isEmpty);
    });

    testWidgets('is declined with a note', (tester) async {
      server.add('a', at: day(1, 10));
      await open(tester);
      await tapOn(tester, button('Decline'));
      expect(find.text('Decline this request?'), findsOneWidget);
      await tester.enterText(
        find.byType(CupertinoTextField),
        ' Please see a heart specialist. ',
      );
      await tester.tap(find.widgetWithText(CupertinoDialogAction, 'Decline'));
      await tester.pumpAndSettle();
      expect(server.bodies(path('a', 'cancel')), [
        {'note': 'Please see a heart specialist.'},
      ]);
      expect(find.text('No requests right now.'), findsOneWidget);
    });

    testWidgets('stays when the question is closed with Esc', (tester) async {
      server.add('a', at: day(1, 10));
      await open(tester);
      await tapOn(tester, button('Decline'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Decline this request?'), findsNothing);
      expect(server.sent(path('a', 'cancel')), isEmpty);
    });

    testWidgets('keeps the note when it could not be sent', (tester) async {
      server.add('a', at: day(1, 10));
      server.on(path('a', 'cancel'), (_) => refuse(500, ''));
      await open(tester);
      await tapOn(tester, button('Decline'));
      await tester.enterText(find.byType(CupertinoTextField), 'Sorry.');
      await tester.tap(find.widgetWithText(CupertinoDialogAction, 'Decline'));
      await tester.pumpAndSettle();
      expect(find.text('Not changed'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Decline this request?'), findsOneWidget);
      expect(find.text('Sorry.'), findsOneWidget);
    });

    testWidgets('that is gone shows why, and the list is loaded again', (
      tester,
    ) async {
      server.add('a', at: day(1, 10));
      server.on(path('a', 'confirm'), (_) {
        server.visits.single['status'] = 'cancelled';
        server.visits.single['cancelled_by'] = 'patient';
        return refuse(409, 'The patient cancelled this visit.');
      });
      await open(tester);
      await tapOn(tester, button('Confirm'));
      expect(find.text('The patient cancelled this visit.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('No requests right now.'), findsOneWidget);
    });

    testWidgets('can be answered with the keyboard', (tester) async {
      server.add('a', at: day(1, 10));
      await open(tester);
      bool onConfirm() {
        final focused = FocusManager.instance.primaryFocus?.context;
        return focused?.findAncestorWidgetOfExactType<DocMeButton>()?.label ==
            'Confirm';
      }

      for (var i = 0; i < 10 && !onConfirm(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(onConfirm(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(server.sent(path('a', 'confirm')), hasLength(1));
    });
  });

  group('another time', () {
    setUp(() {
      server.add('a', at: day(1, 10));
      server.openTimes = [day(2, 9), day(2, 9, 30), day(6, 14)];
    });

    Future<void> openMove(WidgetTester tester) async {
      await open(tester);
      await tapOn(tester, button('Another time'));
      expect(find.byType(MoveVisitPage), findsOneWidget);
    }

    Map<String, Object?> sent() =>
        server.bodies(path('a', 'reschedule')).single;

    testWidgets('offers the opening times and confirms', (tester) async {
      await openMove(tester);
      expect(
        find.textContaining('The visit is confirmed at the new time'),
        findsOneWidget,
      );
      expect(find.text('+212 600-000 001'), findsOneWidget);
      // The first day with a free time.
      expect(find.text('Thu 3 Dec'), findsOneWidget);
      expect(find.text(clock('2:00 PM')), findsNothing);
      await tapOn(tester, find.text(clock('9:30 AM')));
      await tester.enterText(
        field('Note for the patient (optional)'),
        'As agreed',
      );
      await tester.pumpAndSettle();
      await tester.tap(button(clock('Move to Thu 3 Dec, 9:30 AM')));
      await tester.pumpAndSettle();
      expect(sent(), {'starts_at': iso(day(2, 9, 30)), 'note': 'As agreed'});
      expect(find.byType(MoveVisitPage), findsNothing);
      expect(find.text('No requests right now.'), findsOneWidget);
    });

    testWidgets('takes any time that was agreed on by phone', (tester) async {
      await openMove(tester);
      await tapOn(tester, find.text(clock('9:00 AM')));
      await tapOn(tester, dayButton('Saturday 5 December'));
      expect(
        find.text('No opening times are free on this day.'),
        findsOneWidget,
      );
      expect(button('Move the visit'), findsOneWidget);
      await tester.enterText(field('Or a time you agreed on'), '19h15');
      await tester.pumpAndSettle();
      await tester.tap(button(clock('Move to Sat 5 Dec, 7:15 PM')));
      await tester.pumpAndSettle();
      expect(sent(), {'starts_at': iso(day(4, 19, 15)), 'note': ''});
    });

    testWidgets('sends nothing without a time that can be', (tester) async {
      await openMove(tester);
      await tester.tap(button('Move the visit'));
      await tester.pumpAndSettle();
      expect(
        find.text('Choose a time, or type the one you agreed on.'),
        findsOneWidget,
      );
      await tester.enterText(field('Or a time you agreed on'), 'noon');
      await tester.pumpAndSettle();
      await tester.tap(button('Move the visit'));
      await tester.pumpAndSettle();
      expect(find.text('Write the time as 14:30 or 2:30 pm.'), findsOneWidget);
      // It is 15:00 today.
      await tapOn(tester, dayButton('Tuesday 1 December'));
      await tester.enterText(field('Or a time you agreed on'), '14:30');
      await tester.pumpAndSettle();
      await tester.tap(button(clock('Move to Tue 1 Dec, 2:30 PM')));
      await tester.pumpAndSettle();
      expect(
        find.text('This time has passed. Choose a later one.'),
        findsOneWidget,
      );
      expect(server.sent(path('a', 'reschedule')), isEmpty);
    });

    testWidgets('that is taken says so, keeps the note and loads the times', (
      tester,
    ) async {
      server.on(path('a', 'reschedule'), (_) {
        server.openTimes = [day(2, 9, 30)];
        return refuse(409, 'You have another visit at this time.');
      });
      await openMove(tester);
      await tapOn(tester, find.text(clock('9:00 AM')));
      await tester.enterText(
        field('Note for the patient (optional)'),
        'See you',
      );
      await tester.pumpAndSettle();
      await tester.tap(button(clock('Move to Thu 3 Dec, 9:00 AM')));
      await tester.pumpAndSettle();
      expect(find.text('You have another visit at this time.'), findsOneWidget);
      expect(fieldText(tester, 'Note for the patient (optional)'), 'See you');
      expect(find.text(clock('9:00 AM')), findsNothing);
      expect(find.text(clock('9:30 AM')), findsOneWidget);
    });

    testWidgets('can be typed when the opening times do not load', (
      tester,
    ) async {
      server.on(
        'GET /api/provider/appointments/a/open-times/',
        (_) => refuse(500, ''),
      );
      await openMove(tester);
      expect(find.text('Try again'), findsOneWidget);
      await tester.enterText(field('Or a time you agreed on'), '16:00');
      await tester.pumpAndSettle();
      await tester.tap(button(clock('Move to Wed 2 Dec, 4:00 PM')));
      await tester.pumpAndSettle();
      expect(sent()['starts_at'], iso(day(1, 16)));
    });

    testWidgets('closes with Esc', (tester) async {
      await openMove(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(MoveVisitPage), findsNothing);
    });

    testWidgets('keeps what is typed when the visits refresh', (tester) async {
      await openMove(tester);
      await tester.enterText(field('Or a time you agreed on'), '16:00');
      unawaited(server.office.visits.refresh());
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'Or a time you agreed on'), '16:00');
    });

    test('reads the usual ways to write a time', () {
      for (final (text, hour, minute) in [
        ('14:30', 14, 30),
        ('14.30', 14, 30),
        ('14h30', 14, 30),
        ('14h', 14, 0),
        ('9', 9, 0),
        (' 9:05 ', 9, 5),
        ('2:30 pm', 14, 30),
        ('2 PM', 14, 0),
        ('2:30 p.m.', 14, 30),
        ('12 am', 0, 0),
        ('12:15pm', 12, 15),
      ]) {
        expect(parseTime(text), (hour: hour, minute: minute), reason: text);
      }
      for (final text in ['', '24:00', '9:60', '13 pm', '0 am', 'x', '9:5']) {
        expect(parseTime(text), isNull, reason: text);
      }
    });
  });

  group('the week', () {
    testWidgets('is a grid with visits and busy times at their hours', (
      tester,
    ) async {
      server.add('a', at: day(1, 10), status: 'confirmed');
      server.add('b', at: day(1, 11), status: 'confirmed', patient: 'Ben S.');
      server.add('c', at: day(3, 19), status: 'confirmed', patient: 'Cy T.');
      server.addBusy(day(1, 12), day(1, 13));
      server.addBusy(day(4, 20), day(5, 2));
      await open(tester);
      expect(find.byType(WeekGrid), findsOneWidget);
      expect(find.text('30 Nov to 6 Dec'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Today, Tuesday 1 December'),
        findsOneWidget,
      );

      Rect at(String label) => tester.getRect(dayButton(label));
      final ann = at('Ann Example');
      final ben = at('Ben S.');
      final cy = at('Cy T.');
      expect(ben.left, ann.left);
      expect(ben.top - ann.top, closeTo(72, 0.1));
      expect(cy.left, greaterThan(ann.right));
      expect(cy.top - ann.top, closeTo(9 * 72, 0.1));
      final busy = tester.getRect(
        find.bySemanticsLabel(RegExp('^Busy in your own calendar')).first,
      );
      expect(busy.top - ann.top, closeTo(2 * 72, 0.1));
    });

    testWidgets('asks for one week and moves between weeks', (tester) async {
      server.add('a', at: day(7, 10), status: 'confirmed');
      await open(tester);
      final first = server
          .sent('GET /api/provider/appointments/')
          .map((request) => request.url.queryParameters)
          .firstWhere((query) => query['status'] == null);
      expect(DateTime.parse(first['from']!), day(-1).toUtc());
      expect(DateTime.parse(first['to']!), day(6).toUtc());
      expect(dayButton('Ann Example'), findsNothing);

      await tapOn(tester, iconAction('Next week'));
      expect(find.text('7 to 13 Dec'), findsOneWidget);
      expect(dayButton('Ann Example'), findsOneWidget);
      await tapOn(tester, iconAction('Previous week'));
      await tapOn(tester, iconAction('Previous week'));
      expect(find.text('23 to 29 Nov'), findsOneWidget);
      await tapText(tester, 'Today');
      expect(find.text('30 Nov to 6 Dec'), findsOneWidget);
    });

    testWidgets('is a list for each day on a phone', (tester) async {
      server.add('a', at: day(0, 16), status: 'confirmed');
      server.add('b', at: day(1, 9), status: 'confirmed', patient: 'Ben S.');
      server.addBusy(day(0, 17), day(0, 18));
      await open(tester, size: tallPhone);
      expect(find.byType(WeekGrid), findsNothing);
      expect(find.byType(DayButton), findsNWidgets(7));
      expect(find.text('Ann Example'), findsOneWidget);
      expect(find.text('Busy'), findsOneWidget);
      expect(find.text('Ben S.'), findsNothing);
      expect(dayButton('Wednesday 2 December, has visits'), findsOneWidget);
      await tapOn(tester, dayButton('Wednesday 2 December'));
      expect(find.text('Ben S.'), findsOneWidget);
      expect(find.text('Busy'), findsNothing);
      await tapOn(tester, dayButton('Friday 4 December'));
      expect(find.text('No visits on Fri 4 Dec.'), findsOneWidget);
    });

    testWidgets('stays on the chosen day when it was scrolled out of view', (
      tester,
    ) async {
      for (var i = 1; i < 9; i++) {
        server.add('r$i', at: day(1, 8 + i), patient: 'Patient $i');
      }
      server.add('a', at: day(10, 10), status: 'confirmed');
      await open(tester, size: phone);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      Future<void> scroll(double Function() to) async {
        // Twice, as the length is a guess until the end was built.
        for (var i = 0; i < 2; i++) {
          page.jumpTo(to());
          await tester.pumpAndSettle();
        }
      }

      await scroll(() => page.maxScrollExtent);
      await tapOn(tester, iconAction('Next week'));
      await tapOn(tester, dayButton('Friday 11 December'));
      expect(find.text('Ann Example'), findsOneWidget);
      await scroll(() => 0);
      expect(find.byType(DayButton), findsNothing);
      await scroll(() => page.maxScrollExtent);
      expect(find.text('Ann Example'), findsOneWidget);
    });

    for (final (status, at, actions) in [
      ('confirmed', day(1, 10), ['Another time', 'Cancel visit']),
      ('confirmed', day(0, 14, 45), ['Done', 'Did not come']),
      ('requested', day(0, 10), <String>[]),
      ('completed', day(0, 10), <String>[]),
      ('no_show', day(0, 10), <String>[]),
      ('cancelled', day(1, 10), <String>[]),
    ]) {
      testWidgets('a $status visit at $at offers $actions', (tester) async {
        server.add('a', at: at, status: status, cancelledBy: 'patient');
        await open(tester, size: laptop);
        await tapOn(tester, dayButton('Ann Example').last);
        final all = [
          'Confirm',
          'Another time',
          'Decline',
          'Cancel visit',
          'Done',
          'Did not come',
        ];
        final sheet = find.byWidgetPredicate(
          (widget) => widget is Pressable && widget.semanticLabel == 'Close',
        );
        expect(sheet, findsOneWidget);
        expect([
          for (final label in all)
            if (button(label).evaluate().isNotEmpty) label,
        ], actions);
        if (status == 'cancelled') {
          expect(find.text('Cancelled by the patient'), findsOneWidget);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
      });
    }

    testWidgets('a visit that started is marked done, or not come', (
      tester,
    ) async {
      server.add('a', at: day(0, 14), status: 'confirmed');
      server.add('b', at: day(0, 13), status: 'confirmed', patient: 'Ben S.');
      await open(tester);
      await tapOn(tester, dayButton('Ann Example'));
      await tapOn(tester, button('Done'));
      expect(server.sent(path('a', 'complete')), hasLength(1));
      expect(find.text('Completed'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tapOn(tester, dayButton('Ben S.'));
      await tapOn(tester, button('Did not come'));
      expect(server.sent(path('b', 'no-show')), isEmpty);
      await tester.tap(
        find.widgetWithText(CupertinoDialogAction, 'Did not come'),
      );
      await tester.pumpAndSettle();
      expect(server.sent(path('b', 'no-show')), hasLength(1));
      expect(find.text('Did not come'), findsOneWidget);
    });

    testWidgets('an open visit follows the server', (tester) async {
      server.add('a', at: day(1, 10), status: 'confirmed');
      await open(tester);
      await tapOn(tester, dayButton('Ann Example'));
      expect(button('Cancel visit'), findsOneWidget);
      server.visits.single
        ..['status'] = 'cancelled'
        ..['cancelled_by'] = 'patient';
      unawaited(server.office.visits.refresh());
      await tester.pumpAndSettle();
      expect(find.text('Cancelled by the patient'), findsOneWidget);
      expect(button('Cancel visit'), findsNothing);
    });

    testWidgets('keeps what was loaded when a refresh fails', (tester) async {
      server.add('a', at: day(1, 10));
      await open(tester);
      final answer = server.answers['GET /api/provider/appointments/']!;
      server.on('GET /api/provider/appointments/', (_) => refuse(500, ''));
      unawaited(server.office.visits.refresh());
      await tester.pumpAndSettle();
      expect(find.text('Ann Example'), findsWidgets);
      expect(
        find.textContaining(clock('This is from 3:00 PM.')),
        findsOneWidget,
      );
      server.on('GET /api/provider/appointments/', answer);
      await tapText(tester, 'Try again');
      expect(find.textContaining('This is from'), findsNothing);
    });

    testWidgets('says so when nothing could be loaded', (tester) async {
      server.add('a', at: day(1, 10));
      final answer = server.answers['GET /api/provider/appointments/']!;
      server.on('GET /api/provider/appointments/', (_) => refuse(500, ''));
      await open(tester);
      expect(find.text('No requests right now.'), findsNothing);
      server.on('GET /api/provider/appointments/', answer);
      await tapText(tester, 'Try again');
      expect(find.text('Ann Example'), findsWidgets);
    });
  });

  test('an older answer does not undo a newer one', () async {
    var status = 'requested';
    final slow = Completer<void>();
    var isFirst = true;
    Map<String, Object?> row(String status) =>
        (VisitServer()..add('a', at: day(1, 10), status: status)).visits.single;
    final api = ApiClient(
      config: const ApiConfig(baseUrl: 'http://server.test'),
      client: MockClient((request) async {
        Object body;
        if (request.url.path.endsWith('/confirm/')) {
          body = row(status = 'confirmed');
        } else if (request.url.path.endsWith('/busy/')) {
          body = {'results': <Object>[]};
        } else {
          final wanted = request.url.queryParameters['status'];
          body = {
            'results': [if (wanted == null || wanted == status) row(status)],
          };
          if (isFirst) await slow.future;
        }
        return http.Response(jsonEncode(body), 200);
      }),
    );
    final visits = VisitsController(
      ProviderRepository(api: api),
      server.office.session,
      () => officeNow,
    );
    final first = visits.refresh();
    await pumpEventQueue();
    isFirst = false;
    await visits.confirm(ClinicVisit.fromRow(row('requested')));
    slow.complete();
    await first;
    await pumpEventQueue();
    expect(visits.requests, isEmpty);
    expect(visits.shown!.visits.single.status, AppointmentStatus.confirmed);
    visits.dispose();
  });

  group('get found by patients', () {
    testWidgets('shows both steps and opens their tabs', (tester) async {
      server.listing['is_listed'] = false;
      server.listing['google_reviews'] = 3;
      server.services = [serviceRow('s1', published: false)];
      await open(tester);
      expect(
        find.text('You need more than 5 reviews there. 3 reviews so far.'),
        findsOneWidget,
      );
      await tapText(tester, 'Add a service');
      await tapText(tester, 'Connect Google Business');
      expect(opened, ['services', 'profile']);
      expect(find.text('Done'), findsNothing);
    });

    testWidgets('ticks what is done', (tester) async {
      server.listing['is_listed'] = false;
      await open(tester);
      expect(find.text('Done'), findsOneWidget);
      expect(find.textContaining('None counted so far.'), findsOneWidget);
    });

    testWidgets('is gone once both are done', (tester) async {
      await open(tester);
      expect(find.byType(FoundCard), findsNothing);
    });
  });

  group('time zones', () {
    testWidgets('that differ are said', (tester) async {
      setDeviceZone(tester, 'America/New_York');
      await open(tester);
      expect(
        find.text(
          'Times are shown in America/New York, the time zone of this device. '
          'Your profile says Africa/Casablanca.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('that are the same are not', (tester) async {
      setDeviceZone(tester, 'Africa/Casablanca');
      await open(tester);
      expect(find.textContaining('Times are shown in'), findsNothing);
    });
  });

  group('lays out', () {
    setUp(() {
      setUpFullOffice(server);
    });

    onEveryScreen('the visits', (tester, pump) async {
      await load();
      await pump(screen());
      await scrollThrough(tester);
    });

    onEveryScreen('a visit, its note and another time', (tester, pump) async {
      await load();
      await pump(screen());
      await scrollToAndTap(tester, button('Decline'));
      expect(find.text('Keep it'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      await scrollToAndTap(tester, button('Another time'));
      await scrollThrough(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      if (find.byType(WeekGrid).evaluate().isEmpty) {
        await scrollToAndTap(tester, find.text('Cy Placeholder'));
      } else {
        await tapOn(tester, dayButton('Cy Placeholder').last);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
