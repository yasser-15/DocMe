import 'dart:convert';

import 'package:docme_core/docme_core.dart';
import 'package:test/test.dart';

/// Round-trips through a real JSON decode, so these rows have exactly the types
/// the HTTP backend produces.
Map<String, dynamic> _json(Map<String, dynamic> row) =>
    jsonDecode(jsonEncode(row)) as Map<String, dynamic>;

final _instant = DateTime.utc(2026, 3, 1, 9, 30);
const _iso = '2026-03-01T09:30:00Z';

final _profile = {
  'id': 'p1',
  'role': 'patient',
  'full_name': 'Amara Osei',
  'country_code': 'GB',
  'created_at': _iso,
};

final _service = {
  'id': 's1',
  'provider_id': 'd1',
  'name': 'Consultation',
  'price': '25.50',
  'currency': 'GBP',
  'duration_min': '45',
  'visit_mode': 'video',
};

final _slot = {
  'id': 'sl1',
  'provider_id': 'd1',
  'starts_at': _iso,
  'ends_at': '2026-03-01T10:00:00Z',
  'status': 'open',
};

final _appointment = {
  'id': 'a1',
  'patient_id': 'p1',
  'provider_id': 'd1',
  'status': 'confirmed',
  'visit_mode': 'in_person',
  'created_at': _iso,
};

final _visit = {
  'id': 'v1',
  'appointment_id': 'a1',
  'provider_id': 'd1',
  'patient_id': 'p1',
  'created_at': _iso,
};

final _record = {
  'id': 'r1',
  'type': 'condition',
  'title': 'Asthma',
  'source': 'manual',
  'created_at': _iso,
};

final _rating = {
  'id': 'ra1',
  'appointment_id': 'a1',
  'provider_id': 'd1',
  'stars': 5,
  'created_at': _iso,
};

final _prescription = {
  'id': 'rx1',
  'patient_id': 'p1',
  'provider_id': 'd1',
  'medication_id': 'm1',
  'dosage': '1 tablet',
  'frequency': 'twice daily',
  'created_at': _iso,
};

final _schedule = {
  'id': 'ms1',
  'prescription_id': 'rx1',
  'patient_id': 'p1',
  'times_of_day': ['08:00:00', '20:00:00'],
  'start_date': '2026-03-01',
};

final _log = {'schedule_id': 'ms1', 'taken_at': _iso};

