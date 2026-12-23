import 'dart:convert';
import 'dart:io';

import 'store.dart';

/// The last result of each page, so a page opens at once with what it showed before
/// and refreshes behind it (a small spinner at the top shows that it is updating).
/// JSON results are also kept on disk (~/Library/Application Support/Satas/cache) so they survive a restart.
/// Nothing here leaves the Mac.
class Keep {
  static final _mem = <String, Object?>{};
  static final _dir = Directory('${dataDir.path}/cache');

  /// Last value in memory (any type), or from disk for JSON values.
  static T? get<T>(String key) {
    if (_mem.containsKey(key)) return _mem[key] as T?;
    try {
      final f = File('${_dir.path}/$key.json');
      if (!f.existsSync()) return null;
      final v = jsonDecode(f.readAsStringSync());
      final t = _cast(v);
      _mem[key] = t;
      return t is T ? t : null;
    } catch (_) {
      return null;
    }
  }

  /// Keeps [v] in memory; JSON-able values ([disk]) are also written to disk in the background.
  static void put(String key, Object? v, {bool disk = false}) {
    _mem[key] = v;
    if (!disk || v == null) return;
    () async {
      try {
        await _dir.create(recursive: true);
        final f = File('${_dir.path}/$key.json.tmp');
        await f.writeAsString(jsonEncode(v), flush: true);
        await f.rename('${_dir.path}/$key.json');
      } catch (_) {}
    }();
  }

  // jsonDecode gives Map<String, dynamic> / List<dynamic>; pages expect those shapes.
  static Object? _cast(Object? v) {
    if (v is Map) return v.map((k, x) => MapEntry('$k', _cast(x)));
    if (v is List) {
      final l = [for (final x in v) _cast(x)];
      if (l.isNotEmpty && l.every((x) => x is Map<String, dynamic>)) return l.cast<Map<String, dynamic>>();
      return l;
    }
    return v;
  }
}
