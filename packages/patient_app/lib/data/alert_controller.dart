import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'alerts.dart';
import 'app_settings.dart';
import 'appointment_controller.dart';
import 'medicine_controller.dart';
import 'order_controller.dart';
import 'phone_calendar.dart';

/// Keeps the phone's notifications in step with the user's medicines and orders,
/// and its calendar with the confirmed visits.
class AlertController {
  AlertController(
    this._alerts,
    this._calendar,
    this._settings,
    this._medicines,
    this._orders,
    this._appointments, {
    required this.offerOnTime,
    required this.offerCalendar,
  }) {
    _medicines.addListener(_update);
    _orders.addListener(_update);
    _appointments.addListener(_update);
    _settings.addListener(_update);
  }

  final Alerts _alerts;
  final PhoneCalendar _calendar;
  final AppSettings _settings;
  final MedicineController _medicines;
  final OrderController _orders;
  final AppointmentController _appointments;

  /// Asks the user whether to open the system screen for reminders on time.
  final Future<bool> Function() offerOnTime;

  /// Asks the user, once, whether visits may go into the calendar.
  final Future<void> Function() offerCalendar;

  /// What the phone was last told, so that it is only told about changes.
  List<Reminder>? _reminders;
  List<MedicineOrder>? _announced;
  bool? _watching;

  Future<void> _queue = Future.value();
  bool _disposed = false;

  /// Tells the phone everything again: the time zone or a permission may have
  /// changed while the app was away.
  void refresh() {
    _reminders = null;
    _watching = null;
    _update();
  }

  // One at a time, or an older list could be written over a newer one.
  void _update() => _queue = _queue.then((_) async {
    try {
      await _sync();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    }
  });

  Future<void> _sync() async {
    await _syncAlerts();
    // After the questions about notifications, so they are not on top of each
    // other.
    if (_disposed || !_appointments.isLoaded) return;
    await offerCalendar();
    if (_disposed) return;
    await syncCalendar(
      _calendar,
      _settings,
      _appointments.upcoming,
      _appointments.now,
    );
  }

  /// Null while it is not known yet.
  bool? get _shouldWatch {
    final waitsForClinic =
        _settings.calendarOn == true && _appointments.upcoming.isNotEmpty;
    if (_orders.hasOpen || waitsForClinic) return true;
    return _orders.isLoaded && _appointments.isLoaded ? false : null;
  }

  Future<void> _syncAlerts() async {
    if (_disposed) return;
    if (_orders.isLoaded && !identical(_orders.orders, _announced)) {
      final orders = _announced = _orders.orders;
      await announceOrders(_alerts, _settings, orders);
    }
    if (_disposed) return;
    final watch = _shouldWatch;
    if (watch != null && watch != _watching) {
      _watching = watch;
      await _alerts.watch(watch);
    }
    if (_disposed || !_medicines.isLoaded) return;
    final reminders = remindersFor(_medicines);
    if (!listEquals(reminders, _reminders)) {
      _reminders = reminders;
      await _alerts.remind(reminders);
    }
    if (_disposed) return;
    if (reminders.isNotEmpty || _orders.hasOpen) {
      await _ask(hasReminders: reminders.isNotEmpty);
    }
  }

  /// Each question once, and only when there is something to notify about.
  Future<void> _ask({required bool hasReminders}) async {
    if (!_settings.askedForAlerts) {
      _settings.askedForAlerts = true;
      await _alerts.request();
    }
    if (_disposed || !hasReminders || _settings.askedForOnTime) return;
    if (await _alerts.access() != AlertAccess.late || _disposed) return;
    _settings.askedForOnTime = true;
    if (await offerOnTime()) await _alerts.requestOnTime();
  }

  void dispose() {
    _disposed = true;
    _medicines.removeListener(_update);
    _orders.removeListener(_update);
    _appointments.removeListener(_update);
    _settings.removeListener(_update);
  }
}

/// Shows a notification for each order the pharmacy answered since the last
/// call, whether that was made by the app or in the background.
Future<void> announceOrders(
  Alerts alerts,
  AppSettings settings,
  List<MedicineOrder> orders,
) async {
  final before = await settings.readOrderStatuses();
  // Saved first: missing one is better than repeating it every 15 minutes.
  await settings.writeOrderStatuses({
    for (final order in orders) order.id: order.status.name,
  });
  for (final order in orders) {
    final known = before[order.id];
    // An order seen for the first time is not news.
    if (known == null || known == order.status.name) continue;
    if (orderNews(order) case (:final title, :final body)) {
      await alerts.showOrder(id: alertId(order.id), title: title, body: body);
    }
  }
}
