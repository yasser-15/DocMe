import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/appointment_controller.dart';

/// News about the user's appointments.
Future<void> showNotifications(
  BuildContext context,
  AppointmentController appointments,
) {
  return showDocMeSheet(
    context,
    title: 'Notifications',
    builder: (context) {
      final cancelled = appointments.cancelled;
      final confirmed = [
        for (final appointment in appointments.upcoming)
          if (appointment.status == AppointmentStatus.confirmed) appointment,
      ];
      if (cancelled.isEmpty && confirmed.isEmpty) {
        return const EmptyState(
          icon: CupertinoIcons.bell,
          title: 'Nothing new',
          message:
              'You’ll see it here when a clinic confirms or cancels an '
              'appointment.',
        );
      }
      return ContentGroup(
        children: [
          for (final appointment in [...cancelled, ...confirmed])
            ContentTile(
              icon: appointment.status.isActive
                  ? CupertinoIcons.checkmark_seal_fill
                  : CupertinoIcons.xmark_seal_fill,
              accent: appointment.status.isActive
                  ? DocMeAccent.info
                  : DocMeAccent.emergency,
              title: appointment.status.isActive
                  ? 'Appointment confirmed'
                  : 'Cancelled by the clinic',
              subtitle:
                  '${appointment.specialtyName}, '
                  '${formatDay(appointment.startsAt!)} at '
                  '${formatTime(context, appointment.startsAt!)}',
            ),
        ],
      );
    },
  );
}
