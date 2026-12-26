/// What a doctor manages in the doctors' app: `/api/provider/`.
library;

import 'care.dart';
import 'identity.dart';
import 'row_parsing.dart';

/// The doctor's own account. [profile] is null until they filled it in.
class ProviderAccount {
  const ProviderAccount({
    this.profile,
    required this.isListed,
    required this.googleReviews,
    required this.reviewsNeeded,
  });

  final OwnProfile? profile;

  /// Whether patients can find and book them.
  final bool isListed;
  final int googleReviews;

  /// How many reviews on Google it takes to be listed.
  final int reviewsNeeded;

  static ProviderAccount fromRow(Map<String, dynamic> row) {
    final listing = row['listing']! as Map<String, dynamic>;
    final profile = row['profile'] as Map<String, dynamic>?;
    return ProviderAccount(
      profile: profile == null ? null : OwnProfile.fromRow(profile),
      isListed: listing['is_listed']! as bool,
      googleReviews: readNum(listing, 'google_reviews').toInt(),
      reviewsNeeded: readNum(listing, 'reviews_needed').toInt(),
    );
  }
}

class OwnProfile {
  const OwnProfile({
    required this.provider,
    required this.specialtyId,
    required this.timezone,
  });

  /// As patients see it.
  final Provider provider;
  final String specialtyId;

  /// Opening times are in this zone, such as `Africa/Casablanca`.
  final String timezone;

  static OwnProfile fromRow(Map<String, dynamic> row) => OwnProfile(
    provider: Provider.fromRow(row),
    specialtyId: readId(row, 'specialty_id'),
    timezone: row['timezone']! as String,
  );
}

/// A start time a service has every week, `HH:MM` in the doctor's time zone.
typedef OpeningTime = ({int weekday, String time});

/// A service with what only its doctor sees.
class OwnService {
  const OwnService({
    required this.offering,
    required this.isPublished,
    required this.openingTimes,
  });

  final ServiceOffering offering;
  final bool isPublished;
  final List<OpeningTime> openingTimes;

  static OwnService fromRow(Map<String, dynamic> row) => OwnService(
    offering: ServiceOffering.fromRow(row),
    isPublished: row['is_published']! as bool,
    openingTimes: [
      for (final time in (row['opening_times']! as List).cast<Map>())
        (weekday: time['weekday'] as int, time: time['time'] as String),
    ],
  );
}

/// A visit as the clinic sees it. Nothing from the patient's medical file.
class ClinicVisit {
  const ClinicVisit({
    required this.id,
    required this.status,
    required this.visitMode,
    required this.patientName,
    required this.patientPhone,
    required this.reason,
    required this.address,
    required this.serviceId,
    required this.serviceName,
    required this.startsAt,
    required this.endsAt,
    required this.price,
    required this.currency,
    required this.createdAt,
    required this.cancelledByClinic,
    required this.clinicNote,
    required this.overlapsCalendar,
  });

  final String id;
  final AppointmentStatus status;
  final VisitMode visitMode;
  final String patientName;

  /// Empty once the visit is over, and for a home visit.
  final String patientPhone;
  final String reason;
  final String address;
  final String serviceId;
  final String serviceName;
  final DateTime startsAt;
  final DateTime endsAt;
  final num price;
  final String currency;
  final DateTime createdAt;
  final bool cancelledByClinic;
  final String clinicNote;

  /// The doctor's own calendar has something else at this time.
  final bool overlapsCalendar;

  static ClinicVisit fromRow(Map<String, dynamic> row) => ClinicVisit(
    id: readId(row, 'id'),
    status: AppointmentStatus.parse(row['status'] as String?),
    visitMode: VisitMode.parse(row['visit_mode'] as String?),
    patientName: row['patient_name']! as String,
    patientPhone: row['patient_phone']! as String,
    reason: row['reason']! as String,
    address: row['address']! as String,
    serviceId: readId(row, 'service_id'),
    serviceName: row['service_name']! as String,
    startsAt: readDateTime(row, 'starts_at'),
    endsAt: readDateTime(row, 'ends_at'),
    price: readNum(row, 'price'),
    currency: row['currency']! as String,
    createdAt: readDateTime(row, 'created_at'),
    cancelledByClinic: row['cancelled_by'] == 'clinic',
    clinicNote: row['clinic_note']! as String,
    overlapsCalendar: row['overlaps_calendar']! as bool,
  );
}

