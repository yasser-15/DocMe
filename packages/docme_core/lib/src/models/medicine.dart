import 'health.dart' show Prescription;
import 'row_parsing.dart';

/// A medicine the patient keeps track of, as they entered it.
///
/// Not a [Prescription]: nobody has to prescribe it, and there are no refills.
class Medicine {
  const Medicine({
    required this.id,
    required this.name,
    required this.times,
    required this.startedAt,
    this.strength = '',
    this.dosage = '',
    this.stoppedAt,
  });

  final String id;
  final String name;

  /// "500 mg", or empty.
  final String strength;

  /// "1 tablet, with food", or empty.
  final String dosage;

  /// Wall-clock `HH:MM`, earliest first. 08:00 stays 08:00 when the patient
  /// travels.
  final List<String> times;
  final DateTime startedAt;
  final DateTime? stoppedAt;

  /// "Metformin 500 mg".
  String get label => strength.isEmpty ? name : '$name $strength';

  static Medicine fromRow(Map<String, dynamic> row) => Medicine(
        id: readId(row, 'id'),
        name: row['name']! as String,
        strength: row['strength'] as String? ?? '',
        dosage: row['dosage'] as String? ?? '',
        times: (row['times']! as List).cast<String>().toList(),
        startedAt: readDateTime(row, 'started_at'),
        stoppedAt: readDateTimeOrNull(row, 'stopped_at'),
      );
}

/// What the patient said about one dose. A dose without one was not logged.
class MedicineLog {
  const MedicineLog({
    required this.medicineId,
    required this.day,
    required this.time,
    required this.skipped,
  });

  final String medicineId;

  /// The calendar day as `YYYY-MM-DD`, and one of [Medicine.times].
  final String day;
  final String time;

  /// False means taken.
  final bool skipped;

  static MedicineLog fromRow(Map<String, dynamic> row) => MedicineLog(
        medicineId: readId(row, 'medicine_id'),
        day: row['day']! as String,
        time: row['time']! as String,
        skipped: row['skipped']! as bool,
      );
}
