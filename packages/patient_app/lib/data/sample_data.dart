import 'package:docme_core/docme_core.dart';

/// Demo content, used until the screens are connected to the repositories.
///
/// Built from the real domain models, so connecting a screen means replacing
/// the source of the data and not its shape. Dates are relative to [now] so the
/// demo never contradicts the clock.
abstract final class SampleData {
  static const patientName = 'Joseph Kato';
  static const locality = 'Kampala · Central Region';

  /// The 30 days before today.
  static const pastAdherence = AdherenceSummary(
    taken: 83,
    skipped: 7,
    dueCount: 90,
    currentStreakDays: 4,
  );

  /// Share of doses taken on each of the six days before today, oldest first.
  static const lastSixDays = <double>[1, 2 / 3, 1, 1, 1, 1];

  static List<ScheduledDose> dosesFor(DateTime now) {
    final day = DateTime(now.year, now.month, now.day);

    MedicationSchedule schedule(
      String id,
      String name,
      String strength,
      String dosage,
      List<String> times,
    ) => MedicationSchedule(
      id: id,
      prescriptionId: 'rx-$id',
      patientId: 'demo',
      timesOfDay: times,
      startDate: DateTime.utc(2025, 3),
      reminderEnabled: true,
      prescription: Prescription(
        id: 'rx-$id',
        patientId: 'demo',
        providerId: 'osei',
        medicationId: id,
        dosage: dosage,
        frequency: 'daily',
        refillsTotal: 3,
        refillsUsed: 2,
        active: true,
        createdAt: DateTime.utc(2025, 3),
        providerName: 'Dr. Amara Osei',
        medication: Medication(
          id: id,
          genericName: name,
          strength: strength,
          countryCode: 'UG',
        ),
      ),
    );

    final schedules = [
      schedule('metformin', 'Metformin', '500 mg', '1 tablet, with food', [
        '08:00',
        '20:00',
      ]),
      schedule('amlodipine', 'Amlodipine', '5 mg', '1 tablet', ['13:00']),
    ];

    return [
      for (final s in schedules)
        for (final time in s.timesOfDay)
          _dose(s, day, int.parse(time.substring(0, 2)), now),
    ]..sort((a, b) => a.dueAt.compareTo(b.dueAt));
  }

  static ScheduledDose _dose(
    MedicationSchedule schedule,
    DateTime day,
    int hour,
    DateTime now,
  ) {
    final due = DateTime(day.year, day.month, day.day, hour);
    return ScheduledDose(
      schedule: schedule,
      dueAt: due.toUtc(),
      log: due.isBefore(now)
          ? DoseLog(scheduleId: schedule.id, takenAt: due.toUtc())
          : null,
    );
  }

  static Appointment nextAppointment(DateTime now) {
    final start = DateTime(now.year, now.month, now.day + 1, 10, 30);
    return Appointment(
      id: 'demo-appointment',
      patientId: 'demo',
      providerId: 'osei',
      status: AppointmentStatus.confirmed,
      visitMode: VisitMode.inPerson,
      createdAt: now.toUtc(),
      providerName: 'Dr. Amara Osei',
      specialtyName: 'Cardiology',
      clinic: 'St. Mary’s Clinic',
      startsAt: start.toUtc(),
      endsAt: start.add(const Duration(minutes: 30)).toUtc(),
    );
  }

  static const providers = <Provider>[
    Provider(
      id: 'osei',
      fullName: 'Dr. Amara Osei',
      specialty: 'Cardiology',
      clinic: 'St. Mary’s Clinic',
      averageRating: 4.9,
      reviewCount: 212,
      distanceKm: 1.2,
      fromPrice: 120,
      currency: 'USD',
    ),
    Provider(
      id: 'menon',
      fullName: 'Dr. Ravi Menon',
      specialty: 'Dermatology',
      clinic: 'Skin & Laser Centre',
      averageRating: 4.7,
      reviewCount: 158,
      distanceKm: 2.4,
      fromPrice: 85,
      currency: 'USD',
    ),
    Provider(
      id: 'fischer',
      fullName: 'Dr. Lena Fischer',
      specialty: 'Neurology',
      clinic: 'Northgate Health',
      averageRating: 4.8,
      reviewCount: 96,
      distanceKm: 3.1,
      fromPrice: 150,
      currency: 'USD',
    ),
  ];
}
