/// What DocMe reads from the phone's health app.
enum HealthMetric { steps, sleep, heartRate, bloodPressure, glucose, weight }

/// The readings of one local calendar day.
///
/// Heart rate, glucose and weight go from the lowest to the highest reading.
/// Blood pressure goes from diastolic to systolic, each averaged. Steps and
/// hours of sleep are totals, so [low] is 0.
class DayReading {
  const DayReading({required this.day, required this.low, required this.high});

  /// Local midnight. For sleep, the day of waking up.
  final DateTime day;
  final double low;
  final double high;
}

enum HealthAccess {
  /// No health app exists for this device (web, desktop).
  unsupported,

  /// Health Connect has to be installed or updated first.
  needsInstall,

  /// Nothing was allowed yet. Apple Health never says, so on iPhone this is
  /// also the answer after the user allowed something.
  notAllowed,

  /// At least one metric may be read.
  allowed,
}

/// The phone's health app. Read only, and nothing read leaves the phone.
abstract interface class HealthSource {
  Future<HealthAccess> access();

  /// Shows the system's permission screen, or the store page when Health
  /// Connect is missing. False when nothing was allowed.
  Future<bool> request();

  /// Days from [from] up to and including [to], oldest first. Days and metrics
  /// without readings are left out, as are metrics the user did not allow.
  Future<Map<HealthMetric, List<DayReading>>> read({
    required DateTime from,
    required DateTime to,
  });
}
