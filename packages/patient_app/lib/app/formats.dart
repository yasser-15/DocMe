import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

/// Clock time in the device's own 12- or 24-hour style.
String formatTime(BuildContext context, DateTime instant) {
  final local = instant.toLocal();
  return MediaQuery.alwaysUse24HourFormatOf(context)
      ? DateFormat.Hm().format(local)
      : DateFormat.jm().format(local);
}

String formatDay(DateTime instant) =>
    DateFormat('EEE d MMM').format(instant.toLocal());

/// "In 42 min", "In 3 h 5 min", "Due now", "Due 20 min ago".
String formatDue(DateTime due, DateTime now) {
  final minutes = (due.difference(now).inSeconds / 60).ceil();
  if (minutes == 0) return 'Due now';
  final hours = minutes.abs() ~/ 60;
  final rest = minutes.abs() % 60;
  final span = [
    if (hours > 0) '$hours h',
    if (rest > 0) '$rest min',
  ].join(' ');
  return minutes > 0 ? 'In $span' : 'Due $span ago';
}
