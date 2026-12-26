import 'package:intl/intl.dart';

import '../data/app_settings.dart';

/// Distance in the unit chosen in settings, to the nearest whole from 10 up.
String formatDistance(double km, DistanceUnit unit) {
  final (value, name) = switch (unit) {
    DistanceUnit.kilometres => (km, 'km'),
    DistanceUnit.miles => (km / 1.609344, 'mi'),
  };
  return '${NumberFormat(value < 10 ? '0.0' : '#,##0').format(value)} $name';
}
