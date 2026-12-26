import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../app/home_shell.dart';
import '../../data/backend.dart';
import '../../data/health_controller.dart';
import '../appointments/appointment_card.dart';
import '../appointments/appointments_sheet.dart';
import '../health/health_section.dart';
import '../medicines/medicines_section.dart';
import '../pharmacy/order_page.dart';
import '../pharmacy/orders.dart';
import 'widgets/adherence_cards.dart';
import 'widgets/dose_log_sheet.dart';
import 'widgets/next_dose_card.dart';

/// The Today dashboard: what to take next, what is happening next, and how
/// well the user is keeping up.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.account,
    required this.health,
    required this.onOpenTab,
  });

  final Account account;
  final HealthController health;
  final ValueChanged<AppTab> onOpenTab;

  @override
  Widget build(BuildContext context) {
    return DocMePage(
      maxWidth: DocMeLayout.maxContentWidth,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([
            account.medicines,
            account.appointments,
            account.orders,
            account.profile,
          ]),
          builder: (context, _) => _content(context),
        ),
      ],
    );
  }

  Widget _content(BuildContext context) {
    final medicines = account.medicines;
    final primary = [
      _nextDose(),
      _QuickActions(
        onLogDose: () => showDoseLog(context, medicines),
        onOrder: () => orderMedicines(context, account),
        onOpenTab: onOpenTab,
      ),
      for (final order in account.orders.current)
        OrderCard(
          order: order,
          now: medicines.now,
          onTap: () => showOrders(context, account.orders),
        ),
      if (medicines.medicines.isNotEmpty)
        MedicinesSection(medicines: medicines, photos: account.photos),
      if (medicines.adherence().due > 0) AdherenceCards(medicines: medicines),
    ];
    final secondary = [
      HealthSection(health: health),
      // When neither could be loaded, one card with "Try again" is enough.
      if (medicines.isLoaded || account.appointments.failure == null)
        ..._nextAppointment(context),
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
        _Greeting(now: medicines.now, name: account.profile.value?.fullName),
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

  Widget _nextDose() {
    final medicines = account.medicines;
    if (medicines.isLoaded) {
      return NextDoseCard(medicines: medicines, photos: account.photos);
    }
    final failure = medicines.failure;
    return ContentCard(
      child: failure == null
          ? const SizedBox(height: 220, child: CupertinoActivityIndicator())
          : LoadFailure(failure: failure, onRetry: account.refresh),
    );
  }

  /// With nothing else to come, also what the clinic cancelled.
  List<Widget> _nextAppointment(BuildContext context) {
    final appointments = account.appointments;
    AppointmentCard card(Appointment appointment) => AppointmentCard(
      appointment: appointment,
      onTap: () => showAppointments(context, appointments),
    );
    final next = appointments.upcoming.firstOrNull;
    return next == null
        ? [...appointments.cancelled.map(card), _noAppointment()]
        : [card(next)];
  }

  Widget _noAppointment() {
    final appointments = account.appointments;
    final failure = appointments.failure;
    if (failure != null) {
      return ContentCard(
        child: LoadFailure(failure: failure, onRetry: account.refresh),
      );
    }
    return ContentGroup(
      children: [
        if (appointments.isLoaded)
          ContentTile(
            icon: CupertinoIcons.calendar,
            accent: DocMeAccent.primary,
            title: 'No upcoming appointments',
            subtitle: 'Find a provider and pick a time',
            onTap: () => onOpenTab(AppTab.discover),
          )
        else
          const ContentTile(
            icon: CupertinoIcons.calendar,
            accent: DocMeAccent.primary,
            title: 'Appointments',
            subtitle: 'Loading…',
          ),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.now, required this.name});

  final DateTime now;

  /// Null until the profile has loaded.
  final String? name;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final greeting = switch (now.hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 18 => 'Good afternoon',
      _ => 'Good evening',
    };
    final firstName = name?.split(' ').first;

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
            firstName == null ? greeting : '$greeting, $firstName',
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
  const _QuickActions({
    required this.onLogDose,
    required this.onOrder,
    required this.onOpenTab,
  });

  final VoidCallback onLogDose;
  final VoidCallback onOrder;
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
        action(CupertinoIcons.bag_fill, 'Order meds', onOrder),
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
            'Emergency visits can’t be requested in the app yet. If this is an '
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
