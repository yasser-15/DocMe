import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../data/app_settings.dart';
import 'visit_mode_icon.dart';

/// When, with whom, and how an appointment takes place, and what the clinic did
/// with it.
class AppointmentCard extends StatelessWidget {
  const AppointmentCard({
    super.key,
    required this.appointment,
    this.onTap,
    this.footer,
  });

  final Appointment appointment;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final start = appointment.startsAt!.toLocal();
    final note = appointment.clinicNote;
    final cancelled = appointment.status == AppointmentStatus.cancelled;
    // On a visit that still stands, the clinic only writes when it moves it.
    final moved =
        !cancelled &&
        (note.isNotEmpty ||
            SettingsScope.of(context).movedVisits.contains(appointment.id));

    final details = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 60),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.surfaceMuted,
            borderRadius: const BorderRadius.all(Radius.circular(16)),
          ),
          child: Column(
            children: [
              Text(
                DateFormat('MMM').format(start),
                style: TextStyle(fontSize: 13, color: tokens.inkMuted),
              ),
              Text(
                '${start.day}',
                style: TextStyle(
                  fontSize: 28,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -1,
                  color: tokens.ink,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              Text(
                appointment.providerName!,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  color: tokens.ink,
                ),
              ),
              Row(
                spacing: 6,
                children: [
                  Icon(
                    appointment.visitMode.icon,
                    size: 15,
                    color: tokens.inkMuted,
                  ),
                  Expanded(
                    child: Text(switch (appointment.visitMode) {
                      VisitMode.inPerson => appointment.clinic!,
                      VisitMode.video => 'Video call',
                      VisitMode.homeVisit =>
                        'Home visit, ${appointment.address}',
                    }, style: TextStyle(fontSize: 14, color: tokens.inkMuted)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${DateFormat.EEEE().format(start)}, '
                    '${formatTime(context, start)}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                  StatusBadge(
                    cancelled
                        ? 'Cancelled by the clinic'
                        : appointment.status.label,
                    accent: switch (appointment.status) {
                      AppointmentStatus.confirmed => DocMeAccent.primary,
                      AppointmentStatus.cancelled => DocMeAccent.emergency,
                      _ => DocMeAccent.medication,
                    },
                  ),
                  if (moved)
                    const StatusBadge(
                      'Moved by the clinic',
                      accent: DocMeAccent.info,
                    ),
                ],
              ),
              if (note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'From the clinic: $note',
                    style: TextStyle(fontSize: 15, color: tokens.ink),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    return ContentCard(
      onTap: onTap,
      child: footer == null
          ? details
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [details, footer!],
            ),
    );
  }
}
