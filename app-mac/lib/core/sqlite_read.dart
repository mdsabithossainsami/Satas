import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

DynamicLibrary _open() {
  for (final n in const ['/usr/lib/libsqlite3.dylib', 'libsqlite3.dylib']) {
    try {
      return DynamicLibrary.open(n);
    } catch (_) {}
  }
  throw Exception('This Mac has no SQLite library.');
}

/// Reads a SQLite file with the copy of SQLite that comes with macOS. Only reads: it works on a
/// copy, because a browser keeps its own file locked.
List<List<String?>> sqliteRead(String path, String sql) {
  final dir = Directory.systemTemp.createTempSync('satas_sql');
  final db = calloc<Pointer<Void>>(), st = calloc<Pointer<Void>>();
  final lib = _open();
  final close = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_close');
  try {
    File(path).copySync('${dir.path}/db');
    if (File('$path-wal').existsSync()) File('$path-wal').copySync('${dir.path}/db-wal'); // the newest changes are still in here
    final name = '${dir.path}/db'.toNativeUtf8(), q = sql.toNativeUtf8();
    try {
      final open = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>), int Function(Pointer<Utf8>, Pointer<Pointer<Void>>)>('sqlite3_open');
      if (open(name, db) != 0) return [];
      final prepare = lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32, Pointer<Pointer<Void>>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Pointer<Void>>, Pointer<Void>)>('sqlite3_prepare_v2');
      if (prepare(db.value, q, -1, st, nullptr) != 0) return [];
      final step = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_step');
      final count = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_column_count');
      final text = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Int32), Pointer<Utf8> Function(Pointer<Void>, int)>('sqlite3_column_text');
      final n = count(st.value);
      final out = <List<String?>>[];
      while (step(st.value) == 100) {
        out.add([
          for (var i = 0; i < n; i++)
            switch (text(st.value, i)) {
              final p when p == nullptr => null,
              final p => p.toDartString(),
            },
        ]);
      }
      lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_finalize')(st.value);
      return out;
    } finally {
      calloc.free(name);
      calloc.free(q);
    }
  } finally {
    if (db.value != nullptr) close(db.value);
    calloc.free(db);
    calloc.free(st);
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}
