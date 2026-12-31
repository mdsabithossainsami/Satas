// What used the processor and the battery, per app and per day. The background recorder takes a reading
// every minute and keeps it in ~/.local/share/satas/usage/power-YYYY-MM-DD.json on this PC.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../core/paths.dart';
import '../core/safe_file.dart';
import 'meters.dart' show readBattery;
import 'disk_log.dart' show DiskDay;
import 'sysinfo.dart';

File _file(DateTime d) => File('${usageDir.path}/power-${d.toIso8601String().substring(0, 10)}.json');

/// Battery at one moment.
class BatPoint {
  final DateTime at;
  final double pct;
  final bool ac;
  final int mw;
  const BatPoint(this.at, this.pct, this.ac, this.mw);
}

class PowerDay {
  final DateTime day;
  final Map<String, List<double>> apps; // name -> processor seconds [on charger, on battery], bytes [read, written]
  final List<BatPoint> bat;
  PowerDay(this.day, this.apps, this.bat);

  static PowerDay read(DateTime d) {
    try {
      return _of(d, jsonDecode(_file(d).readAsStringSync()) as Map);
    } catch (_) {
      return PowerDay(d, {}, []);
    }
  }

  /// For the recorder, which writes the day back: an unreadable file must not look like an empty day.
  static PowerDay toContinue(DateTime d) => readKept(_file(d), (j) => _of(d, j)) ?? PowerDay(d, {}, []);

  static PowerDay _of(DateTime d, Map j) => PowerDay(
        d,
        (j['apps'] as Map).map((k, v) => MapEntry('$k', [for (final x in v as List) (x as num).toDouble(), for (var i = v.length; i < 4; i++) 0.0])),
        [
          for (final b in j['bat'] as List)
            BatPoint(DateTime.fromMillisecondsSinceEpoch(((b as List)[0] as num).toInt() * 1000), (b[1] as num).toDouble(), b[2] == 1, (b[3] as num).toInt()),
        ],
      );

  /// The last [days] days, oldest first.
  static List<PowerDay> last(int days) {
    final n = DateTime.now();
    return [for (var i = days - 1; i >= 0; i--) read(DateTime(n.year, n.month, n.day - i))];
  }

  /// Every recorded day (0) or the last [days], read in the background: years of files take a moment.
  static Future<List<PowerDay>> load(int days) {
    if (days > 0 && days <= 7) return Future.value(last(days));
    return Isolate.run(() => _load(days));
  }

  static List<PowerDay> _load(int days) {
    final n = DateTime.now();
    final from = days == 0 ? DateTime(0) : DateTime(n.year, n.month, n.day - days + 1);
    if (!usageDir.existsSync()) return [];
    final l = [
      for (final f in usageDir.listSync()) ?DateTime.tryParse(RegExp(r'power-(\d{4}-\d\d-\d\d)\.json$').firstMatch(f.path)?.group(1) ?? ''),
    ]..sort();
    return [for (final d in l) if (!d.isBefore(from)) read(d)];
  }

  void save() {
    usageDir.createSync(recursive: true);
    final f = _file(day);
    saveText(
      f,
      jsonEncode({
        'apps': {for (final a in apps.entries) if (a.value[0] + a.value[1] >= 0.5 || a.value[2] + a.value[3] > 1e6) a.key: [for (var i = 0; i < 4; i++) i < 2 ? double.parse(a.value[i].toStringAsFixed(1)) : a.value[i].round()]},
        'bat': [for (final b in bat) [b.at.millisecondsSinceEpoch ~/ 1000, double.parse(b.pct.toStringAsFixed(1)), b.ac ? 1 : 0, b.mw]],
      }),
    );
  }
}

