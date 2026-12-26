import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum Appearance {
  device('Device', null),
  light('Light', Brightness.light),
  dark('Dark', Brightness.dark);

  const Appearance(this.label, this.brightness);
  final String label;

  /// Null follows the device.
  final Brightness? brightness;
}

enum ClockStyle {
  device('Device', null),
  twelveHour('12-hour', false),
  twentyFourHour('24-hour', true);

  const ClockStyle(this.label, this.use24Hour);
  final String label;

  /// Null follows the device.
  final bool? use24Hour;
}

enum DistanceUnit {
  kilometres('Kilometres'),
  miles('Miles');

  const DistanceUnit(this.label);
  final String label;
}

/// A visit as the user last heard of it.
typedef KnownVisit = ({
  AppointmentStatus status,
  DateTime start,

  /// Whether the clinic moved it.
  bool moved,
});

/// The user's preferences, saved on this device.
class AppSettings extends ChangeNotifier {
  AppSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _appearanceKey = 'docme.appearance';
  static const _clockKey = 'docme.clock_style';
  static const _distanceKey = 'docme.distance_unit';
  static const _addressKey = 'docme.home_address';
  static const _healthKey = 'docme.health_connected';
  static const _askedAlertsKey = 'docme.asked_for_alerts';
  static const _askedOnTimeKey = 'docme.asked_for_on_time';
  static const _orderStatusesKey = 'docme.order_statuses';
  static const _visitsKey = 'docme.visits';
  static const _visitsAskedKey = 'docme.visits_asked';
  static const _device24HourKey = 'docme.device_24_hour';
  static const _calendarKey = 'docme.calendar_on';
  static const _calendarEntriesKey = 'docme.calendar_entries';
  static const _calendarQuietKey = 'docme.calendar_quiet';

  Appearance get appearance =>
      Appearance.values.asNameMap()[_prefs.getString(_appearanceKey)] ??
      Appearance.device;
  set appearance(Appearance value) => _save(_appearanceKey, value.name);

  ClockStyle get clockStyle =>
      ClockStyle.values.asNameMap()[_prefs.getString(_clockKey)] ??
      ClockStyle.device;
  set clockStyle(ClockStyle value) => _save(_clockKey, value.name);

  /// Saved, because the background check cannot ask the phone.
  set deviceUses24Hour(bool value) => _prefs.setBool(_device24HourKey, value);

  /// For the times in notifications.
  bool get use24Hour =>
      clockStyle.use24Hour ?? _prefs.getBool(_device24HourKey) ?? false;

  DistanceUnit get distanceUnit =>
      DistanceUnit.values.asNameMap()[_prefs.getString(_distanceKey)] ??
      DistanceUnit.kilometres;
  set distanceUnit(DistanceUnit value) => _save(_distanceKey, value.name);

  /// For home visits and deliveries. Empty until set.
  String get homeAddress => _prefs.getString(_addressKey) ?? '';
  set homeAddress(String value) => _save(_addressKey, value.trim());

  /// Whether the user asked DocMe to read from the phone's health app.
  bool get healthConnected => _prefs.getBool(_healthKey) ?? false;
  set healthConnected(bool value) {
    _prefs.setBool(_healthKey, value);
    notifyListeners();
  }

  /// Whether the user was asked to allow notifications.
  bool get askedForAlerts => _prefs.getBool(_askedAlertsKey) ?? false;
  set askedForAlerts(bool value) => _prefs.setBool(_askedAlertsKey, value);

  /// Whether the user was offered reminders on the minute.
  bool get askedForOnTime => _prefs.getBool(_askedOnTimeKey) ?? false;
  set askedForOnTime(bool value) => _prefs.setBool(_askedOnTimeKey, value);

  /// The status of each order as the user last heard it, by order id.
  Future<Map<String, String>> readOrderStatuses() async {
    // The background check writes it too, outside this copy of the app.
    await _prefs.reload();
    return {
      for (final entry in _prefs.getStringList(_orderStatusesKey) ?? const [])
        entry.split(' ').first: entry.split(' ').last,
    };
  }

