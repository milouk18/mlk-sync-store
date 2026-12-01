import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/period.dart';

void main() {
  // Tuesday 1 December 2026
  final day = DateTime(2026, 12, 1, 15, 30);

  test('week: Saturday → next Saturday', () {
    final w = Period.weekOf(day);
    expect(w.from, DateTime(2026, 11, 28));
    expect(w.from.weekday, DateTime.saturday);
    expect(w.to, DateTime(2026, 12, 5));
    expect(w.contains(day), isTrue);
    expect(Period.weekOf(DateTime(2026, 11, 28)).from, DateTime(2026, 11, 28));
    expect(w.next().from, DateTime(2026, 12, 5));
    expect(w.previous().from, DateTime(2026, 11, 21));
  });

  test('month and year, with year change', () {
    expect(Period.monthOf(day).from, DateTime(2026, 12));
    expect(Period.monthOf(day).to, DateTime(2027, 1));
    expect(Period.monthOf(day).next().from, DateTime(2027, 1));
    expect(Period.monthOf(DateTime(2026, 1, 9)).previous().from, DateTime(2025, 12));
    expect(Period.yearOf(day).from, DateTime(2026));
    expect(Period.yearOf(day).to, DateTime(2027));
    expect(Period.yearOf(day).lastDay, DateTime(2026, 12, 31));
  });

  test('from date to date: both days included, order does not matter', () {
    final p = Period.days(DateTime(2026, 11, 10, 18), DateTime(2026, 11, 3));
    expect(p.from, DateTime(2026, 11, 3));
    expect(p.to, DateTime(2026, 11, 11));
    expect(p.lastDay, DateTime(2026, 11, 10));
    expect(p.contains(DateTime(2026, 11, 10, 23, 59)), isTrue);
    expect(p.contains(DateTime(2026, 11, 11)), isFalse);
    expect(p.next().from, DateTime(2026, 11, 11));
    expect(Period.fromQuery(p.toQuery()), p);
    expect(Period.fromQuery({'from': 'x'}), isNull);
  });
}
