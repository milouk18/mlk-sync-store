import 'package:flutter/services.dart';

/// Short sound (and vibration on phones) when a barcode is read: a click
/// when the product is found, the system alert when it is not.
Future<void> scanFeedback({required bool found, bool enabled = true}) async {
  if (!enabled) return;
  try {
    await SystemSound.play(found ? SystemSoundType.click : SystemSoundType.alert);
    await (found ? HapticFeedback.selectionClick() : HapticFeedback.heavyImpact());
  } catch (_) {
    // No sound device: nothing to do.
  }
}