  Future<void> writeOrderStatuses(Map<String, String> statuses) =>
      _prefs.setStringList(_orderStatusesKey, [
        for (final MapEntry(:key, :value) in statuses.entries) '$key $value',
      ]);

  /// The visits still to come, by id, and when the server was asked for them.
  Future<({DateTime? asked, Map<String, KnownVisit> visits})>
  readVisits() async {
    // The background check writes it too, outside this copy of the app.
    await _prefs.reload();
    _updateMoved();
    final asked = _prefs.getInt(_visitsAskedKey);
    return (
      asked: asked == null ? null : DateTime.fromMillisecondsSinceEpoch(asked),
      visits: _visits,
    );
  }

  Future<void> writeVisits(
    Map<String, KnownVisit> visits, {
    required DateTime? asked,
  }) async {
    final saved = [
      asked == null
          ? _prefs.remove(_visitsAskedKey)
          : _prefs.setInt(_visitsAskedKey, asked.millisecondsSinceEpoch),
      _prefs.setStringList(_visitsKey, [
        for (final MapEntry(:key, :value) in visits.entries)
          '$key ${value.status.name} ${value.start.millisecondsSinceEpoch}'
              '${value.moved ? ' moved' : ''}',
      ]),
    ];
    _updateMoved();
    await saved.wait;
  }

  Map<String, KnownVisit> get _visits => {
    for (final entry in _prefs.getStringList(_visitsKey) ?? const [])
      if (entry.split(' ') case [
        final id,
        final status,
        final start,
        ...final rest,
      ])
        id: (
          status: AppointmentStatus.values.byName(status),
          start: DateTime.fromMillisecondsSinceEpoch(int.parse(start)),
          moved: rest.isNotEmpty,
        ),
  };

  /// The ids of the visits to come that the clinic moved.
  Set<String> get movedVisits => _moved;
  late Set<String> _moved = _readMoved();

  Set<String> _readMoved() => {
    for (final MapEntry(:key, :value) in _visits.entries)
      if (value.moved) key,
  };

  void _updateMoved() {
    final moved = _readMoved();
    if (setEquals(moved, _moved)) return;
    _moved = moved;
    notifyListeners();
  }

  /// Whether the reminders that calendar entries used to have are taken out.
  bool get calendarIsQuiet => _prefs.getBool(_calendarQuietKey) ?? false;
  set calendarIsQuiet(bool value) => _prefs.setBool(_calendarQuietKey, value);

  /// Whether confirmed visits go into the phone's calendar. Null until asked.
  bool? get calendarOn => _prefs.getBool(_calendarKey);
  set calendarOn(bool? value) {
    value == null
        ? _prefs.remove(_calendarKey)
        : _prefs.setBool(_calendarKey, value);
    notifyListeners();
  }

  /// What was added to the calendar and when the visit starts, by appointment
  /// id.
  Future<Map<String, ({String id, DateTime start})>>
  readCalendarEntries() async {
    // The background check writes it too, outside this copy of the app.
    await _prefs.reload();
    return {
      for (final entry in _prefs.getStringList(_calendarEntriesKey) ?? const [])
        if (entry.split(' ') case [final visit, final start, ...final id])
          visit: (
            id: id.join(' '),
            start: DateTime.fromMillisecondsSinceEpoch(int.parse(start)),
          ),
    };
  }

  Future<void> writeCalendarEntries(
    Map<String, ({String id, DateTime start})> entries,
  ) => _prefs.setStringList(_calendarEntriesKey, [
    for (final MapEntry(:key, :value) in entries.entries)
      '$key ${value.start.millisecondsSinceEpoch} ${value.id}',
  ]);

  // SharedPreferences updates its in-memory copy at once, so the getters above
  // are already correct when listeners run.
  void _save(String key, String value) {
    _prefs.setString(key, value);
    notifyListeners();
  }
}

/// Makes [AppSettings] available to every screen and route.
class SettingsScope extends InheritedNotifier<AppSettings> {
  const SettingsScope({
    super.key,
    required AppSettings settings,
    required super.child,
  }) : super(notifier: settings);

  /// Rebuilds the caller whenever a setting changes.
  static AppSettings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()!.notifier!;
}
