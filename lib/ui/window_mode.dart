import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

bool get _inTests => Platform.environment.containsKey('FLUTTER_TEST');

/// Real full screen: the Windows window covers the whole screen (no title
/// bar, no task bar); on phones and tablets the system bars hide.
Future<void> setRealFullScreen(bool on) async {
  if (_inTests) return;
  try {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      await windowManager.ensureInitialized();
      await windowManager.setFullScreen(on);
    } else {
      await SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
  } catch (_) {
    // Not available on this device: the in-app full screen still applies.
  }
}

Future<void> setWindowTitle(String title) async {
  if (_inTests || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  try {
    await windowManager.ensureInitialized();
    await windowManager.setTitle(title);
  } catch (_) {}
}
