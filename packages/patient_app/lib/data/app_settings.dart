import 'package:flutter/cupertino.dart';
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

/// The user's preferences, saved on this device.
class AppSettings extends ChangeNotifier {
  AppSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _appearanceKey = 'docme.appearance';
  static const _clockKey = 'docme.clock_style';
  static const _distanceKey = 'docme.distance_unit';
  static const _addressKey = 'docme.home_address';
  static const _healthKey = 'docme.health_connected';

  Appearance get appearance =>
      Appearance.values.asNameMap()[_prefs.getString(_appearanceKey)] ??
      Appearance.device;
  set appearance(Appearance value) => _save(_appearanceKey, value.name);

  ClockStyle get clockStyle =>
      ClockStyle.values.asNameMap()[_prefs.getString(_clockKey)] ??
      ClockStyle.device;
  set clockStyle(ClockStyle value) => _save(_clockKey, value.name);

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
