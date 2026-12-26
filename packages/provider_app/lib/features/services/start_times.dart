import 'package:docme_core/docme_core.dart';

/// Reads "9", "9:30", "14.00", "2 pm" or "2:30 PM" as `HH:MM`, or null.
String? readTime(String text) {
  final match = RegExp(r'^(\d{1,2})(?:[:.h](\d{2}))?\s*([ap])?\.?m?\.?$')
      .firstMatch(text.trim().toLowerCase());
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final minute = int.parse(match[2] ?? '0');
  if (match[3] case final half?) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  }
  if (hour > 23 || minute > 59) return null;
  return _clock(hour * 60 + minute);
}

/// Every start from [from], [every] minutes apart, whose visit of [duration]
/// minutes is over by [to].
List<String> startTimes({
  required String from,
  required String to,
  required int every,
  required int duration,
}) => [
  for (
    var start = _minutes(from);
    start + duration <= _minutes(to);
    start += every
  )
    _clock(start),
];

/// By day and then by time, as the server sorts them.
List<OpeningTime> sorted(Iterable<OpeningTime> times) =>
    times.toSet().toList()..sort(
      (a, b) => a.weekday != b.weekday
          ? a.weekday.compareTo(b.weekday)
          : a.time.compareTo(b.time),
    );

int _minutes(String time) =>
    int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3));

String _clock(int minutes) =>
    '${'${minutes ~/ 60}'.padLeft(2, '0')}:${'${minutes % 60}'.padLeft(2, '0')}';
