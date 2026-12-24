import 'package:flutter/foundation.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:patient_app/app/formats.dart';
import 'package:patient_app/app/home_shell.dart';
import 'package:patient_app/app/nav_rail.dart';
import 'package:patient_app/data/medicine_controller.dart';
import 'package:patient_app/features/discover/discover_screen.dart';
import 'package:patient_app/features/home/home_screen.dart';
import 'package:patient_app/features/home/widgets/adherence_ring.dart';
import 'package:patient_app/features/home/widgets/next_dose_card.dart';
import 'package:patient_app/features/profile/profile_screen.dart';
import 'package:patient_app/features/provider/provider_page.dart';
import 'package:patient_app/features/records/records_screen.dart';

import 'fake_server.dart';

Future<MedicineController> _loaded([
  DateTime Function() clock = morning,
]) async {
  final medicines = accountFor(FakeServer(clock: clock)).medicines;
  await medicines.load();
  return medicines;
}

void main() {
  group('HomeShell', () {
    testWidgets('boots with the Today tab', (tester) async {
      await pumpScreen(tester, shellFor(FakeServer()));
      expect(find.text('Today'), findsWidgets);
    });

    testWidgets('switches tabs', (tester) async {
      await pumpScreen(tester, shellFor(FakeServer()));
      await tester.tap(find.text('Records').last);
      await tester.pumpAndSettle();

      expect(find.text('Conditions'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    // The original backdrop animated forever, so the phone redrew every blurred
    // card on every frame while idle.
    testWidgets('draws no frames while idle', (tester) async {
      await pumpScreen(tester, shellFor(FakeServer()));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('builds a tab only when it is first opened', (tester) async {
      await pumpScreen(tester, shellFor(FakeServer()));
      expect(find.byType(DiscoverScreen, skipOffstage: false), findsNothing);

      await tester.tap(find.text('Discover').last);
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverScreen), findsOneWidget);
    });

    testWidgets('keeps content clear of the bars', (tester) async {
      resize(tester, const Size(390, 844));
      tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
      await pumpScreen(tester, shellFor(FakeServer()));

      final greeting = find.text('Tuesday, 15 September');
      expect(tester.getTopLeft(greeting).dy, greaterThanOrEqualTo(59 + 44));

      await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      final last = tester.getBottomLeft(find.text('Emergency home visit'));
      expect(last.dy, lessThan(844 - 34 - 64));
    });

    testWidgets('uses a side rail when wide, and keeps state across the '
        'change', (tester) async {
      resize(tester, const Size(390, 844));
      await pumpScreen(tester, shellFor(FakeServer()));
      expect(find.byType(NavRail), findsNothing);

      await tester.tap(find.text('Discover').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Ravi');
      await tester.pump(const Duration(milliseconds: 300));

      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.byType(NavRail), findsOneWidget);
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.text('Dr. Ravi Menon'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens notifications', (tester) async {
      await pumpScreen(tester, shellFor(FakeServer()));
      await tester.tap(find.byIcon(CupertinoIcons.bell));
      await tester.pumpAndSettle();
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Appointment confirmed'), findsOneWidget);
    });

    testWidgets('ink follows the device brightness', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      for (final (brightness, tokens) in [
        (Brightness.light, DocMeTokens.light),
        (Brightness.dark, DocMeTokens.dark),
      ]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await pumpScreen(tester, shellFor(FakeServer()));
        final name = tester.widget<Text>(
          find.text('Dr. Amara Osei', skipOffstage: false),
        );
        expect(name.style!.color, tokens.ink);
      }
    });
  });

  // Any overflow or layout error fails these.
  group('every tab lays out cleanly', () {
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
          await pumpScreen(
            tester,
            shellFor(FakeServer(), health: FakeHealth.full()),
            settings: await settingsWith({'docme.health_connected': true}),
          );

          for (final tab in AppTab.values) {
            await tester.tap(find.text(tab.label).last);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: tab.label);

            // Lists build lazily: scroll through to lay out every row.
            await tester.drag(
              find.byType(ListView).hitTestable().first,
              const Offset(0, -4000),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: tab.label);
          }
        });
      }
    }
  });

  group('HomeScreen', () {
    Future<Widget> screen({
      DateTime Function() clock = morning,
      ValueChanged<AppTab>? onOpenTab,
    }) async => HomeScreen(
      account: accountFor(FakeServer(clock: clock))..refresh(),
      health: await healthFor(await settingsWith()),
      onOpenTab: onOpenTab ?? (_) {},
    );

    testWidgets('renders without layout errors', (tester) async {
      await pumpScreen(tester, await screen());
      expect(find.text('Metformin 500 mg'), findsWidgets);
    });

    testWidgets('greets by time of day', (tester) async {
      for (final (hour, greeting) in [
        (7, 'Good morning, Joseph'),
        (14, 'Good afternoon, Joseph'),
        (21, 'Good evening, Joseph'),
        (2, 'Good evening, Joseph'),
      ]) {
        await pumpScreen(
          tester,
          await screen(clock: () => DateTime(2026, 9, 15, hour)),
        );
        expect(find.text(greeting), findsOneWidget);
      }
    });

    testWidgets('quick actions open their tabs', (tester) async {
      resize(tester, const Size(390, 1900));
      final opened = <AppTab>[];
      await pumpScreen(tester, await screen(onOpenTab: opened.add));
      await tester.tap(find.text('Find care'));
      await tester.tap(find.text('My records'));
      expect(opened, [AppTab.discover, AppTab.records]);
    });

    testWidgets('emergency card says that no request was sent', (tester) async {
      resize(tester, const Size(390, 1900));
      await pumpScreen(tester, await screen());
      await tester.tap(find.text('Emergency home visit'));
      await tester.pumpAndSettle();
      expect(find.text('No request was sent'), findsOneWidget);
    });
  });

  group('NextDoseCard', () {
    Widget card(MedicineController medicines) => ListenableBuilder(
      listenable: medicines,
      builder: (_, _) =>
          NextDoseCard(medicines: medicines, photos: FakePhotos()),
    );

    testWidgets('shows the next medication', (tester) async {
      await pumpScreen(tester, card(await _loaded()));
      expect(find.text('Metformin 500 mg'), findsOneWidget);
      expect(find.text('In 42 min'), findsOneWidget);
      expect(find.text('Taken'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
    });

    testWidgets('Taken logs the dose, moves on, and can be undone', (
      tester,
    ) async {
      final doses = await _loaded();
      final before = doses.adherence().taken;
      await pumpScreen(tester, card(doses));

      await tester.tap(find.text('Taken'));
      await tester.pumpAndSettle();
      expect(doses.adherence().taken, before + 1);
      expect(find.text('Amlodipine 5 mg'), findsOneWidget);
      expect(find.text('Metformin 500 mg taken'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(doses.adherence().taken, before);
      expect(find.text('Metformin 500 mg'), findsOneWidget);
    });

    testWidgets('Skip is not counted as taken', (tester) async {
      final doses = await _loaded();
      final before = doses.adherence();
      await pumpScreen(tester, card(doses));
      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(doses.adherence().taken, before.taken);
      expect(doses.adherence().due, before.due + 1);
      expect(doses.today.first.isSkipped, isTrue);
    });

    testWidgets('says so when every dose is logged', (tester) async {
      await pumpScreen(
        tester,
        card(await _loaded(() => DateTime(2026, 9, 15, 22))),
      );
      expect(find.text('All doses logged'), findsOneWidget);
      expect(
        find.textContaining('Next is Metformin 500 mg, tomorrow at 8:00'),
        findsOneWidget,
      );
      expect(find.text('Taken'), findsNothing);
    });
  });

  group('MedicineController', () {
    test('starts a fresh list when the day changes', () async {
      var now = DateTime(2026, 9, 15, 23, 59);
      final doses = await _loaded(() => now);
      expect(doses.next, isNull);
      now = DateTime(2026, 9, 16, 0, 1);
      doses.tick();
      expect(doses.next?.dueAt.toLocal(), DateTime(2026, 9, 16, 8));
    });
  });

  test('formatDue', () {
    final now = DateTime(2026, 9, 15, 12);
    String due(Duration d) => formatDue(now.add(d), now);
    expect(due(const Duration(minutes: 42)), 'In 42 min');
    expect(due(const Duration(hours: 3)), 'In 3 h');
    expect(due(const Duration(hours: 3, minutes: 5)), 'In 3 h 5 min');
    expect(due(Duration.zero), 'Due now');
    expect(due(const Duration(minutes: -20)), 'Due 20 min ago');
  });

  group('AdherenceRing', () {
    testWidgets('renders a percentage', (tester) async {
      await pumpScreen(tester, const AdherenceRing(value: 0.94));
      expect(find.text('94%'), findsOneWidget);
    });

    testWidgets('clamps out-of-range values', (tester) async {
      await pumpScreen(tester, const AdherenceRing(value: 1.8));
      expect(find.text('100%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('DiscoverScreen', () {
    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(find.byType(CupertinoTextField).first, query);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    testWidgets('renders search and categories', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      expect(find.text('Cardiology'), findsWidgets);
      expect(find.text('Dermatology'), findsWidgets);
    });

    testWidgets('filters by search query', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      await search(tester, 'Ravi');
      expect(find.text('Dr. Ravi Menon'), findsOneWidget);
      expect(find.text('Dr. Amara Osei'), findsNothing);
    });

    testWidgets('searches clinics, and ignores stray spaces', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      await search(tester, ' northgate ');
      expect(find.text('Dr. Lena Fischer'), findsOneWidget);
      expect(find.text('1 result'), findsOneWidget);
    });

    testWidgets('filters by category', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      await tester.tap(find.text('Dermatology'));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Ravi Menon'), findsOneWidget);
      expect(find.text('Dr. Amara Osei'), findsNothing);
    });

    testWidgets('clears filters from the empty state', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      await search(tester, 'nobody');
      expect(find.text('No matches'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.text('3 results'), findsOneWidget);
    });

    testWidgets('opens a provider', (tester) async {
      await pumpScreen(
        tester,
        DiscoverScreen(account: accountFor(FakeServer())),
      );
      await tester.tap(find.text('Dr. Amara Osei'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderPage), findsOneWidget);
      expect(find.text('Testimonials'), findsOneWidget);
    });
  });

  group('DiscoverScreen and the server', () {
    testWidgets('waits for a pause in typing before asking', (tester) async {
      final server = FakeServer();
      await pumpScreen(tester, DiscoverScreen(account: accountFor(server)));
      server.requests.clear();
      for (final text in ['r', 'ra', 'rav', 'ravi']) {
        await tester.enterText(find.byType(CupertinoTextField), text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(server.requests.map((r) => r.url.query), ['q=ravi']);
    });

    testWidgets('says what went wrong, and can try again', (tester) async {
      final server = FakeServer()
        ..intercept = (_) => throw http.ClientException('down');
      await pumpScreen(tester, DiscoverScreen(account: accountFor(server)));
      expect(find.textContaining('Could not reach the server'), findsOneWidget);

      server.intercept = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('3 results'), findsOneWidget);
      expect(find.text('Dermatology'), findsOneWidget);
    });

    testWidgets('works out distance on the device', (tester) async {
      resize(tester, const Size(390, 1400));
      final server = FakeServer();
      var allowed = false;
      final account = accountFor(
        server,
        // About 1.1 km south of every clinic.
        locate: ({required ask}) async =>
            ask && allowed ? (latitude: 0.3036, longitude: 32.5811) : null,
      );
      await pumpScreen(tester, DiscoverScreen(account: account));
      expect(find.textContaining(' km'), findsNothing);

      await tester.tap(find.text('Show distances'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t find your location'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      allowed = true;
      await tester.tap(find.text('Show distances'));
      await tester.pumpAndSettle();
      expect(find.text('1.1 km'), findsNWidgets(3));
      expect(find.text('Show distances'), findsNothing);
      for (final request in server.requests) {
        expect('${request.url}${request.body}', isNot(contains('0.3036')));
      }
    });
  });

  group('RecordsScreen', () {
    Future<Widget> screen() async => RecordsScreen(
      account: accountFor(FakeServer())..refresh(),
      health: await healthFor(await settingsWith()),
    );

    testWidgets('prompts for health sync', (tester) async {
      resize(tester, const Size(390, 1400));
      await pumpScreen(tester, await screen());
      expect(find.text('Connect Health Connect'), findsOneWidget);
    });

    testWidgets('switches record categories', (tester) async {
      await pumpScreen(tester, await screen());
      await tester.tap(find.text('Allergies').last);
      await tester.pumpAndSettle();

      expect(find.text('Penicillin'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ProfileScreen', () {
    Future<Widget> screen() async => ProfileScreen(
      account: accountFor(FakeServer())..refresh(),
      health: await healthFor(await settingsWith()),
    );

    testWidgets('renders identity, insurance and data controls', (
      tester,
    ) async {
      resize(tester, const Size(390, 1400));
      await pumpScreen(tester, await screen());
      expect(find.text('Joseph Kato'), findsOneWidget);
      expect(find.text('Insurance'), findsOneWidget);
      expect(find.text('Export health records'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('offers only the health app this device has', (tester) async {
      resize(tester, const Size(390, 1400));
      await pumpScreen(tester, await screen());
      final expected = switch (defaultTargetPlatform) {
        TargetPlatform.iOS => (apple: 1, google: 0),
        TargetPlatform.android => (apple: 0, google: 1),
        _ => (apple: 0, google: 0),
      };
      expect(find.text('Connect Apple Health'), findsNWidgets(expected.apple));
      expect(
        find.text('Connect Health Connect'),
        findsNWidgets(expected.google),
      );
    }, variant: TargetPlatformVariant.all());
  });
}
