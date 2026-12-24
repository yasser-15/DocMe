import 'package:docme_core/docme_core.dart';
import 'package:test/test.dart';

MedicationSchedule _schedule({
  List<String> times = const ['08:00', '20:00'],
  DateTime? start,
  DateTime? end,
  bool reminderEnabled = true,
}) => MedicationSchedule(
  id: 'ms1',
  prescriptionId: 'rx1',
  patientId: 'p1',
  timesOfDay: times,
  startDate: start ?? DateTime.utc(2026, 1, 1),
  endDate: end,
  reminderEnabled: reminderEnabled,
);

/// Midnight UTC on the local calendar date [days] from today, which is how a
/// Postgres `date` reaches the model.
DateTime _dateFromToday(int days) {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day + days);
}

// Every instant below is built from local wall-clock time, so the assertions
// hold in any zone while still failing if wall-clock time is read as UTC on a
// machine with a non-zero offset.
void main() {
  group('nextDose', () {
    test('reads HH:MM as local wall-clock time and returns UTC', () {
      final dose = _schedule().nextDose(from: DateTime(2026, 3, 10, 7))!;
      expect(dose.isUtc, isTrue);
      expect(dose.toLocal(), DateTime(2026, 3, 10, 8));
    });

    test('accepts a UTC from', () {
      final dose = _schedule().nextDose(
        from: DateTime(2026, 3, 10, 7).toUtc(),
      )!;
      expect(dose.toLocal(), DateTime(2026, 3, 10, 8));
    });

    test('a dose due exactly at from is returned', () {
      final from = DateTime(2026, 3, 10, 8);
      expect(_schedule().nextDose(from: from), from.toUtc());
    });

    test('rolls over to tomorrow once today is done', () {
      final dose = _schedule().nextDose(from: DateTime(2026, 3, 31, 21))!;
      expect(dose.toLocal(), DateTime(2026, 4, 1, 8));
    });

    test('stays at the same wall-clock time across every DST change', () {
      final schedule = _schedule(times: ['08:00']);
      for (var day = 1; day <= 365; day++) {
        final dose = schedule.nextDose(from: DateTime(2026, 1, day, 23, 30))!;
        expect(dose, DateTime(2026, 1, day + 1, 8).toUtc());
      }
    });

    test('returns the earliest upcoming time when unsorted', () {
      final schedule = _schedule(times: ['20:00', '08:00', '14:00']);
      expect(
        schedule.nextDose(from: DateTime(2026, 3, 10, 7))!.toLocal(),
        DateTime(2026, 3, 10, 8),
      );
      expect(
        schedule.nextDose(from: DateTime(2026, 3, 10, 9))!.toLocal(),
        DateTime(2026, 3, 10, 14),
      );
      expect(
        schedule.nextDose(from: DateTime(2026, 3, 10, 21))!.toLocal(),
        DateTime(2026, 3, 11, 8),
      );
    });

    test('checks the active window against from, not the clock', () {
      final past = _schedule(
        start: DateTime.utc(2020, 1, 1),
        end: DateTime.utc(2020, 1, 31),
      );
      expect(
        past.nextDose(from: DateTime(2020, 1, 15, 7))!.toLocal(),
        DateTime(2020, 1, 15, 8),
      );
      expect(past.nextDose(from: DateTime(2020, 2, 1, 7)), isNull);
    });

    test('includes the last day but nothing after it', () {
      final schedule = _schedule(end: DateTime.utc(2026, 3, 10));
      expect(
        schedule.nextDose(from: DateTime(2026, 3, 10, 9))!.toLocal(),
        DateTime(2026, 3, 10, 20),
      );
      expect(schedule.nextDose(from: DateTime(2026, 3, 10, 21)), isNull);
    });

    test('before the start date returns the first dose of the first day', () {
      final schedule = _schedule(start: DateTime.utc(2026, 3, 10));
      for (final from in [DateTime(2026, 3, 1, 7), DateTime(2026, 3, 9, 7)]) {
        expect(
          schedule.nextDose(from: from)!.toLocal(),
          DateTime(2026, 3, 10, 8),
        );
      }
    });

    test('is null when disabled or without times', () {
      final from = DateTime(2026, 3, 10, 7);
      expect(_schedule(reminderEnabled: false).nextDose(from: from), isNull);
      expect(_schedule(times: const []).nextDose(from: from), isNull);
    });
  });

  group('isActive', () {
    test('the end date is inclusive', () {
      expect(_schedule(end: _dateFromToday(0)).isActive, isTrue);
      expect(_schedule(end: _dateFromToday(1)).isActive, isTrue);
      expect(_schedule(end: _dateFromToday(-1)).isActive, isFalse);
    });

    test('starts on the local calendar day of the start date', () {
      expect(_schedule(start: _dateFromToday(0)).isActive, isTrue);
      expect(_schedule(start: _dateFromToday(1)).isActive, isFalse);
    });

    test('a schedule without an end date does not finish', () {
      expect(_schedule().isActive, isTrue);
    });
  });
}
