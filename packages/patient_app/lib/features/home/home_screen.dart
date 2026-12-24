import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../app/formats.dart';
import '../../app/home_shell.dart';
import '../../app/not_available.dart';
import '../../data/dose_controller.dart';
import '../../data/sample_data.dart';
import 'widgets/adherence_cards.dart';
import 'widgets/dose_log_sheet.dart';
import 'widgets/next_dose_card.dart';

/// The Today dashboard: what to take next, what is happening next, and how
/// well the user is keeping up.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.doses, required this.onOpenTab});

  final DoseController doses;
  final ValueChanged<AppTab> onOpenTab;

  @override
  Widget build(BuildContext context) {
    return DocMePage(
      maxWidth: DocMeLayout.maxContentWidth,
      children: [
        ListenableBuilder(listenable: doses, builder: (_, _) => _content()),
      ],
    );
  }

  Widget _content() {
    final primary = [
      NextDoseCard(doses: doses),
      Builder(
        builder: (context) => _QuickActions(
          onLogDose: () => showDoseLog(context, doses),
          onOpenTab: onOpenTab,
        ),
      ),
    ];
    final secondary = [
      AdherenceCards(doses: doses),
      _AppointmentCard(now: doses.now),
      const _EmergencyCard(),
    ];

    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: children,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        _Greeting(now: doses.now),
        LayoutBuilder(
          builder: (context, constraints) =>
              constraints.maxWidth < DocMeLayout.twoColumnBreakpoint
              ? column([...primary, ...secondary])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    Expanded(child: column(primary)),
                    Expanded(child: column(secondary)),
                  ],
                ),
        ),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final greeting = switch (now.hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 18 => 'Good afternoon',
      _ => 'Good evening',
    };
    final firstName = SampleData.patientName.split(' ').first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          DateFormat('EEEE, d MMMM').format(now),
          style: TextStyle(fontSize: 15, color: tokens.inkMuted),
        ),
        Semantics(
          header: true,
          child: Text(
            '$greeting, $firstName',
            style: TextStyle(
              fontSize: 32,
              height: 1.1,
              fontWeight: FontWeight.w600,
              letterSpacing: -1.2,
              color: tokens.ink,
            ),
          ),
        ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.onLogDose, required this.onOpenTab});

  final VoidCallback onLogDose;
  final ValueChanged<AppTab> onOpenTab;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);

    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
      child: Pressable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            spacing: 8,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tokens.action,
                ),
                child: Icon(icon, size: 24, color: tokens.onAction),
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        action(CupertinoIcons.capsule_fill, 'Log dose', onLogDose),
        action(
          CupertinoIcons.search,
          'Find care',
          () => onOpenTab(AppTab.discover),
        ),
        action(
          CupertinoIcons.doc_text_fill,
          'My records',
          () => onOpenTab(AppTab.records),
        ),
      ],
    );
  }
}

class _AppointmentCard extends StatelessWidget {
  const _AppointmentCard({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final appointment = SampleData.nextAppointment(now);
    final start = appointment.startsAt!.toLocal();

    return ContentCard(
      child: Row(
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
                Text(
                  appointment.subtitle,
                  style: TextStyle(fontSize: 14, color: tokens.inkMuted),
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
                      appointment.status.label,
                      accent: DocMeAccent.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmergencyCard extends StatelessWidget {
  const _EmergencyCard();

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      // Someone may tap this in a real emergency, so say clearly that nobody
      // is coming and what to do instead.
      onTap: () => showNotAvailable(
        context,
        title: 'No request was sent',
        message:
            'Home visits can’t be requested in the app yet. If this is an '
            'emergency, call your local emergency number now.',
      ),
      child: Row(
        spacing: 14,
        children: [
          const AccentIcon(
            icon: CupertinoIcons.bolt_fill,
            accent: DocMeAccent.emergency,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  'Emergency home visit',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                Text(
                  'Request a provider to come to you',
                  style: TextStyle(fontSize: 14, color: tokens.inkMuted),
                ),
              ],
            ),
          ),
          Icon(
            CupertinoIcons.chevron_forward,
            size: 16,
            color: tokens.inkMuted,
          ),
        ],
      ),
    );
  }
}
