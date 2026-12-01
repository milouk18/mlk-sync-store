import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/barcode.dart';

void main() {
  test('scanned codes stay text: leading zeros kept, scanner noise removed', () {
    expect(cleanScannedCode(' 0012345\r\n'), '0012345');
    expect(cleanScannedCode('0613\t000000017'), '0613000000017');
    expect(cleanScannedCode('\x1D0012'), '0012');
  });

  test('UPC-A / EAN-13 spelling of the same label', () {
    expect(barcodeVariants('012345678905'), ['0012345678905']);
    expect(barcodeVariants('0012345678905'), ['012345678905']);
    expect(barcodeVariants('6130000000011'), isEmpty);
    expect(barcodeVariants('ABC'), isEmpty);
  });

  test('a label kept in front of the camera is counted once', () {
    final d = ScanDeduper(gap: const Duration(milliseconds: 1500));
    final t0 = DateTime(2026, 12, 1, 10);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));
    expect(d.accept('111', at(0)), isTrue);
    // Same label seen for 5 seconds, every 200 ms: never again.
    for (var ms = 200; ms <= 5000; ms += 200) {
      expect(d.accept('111', at(ms)), isFalse, reason: '$ms ms');
    }
    // Taken away for 2 s, then shown again: a new reading.
    expect(d.accept('111', at(7000)), isTrue);
    // Another product, then the first one again: both count.
    expect(d.accept('222', at(7300)), isTrue);
    expect(d.accept('111', at(7600)), isTrue);
    d.reset();
    expect(d.accept('111', at(7700)), isTrue, reason: 'manual entry after reset');
  });
}
