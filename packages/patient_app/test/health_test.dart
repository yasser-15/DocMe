import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:patient_app/app/formats.dart';
import 'package:patient_app/data/health_controller.dart';
import 'package:patient_app/data/health_source.dart';
import 'package:patient_app/features/health/day_chart.dart';
import 'package:patient_app/features/health/health_section.dart';
import 'package:patient_app/features/health/metric_info.dart';
import 'package:patient_app/features/health/metric_page.dart';

import 'fake_server.dart';

const connected = {'docme.health_connected': true};

Future<HealthController> connectedTo(HealthSource source) async =>
    healthFor(await settingsWith(connected), source);

DayReading reading(double low, double high) =>
    DayReading(day: DateTime(2026, 9, 15), low: low, high: high);

void main() {
  group('HealthController', () {
    test('reads nothing until the user connects', () async {
      final settings = await settingsWith();
      final health = await healthFor(settings, FakeHealth.full());
      expect(health.isConnected, isFalse);
      expect(health.of(HealthMetric.steps), isEmpty);

      expect(await health.connect(), isTrue);
      expect(settings.healthConnected, isTrue);
      expect(health.of(HealthMetric.steps), hasLength(14));
    });

    test('stays disconnected when nothing was allowed', () async {
      final settings = await settingsWith();
      final health = await healthFor(
        settings,
        FakeHealth(onRequest: HealthAccess.notAllowed),
      );
      expect(await health.connect(), isFalse);
      expect(settings.healthConnected, isFalse);
    });

    test('forgets the readings when disconnected', () async {
      final settings = await settingsWith(connected);
      final health = await healthFor(settings, FakeHealth.full());
      expect(health.of(HealthMetric.weight), isNotEmpty);
      health.disconnect();
      expect(settings.healthConnected, isFalse);
      expect(health.of(HealthMetric.weight), isEmpty);
    });

    test('notices that the permission was taken back', () async {
      final source = FakeHealth.full();
      final health = await connectedTo(source);
      expect(health.isConnected, isTrue);
      source.granted = HealthAccess.notAllowed;
      await health.refresh();
      expect(health.isConnected, isFalse);
      expect(health.of(HealthMetric.steps), isEmpty);
    });
  });

  test('readings are written with their unit', () {
    expect(HealthMetric.steps.describe(reading(0, 6482)), '6,482 steps');
    expect(HealthMetric.sleep.describe(reading(0, 7.334)), '7 h 20 min');
    expect(HealthMetric.sleep.describe(reading(0, 7.999)), '8 h');
    expect(HealthMetric.heartRate.describe(reading(58, 121)), '58 to 121 bpm');
    expect(
      HealthMetric.bloodPressure.describe(reading(79.4, 123.6)),
      '124/79 mmHg',
    );
    expect(HealthMetric.weight.describe(reading(71.5, 71.5)), '71.5 kg');
  });

  test('a period is summarised by its average or its spread', () {
    expect(
      HealthMetric.steps.summarise([reading(0, 4000), reading(0, 6000)]),
      'Average 5,000 steps a day',
    );
    expect(
      HealthMetric.heartRate.summarise([reading(60, 90), reading(55, 121)]),
      'Between 55 and 121 bpm',
    );
    expect(
      HealthMetric.bloodPressure.summarise([
        reading(80, 120),
        reading(70, 130),
      ]),
      'Average 125/75 mmHg',
    );
    expect(
      HealthMetric.weight.summarise([reading(71.5, 71.5)]),
      'Always 71.5 kg',
    );
  });

  test('the scale has a few round values around the readings', () {
    expect(niceTicks(0, 6482), [0, 2500, 5000, 7500]);
    expect(niceTicks(58, 121), [50, 75, 100, 125]);
    for (final (low, high) in [
      (0.0, 0.4),
      (71.5, 71.5),
      (71.2, 71.9),
      (0.0, 23456.0),
      (3.9, 11.2),
      (0.0, 0.0),
    ]) {
      final ticks = niceTicks(low, high);
      expect(ticks.first, lessThanOrEqualTo(low));
      expect(ticks.last, greaterThanOrEqualTo(high));
      expect(ticks.length, inInclusiveRange(2, 6), reason: '$low to $high');
    }
  });

  group('on Today', () {
    Future<void> pump(WidgetTester tester, HealthController health) =>
        pumpScreen(
          tester,
          DocMePage(children: [HealthSection(health: health)]),
        );

    testWidgets('connects and shows a chart per metric', (tester) async {
      resize(tester, const Size(390, 1400));
      final health = await healthFor(
        await settingsWith(),
        FakeHealth.full(granted: HealthAccess.notAllowed),
      );
      await pump(tester, health);
      expect(find.byType(DayChart), findsNothing);

      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.byType(DayChart), findsNWidgets(HealthMetric.values.length));
      expect(find.text('124/79'), findsOneWidget);
      expect(find.text('mmHg, Today'), findsOneWidget);
    });

    testWidgets('says so when nothing was allowed', (tester) async {
      final health = await healthFor(
        await settingsWith(),
        FakeHealth(onRequest: HealthAccess.notAllowed),
      );
      await pump(tester, health);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Health Connect isn’t connected'), findsOneWidget);
    });

    testWidgets('leaves out metrics without readings', (tester) async {
      final health = await connectedTo(
        FakeHealth(
          granted: HealthAccess.allowed,
          readings: {
            HealthMetric.weight: [reading(71.5, 71.5)],
          },
        ),
      );
      await pump(tester, health);
      expect(find.text('Weight'), findsOneWidget);
      expect(find.text('Steps'), findsNothing);
    });

    testWidgets('explains why there is nothing to see', (tester) async {
      await pump(
        tester,
        await connectedTo(FakeHealth(granted: HealthAccess.allowed)),
      );
      expect(find.text('No readings yet'), findsOneWidget);
    });

    testWidgets('is absent where there is no health app', (tester) async {
      await pump(
        tester,
        await healthFor(
          await settingsWith(),
          FakeHealth(granted: HealthAccess.unsupported),
        ),
      );
      expect(find.text('Health'), findsNothing);
    });
  });

  group('MetricPage', () {
    Future<void> pump(WidgetTester tester, HealthMetric metric) async =>
        pumpScreen(
          tester,
          MetricPage(
            metric: metric,
            health: await connectedTo(FakeHealth.full()),
          ),
        );

    testWidgets('shows the day that is tapped, and lists them all', (
      tester,
    ) async {
      resize(tester, const Size(390, 1600));
      await pump(tester, HealthMetric.steps);
      expect(find.text('6,000 steps'), findsNWidgets(2));
      expect(find.text('Average 6,300 steps a day'), findsOneWidget);

      final chart = tester.getRect(find.byType(DayChart));
      await tester.tapAt(chart.centerLeft + const Offset(5, 0));
      await tester.pump();
      // Six days ago: once above the chart, once in the list.
      expect(find.text('6,600 steps'), findsNWidgets(2));
      expect(find.text(formatDay(DateTime(2026, 9, 9))), findsNWidgets(2));
    });

    testWidgets('covers 30 days', (tester) async {
      resize(tester, const Size(390, 1600));
      await pump(tester, HealthMetric.heartRate);
      expect(find.text('58 to 121 bpm'), findsNWidgets(8));
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(find.text('58 to 121 bpm'), findsNWidgets(15));
      expect(find.text('Last 30 days'), findsOneWidget);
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
          for (final metric in HealthMetric.values) {
            await pump(tester, metric);
            await tester.drag(find.byType(ListView), const Offset(0, -4000));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: metric.name);
          }
          // Not connected.
          await pumpScreen(
            tester,
            DocMePage(
              children: [
                HealthSection(health: await healthFor(await settingsWith())),
              ],
            ),
          );
        });
      }
    }
  });

  test('recent days have names', () {
    final now = DateTime(2026, 9, 15, 7);
    expect(formatRecentDay(DateTime(2026, 9, 15), now), 'Today');
    expect(formatRecentDay(DateTime(2026, 9, 14, 23), now), 'Yesterday');
    expect(
      formatRecentDay(DateTime(2026, 9, 13), now),
      DateFormat('EEE d MMM').format(DateTime(2026, 9, 13)),
    );
  });
}