/// An outside account a doctor can sign in to.
enum OutsideService {
  googleCalendar('google_calendar', 'Google Calendar'),
  microsoftCalendar('microsoft_calendar', 'Microsoft Outlook'),
  googleBusiness('google_business', 'Google Business');

  const OutsideService(this.key, this.label);

  final String key;
  final String label;

  static OutsideService parse(String? raw) => values.firstWhere(
    (service) => service.key == raw,
    orElse: () => throw FormatException('service: unexpected value $raw'),
  );
}

class OutsideConnection {
  const OutsideConnection({
    required this.service,
    required this.isConfigured,
    required this.isConnected,
    required this.needsSignIn,
    required this.account,
  });

  final OutsideService service;

  /// False until DocMe itself is registered with Google or Microsoft.
  final bool isConfigured;
  final bool isConnected;

  /// The permission ran out or was taken back.
  final bool needsSignIn;

  /// The email address, when known.
  final String account;

  static OutsideConnection fromRow(Map<String, dynamic> row) =>
      OutsideConnection(
        service: OutsideService.parse(row['service'] as String?),
        isConfigured: row['is_configured']! as bool,
        isConnected: row['is_connected']! as bool,
        needsSignIn: row['needs_sign_in']! as bool,
        account: row['account']! as String,
      );
}

enum CalendarKind { google, microsoft, link }

/// A calendar whose busy times are kept free of visits.
class OwnCalendar {
  const OwnCalendar({
    required this.id,
    required this.kind,
    required this.name,
    required this.addsVisits,
    required this.syncedAt,
    required this.problem,
  });

  final String id;
  final CalendarKind kind;
  final String name;

  /// Whether DocMe writes confirmed visits to it. Never for a link.
  final bool addsVisits;

  /// Null until it was read for the first time.
  final DateTime? syncedAt;

  /// Why the last sync failed, or empty.
  final String problem;

  static OwnCalendar fromRow(Map<String, dynamic> row) => OwnCalendar(
    id: readId(row, 'id'),
    kind: CalendarKind.values.byName(row['kind']! as String),
    name: row['name']! as String,
    addsVisits: row['adds_visits']! as bool,
    syncedAt: readDateTimeOrNull(row, 'synced_at'),
    problem: row['problem']! as String,
  );
}

class OwnCalendars {
  const OwnCalendars({required this.calendars, required this.feedPath});

  final List<OwnCalendar> calendars;

  /// Where any calendar app can read the visits. A secret.
  final String feedPath;

  static OwnCalendars fromRow(Map<String, dynamic> row) => OwnCalendars(
    calendars: [
      for (final calendar in row['results']! as List)
        OwnCalendar.fromRow(calendar as Map<String, dynamic>),
    ],
    feedPath: row['feed_path']! as String,
  );
}

/// Something with an id and a name to choose: a calendar of an account, or a
/// clinic on Google.
class OutsideChoice {
  const OutsideChoice({
    required this.id,
    required this.name,
    this.detail = '',
  });

  final String id;
  final String name;
  final String detail;

  static OutsideChoice fromRow(Map<String, dynamic> row) => OutsideChoice(
    id: readId(row, 'id'),
    name: row['name']! as String,
    detail: row['detail'] as String? ?? '',
  );
}

typedef BusySpan = ({DateTime startsAt, DateTime endsAt});

/// The clinic on Google that reviews and details come from.
class GoogleClinic {
  const GoogleClinic({
    required this.id,
    required this.name,
    required this.reviewCount,
    required this.averageRating,
    required this.importedAt,
    required this.problem,
  });

  /// That of an [OutsideChoice], to import again.
  final String id;
  final String name;
  final int reviewCount;
  final double? averageRating;
  final DateTime? importedAt;
  final String problem;

  /// Null when none was chosen yet.
  static GoogleClinic? fromAnswer(Map<String, dynamic> answer) {
    final row = answer['clinic'] as Map<String, dynamic>?;
    if (row == null) return null;
    return GoogleClinic(
      id: readId(row, 'id'),
      name: row['name']! as String,
      reviewCount: readNum(row, 'review_count').toInt(),
      averageRating: readNumOrNull(row, 'average_rating')?.toDouble(),
      importedAt: readDateTimeOrNull(row, 'imported_at'),
      problem: row['problem']! as String,
    );
  }
}
