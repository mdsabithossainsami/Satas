// How much internet this Mac used, day by day. macOS only counts since it was started and forgets the rest, so the
// background recorder looks every minute and keeps one file a day for ever:
// datause/YYYY-MM-DD.json  {day, down, up, nets:[{name,wifi,mobile,bytes}], apps:[{name,id,down,up}]}
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart';
import 'datause.dart';
import 'meters.dart';
import 'net.dart';
import 'sysinfo.dart' show readProcs, procName;

class DataLog {
  static Directory get dir => Directory('${dataDir.path}/datause');

  /// What cannot be told per app: connections that came and went between two looks.
  static const notTold = 'Not told per app';

  static Map<String, (int, int)>? _was;
  static final _use = NetUse();
  static final _apps = <String, (int, int)>{}; // since the last save
  static var _names = <int, String>{};
  static DateTime _namesAt = DateTime(0);

  /// Every 15 seconds: who used how much. 
  static Future<void> look() async {
    final m = await _use.step();
    if (m.values.every((v) => v.$1 + v.$2 == 0)) return;
    if (m.keys.any((k) => !_names.containsKey(k)) || DateTime.now().difference(_namesAt).inMinutes > 5) {
      _namesAt = DateTime.now();
      _names = {for (final p in readProcs()) p.id: procName(p)};
    }
    for (final e in m.entries) {
      if (e.value.$1 + e.value.$2 == 0) continue;
      final n = _names[e.key] ?? 'Other', had = _apps[n] ?? (0, 0);
      _apps[n] = (had.$1 + e.value.$1, had.$2 + e.value.$2);
    }
  }

  /// The name of the network each card is on: card -> (name, Wi-Fi, mobile).
  static Future<Map<String, (String, bool, bool)>> _nets(Iterable<String> cards) async => {
        for (final c in cards)
          if (isWifiCard(c)) c: (await NetInfo.wifiName() ?? 'Wi-Fi', true, false) else c: (await NetInfo.cardName(c), false, RegExp(r'iPhone|Bluetooth').hasMatch(await NetInfo.cardName(c))),
      };

  /// Every minute: adds what went through the cards since the last look.
  static Future<void> tick() async {
    final now = netCounters(), was = _was;
    _was = now;
    if (was == null) return;
    var down = 0, up = 0;
    final per = <String, int>{};
    for (final e in now.entries) {
      final b = was[e.key];
      // a card that was pulled out or restarted counts from zero again
      final d = b == null || e.value.$1 < b.$1 ? e.value.$1 : e.value.$1 - b.$1, u = b == null || e.value.$2 < b.$2 ? e.value.$2 : e.value.$2 - b.$2;
      if (b == null && was.isNotEmpty) continue;
      down += d;
      up += u;
      per[e.key] = d + u;
    }
    if (down + up == 0) return;
    final names = await _nets(per.keys), apps = {..._apps};
    _apps.clear();
    dir.createSync(recursive: true);
    final key = DateTime.now().toIso8601String().substring(0, 10);
    final j = day(key) ?? {'day': key, 'down': 0, 'up': 0, 'nets': [], 'apps': []};
    j['down'] = (j['down'] as num) + down;
    j['up'] = (j['up'] as num) + up;
    final nets = {for (final n in (j['nets'] as List)) '${(n as Map)['name']}': n.cast<String, dynamic>()};
    per.forEach((card, b) {
      if (b == 0) return;
      final (name, wifi, mobile) = names[card] ?? (card, isWifiCard(card), false);
      final n = nets[name] ??= {'name': name, 'wifi': wifi, 'mobile': mobile, 'bytes': 0};
      n['bytes'] = (n['bytes'] as num) + b;
    });
    j['nets'] = nets.values.toList();
    final by = {for (final a in (j['apps'] as List)) '${(a as Map)['name']}': a.cast<String, dynamic>()};
    void add(String name, int d, int u) {
      if (d + u <= 0) return;
      final a = by[name] ??= {'name': name, 'id': '', 'down': 0, 'up': 0};
      a['down'] = (a['down'] as num) + d;
      a['up'] = (a['up'] as num) + u;
    }

    var ad = 0, au = 0;
    apps.forEach((n, v) {
      add(n, v.$1, v.$2);
      ad += v.$1;
      au += v.$2;
    });
    add(notTold, math.max(0, down - ad), math.max(0, up - au));
    j['apps'] = by.values.toList();
    _write(key, j);
    _done();
  }

  static void _write(String key, Map j) {
    final tmp = File('${dir.path}/$key.$pid.tmp')..writeAsStringSync(jsonEncode(j), flush: true);
    tmp.renameSync('${dir.path}/$key.json');
  }

  static void _done() => File('${dir.path}/.synced').writeAsStringSync(DateTime.now().toIso8601String());

  /// Returns how many days are known now.
  static Future<int> sync(int days) async {
    dir.createSync(recursive: true);
    _done();
    return _days().length;
  }

  static bool get empty => !File('${dir.path}/.synced').existsSync();

  static DateTime? get lastSync {
    try {
      return DateTime.parse(File('${dir.path}/.synced').readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _days() {
    if (!dir.existsSync()) return [];
    final out = <Map<String, dynamic>>[];
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      try {
        out.add((jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
      } catch (_) {}
    }
    out.sort((a, b) => '${a['day']}'.compareTo('${b['day']}'));
    return out;
  }

  /// One saved day, or null.
  static Map<String, dynamic>? day(String d) {
    try {
      return (jsonDecode(File('${dir.path}/$d.json').readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// First saved day (for "All time").
  static String? get firstDay {
    final d = _days();
    return d.isEmpty ? null : '${d.first['day']}';
  }

  /// Adds up the saved days. [days] = 0 means all time.
  static DataUse range(int days) {
    final now = DateTime.now();
    final from = days == 0 ? '' : DateTime(now.year, now.month, now.day).subtract(Duration(days: days - 1)).toIso8601String().substring(0, 10);
    final apps = <String, Map<String, dynamic>>{};
    final nets = <String, Map<String, dynamic>>{};
    final list = <Map<String, dynamic>>[];
    for (final d in _days()) {
      if ('${d['day']}'.compareTo(from) < 0) continue;
      list.add({'day': d['day'], 'down': d['down'], 'up': d['up']});
      for (final n in (d['nets'] as List? ?? [])) {
        final m = nets.putIfAbsent('${n['name']}', () => {'name': n['name'], 'wifi': n['wifi'], 'mobile': n['mobile'], 'bytes': 0.0});
        m['bytes'] = (m['bytes'] as num) + ((n['bytes'] as num?) ?? 0);
      }
      for (final a in (d['apps'] as List? ?? [])) {
        final m = apps.putIfAbsent('${a['name']}', () => {'name': a['name'], 'id': a['id'], 'down': 0.0, 'up': 0.0});
        m['down'] = (m['down'] as num) + ((a['down'] as num?) ?? 0);
        m['up'] = (m['up'] as num) + ((a['up'] as num?) ?? 0);
      }
    }
    num b(Map m) => ((m['down'] as num?) ?? 0) + ((m['up'] as num?) ?? 0);
    return DataUse(
      apps.values.toList()..sort((x, y) => b(y).compareTo(b(x))),
      nets.values.toList()..sort((x, y) => (y['bytes'] as num).compareTo(x['bytes'] as num)),
      list,
    );
  }
}
