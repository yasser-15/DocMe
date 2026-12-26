import 'package:docme_core/docme_core.dart';

import 'app_settings.dart';

enum CalendarAccess {
  /// This device has no calendar DocMe can use (web, desktop).
  unsupported,

  /// Not allowed by the user.
  off,

  on,
}

/// A visit as it stands in the phone's calendar.
typedef CalendarEntry = ({
  String title,
  String place,
  DateTime start,
  DateTime end,
});

/// A calendar of DocMe's own among those on the phone. The user's other
/// calendars are never read or changed.
abstract interface class PhoneCalendar {
  Future<CalendarAccess> access();

  /// Shows the system's question. False when the answer was no.
  Future<bool> request();

  Future<void> openSettings();

  /// Makes the calendar if there is none. True when it is new, so empty.
  Future<bool> prepare();

  /// Returns the id of the new entry.
  Future<String> add(CalendarEntry entry);

  /// Changes the time only. Does nothing when the user has deleted it.
  Future<void> move(String id, DateTime start, DateTime end);

  /// Takes out the reminders a day and an hour before, which DocMe used to add.
  /// It reminds the user itself now. Any other reminder is the user's own.
  Future<void> removeReminders(String id);

  /// Does nothing when the user has already deleted it.
  Future<void> remove(String id);

  /// Removes the calendar and everything in it. Without access, that happens
  /// before the next one is made.
  Future<void> clear();
}

/// What others who can see the calendar may read: the doctor and the place,
/// never the specialty or the problem.
CalendarEntry calendarEntry(Appointment visit) => (
  title: 'Appointment with ${visit.providerName}',
  place: switch (visit.visitMode) {
    VisitMode.inPerson => visit.clinic ?? '',
    VisitMode.video => 'Video call',
    VisitMode.homeVisit => visit.address ?? '',
  },
  start: visit.startsAt!,
  end: visit.endsAt!,
);

/// Adds the visits the clinic has confirmed, moves those it moved and takes out
/// those that were cancelled. [visits] has to be every visit that is still to
/// come.
///
/// Each is added once, so what the user changes or deletes stays that way,
/// except for the time of a visit the clinic moves.
Future<void> syncCalendar(
  PhoneCalendar calendar,
  AppSettings settings,
  List<Appointment> visits,
  DateTime now,
) async {
  var added = await settings.readCalendarEntries();
  if (settings.calendarOn != true) return;
  final wanted = {
    for (final visit in visits)
      if (visit.status == AppointmentStatus.confirmed &&
          visit.startsAt!.isAfter(now))
        visit.id: visit,
  };
  if (added.isEmpty) {
    settings.calendarIsQuiet = true;
    if (wanted.isEmpty) return;
  }
  if (await calendar.access() != CalendarAccess.on) return;
  // Nothing of what was added before is in a new one.
  if (await calendar.prepare()) added = {};
  if (!settings.calendarIsQuiet) {
    for (final entry in added.values) {
      await calendar.removeReminders(entry.id);
    }
    settings.calendarIsQuiet = true;
  }

  for (final MapEntry(key: visitId, value: entry) in added.entries.toList()) {
    if (wanted.containsKey(visitId)) continue;
    // One that has taken place stays in the calendar.
    if (entry.start.isAfter(now)) await calendar.remove(entry.id);
    added.remove(visitId);
  }
  await settings.writeCalendarEntries(added);
  for (final visit in wanted.values) {
    final start = visit.startsAt!;
    final entry = added[visit.id];
    if (entry != null && entry.start.isAtSameMomentAs(start)) continue;
    final String id;
    if (entry == null) {
      id = await calendar.add(calendarEntry(visit));
    } else {
      id = entry.id;
      await calendar.move(id, start, visit.endsAt!);
    }
    // Turned off, or signed out, in the meantime.
    if (settings.calendarOn != true) return;
    added[visit.id] = (id: id, start: start);
    // After each, so that a failure further on does not add this one twice.
    await settings.writeCalendarEntries(added);
  }
}

/// Removes everything DocMe put in the calendar. [on] is null to ask again.
Future<void> leaveCalendar(
  PhoneCalendar calendar,
  AppSettings settings, {
  required bool? on,
}) async {
  settings.calendarOn = on;
  await settings.writeCalendarEntries(const {});
  await calendar.clear();
}
