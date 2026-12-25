import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/not_available.dart';
import '../../data/app_settings.dart';
import '../../data/phone_calendar.dart';

/// Whether visits go into the phone's calendar, and the way to change that.
class CalendarTile extends StatefulWidget {
  const CalendarTile({super.key, required this.calendar});

  final PhoneCalendar calendar;

  @override
  State<CalendarTile> createState() => _CalendarTileState();
}

class _CalendarTileState extends State<CalendarTile> {
  late final AppLifecycleListener _lifecycle;
  CalendarAccess? _access;

  @override
  void initState() {
    super.initState();
    _load();
    // The user may come back from the system settings.
    _lifecycle = AppLifecycleListener(onResume: _load);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final access = await widget.calendar.access();
    if (mounted) setState(() => _access = access);
  }

  Future<void> _turnOn(AppSettings settings) async {
    final allowed = await widget.calendar.request();
    settings.calendarOn = true;
    // The system asks only once or twice. After that, only its settings help.
    if (!allowed) await widget.calendar.openSettings();
    await _load();
  }

  Future<void> _turnOff(AppSettings settings) async {
    final sure = await confirm(
      context,
      title: 'Stop adding visits?',
      message:
          'The DocMe calendar and the visits in it are removed. Your '
          'appointments stay booked.',
      action: 'Stop',
    );
    if (sure) await leaveCalendar(widget.calendar, settings, on: false);
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final access = _access;
    final isOn = access == CalendarAccess.on && settings.calendarOn == true;
    return ContentGroup(
      children: [
        ContentTile(
          icon: CupertinoIcons.calendar,
          accent: DocMeAccent.info,
          title: 'Confirmed visits',
          subtitle: switch (access) {
            null => 'Checking…',
            CalendarAccess.unsupported => 'Not available on this device',
            _ when isOn => 'On, with reminders a day and an hour before',
            _ => 'Off. Tap to turn on',
          },
          onTap: access == null || access == CalendarAccess.unsupported
              ? null
              : () => isOn ? _turnOff(settings) : _turnOn(settings),
        ),
      ],
    );
  }
}
