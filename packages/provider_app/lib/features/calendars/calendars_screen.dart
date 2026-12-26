import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';
import '../connections/service_card.dart';
import 'calendar_row.dart';
import 'choose_calendars_page.dart';
import 'link_sections.dart';

/// The calendars that decide when a doctor is free, and where visits show up.
class CalendarsScreen extends StatefulWidget {
  const CalendarsScreen({super.key, required this.office});

  final Office office;

  @override
  State<CalendarsScreen> createState() => _CalendarsScreenState();
}

class _CalendarsScreenState extends State<CalendarsScreen>
    with ReloadWhenShown {
  Office get _office => widget.office;

  Future<Result<(List<OutsideConnection>, OwnCalendars)>> _load() async {
    final (connections, calendars) = await (
      _office.provider.connections(_office.session),
      _office.provider.calendars(_office.session),
    ).wait;
    return switch (connections) {
      Err(:final failure) => Err(failure),
      Ok(:final value) => calendars.map((calendars) => (value, calendars)),
    };
  }

  Future<void> _sync() async {
    final result = await _office.provider.syncCalendars(_office.session);
    if (!mounted) return;
    reload();
    if (result case Err(:final failure)) {
      await showNotAvailable(
        context,
        title: 'Not synced',
        message: failure.message,
      );
    }
  }

  @override
  Widget build(BuildContext context) => DocMePage(
    maxWidth: DocMeLayout.maxContentWidth,
    children: [
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 4),
        child: MutedText(
          'Busy times in your calendars are kept free of visits, and confirmed '
          'visits are added to your calendar.',
        ),
      ),
      ResultBuilder(
        query: reloads,
        load: _load,
        builder: (context, loaded) {
          final (connections, own) = loaded;
          OutsideConnection connection(OutsideService service) =>
              connections.firstWhere((c) => c.service == service);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (own.calendars.isNotEmpty) ...[
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: WaitButton(
                    label: 'Sync now',
                    quiet: true,
                    icon: CupertinoIcons.arrow_2_circlepath,
                    onTap: _sync,
                  ),
                ),
              ],
              TwoColumns(
                first: [
                  const SectionHeader('Your accounts'),
                  _account(
                    connection(OutsideService.googleCalendar),
                    CalendarKind.google,
                    own.calendars,
                  ),
                  const SizedBox(height: 12),
                  _account(
                    connection(OutsideService.microsoftCalendar),
                    CalendarKind.microsoft,
                    own.calendars,
                  ),
                ],
                second: [
                  const SectionHeader('Any other calendar'),
                  CalendarLinks(
                    office: _office,
                    calendars: _ofKind(own.calendars, CalendarKind.link),
                    onChanged: reload,
                  ),
                  const SectionHeader('Your visits in any calendar app'),
                  VisitFeedCard(
                    office: _office,
                    link: _office.provider.resolve(own.feedPath),
                    onChanged: reload,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    ],
  );

  static List<OwnCalendar> _ofKind(List<OwnCalendar> all, CalendarKind kind) =>
      [...all.where((calendar) => calendar.kind == kind)];

  Widget _account(
    OutsideConnection connection,
    CalendarKind kind,
    List<OwnCalendar> all,
  ) {
    final calendars = _ofKind(all, kind);
    return ServiceCard(
      office: _office,
      connection: connection,
      icon: CupertinoIcons.calendar,
      purpose:
          'DocMe reads only when you are busy, never what for, and adds your '
          'confirmed visits.',
      onDisconnect:
          'Its calendars are taken out of DocMe. Their busy times are then open '
          'for visits, and the visits DocMe added there are removed.',
      onChanged: reload,
      children: [
        if (calendars.isEmpty && !connection.needsSignIn)
          const MutedText('Now choose which calendars DocMe may use.'),
        for (final calendar in calendars)
          CalendarRow(office: _office, calendar: calendar, onRemoved: reload),
        if (!connection.needsSignIn)
          WaitButton(
            label: 'Choose calendars',
            quiet: calendars.isNotEmpty,
            onTap: () async {
              final changed = await Navigator.of(context).push(
                CupertinoPageRoute<bool>(
                  builder: (_) => ChooseCalendarsPage(
                    office: _office,
                    service: connection.service,
                    calendars: calendars,
                  ),
                ),
              );
              if (changed == true && mounted) reload();
            },
          ),
      ],
    );
  }
}
