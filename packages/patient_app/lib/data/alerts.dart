import 'package:docme_core/docme_core.dart';
import 'package:intl/intl.dart';

import 'appointment_controller.dart';
import 'medicine_controller.dart';

enum AlertAccess {
  /// This device cannot show them (web, desktop).
  unsupported,

  /// Not allowed by the user.
  off,

  /// Allowed, but Android may deliver a reminder up to an hour late.
  late,

  on;

  bool get isAllowed => this == late || this == on;
}

/// What a notification is about.
enum AlertTopic { dose, order, visit }

/// Whether today's reminder may still be on its way.
enum DoseState {
  /// The next one is at [Reminder.at], and none is on its way before that.
  ahead,

  /// Its time came less than [longestDelay] ago, without an answer.
  due,

  /// Taken or skipped.
  logged,
}

/// How late Android may show a reminder when it is not allowed to be exact.
const longestDelay = Duration(hours: 1);

/// A notification that comes back every day. A record, so that two are equal
/// when nothing about them changed.
typedef Reminder = ({
  int id,
  String title,
  String body,

  /// The first time it should show, in local time.
  DateTime at,
  DoseState today,
});

/// A notification before a visit. [at] can be up to [longestDelay] ago, when
/// Android may still be about to show it.
typedef VisitReminder = ({int id, String title, String body, DateTime at});

/// The phone's notifications.
abstract interface class Alerts {
  Future<AlertAccess> access();

  /// Shows the system's question. False when the answer was no.
  Future<bool> request();

  /// Opens the system screen that allows reminders on the minute.
  Future<void> requestOnTime();

  Future<void> openSettings();

  /// Replaces every reminder about a medicine.
  Future<void> remind(List<Reminder> reminders);

  /// Replaces every reminder about a visit.
  Future<void> remindVisits(List<VisitReminder> reminders);

  Future<void> showOrder({
    required int id,
    required String title,
    required String body,
  });

  Future<void> showVisit({
    required int id,
    required String title,
    required String body,
  });

  /// Whether to ask the server about orders and visits while the app is closed.
  Future<void> watch(bool on);

  /// Removes everything, shown or planned.
  Future<void> clear();

  /// Called when the user taps a notification, also when that starts the app.
  set onOpen(void Function(AlertTopic topic)? callback);
}

/// The same for the same [key] every time the app runs, which `hashCode` does
/// not promise. Android wants a positive 32-bit number.
int alertId(String key) => key.codeUnits.fold(
  0x811c9dc5,
  (hash, unit) => ((hash ^ unit) * 0x01000193) & 0x7fffffff,
);

/// One for each time of each medicine the user takes now.
List<Reminder> remindersFor(MedicineController medicines) {
  final now = medicines.now;
  return [
    for (final medicine in medicines.medicines)
      for (final time in medicine.times)
        _reminder(
          medicine,
          time,
          now,
          medicines
              .dosesOn(now, medicine: medicine)
              .where((dose) => dose.time == time)
              .firstOrNull,
        ),
  ];
}

Reminder _reminder(Medicine medicine, String time, DateTime now, Dose? dose) {
  final [hour, minute] = time.split(':').map(int.parse).toList();
  final waiting = dose != null && dose.isPending;
  final startsToday = waiting && dose.dueAt.isAfter(now);
  final state = dose != null && !waiting
      ? DoseState.logged
      : waiting && !startsToday && now.difference(dose.dueAt) < longestDelay
      ? DoseState.due
      : DoseState.ahead;
  return (
    id: alertId('${medicine.id} $time'),
    title: 'Time for ${medicine.label}',
    body: medicine.dosage.isEmpty ? 'Tap to log this dose.' : medicine.dosage,
    at: DateTime(
      now.year,
      now.month,
      now.day + (startsToday ? 0 : 1),
      hour,
      minute,
    ),
    today: state,
  );
}

/// What to tell the user about an order the pharmacy just answered, or null
/// when it is nothing they are waiting for.
({String title, String body})? orderNews(MedicineOrder order) {
  final pharmacy = order.pharmacy.name;
  final (title, text) = switch (order.status) {
    OrderStatus.confirmed => (
      'Order confirmed',
      '$pharmacy will prepare your medicines.',
    ),
    OrderStatus.ready when order.delivery => (
      'Your medicines are ready',
      '$pharmacy will bring them to you.',
    ),
    OrderStatus.ready => (
      'Your medicines are ready',
      'Collect them at '
          '${[pharmacy, order.pharmacy.place].where((s) => s.isNotEmpty).join(', ')}.',
    ),
    OrderStatus.declined => (
      'Order declined',
      '$pharmacy can’t prepare it. Try another pharmacy.',
    ),
    _ => (null, ''),
  };
  if (title == null) return null;
  return (title: title, body: [text, order.pharmacyNote].join(' ').trim());
}

/// What to tell the user about a visit that was [status] at [start] when they
/// last heard of it, or null when the clinic did nothing new.
///
/// Anyone can read a lock screen, so this has the doctor and the time only. The
/// clinic's name or note may say what the visit is for.
({String title, String body})? visitNews(
  Appointment visit, {
  required AppointmentStatus status,
  required DateTime start,
  required bool use24Hour,
}) {
  final moved = !visit.startsAt!.isAtSameMomentAs(start);
  final doctor = visit.providerName;
  final time = _visitTime(visit, use24Hour);
  final (title, text) = switch (visit.status) {
    AppointmentStatus.cancelled when visit.cancelledByClinic => (
      'Appointment cancelled',
      'The clinic cancelled your visit with $doctor on $time.',
    ),
    AppointmentStatus.confirmed when moved => (
      'Appointment moved',
      'The clinic moved your visit with $doctor to $time.',
    ),
    AppointmentStatus.confirmed when status == AppointmentStatus.requested => (
      'Appointment confirmed',
      'The clinic confirmed your visit with $doctor on $time.',
    ),
    _ => (null, ''),
  };
  if (title == null) return null;
  return (
    title: title,
    body: visit.clinicNote.isEmpty ? text : '$text Tap to read its note.',
  );
}

/// A day and an hour before each confirmed visit.
List<VisitReminder> visitRemindersFor(
  List<Appointment> visits,
  DateTime now, {
  required bool use24Hour,
}) => [
  for (final visit in upcomingVisits(visits, now))
    if (visit.status == AppointmentStatus.confirmed)
      for (final (title, before) in const [
        ('Appointment tomorrow', Duration(days: 1)),
        // Not "in an hour", because Android may show it late.
        ('Appointment soon', Duration(hours: 1)),
      ])
        if (visit.startsAt!.subtract(before) case final at
            when now.difference(at) < longestDelay)
          (
            // Another one when the visit moves, so that the old one is removed
            // even if its time has come.
            id: alertId(
              '${visit.id} ${before.inHours} '
              '${visit.startsAt!.millisecondsSinceEpoch}',
            ),
            title: title,
            body: '${visit.providerName}, ${_visitTime(visit, use24Hour)}',
            at: at,
          ),
];

/// "Wed 16 Sep at 9:00 AM".
String _visitTime(Appointment visit, bool use24Hour) {
  final start = visit.startsAt!.toLocal();
  final time = use24Hour ? DateFormat.Hm() : DateFormat.jm();
  return '${DateFormat('EEE d MMM').format(start)} at ${time.format(start)}';
}
