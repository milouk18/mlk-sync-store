import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/periods.dart';

void main() {
  test('day range is in Algiers time and includes the whole last day', () {
    final p = Period.days(DateTime(2026, 12, 1), DateTime(2026, 12, 3));
    expect(p.start, DateTime.utc(2026, 11, 30, 23)); // 00:00 in Algiers
    expect(p.end, DateTime.utc(2026, 12, 3, 23)); // 00:00 on the 4th, excluded
    expect(p.contains(DateTime.utc(2026, 12, 3, 22, 59, 59, 999)), isTrue); // 23:59:59.999
    expect(p.contains(DateTime.utc(2026, 12, 3, 23)), isFalse);
    expect(p.contains(DateTime.utc(2026, 11, 30, 22, 59)), isFalse);
    // Dates typed in the wrong order are swapped.
    expect(Period.days(DateTime(2026, 12, 3), DateTime(2026, 12, 1)), p);
  });

  test('week Saturday → Friday, month, year', () {
    final w = Period.week(DateTime.utc(2026, 12, 1)); // Tuesday
    expect(w.firstDay, DateTime.utc(2026, 11, 28)); // Saturday
    expect(w.lastDay, DateTime.utc(2026, 12, 4)); // Friday
    expect(Period.week(DateTime.utc(2026, 11, 28)).firstDay, DateTime.utc(2026, 11, 28));
    final feb = Period.month(2028, 2);
    expect(feb.lastDay, DateTime.utc(2028, 2, 29));
    final dec = Period.month(2026, 13); // next month after December
    expect(dec.firstDay, DateTime.utc(2027, 1, 1));
    final y = Period.year(2026);
    expect((y.firstDay, y.lastDay), (DateTime.utc(2026, 1, 1), DateTime.utc(2026, 12, 31)));
  });

  test('Algiers day of an instant', () {
    expect(algiersDay(DateTime.utc(2026, 12, 1, 23, 30)), DateTime.utc(2026, 12, 2));
    expect(algiersDay(DateTime.utc(2026, 12, 1, 22, 30)), DateTime.utc(2026, 12, 1));
  });
}
