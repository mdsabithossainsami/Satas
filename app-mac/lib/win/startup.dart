// Small programs that start by themselves when you sign in: the "launch agents" of your account and of the whole Mac.
// Apps that you ticked under "Open at Login" are kept by macOS itself, in System Settings.
import 'dart:io';

import '../core/paths.dart';
import 'desktop_files.dart';
import 'elevate.dart';
import 'launch_agent.dart';
import 'native.dart' show myUid;
import 'ps.dart';

class StartupApp {
  final String name, command, place; // place: user, pc
  final bool on;
  final String file; // the full place of its little file
  final String label;
  const StartupApp(this.name, this.command, this.place, this.on, [this.file = '', this.label = '']);

  /// What starts for the whole computer (a "daemon") can only be switched by the administrator.
  bool get needsAdmin => file.startsWith('/Library/LaunchDaemons/');
}

/// Which ones were switched off: "app.satas.recorder" => disabled.
Set<String> disabledFrom(String t) => {for (final m in RegExp(r'"([^"]+)" => (disabled|true)').allMatches(t)) m[1]!};

Future<List<StartupApp>> startupApps() async {
  await readApps();
  final off = {...disabledFrom(await runText('/bin/launchctl', ['print-disabled', 'gui/$myUid'], timeout: const Duration(seconds: 8)))};
  final offAll = {...disabledFrom(await runText('/bin/launchctl', ['print-disabled', 'system'], timeout: const Duration(seconds: 8)))};
  final out = <StartupApp>[];
  for (final (dir, place) in [(LaunchAgent.folder.path, 'user'), ('/Library/LaunchAgents', 'pc'), ('/Library/LaunchDaemons', 'pc')]) {
    List<File> files;
    try {
      files = Directory(dir).listSync().whereType<File>().where((f) => f.path.endsWith('.plist')).toList();
    } catch (_) {
      continue;
    }
    final got = await Future.wait([for (final f in files) runPlist('/usr/bin/plutil', ['-convert', 'xml1', '-o', '-', f.path], timeout: const Duration(seconds: 8))]);
    for (final (i, f) in files.indexed) {
      final m = got[i];
      if (m is! Map) continue;
      final words = [for (final w in (m['ProgramArguments'] as List? ?? const [])) '$w'];
      final exe = '${m['Program'] ?? (words.isEmpty ? '' : words.first)}', label = '${m['Label'] ?? baseName(f.path).replaceFirst('.plist', '')}';
      if (m['RunAtLoad'] != true && m['KeepAlive'] == null && m['StartInterval'] == null && m['StartCalendarInterval'] == null) continue; // only starts when something asks for it
      final at = exe.indexOf('.app/');
      final name = at > 0 ? baseName(exe.substring(0, at)) : switch (label) { 'app.satas.recorder' => 'Satas screen time', 'app.satas.disks' => 'Satas disk readings', _ => _nice(label) };
      final daemon = dir.endsWith('Daemons');
      out.add(StartupApp(name, words.isEmpty ? _word(exe) : words.map(_word).join(' '), place, m['Disabled'] != true && !(daemon ? offAll : off).contains(label), f.path, label));
    }
  }
  return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// A place with a space in it needs marks around it, or it reads like two words.
String _word(String s) => s.contains(' ') && !s.contains('"') ? '"$s"' : s;

/// "com.google.keystone.agent" -> "Google keystone agent".
String _nice(String label) {
  final p = label.split('.').where((s) => s.isNotEmpty).toList();
  if (p.length > 1 && const {'com', 'org', 'net', 'io', 'app', 'homebrew'}.contains(p.first)) p.removeAt(0);
  final s = p.join(' ');
  return s.isEmpty ? label : s[0].toUpperCase() + s.substring(1);
}

/// Returns null when it worked, or what went wrong.
Future<String?> setStartup(StartupApp a, bool on) async {
  if (a.label.isEmpty) return 'Satas does not know this one.';
  final word = on ? 'enable' : 'disable';
  if (a.needsAdmin) {
    final t = quoted('system/${a.label}');
    final (ok, text) = await runAdmin('/bin/launchctl $word $t\n${on ? '/bin/launchctl bootstrap system ${quoted(a.file)} 2>/dev/null; exit 0' : '/bin/launchctl bootout $t 2>/dev/null; exit 0'}');
    return ok ? null : text;
  }
  final (code, _, err) = await run('/bin/launchctl', [word, 'gui/$myUid/${a.label}'], timeout: const Duration(seconds: 10));
  if (code != 0) return err.trim().isEmpty ? 'macOS said no (code $code)' : err.trim();
  await run('/bin/launchctl', on ? ['bootstrap', 'gui/$myUid', a.file] : ['bootout', 'gui/$myUid/${a.label}'], timeout: const Duration(seconds: 15));
  return null;
}
