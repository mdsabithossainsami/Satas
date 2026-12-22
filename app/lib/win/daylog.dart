// The PC's diary. The background recorder adds one line a minute, kept for ever:
//   %LOCALAPPDATA%\Satas\usage\minute-YYYY-MM-DD.csv   (about 70 KB a day)
// and each finished day is summed up once in days.json, so even years open at once.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'clicks.dart' show dayOf;
import 'disk.dart';
import 'electric.dart';
import 'live.dart' show Temps, readBattery;
import 'native.dart';
import 'sysinfo.dart' show MemInfo, readCores;
import 'tracker.dart' show usageDir;

/// One minute. Numbers that could not be read are null.
class Minute {
  final DateTime at;
  final double? cpu, cpuTemp, ram, diskTemp; // %, °C, %, °C
  final int read, written, down, up; // bytes since the line before
  final double? battery; // %
  final bool ac;
  final double system; // watts the laptop itself uses
  final double wall; // watts taken from the socket
  final double gapWh; // Wh charged while the PC was off or asleep, from the socket
  const Minute(this.at, this.cpu, this.cpuTemp, this.ram, this.diskTemp, this.read, this.written, this.down, this.up, this.battery, this.ac, this.system, this.wall, this.gapWh);

  static Minute? parse(String l) {
    final f = l.split(',');
    if (f.length < 14) return null;
    final t = int.tryParse(f[0]);
    if (t == null) return null;
    double? d(int i) => double.tryParse(f[i]);
    int n(int i) => int.tryParse(f[i]) ?? 0;
    return Minute(DateTime.fromMillisecondsSinceEpoch(t * 1000), d(1), d(2), d(3), d(4), n(5), n(6), n(7), n(8), d(9), f[10] == '1', d(11) ?? 0, d(12) ?? 0, d(13) ?? 0);
  }

  String line() {
    String s(double? v, [int k = 1]) => v == null ? '' : v.toStringAsFixed(k);
    return [at.millisecondsSinceEpoch ~/ 1000, s(cpu), s(cpuTemp), s(ram), s(diskTemp), read, written, down, up, s(battery), ac ? 1 : 0, s(system, 2), s(wall, 2), s(gapWh, 3)].join(',');
  }
}

File _minuteFile(String day) => File('${usageDir.path}\\minute-$day.csv');
File get _daysFile => File('${usageDir.path}\\days.json');

List<Minute> readMinutes(String day) {
  try {
    return [for (final l in const LineSplitter().convert(_minuteFile(day).readAsStringSync())) ?Minute.parse(l)];
  } catch (_) {
    return [];
  }
}

/// A whole day in a few numbers.
class DaySum {
  final String day;
  final Map<String, num> m;
  const DaySum(this.day, this.m);
  DateTime get date => DateTime.parse(day);
  num? operator [](String k) => m[k];
  double v(String k) => (m[k] ?? 0).toDouble();

  static const maxGap = 180; // seconds: a longer silence means the PC was off

  static DaySum of(String day, List<Minute> l) {
    final m = <String, num>{};
    if (l.isEmpty) return DaySum(day, m);
    void range(String k, Iterable<double?> all) {
      final x = all.whereType<double>().toList();
      if (x.isEmpty) return;
      m['${k}Avg'] = _r(x.reduce((a, b) => a + b) / x.length);
      m['${k}Max'] = _r(x.reduce(math.max));
      m['${k}Min'] = _r(x.reduce(math.min));
    }

    range('cpu', l.map((x) => x.cpu));
    range('cpuTemp', l.map((x) => x.cpuTemp));
    range('ram', l.map((x) => x.ram));
    range('diskTemp', l.map((x) => x.diskTemp));
    range('bat', l.map((x) => x.battery));
    m['read'] = l.fold<int>(0, (a, x) => a + x.read);
    m['written'] = l.fold<int>(0, (a, x) => a + x.written);
    m['down'] = l.fold<int>(0, (a, x) => a + x.down);
    m['up'] = l.fold<int>(0, (a, x) => a + x.up);
    var on = 0, onBat = 0;
    var wall = 0.0, sys = 0.0, gap = 0.0;
    for (var i = 0; i < l.length; i++) {
      final s = i == 0 ? 60 : l[i].at.difference(l[i - 1].at).inSeconds;
      final sec = s <= 0 ? 0 : (s > maxGap ? 60 : s);
      on += sec;
      if (!l[i].ac) onBat += sec;
      wall += l[i].wall * sec / 3600;
      sys += l[i].system * sec / 3600;
      gap += l[i].gapWh;
    }
    m['on'] = on;
    m['onBat'] = onBat;
    m['wallWh'] = _r(wall + gap, 3);
    m['sysWh'] = _r(sys, 3);
    m['gapWh'] = _r(gap, 3);
    return DaySum(day, m);
  }

