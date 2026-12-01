/// Date ranges in Algeria's time (UTC+1 all year, no daylight saving),
/// whatever the time zone set on the phone or the computer.
library;

const algiersOffset = Duration(hours: 1);

/// A calendar day in Algiers: year, month, day only.
DateTime algiersDay(DateTime instant) {
  final w = instant.toUtc().add(algiersOffset);
  return DateTime.utc(w.year, w.month, w.day);
}

/// Today in Algiers.
DateTime algiersToday() => algiersDay(DateTime.now());

enum PeriodKind { week, month, year, custom }

/// Half-open range of instants `[start, end)`, both in UTC. The last day
/// chosen by the owner is included completely (until 23:59:59.999).
class Period {
  Period._(this.kind, this.firstDay, this.lastDay)
      : start = DateTime.utc(firstDay.year, firstDay.month, firstDay.day)
            .subtract(algiersOffset),
        end = DateTime.utc(lastDay.year, lastDay.month, lastDay.day + 1)
            .subtract(algiersOffset);

  /// From [first] to [last] (calendar days, Algiers), both included.
  factory Period.days(DateTime first, DateTime last) {
    var a = DateTime.utc(first.year, first.month, first.day);
    var b = DateTime.utc(last.year, last.month, last.day);
    if (b.isBefore(a)) (a, b) = (b, a);
    return Period._(PeriodKind.custom, a, b);
  }

  /// The week (Saturday → Friday) containing [day].
  factory Period.week(DateTime day) {
    final d = DateTime.utc(day.year, day.month, day.day);
    // DateTime.saturday == 6; days since the last Saturday.
    final back = (d.weekday - DateTime.saturday) % 7;
    final first = DateTime.utc(d.year, d.month, d.day - back);
    return Period._(PeriodKind.week, first,
        DateTime.utc(first.year, first.month, first.day + 6));
  }

  factory Period.month(int year, int month) => Period._(PeriodKind.month,
      DateTime.utc(year, month, 1), DateTime.utc(year, month + 1, 0));

  factory Period.year(int year) => Period._(
      PeriodKind.year, DateTime.utc(year, 1, 1), DateTime.utc(year, 12, 31));

  final PeriodKind kind;

  /// First and last calendar days (Algiers), both included.
  final DateTime firstDay, lastDay;

  /// UTC instants: [start] included, [end] excluded.
  final DateTime start, end;

  bool contains(DateTime instant) {
    final u = instant.toUtc();
    return !u.isBefore(start) && u.isBefore(end);
  }

  @override
  bool operator ==(Object other) =>
      other is Period && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'Period(${_d(firstDay)} → ${_d(lastDay)})';

  static String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