/// Seconds of processor time per app over several days, biggest first. [onBattery] = only while unplugged.
List<(String, double)> topApps(List<PowerDay> days, {bool onBattery = false}) {
  final m = <String, double>{};
  for (final d in days) {
    d.apps.forEach((k, v) => m[k] = (m[k] ?? 0) + (onBattery ? v[1] : v[0] + v[1]));
  }
  return [for (final e in m.entries) if (e.value >= 1) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
}

/// Bytes read from and written to files per app, biggest first: (name, read, written).
List<(String, double, double)> topDiskApps(List<PowerDay> days) {
  final m = <String, (double, double)>{};
  for (final d in days) {
    d.apps.forEach((k, v) => m[k] = ((m[k]?.$1 ?? 0) + v[2], (m[k]?.$2 ?? 0) + v[3]));
  }
  return [for (final e in m.entries) if (e.value.$1 + e.value.$2 > 1e6) (e.key, e.value.$1, e.value.$2)]..sort((a, b) => (b.$2 + b.$3).compareTo(a.$2 + a.$3));
}

/// One stretch on battery.
class BatSession {
  final DateTime from, to;
  final double startPct, endPct, avgW;
  const BatSession(this.from, this.to, this.startPct, this.endPct, this.avgW);
  Duration get length => to.difference(from);
  double get used => startPct - endPct;
}

List<BatSession> batSessions(List<PowerDay> days) {
  final out = <BatSession>[];
  var run = <BatPoint>[];
  void end() {
    if (run.length > 2) {
      final w = run.where((p) => p.mw < 0).map((p) => -p.mw / 1000).toList();
      out.add(BatSession(run.first.at, run.last.at, run.first.pct, run.last.pct, w.isEmpty ? 0 : w.reduce((a, b) => a + b) / w.length));
    }
    run = [];
  }

  for (final p in days.expand((d) => d.bat)) {
    // the charger went in, or the PC slept for a while
    if (p.ac || (run.isNotEmpty && p.at.difference(run.last.at).inMinutes > 10)) end();
    if (!p.ac) run.add(p);
  }
  end();
  return out.reversed.toList();
}

/// One program at one look: processor time, bytes read and written, its number and that of its parent.
typedef Seen = ({int cpu, int read, int written, int id, int parent});

/// When a program ends, Linux adds all it read and wrote to the program that started it. That was counted already,
/// so this says how much to take off: number of the program that is still there -> (read, written).
Map<int, (int, int)> inherited(Map<String, Seen> before, Map<String, Seen> now) {
  final byId = {for (final s in before.values) s.id: s}, alive = {for (final s in now.values) s.id}, out = <int, (int, int)>{};
  for (final e in before.entries) {
    if (now.containsKey(e.key) || e.value.read + e.value.written == 0) continue;
    var up = e.value.parent;
    for (var i = 0; i < 50 && !alive.contains(up) && byId.containsKey(up); i++) {
      up = byId[up]!.parent; // its parent ended too: the next one up got both
    }
    final o = out[up] ?? (0, 0);
    out[up] = (o.$1 + e.value.read, o.$2 + e.value.written);
  }
  return out;
}

/// The recorder: [look] every 20 seconds, so programs that run only briefly count too, and [tick] once a minute.
class PowerLog {
  static Map<String, Seen>? _before;
  static PowerDay? _today;
  static DiskDay? _disk;
  static int _n = 0;

  static void save() {
    _today?.save();
    _disk?.save();
  }

  static PowerDay look() {
    final now = DateTime.now();
    final b = readBattery();
    if (_today != null && (_today!.day.day != now.day || _today!.day.month != now.month)) {
      save();
      _today = _disk = null;
    }
    final date = DateTime(now.year, now.month, now.day);
    final day = _today ??= PowerDay.toContinue(date), disk = _disk ??= DiskDay.toContinue(date);
    final onBattery = b.present && !b.ac;
    final procs = readProcs(), before = _before;
    final next = {for (final p in procs) if (p.id != 0) p.key: (cpu: p.cpu, read: p.read, written: p.written, id: p.id, parent: p.parent)};
    final twice = before == null ? const <int, (int, int)>{} : inherited(before, next);
    for (final p in procs) {
      if (p.id == 0 || before == null) continue;
      // Not seen a minute ago: it started since then, so all it did is new.
      final old = before[p.key], off = twice[p.id] ?? (0, 0);
      final cpu = p.cpu - (old?.cpu ?? 0), rd = p.read - (old?.read ?? 0) - off.$1, wr = p.written - (old?.written ?? 0) - off.$2;
      if (cpu <= 0 && rd <= 0 && wr <= 0) continue;
      final name = procName(p);
      disk.add(name, now.hour, rd, wr);
      final a = day.apps[name] ??= [0, 0, 0, 0];
      if (cpu > 0) a[onBattery ? 1 : 0] += cpu / 1e7;
      if (rd > 0) a[2] += rd;
      if (wr > 0) a[3] += wr;
    }
    _before = next;
    return day;
  }

  static void tick() {
    final b = readBattery(), day = look();
    if (b.present && b.full > 0) day.bat.add(BatPoint(DateTime.now(), b.remain / b.full * 100, b.ac, b.rate));
    if (_n++ % 2 == 1) save();
  }
}
