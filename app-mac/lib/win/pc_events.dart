// When the Mac started, slept, woke and shut down. macOS throws its own list away after some days; Satas keeps every
// entry in usage/pc_events.json.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import 'native.dart' show bootTime;
import 'ps.dart';

class PcEvents {
  static File get _file => File('${usageDir.path}/pc_events.json');

  /// Oldest first: {t: time, what: text}.
  static List<Map<String, dynamic>> all() {
    try {
      return [for (final e in jsonDecode(_file.readAsStringSync()) as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  /// Lines of "pmset -g log": "2026-12-20 23:10:02 +0600 Sleep   	Entering Sleep state due to ...".
  static List<Map<String, dynamic>> fromPmset(String text, DateTime from) {
    final out = <Map<String, dynamic>>[];
    for (final l in text.split('\n')) {
      final m = RegExp(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) ([+-]\d{4}) (Sleep|Wake)\s+\t?(.*)$').firstMatch(l);
      if (m == null) continue;
      final t = DateTime.tryParse('${m[1]} ${m[2]}')?.toLocal();
      if (t == null || t.isBefore(from)) continue;
      if (m[3] == 'Sleep' && !m[4]!.contains('Entering')) continue;
      out.add({'t': t.toIso8601String(), 'what': m[3] == 'Sleep' ? 'Sleep' : 'Woke up'});
    }
    return out;
  }

  /// Lines of "last": "reboot time    Sat Dec 20 09:12". It names no year.
  static List<Map<String, dynamic>> fromLast(String text, DateTime from, DateTime now) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final out = <Map<String, dynamic>>[];
    for (final m in RegExp(r'^(reboot|shutdown).*?\s(\w{3})\s+(\d+) (\d\d):(\d\d)', multiLine: true).allMatches(text)) {
      final mo = months.indexOf(m[2]!) + 1;
      if (mo == 0) continue;
      var t = DateTime(now.year, mo, int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!));
      if (t.isAfter(now.add(const Duration(days: 1)))) t = DateTime(now.year - 1, t.month, t.day, t.hour, t.minute);
      if (t.isAfter(from)) out.add({'t': t.toIso8601String(), 'what': m[1] == 'reboot' ? 'Started' : 'Shut down'});
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _read(int days) async {
    final now = DateTime.now(), from = now.subtract(Duration(days: days));
    final r = await Future.wait([runText('/usr/bin/pmset', ['-g', 'log'], timeout: const Duration(seconds: 60)), runText('/usr/bin/last', ['reboot', 'shutdown'])]);
    final out = [...fromPmset(r[0], from), ...fromLast(r[1], from, now)];
    if (out.isEmpty) out.add({'t': DateTime.fromMillisecondsSinceEpoch(bootTime * 1000).toIso8601String().substring(0, 16), 'what': 'Started'});
    return out;
  }

  static Future<List<Map<String, dynamic>>> sync() async {
    final have = all();
    final l = await _read(have.isEmpty ? 365 : 30);
    if (l.isEmpty) return have;
    final m = {for (final e in have) '${e['t']}${e['what']}': e, for (final e in l) '${e['t']}${e['what']}': e};
    final out = m.values.toList()..sort((a, b) => '${a['t']}'.compareTo('${b['t']}'));
    usageDir.createSync(recursive: true);
    final tmp = File('${_file.path}.$pid.tmp')..writeAsStringSync(jsonEncode(out), flush: true);
    tmp.renameSync(_file.path);
    return out;
  }
}
