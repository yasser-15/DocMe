import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/visits.dart';

extension VisitText on ClinicVisit {
  IconData get icon => switch (visitMode) {
    VisitMode.inPerson => CupertinoIcons.building_2_fill,
    VisitMode.video => CupertinoIcons.videocam_fill,
    VisitMode.homeVisit => CupertinoIcons.house_fill,
  };

  /// "Video call · Follow-up", or once when the service is named after it.
  String get what => {visitMode.label, serviceName}.join(' · ');

  String get statusLabel => switch (status) {
    AppointmentStatus.requested => 'To confirm',
    AppointmentStatus.noShow => 'Did not come',
    _ => status.label,
  };

  DocMeAccent get accent => switch (status) {
    AppointmentStatus.requested => DocMeAccent.medication,
    AppointmentStatus.confirmed => DocMeAccent.primary,
    AppointmentStatus.completed => DocMeAccent.info,
    AppointmentStatus.cancelled ||
    AppointmentStatus.noShow => DocMeAccent.neutral,
  };

  bool get isCancelled => status == AppointmentStatus.cancelled;

  bool hasStarted(DateTime now) => !startsAt.isAfter(now);
}

/// "10:00 to 10:30".
String formatSpan(BuildContext context, DateTime from, DateTime to) =>
    '${formatTime(context, from)} to ${formatTime(context, to)}';

/// "Today", "Tomorrow" or "Tue 15 Sep".
String formatComingDay(DateTime instant, DateTime now) {
  final day = instant.toLocal();
  if (isSameDay(day, now)) return 'Today';
  if (isSameDay(day, addDays(now, 1))) return 'Tomorrow';
  return formatDay(day);
}
