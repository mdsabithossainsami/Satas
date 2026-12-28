// What the memory (RAM) is used for, kept for ever by the background recorder, one look a minute:
//   ~/.local/share/satas/usage/ram-YYYY-MM-DD.json   per app: memory, and what all programs read and wrote
//   ~/.local/share/satas/usage/ram_boosts.json       every time memory was cleared
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../core/paths.dart';
import '../core/safe_file.dart';
import '../core/store.dart';
import 'sysinfo.dart';

/// How much memory makes an app "heavy" (shown in red).
bool heavyRam(int bytes, int total) => bytes > 1.5e9 || (total > 0 && bytes > total * 0.10);

class RamDay {
  final DateTime day;
  int minutes;
  final Map<String, List<double>> apps; // name -> bytes added up over the minutes, most bytes, minutes it was open
  final List<double> io; // bytes: read from and written to drives, brought back from and moved to swap
  RamDay(this.day, this.minutes, this.apps, this.io);

  RamDay.empty(DateTime d) : this(d, 0, {}, [0, 0, 0, 0]);

  static File _file(DateTime d) => File('${usageDir.path}/ram-${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}.json');

  static RamDay _of(DateTime d, Map j) => RamDay(
        d,
        (j['minutes'] as num).toInt(),
        (j['apps'] as Map).map((k, v) => MapEntry('$k', [for (final x in v as List) (x as num).toDouble()])),
        [for (final x in j['io'] as List) (x as num).toDouble()],
      );

  static RamDay read(DateTime d) {
    try {
      return _of(d, jsonDecode(_file(d).readAsStringSync()) as Map);
    } catch (_) {
      return RamDay.empty(d);
    }
  }

  /// For the recorder, which writes the day back: an unreadable file must not look like an empty day.
  static RamDay toContinue(DateTime d) => readKept(_file(d), (j) => _of(d, j)) ?? RamDay.empty(d);

  /// Every recorded day (0) or the last [days], oldest first, read in the background.
  static Future<List<RamDay>> load(int days) => Isolate.run(() => _load(days));

  static List<RamDay> _load(int days) {
    final n = DateTime.now();
    final from = days == 0 ? DateTime(0) : DateTime(n.year, n.month, n.day - days + 1);
    if (!usageDir.existsSync()) return [];
    final l = [
      for (final f in usageDir.listSync()) ?DateTime.tryParse(RegExp(r'ram-(\d{4}-\d\d-\d\d)\.json$').firstMatch(f.path)?.group(1) ?? ''),
    ]..sort();
    return [for (final d in l) if (!d.isBefore(from)) read(d)];
  }

  void save() {
    usageDir.createSync(recursive: true);
    saveText(
      _file(day),
      jsonEncode({
        'minutes': minutes,
        // tiny helpers that never held 20 MB would only make the file long
        'apps': {for (final a in apps.entries) if (a.value[1] >= 20e6) a.key: [for (final v in a.value) v.round()]},
        'io': [for (final v in io) v.round()],
      }),
    );
  }
}

/// One app over several days.
class RamUse {
  final String name;
  final double average, most; // bytes, while it was open
  final int minutes;
  const RamUse(this.name, this.average, this.most, this.minutes);
}

/// The apps that held the most memory, counting how long they held it.
List<RamUse> topRam(List<RamDay> days) {
  final m = <String, List<double>>{};
  for (final d in days) {
    d.apps.forEach((k, v) {
      final a = m[k] ??= [0, 0, 0];
      a[0] += v[0];
      a[1] = math.max(a[1], v[1]);
      a[2] += v[2];
    });
  }
  final l = m.entries.where((e) => e.value[2] > 0).toList()..sort((a, b) => b.value[0].compareTo(a.value[0]));
  return [for (final e in l) RamUse(e.key, e.value[0] / e.value[2], e.value[1], e.value[2].round())];
}

class RamBoost {
  final DateTime at;
  final int freed, apps;
  final String how; // 'you', 'auto', 'cache'
  const RamBoost(this.at, this.freed, this.apps, this.how);
}

/// Clearing memory, with a record of every time.
class RamBoosts {
  static File get _file => File('${usageDir.path}/ram_boosts.json');

  static List<RamBoost> all() {
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map;
      return [
        for (final e in j['boosts'] as List)
          RamBoost(DateTime.fromMillisecondsSinceEpoch(((e as List)[0] as num).toInt()), (e[1] as num).toInt(), (e[2] as num).toInt(), '${e[3]}'),
      ];
    } catch (_) {
      return [];
    }
  }

  static void add(int freed, int apps, String how) {
    try {
      final j = readKept(_file, (j) => j) ?? {};
      usageDir.createSync(recursive: true);
      j['boosts'] = [...(j['boosts'] as List? ?? const []), [DateTime.now().millisecondsSinceEpoch, freed, apps, how]];
      saveText(_file, jsonEncode(j));
    } catch (_) {} // only the record of it; the memory itself is free
  }

  static Future<(int, int)> run([String how = 'you']) async {
    final r = await freeMemory();
    if (r.$2 > 0) add(r.$1, r.$2, how); // 0: this desktop lets no app hand memory back
    return r;
  }

  // ---- by itself, when memory gets full (off until the user turns it on)
  static bool get auto => Store.flagOf('ram_auto');
  static set auto(bool v) => Store.setFlag('ram_auto', v);
  static const limits = [70, 80, 90];
  static int get limit => int.tryParse(Store.get('ram_auto_at') ?? '') ?? 80;
  static set limit(int v) => Store.put('ram_auto_at', '$v');
}

/// The recorder's side.
class RamLog {
  static RamDay? _today;
  static IoTotals? _before;
  static DateTime _boosted = DateTime(2000);
  static int _n = 0;

  static Future<void> tick() async {
    final now = DateTime.now(), was = _today;
    if (was != null && (was.day.day != now.day || was.day.month != now.month)) {
      was.save();
      _today = null;
    }
    final day = _today ??= RamDay.toContinue(DateTime(now.year, now.month, now.day));
    final per = <String, int>{};
    for (final p in readProcs()) {
      if (p.exe == kernelName) continue;
      final n = procName(p);
      per[n] = (per[n] ?? 0) + p.memory;
    }
    day.minutes++;
    per.forEach((k, v) {
      final a = day.apps[k] ??= [0, 0, 0];
      a[0] += v;
      a[1] = math.max(a[1], v.toDouble());
      a[2]++;
    });
    final io = IoTotals.read(), b = _before;
    if (io != null && b != null) {
      for (final (i, v) in io.since(b).indexed) {
        day.io[i] += v;
      }
    }
    _before = io;
    if (_n++ % 2 == 1) day.save();

    final m = MemInfo.read();
    if (m != null && m.total > 0 && RamBoosts.auto && m.used / m.total * 100 >= RamBoosts.limit && now.difference(_boosted).inMinutes >= 15) {
      _boosted = now;
      await RamBoosts.run('auto');
    }
  }
}
