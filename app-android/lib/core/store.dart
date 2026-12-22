import 'dart:convert';

import 'api.dart';

/// Small JSON settings saved on the phone (the Android side reads some of them too:
/// plan, limits, tasks, music_reports).
class Store {
  static Future<dynamic> json(String key) async {
    final s = await PhoneApi.getPref(key);
    if (s == null || s.isEmpty) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setJson(String key, Object? value) => PhoneApi.setPref(key, value == null ? '' : jsonEncode(value));

  static Future<bool> flag(String key, {bool def = false}) async {
    final s = await PhoneApi.getPref(key);
    if (s == null || s.isEmpty) return def;
    return s == '1';
  }

  static Future<void> setFlag(String key, bool v) => PhoneApi.setPref(key, v ? '1' : '0');
}
