/// Care-delivery models: what a provider offers, when they are free, and the
/// appointments that result.
///
/// Mirrors `services`, `availability_slots`, `appointments`, `visit_records` and
/// `ratings`.
library;

import 'identity.dart';
import 'row_parsing.dart';

/// `services.visit_mode`.
enum VisitMode {
  inPerson,
  video,
  homeVisit;

  static VisitMode parse(String? raw) => switch (raw) {
    'in_person' => VisitMode.inPerson,
    'video' => VisitMode.video,
    'home_visit' => VisitMode.homeVisit,
    _ => throw FormatException('services.visit_mode: unexpected value $raw'),
  };

  static VisitMode? tryParse(String? raw) => switch (raw) {
    'in_person' => VisitMode.inPerson,
    'video' => VisitMode.video,
    'home_visit' => VisitMode.homeVisit,
    _ => null,
  };

  String get toDb => switch (this) {
    VisitMode.inPerson => 'in_person',
    VisitMode.video => 'video',
    VisitMode.homeVisit => 'home_visit',
  };

  String get label => switch (this) {
    VisitMode.inPerson => 'In person',
    VisitMode.video => 'Video call',
    VisitMode.homeVisit => 'Home visit',
  };
}

/// `appointments.status`.
///
/// The ordering matters: `isPending` drives which actions the UI offers, and
/// `isCancellable` is deliberately wider than `isPending` because a confirmed
/// appointment can still be cancelled.
enum AppointmentStatus {
  requested,
  confirmed,
  completed,
  cancelled,
  noShow;

  static AppointmentStatus parse(String? raw) => switch (raw) {
    'requested' => AppointmentStatus.requested,
    'confirmed' => AppointmentStatus.confirmed,
    'completed' => AppointmentStatus.completed,
    'cancelled' => AppointmentStatus.cancelled,
    'no_show' => AppointmentStatus.noShow,
    _ => throw FormatException('appointments.status: unexpected value $raw'),
  };

  static AppointmentStatus? tryParse(String? raw) => switch (raw) {
    'requested' => AppointmentStatus.requested,
    'confirmed' => AppointmentStatus.confirmed,
    'completed' => AppointmentStatus.completed,
    'cancelled' => AppointmentStatus.cancelled,
    'no_show' => AppointmentStatus.noShow,
    _ => null,
  };

  String get toDb => switch (this) {
    AppointmentStatus.requested => 'requested',
    AppointmentStatus.confirmed => 'confirmed',
    AppointmentStatus.completed => 'completed',
    AppointmentStatus.cancelled => 'cancelled',
    AppointmentStatus.noShow => 'no_show',
  };

  String get label => switch (this) {
    AppointmentStatus.requested => 'Awaiting confirmation',
    AppointmentStatus.confirmed => 'Confirmed',
    AppointmentStatus.completed => 'Completed',
    AppointmentStatus.cancelled => 'Cancelled',
    AppointmentStatus.noShow => 'No show',
  };

  /// Statuses that still occupy the slot.
  bool get isActive =>
      this == AppointmentStatus.requested || this == AppointmentStatus.confirmed;

  bool get isCancellable => isActive;

  /// A completed appointment is the precondition that grants a clinician read
  /// access to the patient's `health_records`. See `is_completed_appointment()`
  /// in `0003_rls.sql`.
  bool get grantsRecordAccess => this == AppointmentStatus.completed;
}

/// A bookable service offered by a provider.
class ServiceOffering {
  const ServiceOffering({
    required this.id,
    required this.providerId,
    required this.name,
    required this.price,
    required this.currency,
    required this.durationMin,
    required this.visitMode,
    this.description,
    this.isEmergency = false,
    this.specialtyName,
    this.weekdays = const {},
  });

  final String id;
  final String providerId;
  final String name;
  final num price;
  final String currency;
  final int durationMin;
  final VisitMode visitMode;
  final String? description;

  /// Emergency-capable services surface in the home-visit dispatch flow.
  final bool isEmergency;
  final String? specialtyName;

  /// Days it is offered, `DateTime.monday` to `DateTime.sunday`.
  final Set<int> weekdays;

  String get priceLabel => '$price $currency';

  static ServiceOffering fromRow(Map<String, dynamic> row) => ServiceOffering(
    id: readId(row, 'id'),
    providerId: readId(row, 'provider_id'),
    name: row['name']! as String,
    price: readNum(row, 'price'),
    currency: (row['currency']! as String).trim(),
    durationMin: readNumOrNull(row, 'duration_min')?.toInt() ?? 30,
    visitMode: VisitMode.parse(row['visit_mode'] as String?),
    description: row['description'] as String?,
    isEmergency: row['is_emergency'] as bool? ?? false,
    specialtyName: row['specialty_name'] as String?,
    weekdays: {...?(row['weekdays'] as List?)?.cast<int>()},
  );
}

/// A provider together with what can be booked with them.
class ProviderListing {
  const ProviderListing({required this.provider, required this.services});