  static double _r(double v, [int k = 1]) => double.parse(v.toStringAsFixed(k));
}

class DayLog {
  static Map<String, DaySum>? _past;
  static DateTime? _todayStamp;
  static DaySum? _today;

  /// Every day there is, oldest first. Finished days come from days.json, today from its minutes.
  static List<DaySum> all() {
    final now = dayOf(DateTime.now());
    var past = _past;
    if (past == null) {
      past = {};
      try {
        for (final e in (jsonDecode(_daysFile.readAsStringSync()) as Map).entries) {
          past['${e.key}'] = DaySum('${e.key}', (e.value as Map).map((k, v) => MapEntry('$k', v as num)));
        }
      } catch (_) {}
      _past = past;
    }
    var fresh = false;
    if (usageDir.existsSync()) {
      for (final f in usageDir.listSync().whereType<File>()) {
        final d = RegExp(r'minute-(\d{4}-\d\d-\d\d)\.csv$').firstMatch(f.path)?.group(1);
        if (d == null || d == now || past.containsKey(d)) continue;
        past[d] = DaySum.of(d, readMinutes(d));
        fresh = true;
      }
    }
    if (fresh) {
      try {
        final tmp = File('${_daysFile.path}.$pid.tmp')..writeAsStringSync(jsonEncode({for (final e in past.entries) e.key: e.value.m}));
        tmp.renameSync(_daysFile.path);
      } catch (_) {}
    }
    final st = _minuteFile(now).statSync();
    if (st.type != FileSystemEntityType.notFound && (st.modified != _todayStamp || _today?.day != now)) {
      _today = DaySum.of(now, readMinutes(now));
      _todayStamp = st.modified;
    }
    return [...past.values, if (_today?.day == now) _today!]..sort((a, b) => a.day.compareTo(b.day));
  }

  /// The last [days] days (0 = all).
  static List<DaySum> last(int days) {
    final l = all();
    if (days == 0) return l;
    final n = DateTime.now();
    final from = dayOf(DateTime(n.year, n.month, n.day - days + 1));
    return l.where((d) => d.day.compareTo(from) >= 0).toList();
  }

  // ---------------------------------------------------------------- the recorder's side

  static List<(int, int)>? _cores;
  static (int, int)? _net;
  static final _disk = <int, (int, int)>{};
  static int? _remain;
  static DateTime? _at;

  static Future<void> tick() async {
    final now = DateTime.now();
    final b = readBattery();
    // processor
    double? cpu;
    final c = readCores(), o = _cores;
    if (o != null && o.length == c.length) {
      var busy = 0, total = 0;
      for (var i = 0; i < c.length; i++) {
        busy += c[i].$1 - o[i].$1;
        total += c[i].$2 - o[i].$2;
      }
      if (total > 0) cpu = (busy / total * 100).clamp(0, 100).toDouble();
    }
    _cores = c;
    // disks
    var rd = 0, wr = 0;
    double? hot;
    for (final d in readDisks()) {
      if (d.bus == 'Virtual') continue;
      final t = d.temp;
      if (t != null && (hot == null || t > hot)) hot = t.toDouble();
      final x = diskBytes(d.number);
      if (x == null) continue;
      final was = _disk[d.number];
      if (was != null && x.$1 >= was.$1 && x.$2 >= was.$2) {
        rd += x.$1 - was.$1;
        wr += x.$2 - was.$2;
      }
      _disk[d.number] = x;
    }
    // network
    final n = netBytes(), was = _net;
    final down = was != null && n.$1 >= was.$1 ? n.$1 - was.$1 : 0, up = was != null && n.$2 >= was.$2 ? n.$2 - was.$2 : 0;
    _net = n;
    final m = MemInfo.read();
    await Temps.readOnce();

    // electricity
    final model = WattModel.i;
    final rate = b.rate / 1000; // + into the battery, - out of it
    final double system, wall;
    if (!b.ac && b.present) {
      system = -rate > 0 ? -rate : model.guess(cpu ?? 10, Temps.cpuWatts);
      wall = 0;
      if (-rate > 1 && cpu != null) model.learn(cpu, -rate, Temps.cpuWatts);
    } else if (!b.present) {
      wall = PcWatts.wall(cpu ?? 10);
      system = wall;
    } else {
      system = model.guess(cpu ?? 10, Temps.cpuWatts);
      wall = math.max(0, system + rate) / chargerEfficiency + PcWatts.extra;
    }
    // the battery filled up while nobody was looking: that came from the socket too
    _remain ??= _lastRemain();
    var gap = 0.0;
    final before = _at ?? _lastAt();
    if (b.present && _remain != null && before != null && now.difference(before).inSeconds > DaySum.maxGap && b.remain > _remain!) {
      gap = (b.remain - _remain!) / 1000 / chargerEfficiency;
    }
    if (b.present) _remain = b.remain;
    _at = now;
    final row = Minute(now, cpu, Temps.cpu, m == null ? null : m.used / m.total * 100, hot, rd, wr, down, up, b.present && b.full > 0 ? b.remain / b.full * 100 : null, b.ac, system, wall, gap);
    usageDir.createSync(recursive: true);
    _minuteFile(dayOf(now)).writeAsStringSync('${row.line()}\n', mode: FileMode.append);
    _remainFile.writeAsStringSync('${now.millisecondsSinceEpoch},${b.remain}');
  }

