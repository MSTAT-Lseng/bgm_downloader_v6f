// BgmCalendar
// Helpers for ordering calendar days starting from a given weekday.

import 'CalendarModels.dart';

/// Orders [CalendarDay] entries starting from the current system weekday.
abstract final class CalendarOrdering {
  /// Converts a [DateTime] to Bangumi's weekday numbering (`1` = Monday ...
  /// `7` = Sunday).
  static int bangumiWeekday({DateTime? date}) {
    // Dart's DateTime.weekday already uses 1 = Monday ... 7 = Sunday.
    return (date ?? DateTime.now()).weekday;
  }

  /// Returns [days] sorted starting from the weekday of [startingFrom] (for
  /// example, Thursday -> Thu, Fri, Sat, Sun, Mon, Tue, Wed).
  static List<CalendarDay> orderedDays(
    List<CalendarDay> days, {
    DateTime? startingFrom,
  }) {
    return orderedDaysByWeekday(
      days,
      startingWeekday: bangumiWeekday(date: startingFrom),
    );
  }

  /// Returns a new list with [days] sorted starting from a Bangumi weekday ID
  /// (`1` = Monday ... `7` = Sunday).
  static List<CalendarDay> orderedDaysByWeekday(
    List<CalendarDay> days, {
    required int startingWeekday,
  }) {
    final sorted = List<CalendarDay>.of(days);
    sorted.sort(
      (lhs, rhs) => _offset(
        lhs.weekday.id,
        startingWeekday,
      ).compareTo(_offset(rhs.weekday.id, startingWeekday)),
    );
    return sorted;
  }

  static int _offset(int weekdayId, int startingWeekday) {
    final remainder = (weekdayId - startingWeekday) % 7;
    return remainder >= 0 ? remainder : remainder + 7;
  }
}
