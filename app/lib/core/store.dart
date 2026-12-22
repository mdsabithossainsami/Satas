import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../win/native.dart';

/// Where Satas keeps its files: %LOCALAPPDATA%\Satas (never synced to OneDrive).
final dataDir = Directory('${Platform.environment['LOCALAPPDATA'] ?? '.'}\\Satas')..createSync(recursive: true);

/// Small settings, kept in one file locked to this Windows account (DPAPI).
/// Same calls as the phone app, so pages can be shared.
///
/// Two copies of Satas use this file at once: the window and the background recorder. So every write
/// first reads the newest file and changes only its own key; otherwise one would undo what the other saved.
class Store {
  static Map<String, String>? _m;
  static final _file = File('${dataDir.path}\\settings.bin');
  static (DateTime, int)? _seen; // the file as it was when read
  static DateTime _checked = DateTime(0);
  static bool _broken = false; // the file is there but could not be opened

  static (DateTime, int)? _stamp() {
    final s = _file.statSync();
    return s.type == FileSystemEntityType.notFound ? null : (s.modified, s.size);
  }

  static Map<String, String> _load({bool fresh = false}) {
    final now = DateTime.now();
    if (_m != null && !fresh && now.difference(_checked).inMilliseconds < 1000) return _m!;
    _checked = now;
    final st = _stamp();
    if (_m != null && st == _seen) return _m!;
    if (st == null) return _m ??= {};
    for (var i = 0; i < 5; i++) {
      try {
        final raw = seal(_file.readAsBytesSync(), open: true);
        if (raw == null) break; // another Windows account's file, or damaged
        _m = Map<String, String>.from(jsonDecode(utf8.decode(raw)) as Map);
        _seen = st;
        _broken = false;
        return _m!;
      } catch (_) {
        sleep(const Duration(milliseconds: 20)); // the other copy is writing right now
      }
    }
    _broken = true;
    return _m ??= {};
  }

  /// Reads the newest settings, applies [change], saves. Only one copy of Satas can be in here at a time.
  static void _edit(void Function(Map<String, String> m) change) {
    RandomAccessFile? lock;
    try {
      lock = File('${dataDir.path}\\settings.lock').openSync(mode: FileMode.append);
      lock.lockSync(FileLock.blockingExclusive, 0, 1);
    } catch (_) {}
    try {
      final m = _load(fresh: true);
      change(m);
      final s = seal(Uint8List.fromList(utf8.encode(jsonEncode(m))));
      if (s == null) return;
      if (_broken) {
        // Never write over settings that could not be read: keep them beside the new file.
        _file.copySync('${dataDir.path}\\settings.unreadable-${DateTime.now().millisecondsSinceEpoch}.bin');
        _broken = false;
      }
      final tmp = File('${_file.path}.tmp')..writeAsBytesSync(s, flush: true);
      tmp.renameSync(_file.path);
      _seen = _stamp();
    } finally {
      try {
        lock?.unlockSync(0, 1);
      } catch (_) {}
      lock?.closeSync();
    }
  }

  static String? get(String key) => _load()[key];

  /// Everything (for an encrypted backup) and restoring it.
  static Map<String, String> all() => Map.of(_load(fresh: true));
  static void replaceAll(Map<String, String> m) => _edit((x) => x
    ..clear()
    ..addAll(m));

  static void put(String key, String? v) => _edit((m) {
        if (v == null || v.isEmpty) {
          m.remove(key);
        } else {
          m[key] = v;
        }
      });

  static Future<dynamic> json(String key) async => jsonOf(key);
  static dynamic jsonOf(String key) {
    final s = get(key);
    if (s == null || s.isEmpty) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setJson(String key, Object? value) async => put(key, value == null ? null : jsonEncode(value));
  static Future<bool> flag(String key, {bool def = false}) async => flagOf(key, def: def);
  static bool flagOf(String key, {bool def = false}) {
    final s = get(key);
    return s == null || s.isEmpty ? def : s == '1';
  }

  static Future<void> setFlag(String key, bool v) async => put(key, v ? '1' : '0');
}
