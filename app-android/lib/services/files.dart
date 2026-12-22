import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/api.dart';

/// File types by extension.
const categories = <String, Set<String>>{
  'Images': {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp', 'dng', 'raw', 'svg'},
  'Videos': {'mp4', 'mkv', 'mov', 'avi', '3gp', 'webm', 'm4v', 'flv', 'wmv', 'ts'},
  'Audio': {'mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus', 'amr', 'wma', 'mid'},
  'Documents': {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', 'odt', 'rtf', 'epub', 'md', 'json', 'xml', 'html'},
  'APKs': {'apk', 'apks', 'xapk', 'apkm'},
  'Archives': {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'iso'},
};

String categoryOf(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot < path.lastIndexOf('/')) return 'Other';
  final ext = path.substring(dot + 1).toLowerCase();
  for (final e in categories.entries) {
    if (e.value.contains(ext)) return e.key;
  }
  return 'Other';
}

String nameOf(String path) => path.substring(path.lastIndexOf('/') + 1);

class FileEntry {
  final String path;
  final int size;
  final int modified; // ms
  FileEntry(this.path, this.size, this.modified);
}

class ScanResult {
  final Map<String, int> count = {};
  final Map<String, int> bytes = {};
  final Map<String, List<FileEntry>> biggest = {}; // per category, largest first (max 300)
  final Map<String, int> topFolders = {}; // first-level folder -> bytes
  int files = 0;
  int folders = 0;
  int totalBytes = 0;
}

/// Walks the whole storage once (in the background) and adds things up.
Future<ScanResult> scanStorage(String root) => Isolate.run(() => _scan(root));

ScanResult _scan(String root) {
  final r = ScanResult();
  final heaps = <String, List<FileEntry>>{};
  void walk(Directory d, String? top) {
    List<FileSystemEntity> kids;
    try {
      kids = d.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final k in kids) {
      if (k is Directory) {
        final n = nameOf(k.path);
        // Android/data and Android/obb are closed to every app since Android 11
        if (top == 'Android' && (n == 'data' || n == 'obb')) continue;
        r.folders++;
        walk(k, top ?? n);
      } else if (k is File) {
        int size = 0, mod = 0;
        try {
          final st = k.statSync();
          size = st.size;
          mod = st.modified.millisecondsSinceEpoch;
        } catch (_) {}
        final c = categoryOf(k.path);
        r.files++;
        r.totalBytes += size;
        r.count[c] = (r.count[c] ?? 0) + 1;
        r.bytes[c] = (r.bytes[c] ?? 0) + size;
        final key = top ?? '(files in root)';
        r.topFolders[key] = (r.topFolders[key] ?? 0) + size;
        final h = heaps.putIfAbsent(c, () => []);
        h.add(FileEntry(k.path, size, mod));
        if (h.length > 600) {
          h.sort((a, b) => b.size.compareTo(a.size));
          h.removeRange(300, h.length);
        }
      }
    }
  }

  walk(Directory(root), null);
  heaps.forEach((c, h) {
    h.sort((a, b) => b.size.compareTo(a.size));
    r.biggest[c] = h.take(300).toList();
  });
  return r;
}

/// Total size of a folder (in the background).
Future<int> folderSize(String path) => Isolate.run(() {
      var total = 0;
      try {
        for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
          if (e is File) {
            try {
              total += e.lengthSync();
            } catch (_) {}
          }
        }
      } catch (_) {}
      return total;
    });

enum OpKind { copy, move, delete }

/// Copy / move / delete with live progress (files done, bytes, speed).
class FileOps extends ChangeNotifier {
  FileOps._();
  static final instance = FileOps._();

  OpKind? kind;
  bool running = false;
  bool cancelled = false;
  String? error;
  String current = '';
  int filesDone = 0, filesTotal = 0;
  int bytesDone = 0, bytesTotal = 0;
  double speed = 0; // bytes per second
  DateTime? finishedAt;
  final _sw = Stopwatch();
  int _lastBytes = 0;
  int _lastMs = 0;

  // copy/move clipboard
  OpKind? clipKind;
  List<String> clip = [];

  String get verb => switch (kind) { OpKind.copy => 'Copying', OpKind.move => 'Moving', OpKind.delete => 'Deleting', _ => '' };
  Duration? get eta => speed <= 0 || bytesTotal == 0 ? null : Duration(seconds: ((bytesTotal - bytesDone) / speed).round());

  void cancel() {
    cancelled = true;
    notifyListeners();
  }

  void _tick(int add) {
    bytesDone += add;
    final ms = _sw.elapsedMilliseconds;
    if (ms - _lastMs >= 300) {
      speed = (bytesDone - _lastBytes) * 1000 / (ms - _lastMs);
      _lastBytes = bytesDone;
      _lastMs = ms;
      notifyListeners();
    }
  }

