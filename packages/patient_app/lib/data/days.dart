/// The last [count] days as local midnights, oldest first and ending on [now]'s.
List<DateTime> lastDays(DateTime now, int count) => [
  for (var ago = count - 1; ago >= 0; ago--)
    DateTime(now.year, now.month, now.day - ago),
];
