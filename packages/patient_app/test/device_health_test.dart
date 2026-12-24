import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:patient_app/data/device_health.dart';
import 'package:patient_app/data/health_source.dart';

HealthSample at(DateTime time, double value) => (time: time, value: value);
HealthSpan span(DateTime start, DateTime end) => (start: start, end: end);

/// Days as `day: low-high`, short enough to compare as a list.
List<String> text(List<DayReading>? readings) => [
  for (final r in readings ?? const <DayReading>[])
    '${r.day.month}/${r.day.day}: '
        '${r.low.toStringAsFixed(1)}-${r.high.toStringAsFixed(1)}',
];

HealthDataPoint point(
  HealthDataType type,
  DateTime from,
  num value, {
  DateTime? to,
  HealthDataUnit? unit,
}) => HealthDataPoint(
  uuid: '$type$from',
  value: NumericHealthValue(numericValue: value),
  type: type,
  unit: unit ?? HealthDataUnit.NO_UNIT,
  dateFrom: from,
  dateTo: to ?? from,
  sourcePlatform: HealthPlatformType.googleHealthConnect,
  sourceDeviceId: '',
  sourceId: '',
  sourceName: '',
);

class FakeHealth extends Health {
  HealthConnectSdkStatus? status = HealthConnectSdkStatus.sdkAvailable;

  /// Null is what Apple Health answers.
  Set<HealthDataType>? granted = {};
  Set<HealthDataType> grantOnRequest = {};
  Set<HealthDataType> failing = {};
  List<HealthDataPoint> points = [];

  List<HealthDataType>? requested;
  final List<HealthDataType> read = [];
  bool openedStore = false;

  @override
  Future<HealthConnectSdkStatus?> getHealthConnectSdkStatus() async => status;

  @override
  Future<void> installHealthConnect() async => openedStore = true;

