// Crashes and freezes from the reports macOS writes (no password).
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';

enum CrashKind { app, hang, pc, memory }

class Crash {
  final DateTime at;
  final CrashKind kind;
  final String title, detail;
  const Crash(this.at, this.kind, this.title, this.detail);
}

/// Why macOS stopped a program, in plain words.
const _signals = {
  'SIGSEGV': 'it touched memory it may not use', 'SIGABRT': 'it found an error inside itself and stopped', 'SIGBUS': 'a file or memory could not be read', 'SIGFPE': 'it divided by zero', //
  'SIGILL': 'it ran a broken instruction', 'SIGTRAP': 'it stopped itself', 'SIGKILL': 'macOS stopped it by force', 'SIGSYS': 'it asked macOS for something that is not allowed',
};

/// One report: the first line says what and when, the rest why.
Crash? crashFrom(String text, DateTime when) {
  final cut = text.indexOf('\n');
  if (cut < 0) return null;
  final Map head;
  try {
    head = jsonDecode(text.substring(0, cut)) as Map;
  } catch (_) {
    return null;
  }
  final name = '${head['app_name'] ?? head['name'] ?? ''}', type = '${head['bug_type'] ?? ''}';
  final m = RegExp(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)(?:\.\d+)? ([+-]\d{4})').firstMatch('${head['timestamp']}');
  final at = (m == null ? null : DateTime.tryParse('${m[1]} ${m[2]}'))?.toLocal() ?? when;
  switch (type) {
    case '309' || '109':
      final sig = RegExp(r'"signal"\s*:\s*"(\w+)"').firstMatch(text)?[1] ?? '';
      return Crash(at, CrashKind.app, '${name.isEmpty ? 'A program' : name} crashed', _signals[sig] ?? sig);
    case '288' || '298' when text.contains('JetsamEvent') || text.contains('"largestProcess"'):
      return Crash(at, CrashKind.memory, 'Memory was nearly full', '${RegExp(r'"largestProcess"\s*:\s*"([^"]+)"').firstMatch(text)?[1] ?? 'Some program'} used the most');
    case '298':
      return Crash(at, CrashKind.memory, 'Memory was nearly full', '${RegExp(r'"largestProcess"\s*:\s*"([^"]+)"').firstMatch(text)?[1] ?? 'Some program'} used the most');
    case '210':
      return Crash(at, CrashKind.pc, 'macOS itself hit an error', 'The Mac started again by itself (kernel panic)');
  }
  return null;
}

Future<List<Crash>> readCrashes({int days = 90}) async {
  final from = DateTime.now().subtract(Duration(days: days)), out = <Crash>[];
  for (final d in ['$library/Logs/DiagnosticReports', '/Library/Logs/DiagnosticReports']) {
    for (final dir in [d, '$d/Retired']) {
      List<File> l;
      try {
        l = Directory(dir).listSync().whereType<File>().toList();
      } catch (_) {
        continue;
      }
      for (final f in l) {
        try {
          final t = f.statSync().modified, n = baseName(f.path);
          if (t.isBefore(from)) continue;
          if (n.endsWith('.hang') || n.endsWith('.spin')) {
            out.add(Crash(t, CrashKind.hang, '${n.split('_').first} froze', 'It did not answer for a while'));
          } else if (n.endsWith('.ips') || n.endsWith('.panic')) {
            final c = crashFrom(await f.readAsString(), t);
            if (c != null) out.add(c);
          }
        } catch (_) {}
      }
    }
  }
  return out..sort((x, y) => y.at.compareTo(x.at));
}
