import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
// With the old names too: phones still report some of them.
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import 'alert_controller.dart';
import 'alerts.dart';
import 'app_settings.dart';
import 'backend.dart';
import 'phone_calendar.dart';
import 'session_store.dart';

/// Also in AppDelegate.swift and Info.plist. It asks about visits too.
const _orderCheck = 'com.docme.patientApp.orders';

/// Reminders are planned on the phone, so they need no connection. News about
/// orders comes from asking the server now and then, because a real push needs
/// a Firebase and an Apple account.
class DeviceAlerts implements Alerts {
  static const _doses = NotificationDetails(
    android: AndroidNotificationDetails(
      'doses',
      'Medicine reminders',
      channelDescription: 'When it is time to take a medicine',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    iOS: DarwinNotificationDetails(),
  );
  static const _orders = NotificationDetails(
    android: AndroidNotificationDetails(
      'orders',
      'Pharmacy orders',
      channelDescription: 'When a pharmacy answers an order',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  late final Future<void> _ready = _start();
  void Function(AlertTopic topic)? _onOpen;
  Future<void> _queue = Future.value();

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _isSupported => _isAndroid || _isIos;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  Future<void> _start() async {
    tz.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final topic = AlertTopic.values.asNameMap()[response.payload];
        if (topic != null) _onOpen?.call(topic);
      },
    );
  }

  /// One at a time, so that signing out cannot be followed by the rest of a
  /// [remind] that had already started.
  Future<void> _inTurn(Future<void> Function() change) {
    final turn = _queue.then((_) => change());
    _queue = turn.catchError((_) {});
    return turn;
  }

  @override
  set onOpen(void Function(AlertTopic topic)? callback) => _onOpen = callback;

  @override
  Future<AlertAccess> access() async {
    if (!_isSupported) return AlertAccess.unsupported;
    await _ready;
    if (_isIos) {
      final options = await _ios?.checkPermissions();
      return options?.isEnabled ?? false ? AlertAccess.on : AlertAccess.off;
    }
    if (!(await _android?.areNotificationsEnabled() ?? false)) {
      return AlertAccess.off;
    }
    return await _canBeExact() ? AlertAccess.on : AlertAccess.late;
  }

  Future<bool> _canBeExact() async =>
      await _android?.canScheduleExactNotifications() ?? false;

  @override
  Future<bool> request() async {
    if (!_isSupported) return false;
    await _ready;
    return await (_isIos
            ? _ios?.requestPermissions(alert: true, sound: true)
            : _android?.requestNotificationsPermission()) ??
        false;
  }

  @override
  Future<void> requestOnTime() async {
    if (_isAndroid) await _android?.requestExactAlarmsPermission();
  }

  @override
  Future<void> openSettings() async {
    await (_isIos
        ? _ios?.openAppNotificationSettings()
        : _android?.openAppNotificationSettings());
  }

  @override
  Future<void> remind(List<Reminder> reminders) => _inTurn(() async {
    if (!_isSupported) return;
    await _ready;
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
    final mode = _isAndroid && await _canBeExact()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    final wanted = {for (final reminder in reminders) reminder.id};
    final planned = {
      for (final request in await _plugin.pendingNotificationRequests())
        request.id,
    };
    for (final id in planned.difference(wanted)) {
      await _plugin.cancel(id: id);
    }
    for (final reminder in reminders) {
      // Android may still be about to show it. Planning it again would move it
      // to tomorrow, and it repeats by itself anyway.
      if (reminder.today == DoseState.due && planned.contains(reminder.id)) {
        continue;
      }
      // Takes it off the screen too.
      if (reminder.today == DoseState.logged) {
        await _plugin.cancel(id: reminder.id);
      }
      await _schedule(reminder, mode);
    }
  });

  Future<void> _schedule(Reminder reminder, AndroidScheduleMode mode) {
    final at = reminder.at;
    final time = tz.TZDateTime(
      tz.local,
      at.year,
      at.month,
      at.day,
      at.hour,
      at.minute,
    );
    // iPhones ignore the date of a reminder that repeats, and would ask again
    // today about a dose taken early. Those are planned for tomorrow only, and
    // repeat again after the app was opened next.
    final skipsToday =
        time.difference(tz.TZDateTime.now(tz.local)) > const Duration(days: 1);
    return _plugin.zonedSchedule(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      scheduledDate: time,
      notificationDetails: _doses,
      androidScheduleMode: mode,
      payload: AlertTopic.dose.name,
      matchDateTimeComponents: _isIos && skipsToday
          ? null
          : DateTimeComponents.time,
    );
  }

  @override
  Future<void> showOrder({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_isSupported) return;
    await _ready;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _orders,
      payload: AlertTopic.order.name,
    );
  }

  @override
  Future<void> watch(bool on) async {
    if (!_isSupported) return;
    if (!on) return Workmanager().cancelByUniqueName(_orderCheck);
    await Workmanager().initialize(backgroundMain);
    await Workmanager().registerPeriodicTask(
      _orderCheck,
      _orderCheck,
      // The least Android allows. iPhones decide for themselves.
      frequency: const Duration(minutes: 15),
      initialDelay: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  @override
  Future<void> clear() => _inTurn(() async {
    if (!_isSupported) return;
    await _ready;
    await _plugin.cancelAll();
    await watch(false);
  });
}

/// Where the system starts DocMe in the background, without any screen.
@pragma('vm:entry-point')
void backgroundMain() => Workmanager().executeTask((_, _) async {
  await checkServer(
    Backend(store: SecureSessionStore()),
    AppSettings(await SharedPreferences.getInstance()),
  );
  // Always done. There is another one in 15 minutes, so no need to retry.
  return true;
});

/// Asks the server about the orders, and about the visits when they go into the
/// calendar. Stops doing so once there is nothing to wait for.
@visibleForTesting
Future<void> checkServer(
  Backend backend,
  AppSettings settings, {
  DateTime? now,
}) async {
  final session = await backend.auth.restore();
  if (session == null) return backend.alerts.watch(false);
  // Null when the server could not be reached.
  final orders = (await backend.pharmacies.orders(session)).valueOrNull;
  if (orders != null) await announceOrders(backend.alerts, settings, orders);
  final visits = settings.calendarOn == true
      ? (await backend.appointments.list(session, upcoming: true)).valueOrNull
      : const <Appointment>[];
  if (visits != null) {
    await syncCalendar(
      backend.calendar,
      settings,
      visits,
      now ?? DateTime.now(),
    );
  }
  if (orders == null || visits == null) return;
  if (visits.isEmpty && !orders.any((order) => order.status.isOpen)) {
    await backend.alerts.watch(false);
  }
}