  final Provider provider;
  final List<ServiceOffering> services;

  static ProviderListing fromRow(Map<String, dynamic> row) => ProviderListing(
    provider: Provider.fromRow(row),
    services: [
      for (final service in row['services']! as List)
        ServiceOffering.fromRow(service as Map<String, dynamic>),
    ],
  );
}

/// A bookable window in a provider's diary.
class AvailabilitySlot {
  const AvailabilitySlot({
    required this.id,
    required this.providerId,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    this.recurrenceRule,
  });

  final String id;
  final String providerId;
  final DateTime startsAt;
  final DateTime endsAt;
  final String status;
  final String? recurrenceRule;

  Duration get duration => endsAt.difference(startsAt);

  bool get isOpen => status == 'open';

  static AvailabilitySlot fromRow(Map<String, dynamic> row) => AvailabilitySlot(
    id: readId(row, 'id'),
    providerId: readId(row, 'provider_id'),
    startsAt: readDateTime(row, 'starts_at'),
    endsAt: readDateTime(row, 'ends_at'),
    status: row['status']! as String,
    recurrenceRule: row['recurrence_rule'] as String?,
  );
}

/// A booking, joined with enough provider and service detail to render a card.
///
/// Joined rather than bare so the Today screen's "next appointment" tile needs
/// one query, not a fan-out per row.
class Appointment {
  const Appointment({
    required this.id,
    required this.patientId,
    required this.providerId,
    required this.status,
    required this.visitMode,
    required this.createdAt,
    this.serviceId,
    this.slotId,
    this.reason,
    this.address,
    this.providerName,
    this.providerInitials,
    this.specialtyName,
    this.clinic,
    this.serviceName,
    this.startsAt,
    this.endsAt,
    this.price,
    this.currency,
    this.cancelledByClinic = false,
    this.clinicNote = '',
  });

  final String id;
  final String patientId;
  final String providerId;
  final AppointmentStatus status;
  final VisitMode visitMode;
  final DateTime createdAt;
  final String? serviceId;
  final String? slotId;
  final String? reason;

  /// Where to come for a home visit.
  final String? address;

  // Joined from provider/service/slot. Null when the row was booked without one
  // (an emergency dispatch has no slot).
  final String? providerName;
  final String? providerInitials;
  final String? specialtyName;
  final String? clinic;
  final String? serviceName;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final num? price;
  final String? currency;
  final bool cancelledByClinic;

  /// What the clinic wrote when it moved or cancelled the visit.
  final String clinicNote;

  bool get isUpcoming {
    if (!status.isActive) return false;
    final start = startsAt;
    if (start == null) return false;
    return start.isAfter(DateTime.now().toUtc());
  }

  /// Title line for a card: the service if there is one, else the visit mode.
  String get title => serviceName ?? visitMode.label;

  /// "Cardiology · St Mary's Clinic", skipping whatever is absent.
  String get subtitle {
    final parts = [
      if (specialtyName != null && specialtyName!.isNotEmpty) specialtyName!,
      if (clinic != null && clinic!.isNotEmpty) clinic!,
    ];
    if (parts.isEmpty) return visitMode.label;
    return parts.join(' · ');
  }

  /// Copy with the joined fields filled in.
  ///
  /// Only the display-only joined columns are overridable. Identity, status and
  /// mode come straight from the `appointments` row and are deliberately not
  /// settable, so a derived copy can never disagree with the row it came from —
  /// a mutated status on a card would tell the user something the database does
  /// not say.
  Appointment copyWith({
    String? providerName,
    String? providerInitials,
    String? specialtyName,
    String? clinic,
    String? serviceName,
    DateTime? startsAt,
    DateTime? endsAt,
    num? price,
    String? currency,
  }) => Appointment(
    id: id,
    patientId: patientId,
    providerId: providerId,
    status: status,
    visitMode: visitMode,
    createdAt: createdAt,
    serviceId: serviceId,
    slotId: slotId,
    reason: reason,
    address: address,
    providerName: providerName ?? this.providerName,
    providerInitials: providerInitials ?? this.providerInitials,
    specialtyName: specialtyName ?? this.specialtyName,
    clinic: clinic ?? this.clinic,
    serviceName: serviceName ?? this.serviceName,
    startsAt: startsAt ?? this.startsAt,
    endsAt: endsAt ?? this.endsAt,
    price: price ?? this.price,
    currency: currency ?? this.currency,
    cancelledByClinic: cancelledByClinic,
    clinicNote: clinicNote,
  );

