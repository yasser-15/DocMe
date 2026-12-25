import 'package:flutter/cupertino.dart';

import '../../app/not_available.dart';
import '../../data/app_settings.dart';
import '../../data/backend.dart';
import '../../data/phone_calendar.dart';

/// Asks, once, whether visits may go into the phone's calendar. Only when the
/// user has one coming.
Future<void> offerCalendar(BuildContext context, Account account) async {
  final settings = SettingsScope.of(context);
  if (settings.calendarOn != null || account.appointments.upcoming.isEmpty) {
    return;
  }
  if (await account.calendar.access() == CalendarAccess.unsupported) return;
  // Not on top of another question. It is asked the next time instead.
  if (!context.mounted || !ModalRoute.of(context)!.isCurrent) return;
  final wanted = await confirm(
    context,
    title: 'Add visits to your calendar?',
    message:
        'When a clinic confirms a visit, DocMe can add it to your phone’s '
        'calendar and remind you a day and an hour before. The entry has the '
        'doctor and the place, never your medical problem.',
    action: 'Add them',
    keep: 'Not now',
    isDestructive: false,
  );
  settings.calendarOn = wanted && await account.calendar.request();
}