  @override
  Future<bool?> hasPermissions(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async => granted?.containsAll(types);

  @override
  Future<bool> requestAuthorization(
    List<HealthDataType> types, {
    List<HealthDataAccess>? permissions,
  }) async {
    expect(permissions, isNull, reason: 'null asks to read, never to write');
    requested = types;
    granted?.addAll(grantOnRequest);
    return granted == null || grantOnRequest.isNotEmpty;
  }

  List<HealthDataPoint> _answer(List<HealthDataType> types) {
    read.addAll(types);
    if (types.any(failing.contains)) throw StateError('broken');
    return [
      for (final p in points)
        if (types.contains(p.type)) p,
    ];
  }

  @override
  Future<List<HealthDataPoint>> getHealthDataFromTypes({
    required List<HealthDataType> types,
    Map<HealthDataType, HealthDataUnit>? preferredUnits,
    required DateTime startTime,
    required DateTime endTime,
    List<RecordingMethod> recordingMethodsToFilter = const [],
  }) async => _answer(types);

  @override
  Future<List<HealthDataPoint>> getHealthIntervalDataFromTypes({
    required DateTime startDate,
    required DateTime endDate,
    required List<HealthDataType> types,
    required int interval,
    List<RecordingMethod> recordingMethodsToFilter = const [],
  }) async => _answer(types);
}

void main() {
  group('grouping by day', () {
    test('range goes from lowest to highest, oldest day first', () {
      expect(
        text(
          dailyRange([
            at(DateTime(2026, 3, 2, 0, 0), 70),
            at(DateTime(2026, 3, 1, 23, 59), 64),
            at(DateTime(2026, 3, 1, 8), 121),
            at(DateTime(2026, 3, 1, 9), 80),
          ]),
        ),
        ['3/1: 64.0-121.0', '3/2: 70.0-70.0'],
      );
      expect(dailyRange([]), isEmpty);
    });

    test('UTC times count for the local day', () {
      final time = DateTime(2026, 3, 1, 0, 30);
      expect(
        dailyRange([at(time.toUtc(), 60)]).single.day,
        DateTime(2026, 3, 1),
      );
    });

    test('totals leave out days that only have zeros', () {
      expect(
        text(
          dailyTotal([
            at(DateTime(2026, 3, 1), 4000),
            at(DateTime(2026, 3, 2), 0),
            at(DateTime(2026, 3, 3), 10),
          ]),
        ),
        ['3/1: 0.0-4000.0', '3/3: 0.0-10.0'],
      );
    });

    test('blood pressure is averaged and needs both values', () {
      expect(
        text(
          dailyBloodPressure(
            systolic: [
              at(DateTime(2026, 3, 1, 8), 120),
              at(DateTime(2026, 3, 1, 20), 130),
              at(DateTime(2026, 3, 2, 8), 118),
            ],
            diastolic: [
              at(DateTime(2026, 3, 1, 8), 78),
              at(DateTime(2026, 3, 1, 20), 82),
              at(DateTime(2026, 3, 3, 8), 75),
            ],
          ),
        ),
        ['3/1: 80.0-125.0'],
      );
    });

    test('mg/dL becomes mmol/L', () {
      expect(mgPerDlToMmolPerL(100), closeTo(5.55, 0.005));
    });
  });

  group('sleep', () {
    test('counts for the day of waking up', () {
      expect(
        text(
          dailySleep([
            span(DateTime(2026, 3, 1, 23), DateTime(2026, 3, 2, 7)),
            span(DateTime(2026, 3, 3, 1), DateTime(2026, 3, 3, 7, 30)),
          ]),
        ),
        ['3/2: 0.0-8.0', '3/3: 0.0-6.5'],
      );
    });

    test('counts time that two sources report once', () {
      expect(
        text(
          dailySleep([
            span(DateTime(2026, 3, 1, 23, 30), DateTime(2026, 3, 2, 7, 30)),
            span(DateTime(2026, 3, 1, 23), DateTime(2026, 3, 2, 7)),
            span(DateTime(2026, 3, 2, 1), DateTime(2026, 3, 2, 2)),
          ]),
        ),
        ['3/2: 0.0-8.5'],
      );
    });

    test('a stage that ends before midnight belongs to the night', () {
      expect(
        text(
          dailySleep([
            span(DateTime(2026, 3, 1, 22), DateTime(2026, 3, 1, 23)),
            span(DateTime(2026, 3, 1, 23, 30), DateTime(2026, 3, 2, 6)),
          ]),
        ),
        ['3/2: 0.0-7.5'],
      );
    });

    test('a nap adds to its own day', () {
      expect(
        text(
          dailySleep([
            span(DateTime(2026, 3, 1, 0), DateTime(2026, 3, 1, 7)),
            span(DateTime(2026, 3, 1, 14), DateTime(2026, 3, 1, 15)),
            span(DateTime(2026, 3, 1, 23), DateTime(2026, 3, 2, 6)),
          ]),
        ),
        ['3/1: 0.0-8.0', '3/2: 0.0-7.0'],
      );
    });

    test('time awake is taken out, wherever it lies', () {
      final night = span(DateTime(2026, 3, 1, 23), DateTime(2026, 3, 2, 7));
      List<String> without(List<HealthSpan> awake) =>
          text(dailySleep([night], awake: awake));

      expect(
        without([
          span(DateTime(2026, 3, 1, 22, 30), DateTime(2026, 3, 1, 23, 30)),
          span(DateTime(2026, 3, 2, 3), DateTime(2026, 3, 2, 3, 30)),
          span(DateTime(2026, 3, 2, 3), DateTime(2026, 3, 2, 3, 15)),
          span(DateTime(2026, 3, 2, 6, 30), DateTime(2026, 3, 2, 8)),
          span(DateTime(2026, 3, 2, 12), DateTime(2026, 3, 2, 13)),
        ]),
        ['3/2: 0.0-6.5'],
      );
      expect(without([night]), isEmpty);
    });
  });

  // Holds in every time zone; one with clock changes is what tests it.
  test('runs of equal days cover every midnight of two years', () {
    final first = DateTime(2026);
    final last = DateTime(2027, 12, 31);
    final midnights = <DateTime>[
      for (final run in equalDayRuns(first, last))
        for (
          var start = run.start;
          start.isBefore(run.end);
          start = start.add(run.day)
        )
          start,
    ];
    expect(midnights, [for (var i = 0; i < 730; i++) DateTime(2026, 1, 1 + i)]);
  });

  group('DeviceHealth', () {
    late FakeHealth plugin;
    late DeviceHealth health;
    final day = DateTime(2026, 3, 2);

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      plugin = FakeHealth();
      health = DeviceHealth(health: plugin);
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('access follows Health Connect', () async {
      expect(await health.access(), HealthAccess.notAllowed);

      plugin.granted = {HealthDataType.WEIGHT};
      expect(await health.access(), HealthAccess.allowed);

      plugin.status =
          HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired;
      expect(await health.access(), HealthAccess.needsInstall);

      plugin.status = HealthConnectSdkStatus.sdkUnavailable;
      expect(await health.access(), HealthAccess.unsupported);

      plugin.status = null;
      expect(await health.access(), HealthAccess.unsupported);
    });

    test('no health app outside Android and iPhone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await health.access(), HealthAccess.unsupported);
      expect(await health.request(), isFalse);
      expect(plugin.requested, isNull);
    });

    test('request opens the store when Health Connect is missing', () async {
      plugin.status =
          HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired;
      expect(await health.request(), isFalse);
      expect(plugin.openedStore, isTrue);
      expect(plugin.requested, isNull);
    });

    test('request is true when at least one metric is allowed', () async {
      expect(await health.request(), isFalse);
      expect(plugin.requested, contains(HealthDataType.STEPS));

      plugin.grantOnRequest = {HealthDataType.STEPS};
      expect(await health.request(), isTrue);

      // Refusing the rest later does not take back the steps.
      plugin.grantOnRequest = {};
      expect(await health.request(), isTrue);
    });

    test('allowing only steps gives steps and reads nothing else', () async {
      plugin
        ..granted = {HealthDataType.STEPS}
        ..points = [
          point(HealthDataType.STEPS, day, 5000),
          point(HealthDataType.WEIGHT, day, 70),
        ];
      final readings = await health.read(from: day, to: day);
      expect(readings.keys, [HealthMetric.steps]);
      expect(text(readings[HealthMetric.steps]), ['3/2: 0.0-5000.0']);
      expect(plugin.read, [HealthDataType.STEPS]);
    });

    test('a failing metric does not lose the others', () async {
      plugin
        ..granted = HealthDataType.values.toSet()
        ..failing = {HealthDataType.HEART_RATE}
        ..points = [
          point(HealthDataType.HEART_RATE, day, 60),
          point(HealthDataType.WEIGHT, day, 70),
        ];
      final readings = await health.read(from: day, to: day);
      expect(readings.keys, [HealthMetric.weight]);
    });

    test('days outside the range are left out', () async {
      plugin
        ..granted = HealthDataType.values.toSet()
        ..points = [
          for (var i = -2; i <= 2; i++)
            point(HealthDataType.WEIGHT, DateTime(2026, 3, 2 + i, 8), 70 + i),
          point(
            HealthDataType.SLEEP_SESSION,
            DateTime(2026, 3, 1, 23),
            0,
            to: DateTime(2026, 3, 2, 7),
          ),
          // The night after the last day, which ends on the day after it.
          point(
            HealthDataType.SLEEP_SESSION,
            DateTime(2026, 3, 2, 22),
            0,
            to: DateTime(2026, 3, 3, 7),
          ),
        ];
      final readings = await health.read(
        from: DateTime(2026, 3, 1, 15),
        to: DateTime(2026, 3, 2, 15),
      );
      expect(text(readings[HealthMetric.weight]), [
        '3/1: 69.0-69.0',
        '3/2: 70.0-70.0',
      ]);
      expect(text(readings[HealthMetric.sleep]), ['3/2: 0.0-8.0']);
    });

    test('Android takes the time awake out of a session', () async {
      plugin
        ..granted = {HealthDataType.SLEEP_SESSION}
        ..points = [
          point(
            HealthDataType.SLEEP_SESSION,
            DateTime(2026, 3, 1, 23),
            0,
            to: DateTime(2026, 3, 2, 7),
          ),
          point(
            HealthDataType.SLEEP_AWAKE,
            DateTime(2026, 3, 2, 3),
            0,
            to: DateTime(2026, 3, 2, 4),
          ),
        ];
      final readings = await health.read(from: day, to: day);
      expect(text(readings[HealthMetric.sleep]), ['3/2: 0.0-7.0']);
    });

    test('iPhone reads everything and only counts time asleep', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      HealthDataPoint stage(HealthDataType type, int from, int to) => point(
        type,
        DateTime(2026, 3, 2, from),
        0,
        to: DateTime(2026, 3, 2, to),
      );
      plugin
        ..granted = null
        ..points = [
          stage(HealthDataType.SLEEP_IN_BED, 0, 9),
          stage(HealthDataType.SLEEP_LIGHT, 1, 3),
          stage(HealthDataType.SLEEP_AWAKE, 3, 4),
          stage(HealthDataType.SLEEP_DEEP, 4, 6),
          stage(HealthDataType.SLEEP_REM, 6, 7),
          stage(HealthDataType.SLEEP_ASLEEP, 6, 8),
          point(
            HealthDataType.BLOOD_GLUCOSE,
            DateTime(2026, 3, 2, 8),
            90,
            unit: HealthDataUnit.MILLIGRAM_PER_DECILITER,
          ),
        ];

      expect(await health.access(), HealthAccess.notAllowed);
      expect(await health.request(), isTrue);
      expect(
        plugin.requested!.toSet().difference(dataTypeKeysIOS.toSet()),
        isEmpty,
      );

      final readings = await health.read(from: day, to: day);
      expect(readings.keys, [HealthMetric.sleep, HealthMetric.glucose]);
      expect(text(readings[HealthMetric.sleep]), ['3/2: 0.0-6.0']);
      expect(text(readings[HealthMetric.glucose]), ['3/2: 5.0-5.0']);
    });
  });
}