  /// Lists every file under the given paths (folders are opened up).
  Future<List<(File, String)>> _expand(List<String> paths) async {
    final out = <(File, String)>[];
    for (final p in paths) {
      final parent = p.substring(0, p.lastIndexOf('/'));
      if (await FileSystemEntity.isDirectory(p)) {
        await for (final e in Directory(p).list(recursive: true, followLinks: false)) {
          if (e is File) out.add((e, e.path.substring(parent.length + 1)));
        }
      } else {
        out.add((File(p), nameOf(p)));
      }
    }
    return out;
  }

  String _free(String path) {
    if (!File(path).existsSync() && !Directory(path).existsSync()) return path;
    final dot = path.lastIndexOf('.');
    final hasExt = dot > path.lastIndexOf('/');
    final base = hasExt ? path.substring(0, dot) : path;
    final ext = hasExt ? path.substring(dot) : '';
    for (var i = 1;; i++) {
      final c = '$base ($i)$ext';
      if (!File(c).existsSync() && !Directory(c).existsSync()) return c;
    }
  }

  void _start(OpKind k) {
    kind = k;
    running = true;
    cancelled = false;
    error = null;
    filesDone = filesTotal = bytesDone = bytesTotal = 0;
    speed = 0;
    current = '';
    finishedAt = null;
    _sw
      ..reset()
      ..start();
    _lastBytes = 0;
    _lastMs = 0;
    notifyListeners();
  }

  void _finish(List<String> changed) {
    running = false;
    _sw.stop();
    finishedAt = DateTime.now();
    speed = _sw.elapsedMilliseconds == 0 ? 0 : bytesDone * 1000 / _sw.elapsedMilliseconds;
    notifyListeners();
    PhoneApi.mediaScan(changed.take(500).toList());
    // hide the "done" card after a few seconds
    final at = finishedAt;
    Future.delayed(const Duration(seconds: 8), () {
      if (!running && finishedAt == at) {
        finishedAt = null;
        notifyListeners();
      }
    });
  }

  /// Copies or moves [paths] into folder [dest].
  Future<void> transfer(List<String> paths, String dest, {required bool move}) async {
    if (running) return;
    _start(move ? OpKind.move : OpKind.copy);
    final changed = <String>[];
    try {
      // Fast path: moving inside the same drive is just a rename.
      if (move) {
        final left = <String>[];
        for (final p in paths) {
          final target = _free('$dest/${nameOf(p)}');
          try {
            if (await FileSystemEntity.isDirectory(p)) {
              await Directory(p).rename(target);
            } else {
              await File(p).rename(target);
            }
            changed
              ..add(p)
              ..add(target);
            filesDone++;
          } catch (_) {
            left.add(p);
          }
        }
        paths = left;
        notifyListeners();
      }
      final files = await _expand(paths);
      filesTotal = filesDone + files.length;
      for (final f in files) {
        try {
          bytesTotal += await f.$1.length();
        } catch (_) {}
      }
      notifyListeners();
      final roots = <String, String>{}; // top item -> its free name at the destination
      for (final (src, rel) in files) {
        if (cancelled) break;
        final top = rel.split('/').first;
        final destTop = roots.putIfAbsent(top, () => _free('$dest/$top'));
        final target = destTop + rel.substring(top.length);
        current = nameOf(src.path);
        await Directory(target.substring(0, target.lastIndexOf('/'))).create(recursive: true);
        final out = File(target).openWrite();
        try {
          await for (final chunk in src.openRead()) {
            if (cancelled) break;
            out.add(chunk);
            _tick(chunk.length);
          }
          await out.flush();
        } finally {
          await out.close();
        }
        if (cancelled) {
          try {
            await File(target).delete();
          } catch (_) {}
          break;
        }
        try {
          await File(target).setLastModified(await src.lastModified());
        } catch (_) {}
        changed.add(target);
        if (move) {
          await src.delete();
          changed.add(src.path);
        }
        filesDone++;
        notifyListeners();
      }
      if (move && !cancelled) {
        for (final p in paths) {
          if (await FileSystemEntity.isDirectory(p)) {
            try {
              await Directory(p).delete(recursive: true);
            } catch (_) {}
          }
        }
      }
    } catch (e) {
      error = '$e';
    }
    _finish(changed);
  }

  Future<void> delete(List<String> paths) async {
    if (running) return;
    _start(OpKind.delete);
    final changed = <String>[];
    try {
      final files = await _expand(paths);
      filesTotal = files.length;
      for (final (f, _) in files) {
        try {
          bytesTotal += await f.length();
        } catch (_) {}
      }
      notifyListeners();
      for (final (f, _) in files) {
        if (cancelled) break;
        current = nameOf(f.path);
        int len = 0;
        try {
          len = await f.length();
          await f.delete();
          changed.add(f.path);
        } catch (_) {}
        filesDone++;
        _tick(len);
      }
      if (!cancelled) {
        for (final p in paths) {
          try {
            if (await FileSystemEntity.isDirectory(p)) await Directory(p).delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (e) {
      error = '$e';
    }
    _finish(changed);
  }
}
