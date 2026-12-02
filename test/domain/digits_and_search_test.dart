import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/digits.dart';
import 'package:mlk_sync_store/domain/money.dart';
import 'package:mlk_sync_store/domain/text_search.dart';

void main() {
  group('numbers typed on an Arabic keyboard', () {
    test('Arabic-Indic and Persian digits, Arabic decimal separator', () {
      expect(normalizeDigits('١٢٣٤٥٦'), '123456');
      expect(normalizeDigits('۱۲۳'), '123');
      expect(normalizeDigits('١٩٢٫١٦٨٫١٫٥'), '192.168.1.5');
      expect(normalizeDigits('١٬٢٠٠'), '1200');
      expect(normalizeDigits('abc'), 'abc');
    });

    test('quantities', () {
      expect(parseQty('١٢'), 12);
      expect(parseQty(' 7 '), 7);
      expect(parseQty('۵'), 5);
      expect(parseQty(''), isNull);
      expect(parseQty('-3'), isNull);
      expect(parseQty('2.5'), isNull);
      expect(parseQty('abc'), isNull);
    });

    test('amounts in dinars', () {
      expect(parseDzd('١٨٠'), 18000);
      expect(parseDzd('١٨٠٫٥'), 18050);
      expect(parseDzd('180,5'), 18050);
      expect(parseDzd('1 200'), 120000);
      expect(parseDzd('١٬٢٠٠'), 120000);
      expect(parseDzd('.5'), 50);
    });

    test('amounts that are not prices are refused, never a crash', () {
      for (final bad in ['', '-5', '1e3', 'Infinity', 'NaN', '1.2.3', 'abc', '.', '99999999999']) {
        expect(parseDzd(bad), isNull, reason: bad);
      }
    });

    test('an amount put back in a field keeps its centimes', () {
      expect(dzdInput(18000), '180');
      expect(dzdInput(12345), '123.45');
      expect(dzdInput(1205), '12.05');
      expect(parseDzd(dzdInput(12345)), 12345);
      expect(parseDzd(dzdInput(1250)), 1250);
    });
  });

  group('Arabic spellings', () {
    test('hamza, ta marbuta, alef maqsura, harakat and kashida', () {
      expect(foldText('أسبرين'), foldText('اسبرين'));
      expect(foldText('إسبرين'), foldText('اسبرين'));
      expect(foldText('حليب كاملة'), foldText('حليب كامله'));
      expect(foldText('مصطفى'), foldText('مصطفي'));
      expect(foldText('مُحَمَّد'), foldText('محمد'));
      expect(foldText('ســكر'), foldText('سكر'));
      expect(foldText('  Huile   Elio '), 'huile elio');
      expect(foldText('أحمد'), isNot(foldText('محمد')));
    });

    test('% and _ typed in a search are searched as such', () {
      expect(likeContains('50%'), r'%50\%%');
      expect(likeContains('a_b'), r'%a\_b%');
      expect(likePrefix('12'), '12%');
    });
  });
}
