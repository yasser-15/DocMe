import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phone_calendar.dart';

/// The calendars of an Android phone or an iPhone. The one DocMe makes stays on
/// an Android phone; an iPhone keeps it in iCloud when the user has that.
class DevicePhoneCalendar implements PhoneCalendar {
  static const _name = 'DocMe';
  static const _idKey = 'docme.calendar_id';

  /// One that has to go, but could not without access.
  static const _leftKey = 'docme.calendar_left';

  final _plugin = DeviceCalendar.instance;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isSupported =>
      _isAndroid || !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<CalendarAccess> access() async => !_isSupported
      ? CalendarAccess.unsupported
      : await _plugin.hasPermissions() == CalendarPermissionStatus.granted
      ? CalendarAccess.on
      : CalendarAccess.off;

  @override
  Future<bool> request() async =>
      _isSupported &&
      await _plugin.requestPermissions() == CalendarPermissionStatus.granted;

  @override
  Future<void> openSettings() => _plugin.openAppSettings();

  @override
  Future<bool> prepare() async {
    final prefs = await _prefs();
    final calendars = await _plugin.listCalendars();
    final id = prefs.getString(_idKey);
    if (calendars.any((calendar) => calendar.id == id)) return false;

    // Android keeps the calendar when DocMe is uninstalled. Its visits would be
    // in there twice.
    final left = prefs.getString(_leftKey);
    for (final old in calendars) {
      if (old.id == left ||
          _isAndroid && old.accountName == _name && old.name == _name) {
        await _plugin.deleteCalendar(old.id);
      }
    }
    await prefs.remove(_leftKey);
    final created = await _plugin.createCalendar(
      name: _name,
      colorHex: '#17693B',
      android: const CalendarOptionsAndroid(accountName: _name),
    );
    await prefs.setString(_idKey, created);
    return true;
  }

  @override
  Future<String> add(CalendarEntry entry) async => _plugin.createEvent(
    // Without one, it would go into the user's own calendar.
    calendarId: (await _prefs()).getString(_idKey)!,
    title: entry.title,
    location: entry.place,
    startDate: entry.start.toLocal(),
    endDate: entry.end.toLocal(),
  );

  @override
  Future<void> move(String id, DateTime start, DateTime end) => _unlessGone(
    () => _plugin.updateEvent(
      instanceId: id,
      startDate: start.toLocal(),
      endDate: end.toLocal(),
      // The user may have made it one, and the time would be lost.
      isAllDay: false,
    ),
  );

  @override
  Future<void> removeReminders(String id) => _unlessGone(() async {
    final reminders = (await _plugin.getEvent(id))?.reminders ?? const [];
    final own = [
      for (final before in reminders)
        if (before.inMinutes != 24 * 60 && before.inMinutes != 60) before,
    ];
    if (own.length == reminders.length) return;
    await _plugin.updateEvent(
      instanceId: id,
      reminders: own.isEmpty ? const Patch.clear() : Patch.set(own),
    );
  });

  @override
  Future<void> remove(String id) =>
      _unlessGone(() => _plugin.deleteEvent(instanceId: id));

  @override
  Future<void> clear() async {
    final prefs = await _prefs();
    final id = prefs.getString(_idKey);
    if (id == null) return;
    await prefs.remove(_idKey);
    if (await access() == CalendarAccess.on) {
      await _unlessGone(() => _plugin.deleteCalendar(id));
    } else {
      await prefs.setString(_leftKey, id);
    }
  }

  /// Leaves an entry alone that the user deleted, or made into one that repeats.
  Future<void> _unlessGone(Future<void> Function() change) async {
    try {
      await change();
    } on DeviceCalendarException catch (error) {
      if (error.errorCode != DeviceCalendarError.notFound &&
          error.errorCode != DeviceCalendarError.invalidArguments) {
        rethrow;
      }
    }
  }

  /// Read again, because the background check may have made the calendar.
  Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs;
  }
}
