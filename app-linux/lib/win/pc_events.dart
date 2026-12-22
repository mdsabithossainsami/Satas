// When the PC started, slept, woke and shut down. Linux throws its diary away after some weeks; Satas keeps every
// entry in usage/pc_events.json.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import 'journal.dart';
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

  // systemd gives these kinds of lines a fixed number, the same in every version and language
  static const _ids = {
    '6bbd95ee977941e497c48be27c254128': 'Sleep', '8811e6df2a8e40f58a94cea26f8ebf14': 'Woke up', '98268866d1d54a499c4e98921d93bc40': 'Shut down', //
    '8d45620c1a4348dbb17410da57c60c66': 'Signed in', '3354939424b4456d9802ca8333ed424a': 'Signed out',
  };

  static Future<List<Map<String, dynamic>>> _read(int days) async {
    final out = <Map<String, dynamic>>[];
    void add(DateTime t, String what) => out.add({'t': t.toIso8601String(), 'what': what});
    final me = Platform.environment['USER'] ?? '', clean = <String>{};
    for (final e in await journal(['--since=-${days}d', for (final id in _ids.keys) 'MESSAGE_ID=$id'])) {
      final t = journalTime(e), what = _ids['${e['MESSAGE_ID']}'];
      if (t == null || what == null) continue;
      if (what == 'Shut down') clean.add('${e['_BOOT_ID']}');
      if (what.startsWith('Signed') && me.isNotEmpty && '${e['USER_ID'] ?? me}' != me) continue; // the sign-in screen has an account too
      add(t, what);
    }
    // every start of the PC, and whether it ended in order
    final from = DateTime.now().subtract(Duration(days: days));
    final boots = listOf(await runJson('journalctl', ['--list-boots', '-o', 'json', '--no-pager', '-q']));
    for (final (i, b) in boots.indexed) {
      final a = numOf(b['first_entry'])?.toInt(), z = numOf(b['last_entry'])?.toInt();
      if (a == null || z == null) continue;
      final start = DateTime.fromMicrosecondsSinceEpoch(a), end = DateTime.fromMicrosecondsSinceEpoch(z);
      if (start.isAfter(from)) add(start, 'Started');
      if (i < boots.length - 1 && clean.isNotEmpty && end.isAfter(from) && !clean.contains('${b['boot_id']}')) add(end, 'Crashed / power cut');
    }
    if (out.isEmpty) out.addAll(_fromLast(await runText('last', ['-x', '-F', '-w', 'reboot', 'shutdown']), from));
    if (out.isEmpty) out.add({'t': DateTime.now().subtract(Duration(milliseconds: _up())).toIso8601String().substring(0, 16), 'what': 'Started'});
    return out;
  }

  static int _up() => ((double.tryParse(readText('/proc/uptime').split(' ').first) ?? 0) * 1000).round();

  /// The older list of starts and stops, for a Linux without a journal.
  static List<Map<String, dynamic>> _fromLast(String text, DateTime from) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return [
      for (final l in text.split('\n'))
        if (RegExp(r'^(reboot|shutdown)\s.*?\s(\w{3}) +(\d+) (\d\d):(\d\d):(\d\d) (\d{4})').firstMatch(l) case final m? when months.contains(m[2]))
          if (DateTime(int.parse(m[7]!), months.indexOf(m[2]!) + 1, int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6]!)) case final t when t.isAfter(from))
            {'t': t.toIso8601String(), 'what': m[1] == 'reboot' ? 'Started' : 'Shut down'},
    ];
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
