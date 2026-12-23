// What was shared, with whom and how fast: LocalSend, Wormhole and USB drives. One line per transfer, kept for ever in
// ~/Library/Application Support/Satas/transfers/YYYY-MM.jsonl on this Mac.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../core/store.dart';
import 'disk.dart';
import 'scan.dart' show kindOf;

class Shared {
  final DateTime at;
  final String how, device; // LocalSend, Wormhole, USB
  final bool sent; // from this Mac
  final int bytes, files;
  final double secs;
  final Map<String, int> kinds; // kind of file -> bytes
  final String name; // the file, when it was one
  const Shared(this.at, this.how, this.device, this.sent, this.bytes, this.files, this.secs, this.kinds, this.name);

  double get speed => secs <= 0 ? 0 : bytes / secs;
  static Shared? from(Object? j) => j is! Map
      ? null
      : Shared(DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()), '${j['how']}', '${j['device']}', j['sent'] == true, (j['bytes'] as num).toInt(), (j['files'] as num? ?? 0).toInt(), (j['secs'] as num? ?? 0).toDouble(),
          {for (final e in (j['kinds'] as Map? ?? {}).entries) '${e.key}': (e.value as num).toInt()}, '${j['name'] ?? ''}');
  Map<String, dynamic> toJson() => {'at': at.millisecondsSinceEpoch, 'how': how, 'device': device, 'sent': sent, 'bytes': bytes, 'files': files, 'secs': double.parse(secs.toStringAsFixed(1)), 'kinds': kinds, if (name.isNotEmpty) 'name': name};
}

class Transfers {
  static Directory get _dir => Directory('${dataDir.path}/transfers');

  static void add(Shared s) {
    try {
      _dir.createSync(recursive: true);
      File('${_dir.path}/${s.at.year}-${'${s.at.month}'.padLeft(2, '0')}.jsonl').writeAsStringSync('${jsonEncode(s.toJson())}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// A finished transfer of files: [files] are (name, bytes).
  static void files(String how, String device, bool sent, List<(String, int)> files, double secs) {
    if (files.isEmpty) return;
    final kinds = <String, int>{};
    for (final f in files) {
      final k = kindOf(f.$1);
      kinds[k] = (kinds[k] ?? 0) + f.$2;
    }
    add(Shared(DateTime.now(), how, device, sent, files.fold(0, (a, f) => a + f.$2), files.length, secs, kinds, files.length == 1 ? files.first.$1.split(RegExp(r'[\\/]')).last : ''));
  }

  static List<Shared> _all = [];
  static String _stamp = '';

  /// The newest first.
  static List<Shared> all() {
    if (!_dir.existsSync()) return const [];
    final fs = _dir.listSync().whereType<File>().where((f) => f.path.endsWith('.jsonl')).toList()..sort((a, b) => a.path.compareTo(b.path));
    final stamp = [for (final f in fs) f.lengthSync()].join(',');
    if (stamp == _stamp) return _all;
    final l = <Shared>[];
    for (final f in fs) {
      for (final x in const LineSplitter().convert(f.readAsStringSync())) {
        try {
          final s = Shared.from(jsonDecode(x));
          if (s != null) l.add(s);
        } catch (_) {}
      }
    }
    _stamp = stamp;
    return _all = l.reversed.toList();
  }
}

/// The background recorder's side: what goes to and from USB drives. Every 5 seconds it asks macOS how many bytes
/// each USB drive has read and written. Nothing on the drive stays open, so "Safely remove" keeps working.
class UsbWatch {
  static List<DiskInfo> disks = []; // USB drives, renewed every minute
  static final _was = <String, (int, int)>{};
  static final _runs = <String, _Run>{};

  static void renew(List<DiskInfo> all) => disks = [for (final d in all) if (d.bus == 'USB' && d.size > 0) d];

  static void tick() {
    for (final d in disks) {
      final now = diskBytes(d.number), was = _was[d.id];
      if (now == null) continue;
      _was[d.id] = now;
      if (was == null || now.$1 < was.$1 || now.$2 < was.$2) continue;
      _side(d, false, now.$1 - was.$1);
      _side(d, true, now.$2 - was.$2);
    }
  }

  static void _side(DiskInfo d, bool write, int n) {
    final key = '${d.id}|$write', r = _runs[key];
    if (n > 2000000) {
      (_runs[key] ??= _Run(DateTime.now().subtract(const Duration(seconds: 5))))
        ..bytes += n
        ..secs += 5
        ..quiet = 0;
    } else if (r != null) {
      r.bytes += n;
      if (++r.quiet >= 3) {
        _runs.remove(key);
        // reading less than this is mostly macOS looking at the drive
        if (r.bytes > (write ? 5000000 : 60000000)) _done(d, write, r);
      }
    }
  }

  static Future<void> _done(DiskInfo d, bool write, _Run r) async {
    final name = '${d.model}${d.letters.isEmpty ? '' : ' (${d.letters.join(' ')})'}';
    var kinds = <String, int>{};
    var files = 0;
    var one = '';
    if (write && d.letters.isNotEmpty) {
      try {
        (kinds, files, one) = await Isolate.run(() => freshFiles(d.letters, r.from.subtract(const Duration(seconds: 20)))).timeout(const Duration(seconds: 40));
      } catch (_) {}
    }
    Transfers.add(Shared(r.from, 'USB', name, write, r.bytes, files, r.secs.toDouble(), kinds, files == 1 ? one : ''));
  }

  /// The files that were put on the drive since [from]: a copied file is "created" when it is copied.
  static (Map<String, int>, int, String) freshFiles(List<String> letters, DateTime from) {
    final kinds = <String, int>{};
    var n = 0, looked = 0;
    var one = '';
    final until = DateTime.now().add(const Duration(seconds: 25));
    void walk(Directory d, int deep) {
      if (deep > 12 || looked > 150000 || DateTime.now().isAfter(until)) return;
      List<FileSystemEntity> l;
      try {
        l = d.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final e in l) {
        looked++;
        if (e is Directory) {
          if (!RegExp(r'/(\.Spotlight-V100|\.fseventsd|\.Trashes|\.TemporaryItems|\.DocumentRevisions-V100)').hasMatch(e.path)) walk(e, deep + 1);
        } else if (e is File) {
          final s = e.statSync();
          if (!s.changed.isAfter(from) && !s.modified.isAfter(from)) continue;
          final k = kindOf(e.path);
          kinds[k] = (kinds[k] ?? 0) + math.max(0, s.size);
          n++;
          one = e.path.split('/').last;
        }
      }
    }

    for (final l in letters) {
      walk(Directory(l), 0);
    }
    return (kinds, n, one);
  }
}

class _Run {
  final DateTime from;
  int bytes = 0, secs = 0, quiet = 0;
  _Run(this.from);
}
