import 'package:flutter/material.dart';

import '../../domain/periods.dart';
import '../common.dart';

/// Week / month / year / from–to, with ‹ › to move to the previous or next
/// one. Dates are calendar days in Algiers; the last day is included.
class PeriodPicker extends StatelessWidget {
  const PeriodPicker({super.key, required this.value, required this.onChanged});
  final Period value;
  final ValueChanged<Period> onChanged;

  static Period initial(PeriodKind kind, [DateTime? day]) {
    final d = day ?? algiersToday();
    return switch (kind) {
      PeriodKind.week => Period.week(d),
      PeriodKind.month => Period.month(d.year, d.month),
      PeriodKind.year => Period.year(d.year),
      PeriodKind.custom => Period.days(DateTime.utc(d.year, d.month, 1), d),
    };
  }

  Period _shift(int dir) {
    final p = value;
    return switch (p.kind) {
      PeriodKind.week => Period.week(DateTime.utc(p.firstDay.year, p.firstDay.month, p.firstDay.day + 7 * dir)),
      PeriodKind.month => Period.month(p.firstDay.year, p.firstDay.month + dir),
      PeriodKind.year => Period.year(p.firstDay.year + dir),
      PeriodKind.custom => p,
    };
  }

  Future<void> _pickDays(BuildContext context) async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(
          start: DateTime(value.firstDay.year, value.firstDay.month, value.firstDay.day),
          end: DateTime(value.lastDay.year, value.lastDay.month, value.lastDay.day)),
    );
    if (r != null) onChanged(Period.days(r.start, r.end));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final kind = value.kind;
    final label = '${t['from']} ${fmtDate(value.firstDay)} ${t['to']} ${fmtDate(value.lastDay)}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<PeriodKind>(
          segments: [
            ButtonSegment(value: PeriodKind.week, label: Text(t['week'])),
            ButtonSegment(value: PeriodKind.month, label: Text(t['month'])),
            ButtonSegment(value: PeriodKind.year, label: Text(t['year'])),
            ButtonSegment(value: PeriodKind.custom, label: Text(t['customPeriod'])),
          ],
          selected: {kind},
          onSelectionChanged: (s) async {
            final k = s.first;
            if (k == PeriodKind.custom) {
              onChanged(initial(k));
              await _pickDays(context);
            } else {
              onChanged(initial(k));
            }
          },
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        if (kind != PeriodKind.custom)
          IconButton(
              icon: const Icon(Icons.chevron_left),
              onPressed: () => onChanged(_shift(Directionality.of(context) == TextDirection.rtl ? 1 : -1))),
        Expanded(
          child: TextButton.icon(
            key: const Key('periodLabel'),
            onPressed: kind == PeriodKind.custom ? () => _pickDays(context) : null,
            icon: const Icon(Icons.date_range),
            label: Text(label),
          ),
        ),
        if (kind != PeriodKind.custom)
          IconButton(
              icon: const Icon(Icons.chevron_right),
              onPressed: () => onChanged(_shift(Directionality.of(context) == TextDirection.rtl ? -1 : 1))),
      ]),
    ]);
  }
}
