/// Search and duplicate checks that ignore how Arabic is spelled.
///
/// The same product or customer is often typed in different ways:
/// «أسبرين» / «اسبرين» / «إسبرين», «حليب كاملة» / «حليب كامله», «مصطفى» /
/// «مصطفي», with or without harakat or a kashida (ـ). [foldText] brings all
/// of these to one form so search finds them and duplicates are caught.
library;

import 'digits.dart';

/// Letter replacements done by [foldText] (and by [foldSql] in SQLite).
const _letters = {
  'أ': 'ا',
  'إ': 'ا',
  'آ': 'ا',
  'ٱ': 'ا',
  'ة': 'ه',
  'ى': 'ي',
  'ؤ': 'و',
  'ئ': 'ي',
};

/// Harakat (fathatan … sukun, superscript alef) and the kashida: dropped.
const _dropped = [
  'ً', 'ٌ', 'ٍ', 'َ', 'ُ', 'ِ', //
  'ّ', 'ْ', 'ٰ', 'ـ',
];

/// One spelling for comparing and searching: lower case, Arabic letter
/// variants unified, harakat and kashida removed, Arabic digits → 0-9,
/// spaces collapsed. [lowerCase] false keeps the case (for a LIKE pattern:
/// SQLite already ignores the case of a-z, and lower-casing «É» in Dart but
/// not in SQLite would stop «École» from matching).
String foldText(String s, {bool lowerCase = true}) {
  var out = normalizeDigits(s);
  if (lowerCase) out = out.toLowerCase();
  for (final d in _dropped) {
    out = out.replaceAll(d, '');
  }
  _letters.forEach((from, to) => out = out.replaceAll(from, to));
  return out.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// The same folding as `foldText(…, lowerCase: false)` for a text column
/// inside an SQLite query, to compare with LIKE (digits and spaces aside,
/// which names rarely differ by).
String foldSql(String column) {
  var e = 'coalesce($column, \'\')';
  for (final d in _dropped) {
    e = "replace($e, '$d', '')";
  }
  _letters.forEach((from, to) => e = "replace($e, '$from', '$to')");
  return e;
}

/// [text] as a LIKE pattern matching it anywhere (`%`, `_` and `\` typed by
/// the user are searched as such). Use with `ESCAPE '\'`.
String likeContains(String text) =>
    '%${text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';

/// Same as [likeContains] but only at the start.
String likePrefix(String text) =>
    '${text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
