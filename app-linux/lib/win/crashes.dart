// Crashes and freezes from Linux' own diary (no password).
import 'dart:io';

import '../core/paths.dart';
import 'desktop_files.dart';
import 'journal.dart';

enum CrashKind { app, hang, pc, memory }

class Crash {
  final DateTime at;
  final CrashKind kind;
  final String title, detail;
  const Crash(this.at, this.kind, this.title, this.detail);
}

/// Why the kernel stopped a program, in plain words.
const _signals = {
  '11': 'it touched memory it may not use', '6': 'it found an error inside itself and stopped', '7': 'a file or memory could not be read', '8': 'it divided by zero', //
  '4': 'it ran a broken instruction', '5': 'it stopped itself', '31': 'it asked Linux for something that is not allowed', '9': 'it was stopped by force',
};

String _nice(String exe) => appByProgram(baseName(exe))?.name ?? baseName(exe);

Future<List<Crash>> readCrashes({int days = 90}) async {
  final since = '--since=-${days}d';
  final core = await journal([since, '-n', '300', 'MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1']);
  final kernel = await journal([since, '-k', '-n', '400', '--grep', r'segfault at|Out of memory: Killed|oom-kill|Hardware Error|machine check|soft lockup|hard LOCKUP|blocked for more than|Kernel panic|BUG: ']);
  final oomd = await journal([since, '-n', '100', '-t', 'systemd-oomd', '--grep', 'Killed']);
  return crashesFrom(core, kernel, oomd, _apport(days));
}

/// Ubuntu keeps its own crash reports as files.
List<Crash> _apport(int days) {
  final from = DateTime.now().subtract(Duration(days: days)), out = <Crash>[];
  try {
    for (final f in Directory('/var/crash').listSync().whereType<File>()) {
      final m = RegExp(r'/_(.+)\.\d+\.crash$').firstMatch(f.path);
      final t = f.statSync().modified;
      if (m != null && t.isAfter(from)) out.add(Crash(t, CrashKind.app, '${_nice(m[1]!.replaceAll('_', '/'))} crashed', 'Ubuntu saved a report of it'));
    }
  } catch (_) {}
  return out;
}

List<Crash> crashesFrom(List<Map<String, dynamic>> core, List<Map<String, dynamic>> kernel, List<Map<String, dynamic>> oomd, [List<Crash> more = const []]) {
  final out = <Crash>[...more];
  for (final e in core) {
    final t = journalTime(e);
    if (t == null) continue;
    final exe = journalText(e, 'COREDUMP_EXE').isEmpty ? journalText(e, 'COREDUMP_COMM') : journalText(e, 'COREDUMP_EXE');
    out.add(Crash(t, CrashKind.app, '${_nice(exe)} crashed', _signals['${e['COREDUMP_SIGNAL'] ?? ''}'] ?? '${e['COREDUMP_SIGNAL_NAME'] ?? ''}'));
  }
  for (final e in kernel) {
    final t = journalTime(e), s = journalText(e);
    if (t == null) continue;
    final seg = RegExp(r'^(.+?)\[\d+\]: segfault at \S+ .*?(?: in (\S+?)\[)?').firstMatch(s);
    final oom = RegExp(r'Out of memory: Killed process \d+ \((.+?)\)').firstMatch(s);
    final hung = RegExp(r'task (.+?):\d+ blocked for more than').firstMatch(s);
    if (seg != null) {
      final name = '${_nice(seg[1]!)} crashed';
      // systemd wrote the same crash down already
      if (!out.any((c) => c.kind == CrashKind.app && c.at.difference(t).inSeconds.abs() < 20)) out.add(Crash(t, CrashKind.app, name, _signals['11']!));
    } else if (oom != null) {
      out.add(Crash(t, CrashKind.memory, 'Linux ran out of memory', '${_nice(oom[1]!)} was closed to save the rest'));
    } else if (hung != null) {
      out.add(Crash(t, CrashKind.hang, '${_nice(hung[1]!)} froze', 'It waited more than two minutes, usually for a disk'));
    } else if (s.contains('Kernel panic') || s.contains('BUG: ')) {
      out.add(Crash(t, CrashKind.pc, 'Linux itself hit an error', s.split('\n').first));
    } else if (RegExp(r'lockup', caseSensitive: false).hasMatch(s)) {
      out.add(Crash(t, CrashKind.hang, 'The processor froze for a while', s.split('\n').first));
    } else if (RegExp(r'Hardware Error|machine check', caseSensitive: false).hasMatch(s) && !out.any((c) => c.title == 'Hardware error' && c.at.difference(t).inMinutes.abs() < 5)) {
      out.add(Crash(t, CrashKind.pc, 'Hardware error', s.split('\n').first));
    }
  }
  for (final e in oomd) {
    final t = journalTime(e), s = journalText(e);
    if (t != null) out.add(Crash(t, CrashKind.memory, 'Memory was nearly full', s.split('\n').first));
  }
  return out..sort((x, y) => y.at.compareTo(x.at));
}
