/// Periods of the inventory report and of «sync a period».
library;

enum PeriodKind { week, month, year, custom }

/// The week starts on Saturday (as on Algerian calendars).
const weekStartsOn = DateTime.saturday;

/// A time span: [from] included, [to] excluded (both at midnight).
class Period {
  Period(DateTime from, DateTime to, {this.kind = PeriodKind.custom})
      : from = _day(from),
        to = _day(to) {
    if (!this.to.isAfter(this.from)) {
      throw ArgumentError('period must end after it starts: $from → $to');
    }
  }

  final DateTime from;
  final DateTime to;
  final PeriodKind kind;

  /// The week (Saturday → Friday) that contains [day].
  factory Period.weekOf(DateTime day) {
    final d = _day(day);
    final back = (d.weekday - weekStartsOn + 7) % 7;
    final start = DateTime(d.year, d.month, d.day - back);
    return Period(start, DateTime(start.year, start.month, start.day + 7),
        kind: PeriodKind.week);
  }

  /// The calendar month that contains [day].
  factory Period.monthOf(DateTime day) => Period(
      DateTime(day.year, day.month), DateTime(day.year, day.month + 1),
      kind: PeriodKind.month);

  /// The calendar year that contains [day].
  factory Period.yearOf(DateTime day) =>
      Period(DateTime(day.year), DateTime(day.year + 1), kind: PeriodKind.year);

  /// From the day [first] to the day [last], both included.
  factory Period.days(DateTime first, DateTime last) {
    final a = _day(first), b = _day(last);
    final lo = a.isAfter(b) ? b : a, hi = a.isAfter(b) ? a : b;
    return Period(lo, DateTime(hi.year, hi.month, hi.day + 1));
  }

  factory Period.of(PeriodKind kind, DateTime day) => switch (kind) {
        PeriodKind.week => Period.weekOf(day),
        PeriodKind.month => Period.monthOf(day),
        PeriodKind.year => Period.yearOf(day),
        PeriodKind.custom => Period.days(day, day),
      };

  /// Last day included.
  DateTime get lastDay => DateTime(to.year, to.month, to.day - 1);

  bool contains(DateTime t) => !t.isBefore(from) && t.isBefore(to);

  /// The same kind of period just before / after this one.
  Period previous() => switch (kind) {
        PeriodKind.week => Period.weekOf(DateTime(from.year, from.month, from.day - 1)),
        PeriodKind.month => Period.monthOf(DateTime(from.year, from.month - 1)),
        PeriodKind.year => Period.yearOf(DateTime(from.year - 1)),
        PeriodKind.custom => Period(from.subtract(to.difference(from)), from),
      };

  Period next() => switch (kind) {
        PeriodKind.week => Period.weekOf(to),
        PeriodKind.month => Period.monthOf(to),
        PeriodKind.year => Period.yearOf(to),
        PeriodKind.custom => Period(to, to.add(to.difference(from))),
      };

  Map<String, String> toQuery() =>
      {'from': from.toIso8601String(), 'to': to.toIso8601String()};

  static Period? fromQuery(Map<String, String> q) {
    final a = DateTime.tryParse(q['from'] ?? ''), b = DateTime.tryParse(q['to'] ?? '');
    if (a == null || b == null || !b.isAfter(a)) return null;
    return Period(a, b);
  }

  @override
  bool operator ==(Object other) =>
      other is Period && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => 'Period($from → $to)';
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
