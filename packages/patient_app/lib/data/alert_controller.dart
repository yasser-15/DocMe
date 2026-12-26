import 'package:docme_core/docme_core.dart';
import 'package:flutter/foundation.dart';

import 'alerts.dart';
import 'app_settings.dart';
import 'appointment_controller.dart';
import 'medicine_controller.dart';
import 'order_controller.dart';
import 'phone_calendar.dart';

/// Keeps the phone's notifications in step with the user's medicines, orders and
/// visits, and its calendar with the confirmed visits.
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
    _settings.addListener(_onSettings);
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
  List<VisitReminder>? _visitReminders;
  List<MedicineOrder>? _announced;
  List<Appointment>? _followed;
  bool? _watching;

  Future<void> _queue = Future.value();
  bool _disposed = false;

  /// Tells the phone everything again: the time zone or a permission may have
  /// changed while the app was away.
  void refresh() {
    _reminders = null;
    _visitReminders = null;
    _followed = null;
    _watching = null;
    _settings.deviceUses24Hour =
        PlatformDispatcher.instance.alwaysUse24HourFormat;
    _update();
  }

  void _onSettings() {
    // The times in the reminders may have to look different.
    _followed = null;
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
    if (_disposed || !await _isNewest() || _disposed) return;
    await syncCalendar(
      _calendar,
      _settings,
      _appointments.upcoming,
      _appointments.now,
    );
  }

  Future<bool> _isNewest() =>
      isNewest(_settings, asked: _appointments.asked, now: _appointments.now);

  Future<void> _followVisits() async {
    final visits = _appointments.visits;
    if (visits == null || identical(visits, _followed)) return;
    _followed = visits;
    final now = _appointments.now;
    if (!await _isNewest() || _disposed) return;
    await announceVisits(
      _alerts,
      _settings,
      visits,
      asked: _appointments.asked,
      now: now,
    );
    if (_disposed) return;
    final reminders = visitRemindersFor(
      visits,
      now,
      use24Hour: _settings.use24Hour,
    );
    if (!listEquals(reminders, _visitReminders)) {
      _visitReminders = reminders;
      await _alerts.remindVisits(reminders);
    }
  }

  /// Null while it is not known yet.
  Future<bool?> _shouldWatch() async {
    if (_orders.hasOpen) return true;
    if (_appointments.upcoming.isNotEmpty &&
        (_settings.calendarOn == true || (await _alerts.access()).isAllowed)) {
      return true;
    }
    return _orders.isLoaded && _appointments.isLoaded ? false : null;
  }

  Future<void> _syncWatch() async {
    final watch = await _shouldWatch();
    if (_disposed || watch == null || watch == _watching) return;
    _watching = watch;
    await _alerts.watch(watch);
  }

  Future<void> _syncAlerts() async {
    if (_disposed) return;
    if (_orders.isLoaded && !identical(_orders.orders, _announced)) {
      final orders = _announced = _orders.orders;
      await announceOrders(_alerts, _settings, orders);
    }
    if (_disposed) return;
    await _followVisits();
    if (_disposed) return;
    await _syncWatch();
    if (_disposed) return;
    if (_medicines.isLoaded) {
      final reminders = remindersFor(_medicines);
      if (!listEquals(reminders, _reminders)) {
        _reminders = reminders;
        await _alerts.remind(reminders);
      }
      if (_disposed) return;
    }
    final hasReminders =
        (_reminders?.isNotEmpty ?? false) ||
        (_visitReminders?.isNotEmpty ?? false);
    if (hasReminders || _orders.hasOpen || _appointments.upcoming.isNotEmpty) {
      await _ask(hasReminders: hasReminders);
      if (_disposed) return;
      // Notifications may be allowed only now.
      await _syncWatch();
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
    _settings.removeListener(_onSettings);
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

/// Whether nothing asked of the server after [asked] was handled yet. The app
/// and the background check each have a list of the visits, and an older one must
/// not undo what a newer one did.
Future<bool> isNewest(
  AppSettings settings, {
  required DateTime asked,
  required DateTime now,
}) async {
  final (asked: handled, visits: _) = await settings.readVisits();
  // One in the future is from before the user set the clock back.
  return handled == null || handled.isAfter(now) || !handled.isAfter(asked);
}

/// Shows a notification for each visit the clinic confirmed, moved or cancelled
/// since the last call, whether that was made by the app or in the background.
/// [visits] has the cancelled ones too.
Future<void> announceVisits(
  Alerts alerts,
  AppSettings settings,
  List<Appointment> visits, {
  required DateTime asked,
  required DateTime now,
}) async {
  final (asked: _, visits: before) = await settings.readVisits();
  // Saved first: missing one is better than repeating it every 15 minutes.
  await settings.writeVisits({
    for (final visit in upcomingVisits(visits, now))
      visit.id: (
        status: visit.status,
        start: visit.startsAt!,
        moved: switch (before[visit.id]) {
          null => false,
          final known =>
            known.moved || !known.start.isAtSameMomentAs(visit.startsAt!),
        },
      ),
  }, asked: asked);
  for (final visit in visits) {
    final known = before[visit.id];
    // A visit seen for the first time is not news, nor is one that is over.
    if (known == null || !visit.endsAt!.isAfter(now)) continue;
    if (visitNews(
          visit,
          status: known.status,
          start: known.start,
          use24Hour: settings.use24Hour,
        )
        case (:final title, :final body)) {
      await alerts.showVisit(
        id: alertId('visit ${visit.id}'),
        title: title,
        body: body,
      );
    }
  }
}
