// Linux' own diary (the systemd journal), read without administrator rights. Pure Dart.
import 'dart:convert';

import '../core/paths.dart';
import 'ps.dart';

/// Lines of the journal that fit [args], as maps. Empty when this PC has no journal or does not let us read it.
Future<List<Map<String, dynamic>>> journal(List<String> args, {Duration timeout = const Duration(seconds: 40)}) async {
  if (!has('journalctl')) return const [];
  final out = <Map<String, dynamic>>[];
  final text = await runText('journalctl', ['-o', 'json', '--no-pager', '-q', ...args], timeout: timeout);
  for (final l in const LineSplitter().convert(text)) {
    try {
      out.add((jsonDecode(l) as Map).cast<String, dynamic>());
    } catch (_) {}
  }
  return out;
}

DateTime? journalTime(Map<String, dynamic> e) {
  final us = int.tryParse('${e['__REALTIME_TIMESTAMP'] ?? ''}');
  return us == null ? null : DateTime.fromMicrosecondsSinceEpoch(us);
}

/// The text of a line. The journal gives text with odd letters as a list of bytes.
String journalText(Map<String, dynamic> e, [String key = 'MESSAGE']) {
  final v = e[key];
  return v is List ? utf8.decode([for (final x in v) (x as num).toInt()], allowMalformed: true) : '${v ?? ''}';
}

/// May this account read the whole journal, not just its own part?
Future<bool> journalOpen() async => (await runText('journalctl', ['-q', '-k', '-n', '1', '--no-pager'], timeout: const Duration(seconds: 10))).trim().isNotEmpty;
