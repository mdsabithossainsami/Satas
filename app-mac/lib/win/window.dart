// The few things only a program with a window may ask macOS for: pictures of apps, asking an app to quit, and asking
// who is at the Mac. The other side is in macos/Runner/AppDelegate.swift.
import 'package:flutter/services.dart';

import 'windows.dart';

const _mac = MethodChannel('satas/mac');

class MacWindow {
  /// Called once when Satas starts.
  static void ready() => Windows.quit = (pid) async => await _mac.invokeMethod<bool>('quit', pid) ?? false;

  /// The picture of an app or a file, as PNG.
  static Future<Uint8List?> icon(String path, int size) => _mac.invokeMethod<Uint8List>('icon', [path, size]);

  /// Touch ID or the password of this account, in macOS' own window. Satas never sees it.
  static Future<bool> owner(String why) async => await _mac.invokeMethod<bool>('owner', why) ?? false;

  /// Copies text that other programs should not keep in their lists of copied things.
  static Future<void> copySecret(String text) => _mac.invokeMethod<void>('copySecret', text);
}