void main() {
  group('ISO timestamps from JSON', () {
    test('Profile', () {
      expect(Profile.fromRow(_json(_profile)).createdAt, _instant);
    });

    test('AvailabilitySlot', () {
      final slot = AvailabilitySlot.fromRow(_json(_slot));
      expect(slot.startsAt, _instant);
      expect(slot.duration, const Duration(minutes: 30));
    });

    test('Appointment, with and without a slot', () {
      final bare = Appointment.fromRow(_json(_appointment));
      expect(bare.createdAt, _instant);
      expect(bare.startsAt, isNull);
      expect(bare.endsAt, isNull);

      final joined = Appointment.fromRow(
        _json({..._appointment, 'starts_at': _iso, 'ends_at': _iso}),
      );
      expect(joined.startsAt, _instant);
      expect(joined.endsAt, _instant);
    });

    test('VisitRecord', () {
      final visit = VisitRecord.fromRow(
        _json({..._visit, 'follow_up_at': _iso}),
      );
      expect(visit.createdAt, _instant);
      expect(visit.followUpAt, _instant);
      expect(VisitRecord.fromRow(_json(_visit)).hasFollowUp, isFalse);
    });

    test('HealthRecordEntry', () {
      final entry = HealthRecordEntry.fromRow(
        _json({..._record, 'occurred_at': _iso}),
      );
      expect(entry.createdAt, _instant);
      expect(entry.occurredAt, _instant);
    });

    test('Rating', () {
      expect(Rating.fromRow(_json(_rating)).createdAt, _instant);
    });

    test('Prescription', () {
      expect(Prescription.fromRow(_json(_prescription)).createdAt, _instant);
    });

    test('DoseLog', () {
      expect(DoseLog.fromRow(_json(_log)).takenAt, _instant);
    });

    test('an explicit offset is honoured', () {
      final log = DoseLog.fromRow(
        _json({..._log, 'taken_at': '2026-03-01T10:30:00.000000+01:00'}),
      );
      expect(log.takenAt, _instant);
    });

    test('a DateTime is still accepted', () {
      expect(
        DoseLog.fromRow({..._log, 'taken_at': _instant}).takenAt,
        _instant,
      );
    });
  });

  group('MedicationSchedule dates', () {
    test('parses ISO dates to midnight UTC on the written day', () {
      final schedule = MedicationSchedule.fromRow(
        _json({..._schedule, 'end_date': '2026-03-10'}),
      );
      expect(schedule.startDate, DateTime.utc(2026, 3, 1));
      expect(schedule.endDate, DateTime.utc(2026, 3, 10));
      expect(schedule.timesOfDay, ['08:00', '20:00']);
    });

    test('an absent end date stays open-ended', () {
      expect(MedicationSchedule.fromRow(_json(_schedule)).endDate, isNull);
    });

    test('an unreadable end date fails instead of never ending', () {
      expect(
        () => MedicationSchedule.fromRow(
          _json({..._schedule, 'end_date': 'soon'}),
        ),
        throwsFormatException,
      );
    });
  });

  group('numbers from JSON', () {
    test('ServiceOffering accepts decimal strings', () {
      final service = ServiceOffering.fromRow(_json(_service));
      expect(service.price, 25.5);
      expect(service.durationMin, 45);
    });

    test('ServiceOffering accepts plain numbers', () {
      final service = ServiceOffering.fromRow(
        _json({..._service, 'price': 25, 'duration_min': null}),
      );
      expect(service.price, 25);
      expect(service.durationMin, 30);
    });

    test('Appointment price', () {
      final row = _json({..._appointment, 'price': '120.00'});
      expect(Appointment.fromRow(row).price, 120);
      expect(Appointment.fromRow(_json(_appointment)).price, isNull);
    });

    test('Provider aggregates and coordinates', () {
      final provider = Provider.fromRow(
        _json({
          'id': 'd1',
          'full_name': 'Dr. Amara Osei',
          'years_experience': '12',
          'latitude': '0.347600',
          'longitude': '32.582500',
          'average_rating': '4.70',
          'review_count': '31',
          'distance_km': '2.4',
          'from_price': '15.00',
        }),
      );
      expect(provider.yearsExperience, 12);
      expect(provider.latitude, 0.3476);
      expect(provider.longitude, 32.5825);
      expect(provider.averageRating, 4.7);
      expect(provider.reviewCount, 31);
      expect(provider.distanceKm, 2.4);
      expect(provider.fromPrice, 15);
    });

    test('Profile coordinates', () {
      final profile = Profile.fromRow(
        _json({..._profile, 'latitude': '0.5', 'longitude': 32}),
      );
      expect(profile.latitude, 0.5);
      expect(profile.longitude, 32.0);
    });

    test('Rating stars and Prescription counts', () {
      expect(Rating.fromRow(_json({..._rating, 'stars': '4'})).stars, 4);
      final rx = Prescription.fromRow(
        _json({
          ..._prescription,
          'refills_total': '3',
          'refills_used': 1,
          'duration_days': '30',
        }),
      );
      expect(rx.refillsRemaining, 2);
      expect(rx.durationDays, 30);
    });
  });

  group('integer ids from Django', () {
    test('every model stringifies them', () {
      expect(Profile.fromRow(_json({..._profile, 'id': 7})).id, '7');
      expect(
        Specialty.fromRow(_json({'id': 7, 'slug': 'gp', 'name': 'GP'})).id,
        '7',
      );
      expect(
        Provider.fromRow(_json({'id': 7, 'full_name': 'Amara Osei'})).id,
        '7',
      );

      final service = ServiceOffering.fromRow(
        _json({..._service, 'id': 1, 'provider_id': 2}),
      );
      expect([service.id, service.providerId], ['1', '2']);

      final slot = AvailabilitySlot.fromRow(
        _json({..._slot, 'id': 1, 'provider_id': 2}),
      );
      expect([slot.id, slot.providerId], ['1', '2']);

      final appointment = Appointment.fromRow(
        _json({
          ..._appointment,
          'id': 1,
          'patient_id': 2,
          'provider_id': 3,
          'service_id': 4,
          'slot_id': 5,
        }),
      );
      expect(
        [
          appointment.id,
          appointment.patientId,
          appointment.providerId,
          appointment.serviceId,
          appointment.slotId,
        ],
        ['1', '2', '3', '4', '5'],
      );

      final visit = VisitRecord.fromRow(
        _json({
          ..._visit,
          'id': 1,
          'appointment_id': 2,
          'provider_id': 3,
          'patient_id': 4,
        }),
      );
      expect(
        [visit.id, visit.appointmentId, visit.providerId, visit.patientId],
        ['1', '2', '3', '4'],
      );

      expect(HealthRecordEntry.fromRow(_json({..._record, 'id': 1})).id, '1');

      final rating = Rating.fromRow(
        _json({..._rating, 'id': 1, 'appointment_id': 2, 'provider_id': 3}),
      );
      expect(
        [rating.id, rating.appointmentId, rating.providerId],
        ['1', '2', '3'],
      );

      final rx = Prescription.fromRow(
        _json({
          ..._prescription,
          'id': 1,
          'patient_id': 2,
          'provider_id': 3,
          'medication_id': 4,
          'visit_record_id': 5,
        }),
      );
      expect(
        [rx.id, rx.patientId, rx.providerId, rx.medicationId, rx.visitRecordId],
        ['1', '2', '3', '4', '5'],
      );

      final medication = Medication.fromRow(
        _json({'id': 1, 'generic_name': 'Metformin', 'country_code': 'GB'}),
      );
      expect(medication.id, '1');

      final schedule = MedicationSchedule.fromRow(
        _json({..._schedule, 'id': 1, 'prescription_id': 2, 'patient_id': 3}),
      );
      expect(
        [schedule.id, schedule.prescriptionId, schedule.patientId],
        ['1', '2', '3'],
      );

      final log = DoseLog.fromRow(_json({..._log, 'id': 1, 'schedule_id': 2}));
      expect([log.id, log.scheduleId], ['1', '2']);
      expect(DoseLog.fromRow(_json(_log)).id, isNull);
    });
  });

  group('joined rows keep each id with its own model', () {
    final medication = {
      'medication_id': 9,
      'generic_name': 'Metformin',
      'country_code': 'GB',
    };

    test('a prescription does not lend its id to the medication', () {
      final rx = Prescription.fromRow(
        _json({..._prescription, ...medication, 'id': 5}),
      );
      expect(rx.id, '5');
      expect(rx.medication!.id, '9');
    });

    test('a schedule does not lend its id to the prescription', () {
      final schedule = MedicationSchedule.fromRow(
        _json({
          ..._prescription,
          ...medication,
          ..._schedule,
          'id': 1,
          'prescription_id': 5,
          'rx_dosage': '1 tablet',
        }),
      );
      expect(schedule.id, '1');
      expect(schedule.prescription!.id, '5');
      expect(schedule.prescription!.medication!.id, '9');
    });
  });

  group('strictness', () {
    test('a missing required field names the column', () {
      for (final column in ['id', 'taken_at', 'schedule_id']) {
        final row = _json({..._log, 'id': 'l1'})..remove(column);
        // DoseLog.id is legitimately optional; every other column is not.
        if (column == 'id') {
          expect(DoseLog.fromRow(row).id, isNull);
          continue;
        }
        expect(
          () => DoseLog.fromRow(row),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(column),
            ),
          ),
        );
      }
      expect(
        () => ServiceOffering.fromRow(_json(_service)..remove('price')),
        throwsFormatException,
      );
    });

    test('a malformed value fails without echoing it', () {
      expect(
        () => DoseLog.fromRow(_json({..._log, 'taken_at': 'secret-value'})),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'toString',
            allOf(contains('taken_at'), isNot(contains('secret-value'))),
          ),
        ),
      );
      expect(
        () => ServiceOffering.fromRow(_json({..._service, 'price': 'free'})),
        throwsFormatException,
      );
      expect(
        () => Profile.fromRow(_json({..._profile, 'id': true})),
        throwsFormatException,
      );
    });
  });
}
