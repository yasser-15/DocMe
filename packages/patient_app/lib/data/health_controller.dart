import 'package:flutter/foundation.dart';

import 'app_settings.dart';
import 'days.dart';
import 'health_source.dart';

/// The last [historyDays] days of readings from the phone's health app.
class HealthController extends ChangeNotifier {
  HealthController(this._source, this._settings, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Today included. Health Connect shares no more than this by default.
  static const historyDays = 30;

  final HealthSource _source;
  final AppSettings _settings;
  final DateTime Function() _clock;

  Map<HealthMetric, List<DayReading>>? _readings;
  HealthAccess? _access;
  bool _disposed = false;

  DateTime get now => _clock();

  /// Whether this device has a health app at all. False until known.
  bool get isSupported =>
      _access != null && _access != HealthAccess.unsupported;

  bool get needsInstall => _access == HealthAccess.needsInstall;

  /// The user connected it in DocMe and has not taken the permission back.
  bool get isConnected =>
      _settings.healthConnected &&
      (_access == HealthAccess.allowed ||
          // Apple Health never says whether reading is allowed.
          (_access == HealthAccess.notAllowed &&
              defaultTargetPlatform == TargetPlatform.iOS));

  bool get isLoaded => _readings != null;

  /// Oldest first, and only days with a reading.
  List<DayReading> of(HealthMetric metric) => _readings?[metric] ?? const [];

  Future<void> refresh() async {
    _access = await _source.access();
    if (_disposed) return;
    if (isConnected) {
      final now = _clock();
      final readings = await _source.read(
        from: lastDays(now, historyDays).first,
        to: now,
      );
      if (_disposed) return;
      // Disconnected meanwhile: do not bring the readings back.
      _readings = isConnected ? readings : null;
    } else {
      _readings = null;
    }
    notifyListeners();
  }

  /// Asks for permission. False when nothing was allowed.
  Future<bool> connect() async {
    final allowed = await _source.request();
    if (_disposed) return allowed;
    if (allowed) _settings.healthConnected = true;
    await refresh();
    return allowed;
  }

  /// Stops reading. The permission itself can only be removed in the health app.
  void disconnect() {
    _settings.healthConnected = false;
    _readings = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
