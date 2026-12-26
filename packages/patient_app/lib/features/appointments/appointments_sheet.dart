import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/not_loaded.dart';
import '../../data/appointment_controller.dart';
import 'appointment_card.dart';

/// Every upcoming appointment, each with a way to cancel it, and those the clinic
/// cancelled.
Future<void> showAppointments(
  BuildContext context,
  AppointmentController appointments,
) {
  return showDocMeSheet(
    context,
    title: 'Appointments',
    builder: (_) => ListenableBuilder(
      listenable: appointments,
      builder: (context, _) {
        if (!appointments.isLoaded) {
          return NotLoaded(
            failure: appointments.failure,
            onRetry: appointments.load,
          );
        }
        final upcoming = appointments.upcoming;
        final cancelled = appointments.cancelled;
        if (upcoming.isEmpty && cancelled.isEmpty) {
          return const EmptyState(
            icon: CupertinoIcons.calendar,
            title: 'No upcoming appointments',
            message: 'Find a provider in Discover and pick a time.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            for (final appointment in cancelled)
              AppointmentCard(appointment: appointment),
            for (final appointment in upcoming)
              AppointmentCard(
                appointment: appointment,
                footer: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    if (appointment.reason case final reason?
                        when reason.isNotEmpty)
                      Text(
                        'You told the clinic:\n$reason',
                        style: TextStyle(
                          fontSize: 15,
                          color: DocMeTokens.of(context).ink,
                        ),
                      ),
                    DocMeButton.quiet(
                      context,
                      label: 'Cancel appointment',
                      onTap: () =>
                          _confirmCancel(context, appointments, appointment),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}

Future<void> _confirmCancel(
  BuildContext context,
  AppointmentController appointments,
  Appointment appointment,
) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: const Text('Cancel this appointment?'),
      content: Text('Your time with ${appointment.providerName} is released.'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep it'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Cancel it'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  final result = await appointments.cancel(appointment);
  if (result case Err(:final failure) when context.mounted) {
    await showNotAvailable(
      context,
      title: 'Couldn’t cancel',
      message: failure.message,
    );
  }
}
