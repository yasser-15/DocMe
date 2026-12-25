import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../data/app_settings.dart';

/// Clock time in the device's own 12- or 24-hour style.
String formatTime(BuildContext context, DateTime instant) {
  final local = instant.toLocal();
  return MediaQuery.alwaysUse24HourFormatOf(context)
      ? DateFormat.Hm().format(local)
      : DateFormat.jm().format(local);
}

String formatDay(DateTime instant) =>
    DateFormat('EEE d MMM').format(instant.toLocal());

/// "5 December 1983".
String formatDate(DateTime instant) =>
    DateFormat('d MMMM y').format(instant.toLocal());

/// "November 2026".
String formatMonth(DateTime instant) =>
    DateFormat.yMMMM().format(instant.toLocal());

/// "In 42 min", "In 3 h 5 min", "Due now", "Due 20 min ago".
String formatDue(DateTime due, DateTime now) {
  final minutes = (due.difference(now).inSeconds / 60).ceil();
  if (minutes == 0) return 'Due now';
  final hours = minutes.abs() ~/ 60;
  final rest = minutes.abs() % 60;
  final span = [if (hours > 0) '$hours h', if (rest > 0) '$rest min'].join(' ');
  return minutes > 0 ? 'In $span' : 'Due $span ago';
}

String formatPrice(num price, String currency) => NumberFormat.simpleCurrency(
  name: currency,
  decimalDigits: price == price.roundToDouble() ? 0 : 2,
).format(price);

/// Distance in the unit chosen in settings, to the nearest whole from 10 up.
String formatDistance(double km, DistanceUnit unit) {
  final (value, name) = switch (unit) {
    DistanceUnit.kilometres => (km, 'km'),
    DistanceUnit.miles => (km / 1.609344, 'mi'),
  };
  return '${NumberFormat(value < 10 ? '0.0' : '#,##0').format(value)} $name';
}

/// "Mon, Wed and Fri", or "Mon to Fri" for an unbroken run of three or more.
String formatWeekdays(Set<int> weekdays) {
  // 1 January 2024 was a Monday.
  String name(int weekday) => DateFormat.E().format(DateTime(2024, 1, weekday));
  final days = weekdays.toList()..sort();
  if (days.length >= 3 && days.last - days.first == days.length - 1) {
    return '${name(days.first)} to ${name(days.last)}';
  }
  final names = days.map(name).toList();
  if (names.length < 2) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// "Today", "Yesterday" or "Tue 15 Sep".
String formatRecentDay(DateTime day, DateTime now) {
  // Through UTC, because a local day is not always 24 hours long.
  final ago = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
  return switch (ago) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => formatDay(day),
  };
}

/// [formatTime] for an `HH:MM` of any day.
String formatClock(BuildContext context, String time) =>
    formatTime(context, DateTime.parse('2024-01-01 $time'));
