import 'dart:math' as math;

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../app/formats.dart';
import '../../app/result_builder.dart';
import '../../data/app_settings.dart';
import '../../data/backend.dart';
import '../appointments/visit_mode_icon.dart';
import '../settings/home_address.dart';

/// Pick a kind of visit, then a day, then a time.
class BookingSection extends StatelessWidget {
  const BookingSection({
    super.key,
    required this.account,
    required this.services,
    required this.service,
    required this.attempt,
    required this.start,
    required this.onService,
    required this.onStart,
  });

  final Account account;
  final List<ServiceOffering> services;
  final ServiceOffering service;

  /// Loads the open times again when it changes.
  final int attempt;
  final DateTime? start;
  final ValueChanged<ServiceOffering> onService;

  /// Called with null when the chosen time no longer applies.
  final ValueChanged<DateTime?> onStart;

  @override
  Widget build(BuildContext context) {
    final address = SettingsScope.of(context).homeAddress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Type of visit'),
        for (final s in services)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ServiceCard(
              service: s,
              selected: s == service,
              onTap: () => onService(s),
            ),
          ),
        if (service.visitMode == VisitMode.homeVisit)
          ContentGroup(
            children: [
              ContentTile(
                icon: CupertinoIcons.location_solid,
                accent: DocMeAccent.info,
                title: 'Your address',
                subtitle: address.isEmpty ? 'Add where to come' : address,
                onTap: () => editHomeAddress(context),
              ),
            ],
          ),
        const SectionHeader('Day'),
        ResultBuilder(
          key: ValueKey((service.id, attempt)),
          load: () => account.openStarts(service),
          builder: (context, starts) => _TimePicker(
            service: service,
            starts: [for (final start in starts) start.toLocal()],
            today: account.appointments.now,
            start: start,
            onStart: onStart,
          ),
        ),
      ],
    );
  }
}

class _TimePicker extends StatefulWidget {
  const _TimePicker({
    required this.service,
    required this.starts,
    required this.today,
    required this.start,
    required this.onStart,
  });

  final ServiceOffering service;

  /// Times that can be booked, in local time, soonest first.
  final List<DateTime> starts;
  final DateTime today;
  final DateTime? start;
  final ValueChanged<DateTime?> onStart;

  @override
  State<_TimePicker> createState() => _TimePickerState();
}

class _TimePickerState extends State<_TimePicker> {
  static const _weeks = Account.bookingWeeks;

  late final DateTime _today = widget.today;

  // Days from today, starting at the first one with a time.
  late int _selected = Iterable<int>.generate(_weeks * 7)
      .firstWhere((offset) => _starts(offset).isNotEmpty, orElse: () => 0);
  late int _week = _selected ~/ 7;

  DateTime _day(int offset) =>
      DateTime(_today.year, _today.month, _today.day + offset);

  List<DateTime> _starts(int offset) {
    final day = _day(offset);
    return [
      for (final start in widget.starts)
        if (start.year == day.year &&
            start.month == day.month &&
            start.day == day.day)
          start,
    ];
  }

  void _selectDay(int offset) {
    setState(() => _selected = offset);
    widget.onStart(null);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final service = widget.service;
    final starts = _starts(_selected);
    final muted = TextStyle(fontSize: 14, color: tokens.inkMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${DateFormat('d MMM').format(_day(_week * 7))} to '
                '${DateFormat('d MMM').format(_day(_week * 7 + 6))}',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
            ),
            _Arrow(
              icon: CupertinoIcons.chevron_back,
              label: 'Previous week',
              onTap: _week > 0 ? () => setState(() => _week--) : null,
            ),
            _Arrow(
              icon: CupertinoIcons.chevron_forward,
              label: 'Next week',
              onTap: _week < _weeks - 1 ? () => setState(() => _week++) : null,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          spacing: 6,
          children: [
            for (var i = _week * 7; i < _week * 7 + 7; i++)
              Expanded(
                child: _DayCell(
                  day: _day(i),
                  selected: i == _selected,
                  onTap: _starts(i).isEmpty ? null : () => _selectDay(i),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '${service.name}: ${formatWeekdays(service.weekdays)}',
          style: muted,
        ),
        SectionHeader('Time on ${formatDay(_day(_selected))}'),
        if (starts.isEmpty)
          Text('No times left. Choose another day.', style: muted)
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final start in starts)
                _TimeChip(
                  label: formatTime(context, start),
                  selected: start == widget.start,
                  onTap: () => widget.onStart(start),
                ),
            ],
          ),
      ],
    );
  }
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({
    required this.service,
    required this.selected,
    required this.onTap,
  });

  final ServiceOffering service;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Pressable(
      onTap: onTap,
      selected: selected,
      borderRadius: ContentCard.radius,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: ContentCard.radius,
          border: Border.all(
            color: selected ? tokens.action : tokens.hairline,
            width: 2,
          ),
        ),
        child: Row(
          spacing: 12,
          children: [
            AccentIcon(
              icon: service.visitMode.icon,
              accent: DocMeAccent.primary,
              size: 40,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    service.name,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                  Text(
                    '${formatPrice(service.price, service.currency)} · '
                    '${service.durationMin} min · '
                    '${formatWeekdays(service.weekdays)}',
                    style: TextStyle(fontSize: 13.5, color: tokens.inkMuted),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              size: 22,
              color: selected ? tokens.ink : tokens.inkMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: label,
    borderRadius: const BorderRadius.all(Radius.circular(22)),
    child: SizedBox.square(
      dimension: 44,
      child: Icon(icon, size: 18, color: DocMeTokens.of(context).ink),
    ),
  );
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.selected,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;

  /// Null when there is nothing to book that day.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final open = onTap != null;
    final active = selected && open;
    const radius = BorderRadius.all(Radius.circular(16));
    return Pressable(
      onTap: onTap,
      selected: active,
      semanticLabel:
          '${DateFormat('EEEE d MMMM').format(day)}'
          '${open ? '' : ', not available'}',
      borderRadius: radius,
      child: Container(
        height: math.min(MediaQuery.textScalerOf(context).scale(64), 96),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? tokens.action
              : open
              ? tokens.surface
              : null,
          borderRadius: radius,
          border: Border.all(color: tokens.hairline),
        ),
        // Seven columns are narrow, so shrink large text rather than clip it.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              Text(
                DateFormat.E().format(day),
                style: TextStyle(
                  fontSize: 13,
                  color: active ? tokens.onAction : tokens.inkMuted,
                ),
              ),
              Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: active ? tokens.onAction : tokens.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimeChip extends StatelessWidget {
  const _TimeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(22));
    return Pressable(
      onTap: onTap,
      selected: selected,
      borderRadius: radius,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? tokens.action : tokens.surface,
          borderRadius: radius,
          border: Border.all(color: tokens.hairline),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: selected ? tokens.onAction : tokens.ink,
          ),
        ),
      ),
    );
  }
}
