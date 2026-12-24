import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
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
      final confirmed = [
        for (final appointment in appointments.upcoming)
          if (appointment.status == AppointmentStatus.confirmed) appointment,
      ];
      if (confirmed.isEmpty) {
        return const EmptyState(
          icon: CupertinoIcons.bell,
          title: 'Nothing new',
          message: 'You’ll see it here when a clinic confirms an appointment.',
        );
      }
      return ContentGroup(
        children: [
          for (final appointment in confirmed)
            ContentTile(
              icon: CupertinoIcons.checkmark_seal_fill,
              accent: DocMeAccent.info,
              title: 'Appointment confirmed',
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
