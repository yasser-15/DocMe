import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

import 'health_source.dart';

typedef HealthSample = ({DateTime time, double value});
typedef HealthSpan = ({DateTime start, DateTime end});

/// Sleep that resumes within this time still belongs to the same night, so the
/// part before midnight counts for the day of waking up.
const _sameNight = Duration(hours: 2);

DateTime _dayOf(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// Not `add(Duration(days: n))`: a day has 23 or 25 hours when clocks change.
DateTime _addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

Map<DateTime, List<double>> _valuesByDay(Iterable<HealthSample> samples) {
  final days = <DateTime, List<double>>{};
  for (final sample in samples) {
    (days[_dayOf(sample.time)] ??= []).add(sample.value);
  }
  return days;
}

List<DayReading> _sorted(Iterable<DayReading> readings) =>
    readings.toList()..sort((a, b) => a.day.compareTo(b.day));

double _sum(List<double> values) => values.reduce((a, b) => a + b);

/// Lowest to highest reading of each day.
List<DayReading> dailyRange(Iterable<HealthSample> samples) => _sorted([
  for (final MapEntry(key: day, value: values) in _valuesByDay(samples).entries)
    DayReading(
      day: day,
      low: values.reduce((a, b) => a < b ? a : b),
      high: values.reduce((a, b) => a > b ? a : b),
    ),
]);

/// Total of each day. Health Connect answers 0 for a day without readings, so
/// those days are left out.
List<DayReading> dailyTotal(Iterable<HealthSample> samples) => _sorted([
  for (final MapEntry(key: day, value: values) in _valuesByDay(samples).entries)
    if (_sum(values) > 0) DayReading(day: day, low: 0, high: _sum(values)),
]);

/// Mean diastolic to mean systolic, for days that have both.
List<DayReading> dailyBloodPressure({
  required Iterable<HealthSample> systolic,
  required Iterable<HealthSample> diastolic,
}) {
  final highs = _valuesByDay(systolic);
  return _sorted([
    for (final MapEntry(key: day, value: lows) in _valuesByDay(
      diastolic,
    ).entries)
      if (highs[day] case final highs?)
        DayReading(
          day: day,
          low: _sum(lows) / lows.length,
          high: _sum(highs) / highs.length,
        ),
  ]);
}

/// Hours of sleep by the day of waking up. Time reported by two sources counts
/// once, and time in [awake] does not count.
List<DayReading> dailySleep(
  Iterable<HealthSpan> asleep, {
  Iterable<HealthSpan> awake = const [],
}) {
  final spans = _without(_merged(asleep), _merged(awake));
  final hours = <HealthSample>[];
  var night = Duration.zero;
  for (final (i, span) in spans.indexed) {
    night += span.end.difference(span.start);
    if (i + 1 == spans.length ||
        spans[i + 1].start.difference(span.end) > _sameNight) {
      hours.add((
        time: span.end,
        value: night.inSeconds / Duration.secondsPerHour,
      ));
      night = Duration.zero;
    }
  }
  return dailyTotal(hours);
}

/// Oldest first, with overlapping and touching spans joined.
List<HealthSpan> _merged(Iterable<HealthSpan> spans) {
  final merged = <HealthSpan>[];
  for (final span
      in spans.toList()..sort((a, b) => a.start.compareTo(b.start))) {
    if (merged.isEmpty || span.start.isAfter(merged.last.end)) {
      merged.add(span);
    } else if (span.end.isAfter(merged.last.end)) {
      merged.last = (start: merged.last.start, end: span.end);
    }
  }
  return merged;
}

/// [spans] with [holes] cut out. Both come from [_merged].
List<HealthSpan> _without(List<HealthSpan> spans, List<HealthSpan> holes) {
  final left = <HealthSpan>[];
  for (final span in spans) {
    var start = span.start;
    for (final hole in holes) {
      if (!hole.end.isAfter(start) || !hole.start.isBefore(span.end)) continue;
      if (hole.start.isAfter(start)) left.add((start: start, end: hole.start));
      start = hole.end;
    }
    if (start.isBefore(span.end)) left.add((start: start, end: span.end));
  }
  return left;
}

/// Splits the days from [first] up to and including [last] into runs of equally
/// long days. The step totals come in slices of a fixed number of seconds,
/// which would drift off midnight across a clock change.
List<({DateTime start, DateTime end, Duration day})> equalDayRuns(
  DateTime first,
  DateTime last,
) {
  final runs = <({DateTime start, DateTime end, Duration day})>[];
  for (var day = _dayOf(first); !day.isAfter(last); day = _addDays(day, 1)) {
    final next = _addDays(day, 1);
    final length = next.difference(day);
    if (runs.isNotEmpty && runs.last.day == length) {
      runs.last = (start: runs.last.start, end: next, day: length);
    } else {
      runs.add((start: day, end: next, day: length));
    }
  }
  return runs;
}

double mgPerDlToMmolPerL(double value) => value / 18.0156;

/// Health Connect on Android, Apple Health on iPhone.
class DeviceHealth implements HealthSource {
  DeviceHealth({Health? health}) : _health = health ?? Health();

  final Health _health;

  static bool _runsOn(TargetPlatform platform) =>
      !kIsWeb && defaultTargetPlatform == platform;

  static bool get _isAndroid => _runsOn(TargetPlatform.android);
  static bool get _isIPhone => _runsOn(TargetPlatform.iOS);

  /// Health Connect has sessions with the waking moments inside; Apple Health
  /// has a separate sample for each stage.
  static List<HealthDataType> get _asleep => _isAndroid
      ? const [HealthDataType.SLEEP_SESSION]
      : const [
          HealthDataType.SLEEP_ASLEEP,
          HealthDataType.SLEEP_LIGHT,
          HealthDataType.SLEEP_DEEP,
          HealthDataType.SLEEP_REM,
        ];

  static const _awakeInSession = [
    HealthDataType.SLEEP_AWAKE,
    HealthDataType.SLEEP_AWAKE_IN_BED,
    HealthDataType.SLEEP_OUT_OF_BED,
  ];

  static List<HealthDataType> _typesOf(HealthMetric metric) => switch (metric) {
    HealthMetric.steps => const [HealthDataType.STEPS],
    HealthMetric.sleep => _asleep,
    HealthMetric.heartRate => const [HealthDataType.HEART_RATE],
    HealthMetric.bloodPressure => const [
      HealthDataType.BLOOD_PRESSURE_SYSTOLIC,
      HealthDataType.BLOOD_PRESSURE_DIASTOLIC,
    ],
    HealthMetric.glucose => const [HealthDataType.BLOOD_GLUCOSE],
    HealthMetric.weight => const [HealthDataType.WEIGHT],
  };

  /// Asked per metric: for a list, the plugin says no when one is missing.
  /// Apple Health does not tell (null), so there everything is read.
  Future<bool> _mayRead(HealthMetric metric) async =>
      await _health.hasPermissions(_typesOf(metric)) ?? true;

  @override
  Future<HealthAccess> access() async {
    if (_isIPhone) return HealthAccess.notAllowed;
    if (!_isAndroid) return HealthAccess.unsupported;
    switch (await _health.getHealthConnectSdkStatus()) {
      case HealthConnectSdkStatus.sdkAvailable:
        for (final metric in HealthMetric.values) {
          if (await _mayRead(metric)) return HealthAccess.allowed;
        }
        return HealthAccess.notAllowed;
      case HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired:
        return HealthAccess.needsInstall;
      // Android 8 (Health Connect needs 9), or a work profile.
      case HealthConnectSdkStatus.sdkUnavailable || null:
        return HealthAccess.unsupported;
    }
  }

  @override
  Future<bool> request() async {
    switch (await access()) {
      case HealthAccess.unsupported:
        return false;
      case HealthAccess.needsInstall:
        await _health.installHealthConnect();
        return false;
      case HealthAccess.notAllowed || HealthAccess.allowed:
        // No timeout: this waits for the user to decide.
        final answered = await _health.requestAuthorization([
          for (final metric in HealthMetric.values) ..._typesOf(metric),
        ]);
        // On iPhone that only says the screen was shown. After two refusals
        // Android shows no screen anymore and answers at once.
        return _isIPhone ? answered : await access() == HealthAccess.allowed;
    }
  }

  @override
  Future<Map<HealthMetric, List<DayReading>>> read({
    required DateTime from,
    required DateTime to,
  }) async {
    final first = _dayOf(from);
    final last = _dayOf(to);
    final readings = await Future.wait([
      for (final metric in HealthMetric.values)
        _readSafely(metric, first, last),
    ]);
    return {
      for (final (i, metric) in HealthMetric.values.indexed)
        if (readings[i].isNotEmpty) metric: readings[i],
    };
  }

  /// Empty when it fails, so that the other metrics are still shown.
  Future<List<DayReading>> _readSafely(
    HealthMetric metric,
    DateTime first,
    DateTime last,
  ) async {
    try {
      final readings = await _read(
        metric,
        first,
        last,
      ).timeout(const Duration(seconds: 30));
      return [
        for (final reading in readings)
          if (!reading.day.isBefore(first) && !reading.day.isAfter(last))
            reading,
      ];
    } catch (error) {
      // The type only: the message could hold readings.
      debugPrint('Reading ${metric.name} failed: ${error.runtimeType}');
      return const [];
    }
  }

  Future<List<DayReading>> _read(
    HealthMetric metric,
    DateTime first,
    DateTime last,
  ) async {
    if (!await _mayRead(metric)) return const [];
    final end = _addDays(last, 1);
    Future<List<HealthSample>> samples(HealthDataType type) async => [
      for (final point in await _points([type], first, end)) _sampleOf(point),
    ];

    switch (metric) {
      case HealthMetric.steps:
        return dailyTotal(await _steps(first, last));
      case HealthMetric.sleep:
        // A day more on both sides: the first night starts the evening before,
        // and the night after the last day must not count as sleep of that day.
        final start = _addDays(first, -1);
        final stop = _addDays(end, 1);
        return dailySleep(
          (await _points(_asleep, start, stop)).map(_spanOf),
          awake: _isAndroid
              ? (await _points(_awakeInSession, start, stop)).map(_spanOf)
              : const [],
        );
      case HealthMetric.heartRate:
        return dailyRange(await samples(HealthDataType.HEART_RATE));
      case HealthMetric.bloodPressure:
        return dailyBloodPressure(
          systolic: await samples(HealthDataType.BLOOD_PRESSURE_SYSTOLIC),
          diastolic: await samples(HealthDataType.BLOOD_PRESSURE_DIASTOLIC),
        );
      case HealthMetric.glucose:
        return dailyRange(await samples(HealthDataType.BLOOD_GLUCOSE));
      case HealthMetric.weight:
        return dailyRange(await samples(HealthDataType.WEIGHT));
    }
  }

  /// Totals made by the health app, which counts steps that both the phone and
  /// the watch recorded once. Not `getTotalStepsInInterval`: that one writes
  /// the step count to the device log.
  Future<List<HealthSample>> _steps(DateTime first, DateTime last) async => [
    for (final run in equalDayRuns(first, last))
      for (final point in await _health.getHealthIntervalDataFromTypes(
        startDate: run.start,
        endDate: run.end,
        types: const [HealthDataType.STEPS],
        interval: run.day.inSeconds,
      ))
        // Apple Health adds the slice that starts at the end.
        if (point.dateFrom.isBefore(run.end)) _sampleOf(point),
  ];

  Future<List<HealthDataPoint>> _points(
    List<HealthDataType> types,
    DateTime start,
    DateTime end,
  ) => _health.getHealthDataFromTypes(
    types: types,
    // The iPhone side of the plugin only knows mg/dL.
    preferredUnits: _isAndroid
        ? const {
            HealthDataType.BLOOD_GLUCOSE: HealthDataUnit.MILLIMOLES_PER_LITER,
          }
        : null,
    startTime: start,
    endTime: end,
  );

  static HealthSample _sampleOf(HealthDataPoint point) {
    final value = (point.value as NumericHealthValue).numericValue.toDouble();
    return (
      time: point.dateFrom,
      value: point.unit == HealthDataUnit.MILLIGRAM_PER_DECILITER
          ? mgPerDlToMmolPerL(value)
          : value,
    );
  }

  static HealthSpan _spanOf(HealthDataPoint point) =>
      (start: point.dateFrom, end: point.dateTo);
}
