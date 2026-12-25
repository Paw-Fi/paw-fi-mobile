// Days are counted by the calendar, never as 24 hours: the day the clocks
// change has 23 or 25.

int calendarDaysBetween(DateTime start, DateTime end) => DateTime.utc(
  end.year,
  end.month,
  end.day,
).difference(DateTime.utc(start.year, start.month, start.day)).inDays;

/// The start of the day [offset] days from the day of [date].
DateTime calendarDay(DateTime date, int offset) =>
    DateTime(date.year, date.month, date.day + offset);

/// [value] some days later or earlier, at the same time of day.
DateTime addCalendarDays(DateTime value, int days) => DateTime(
  value.year,
  value.month,
  value.day + days,
  value.hour,
  value.minute,
  value.second,
  value.millisecond,
  value.microsecond,
);
