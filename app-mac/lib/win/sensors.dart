// Who uses the microphone right now. macOS shows the camera and the microphone with a green and an orange dot in the
// menu bar; which program it is, it tells other programs only for sound.
import 'dart:io';

import 'ps.dart';
import 'sysinfo.dart';

/// {cap: webcam / microphone, app}
Future<List<Map<String, String>>> sensorsNow() async {
  final names = {for (final p in readProcs()) p.id: procName(p)};
  // a program that records keeps the Mac awake with a note that says so: "audio-in"
  return micFrom(await runText('/usr/bin/pmset', ['-g', 'assertions'], timeout: const Duration(seconds: 6)), names);
}

List<Map<String, String>> micFrom(String t, Map<int, String> names) {
  final out = <String>{};
  for (final m in RegExp(r'^\s*pid \d+\(coreaudiod\):.*\n((?:\s{4,}.*\n?)*)', multiLine: true).allMatches('$t\n')) {
    final b = m[0]!;
    if (!RegExp(r'audio-in|BuiltInMicrophone|Resources:.*in\b').hasMatch(b)) continue;
    final id = int.tryParse(RegExp(r'Created for PID: (\d+)').firstMatch(b)?[1] ?? '');
    final n = id == null ? null : names[id];
    if (n != null && id != pid) out.add(n);
  }
  return [for (final a in out) {'cap': 'microphone', 'app': a}];
}