  static Appointment fromRow(Map<String, dynamic> row) => Appointment(
    id: readId(row, 'id'),
    patientId: readId(row, 'patient_id'),
    providerId: readId(row, 'provider_id'),
    status: AppointmentStatus.parse(row['status'] as String?),
    visitMode: VisitMode.parse(row['visit_mode'] as String?),
    createdAt: readDateTime(row, 'created_at'),
    serviceId: readIdOrNull(row, 'service_id'),
    slotId: readIdOrNull(row, 'slot_id'),
    reason: row['reason'] as String?,
    address: row['address'] as String?,
    providerName: row['provider_name'] as String?,
    providerInitials: row['provider_initials'] as String?,
    specialtyName: row['specialty_name'] as String?,
    clinic: row['clinic'] as String?,
    serviceName: row['service_name'] as String?,
    startsAt: readDateTimeOrNull(row, 'starts_at'),
    endsAt: readDateTimeOrNull(row, 'ends_at'),
    price: readNumOrNull(row, 'price'),
    currency: row['currency'] as String?,
    cancelledByClinic: row['cancelled_by'] == 'clinic',
    clinicNote: row['clinic_note'] as String? ?? '',
  );
}

/// What a clinician wrote after a visit.
///
/// Visible to the patient and to that clinician only. Note the asymmetry: the
/// patient may also read their `health_records`, but a clinician needs a
/// *completed* appointment to do so.
class VisitRecord {
  const VisitRecord({
    required this.id,
    required this.appointmentId,
    required this.providerId,
    required this.patientId,
    required this.createdAt,
    this.chiefComplaint,
    this.diagnosis,
    this.notes,
    this.followUpAt,
    this.providerName,
    this.specialtyName,
  });

  final String id;
  final String appointmentId;
  final String providerId;
  final String patientId;
  final DateTime createdAt;
  final String? chiefComplaint;
  final String? diagnosis;
  final String? notes;
  final DateTime? followUpAt;
  final String? providerName;
  final String? specialtyName;

  bool get hasFollowUp => followUpAt != null;

  static VisitRecord fromRow(Map<String, dynamic> row) => VisitRecord(
    id: readId(row, 'id'),
    appointmentId: readId(row, 'appointment_id'),
    providerId: readId(row, 'provider_id'),
    patientId: readId(row, 'patient_id'),
    createdAt: readDateTime(row, 'created_at'),
    chiefComplaint: row['chief_complaint'] as String?,
    diagnosis: row['diagnosis'] as String?,
    notes: row['notes'] as String?,
    followUpAt: readDateTimeOrNull(row, 'follow_up_at'),
    providerName: row['provider_name'] as String?,
    specialtyName: row['specialty_name'] as String?,
  );
}

/// A patient's own clinical entries. The PHI at the centre of the product.
class HealthRecordEntry {
  const HealthRecordEntry({
    required this.id,
    required this.type,
    required this.title,
    required this.source,
    required this.createdAt,
    this.codeSystem,
    this.code,
    this.notes,
    this.occurredAt,
  });

  final String id;
  final String type;
  final String title;
  final String source;
  final DateTime createdAt;
  final String? codeSystem;
  final String? code;
  final String? notes;
  final DateTime? occurredAt;

  static HealthRecordEntry fromRow(Map<String, dynamic> row) => HealthRecordEntry(
    id: readId(row, 'id'),
    type: row['type']! as String,
    title: row['title']! as String,
    source: row['source']! as String,
    createdAt: readDateTime(row, 'created_at'),
    codeSystem: row['code_system'] as String?,
    code: row['code'] as String?,
    notes: row['notes'] as String?,
    occurredAt: readDateTimeOrNull(row, 'occurred_at'),
  );
}

/// A rating attached to a completed appointment.
class Rating {
  const Rating({
    required this.id,
    required this.providerId,
    required this.stars,
    required this.createdAt,
    this.appointmentId,
    this.review,
    this.tags = const [],
    this.authorName = '',
    this.isFromGoogle = false,
  });

  final String id;

  /// Null on public reviews, which must not identify the visit.
  final String? appointmentId;
  final String providerId;
  final int stars;
  final DateTime createdAt;
  final String? review;
  final List<String> tags;

  /// Only on reviews from Google, which have to be shown with it.
  final String authorName;
  final bool isFromGoogle;

  static Rating fromRow(Map<String, dynamic> row) => Rating(
    id: readId(row, 'id'),
    appointmentId: readIdOrNull(row, 'appointment_id'),
    providerId: readId(row, 'provider_id'),
    stars: readNum(row, 'stars').toInt(),
    createdAt: readDateTime(row, 'created_at'),
    review: row['review'] as String?,
    tags: (row['tags'] as List?)?.cast<String>() ?? const <String>[],
    authorName: row['author_name'] as String? ?? '',
    isFromGoogle: row['source'] == 'google',
  );
}

/// Aggregate of several ratings, for the provider card.
class RatingSummary {
  const RatingSummary({this.average, this.count = 0});

  final double? average;
  final int count;

  bool get hasRatings => average != null && count > 0;

  /// One decimal place, which is all a card needs and avoids implying precision
  /// the data does not have.
  String get label => average == null ? 'New' : average!.toStringAsFixed(1);
}

/// Convenience for screens that hold a [Provider] plus its joined ratings.
class ProviderWithRating {
  const ProviderWithRating(this.provider, this.rating);
  final Provider provider;
  final RatingSummary rating;
}