  static File get _remainFile => File('${usageDir.path}\\.battery');
  static int? _lastRemain() {
    try {
      return int.parse(_remainFile.readAsStringSync().split(',')[1]);
    } catch (_) {
      return null;
    }
  }

  static DateTime? _lastAt() {
    try {
      return DateTime.fromMillisecondsSinceEpoch(int.parse(_remainFile.readAsStringSync().split(',')[0]));
    } catch (_) {
      return null;
    }
  }
}

/// What a laptop charger gives out of every watt it takes (typical for USB-C and barrel chargers).
const chargerEfficiency = 0.88;

/// How many watts this laptop uses. On battery Windows measures it exactly; on the charger nothing does, so
/// Satas learns from the time on battery how the use follows the processor, and applies that.
class WattModel {
  WattModel._() {
    try {
      _s = [for (final x in jsonDecode(_f.readAsStringSync()) as List) (x as num).toDouble()];
    } catch (_) {}
    if (_s.length != 7) _s = List.filled(7, 0);
  }
  static final i = WattModel._();
  static File get _f => File('${usageDir.path}\\watts.json');
  List<double> _s = []; // n, sum cpu, sum W, sum cpu², sum cpu·W | n with chip power, sum (W - chip power)

  double get samples => _s[0];
  bool get learned => _s[0] >= 30;

  void learn(double cpu, double watts, double? chip) {
    if (watts > 200) return;
    _s[0] += 1;
    _s[1] += cpu;
    _s[2] += watts;
    _s[3] += cpu * cpu;
    _s[4] += cpu * watts;
    if (chip != null && chip < watts) {
      _s[5] += 1;
      _s[6] += watts - chip;
    }
    try {
      _f.writeAsStringSync(jsonEncode(_s));
    } catch (_) {}
  }

  double guess(double cpu, double? chip) {
    if (chip != null) return chip + (_s[5] >= 10 ? _s[6] / _s[5] : 7); // chip measured + the rest of the PC
    var a = 8.0, b = 0.35; // a usual 15" laptop, until it has learned
    final n = _s[0], den = n * _s[3] - _s[1] * _s[1];
    if (learned && den > n * n) {
      final slope = (n * _s[4] - _s[1] * _s[2]) / den;
      if (slope > 0.03 && slope < 1.5) {
        b = slope;
        a = math.max(2, (_s[2] - b * _s[1]) / n);
      }
    }
    return a + b * cpu;
  }
}

/// Bytes a disk has read and written since Windows started.
(int, int)? diskBytes(int number) {
  final h = openDisk('\\\\.\\PhysicalDrive$number');
  if (h == invalidHandle) return null;
  final r = deviceIo(h, 0x70020, Uint8List(0), 96); // IOCTL_DISK_PERFORMANCE
  closeHandle(h);
  if (r == null || r.length < 16) return null;
  final b = ByteData.sublistView(r);
  return (b.getInt64(0, Endian.little), b.getInt64(8, Endian.little));
}

final _iphlp = DynamicLibrary.open('iphlpapi.dll');
final _ifTable = _iphlp.lookupFunction<Uint32 Function(Pointer<Pointer<Uint8>>), int Function(Pointer<Pointer<Uint8>>)>('GetIfTable2');
final _freeTable = _iphlp.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('FreeMibTable');

/// Bytes received and sent by the real network cards (not virtual ones, which would count twice).
(int, int) netBytes() {
  final pp = calloc<Pointer<Uint8>>();
  try {
    if (_ifTable(pp) != 0) return (0, 0);
    final p = pp.value;
    final n = p.cast<Uint32>().value;
    const row = 1352;
    final d = ByteData.sublistView(p.asTypedList(8 + n * row));
    var rx = 0, tx = 0;
    for (var i = 0; i < n; i++) {
      final o = 8 + i * row, flags = d.getUint8(o + 1152);
      if (flags & 1 == 0 || flags & 2 != 0) continue; // hardware, and not a filter on top of it
      rx += d.getUint64(o + 1208, Endian.little);
      tx += d.getUint64(o + 1280, Endian.little);
    }
    _freeTable(p);
    return (rx, tx);
  } finally {
    calloc.free(pp);
  }
}
