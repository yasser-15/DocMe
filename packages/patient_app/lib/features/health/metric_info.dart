import 'dart:math' as math;

import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../data/health_source.dart';

/// How each metric is named, coloured and written.
extension MetricInfo on HealthMetric {
  String get label => switch (this) {
    HealthMetric.steps => 'Steps',
    HealthMetric.sleep => 'Sleep',
    HealthMetric.heartRate => 'Heart rate',
    HealthMetric.bloodPressure => 'Blood pressure',
    HealthMetric.glucose => 'Blood glucose',
    HealthMetric.weight => 'Weight',
  };

  IconData get icon => switch (this) {
    HealthMetric.steps => CupertinoIcons.flame_fill,
    HealthMetric.sleep => CupertinoIcons.moon_fill,
    HealthMetric.heartRate => CupertinoIcons.heart_fill,
    HealthMetric.bloodPressure => CupertinoIcons.waveform_path_ecg,
    HealthMetric.glucose => CupertinoIcons.drop_fill,
    HealthMetric.weight => CupertinoIcons.person_fill,
  };

  DocMeAccent get accent => switch (this) {
    HealthMetric.steps || HealthMetric.weight => DocMeAccent.primary,
    HealthMetric.sleep => DocMeAccent.neutral,
    HealthMetric.heartRate => DocMeAccent.emergency,
    HealthMetric.bloodPressure => DocMeAccent.info,
    HealthMetric.glucose => DocMeAccent.medication,
  };

  /// Empty when [format] already says it.
  String get unit => switch (this) {
    HealthMetric.steps => 'steps',
    HealthMetric.sleep => '',
    HealthMetric.heartRate => 'bpm',
    HealthMetric.bloodPressure => 'mmHg',
    HealthMetric.glucose => 'mmol/L',
    HealthMetric.weight => 'kg',
  };

  bool get isTotal => this == HealthMetric.steps || this == HealthMetric.sleep;

  String _number(double value) => switch (this) {
    HealthMetric.steps => NumberFormat('#,##0').format(value),
    HealthMetric.sleep => _hours(value),
    HealthMetric.heartRate ||
    HealthMetric.bloodPressure => value.round().toString(),
    HealthMetric.glucose || HealthMetric.weight => value.toStringAsFixed(1),
  };

  /// "6,482", "7 h 20 min", "58 to 121", "124/79".
  String format(DayReading reading) {
    final low = _number(reading.low);
    final high = _number(reading.high);
    if (this == HealthMetric.bloodPressure) return '$high/$low';
    return isTotal || low == high ? high : '$low to $high';
  }

  /// [format] with the unit: "6,482 steps".
  String describe(DayReading reading) => '${format(reading)} $unit'.trim();

  /// Short, for the scale of a chart.
  String axisLabel(double value) => switch (this) {
    HealthMetric.steps => NumberFormat.compact().format(value),
    HealthMetric.sleep => '${NumberFormat('0.#').format(value)} h',
    _ => NumberFormat('0.#').format(value),
  };

  /// "Average 6,482 steps a day", or "Between 58 and 121 bpm".
  String summarise(List<DayReading> readings) {
    double mean(double Function(DayReading) of) =>
        readings.map(of).reduce((a, b) => a + b) / readings.length;
    final average = DayReading(
      day: readings.last.day,
      low: mean((r) => r.low),
      high: mean((r) => r.high),
    );
    if (isTotal) return 'Average ${describe(average)} a day';
    if (this == HealthMetric.bloodPressure) {
      return 'Average ${describe(average)}';
    }
    final low = _number(readings.map((r) => r.low).reduce(math.min));
    final high = _number(readings.map((r) => r.high).reduce(math.max));
    return low == high ? 'Always $low $unit' : 'Between $low and $high $unit';
  }
}

String _hours(double value) {
  final minutes = (value * 60).round();
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
}
