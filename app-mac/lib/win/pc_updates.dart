// Everything on this Mac that can be updated: the apps from A to Z and macOS itself. It asks Homebrew (when it is there),
// the App Store's own helper "mas" (when it is there) and Apple's updater. Reading needs no password.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/store.dart';
import 'desktop_files.dart';
import 'elevate.dart';
import 'pkg.dart';
import 'ps.dart';
import 'system.dart';

/// One program on this Mac.
class PcApp {
  final String name, id, have, latest, source; // latest empty = nothing newer known; source: brew, mas or empty
  const PcApp(this.name, this.id, this.have, this.latest, this.source);
  bool get behind => latest.isNotEmpty;

  /// A store on this Mac knows its newest version. The others update themselves.
  bool get tracked => source.isNotEmpty;
  bool get store => source == 'brew' || source == 'mas';
  factory PcApp.from(Map m) => PcApp('${m['n']}', '${m['i']}', '${m['h']}', '${m['l']}', '${m['s']}');
  Map<String, String> toJson() => {'n': name, 'i': id, 'h': have, 'l': latest, 's': source};
}

/// One update of macOS itself.
class WinUpdate {
  final String id, title, kind; // macOS, Security, Apple app
  final int size;
  final bool needed;
  const WinUpdate(this.id, this.title, this.kind, this.size, this.needed);
}

class DriverInfo {
  final String name, maker, version, kind;
  final DateTime? date;
  const DriverInfo(this.name, this.maker, this.version, this.kind, this.date);
}

class PcState {
  final String windows, bios, model;
  final DateTime? biosDate, virusAt, windowsAt; // virusAt: when the virus list of macOS (XProtect) was last renewed
  final bool restart;
  final List<DriverInfo> drivers;
  const PcState(this.windows, this.bios, this.model, this.biosDate, this.virusAt, this.windowsAt, this.restart, this.drivers);
}

/// The answer of "softwareupdate -l".
List<WinUpdate> parseSoftwareUpdate(String t) => [
      for (final m in RegExp(r'\* Label: (.+)\n\s*Title: (.+?), (?:Version: ([^,\n]*), )?Size: (\d+)(K|KiB|M|MiB)?(.*)').allMatches(t))
        WinUpdate(m[1]!.trim(), '${m[2]!.trim()}${(m[3] ?? '').isEmpty || m[2]!.contains(m[3]!) ? '' : '  ${m[3]}'}',
            m[2]!.contains('Security') || m[2]!.contains('XProtect') ? 'Security' : (m[2]!.startsWith('macOS') ? 'macOS' : 'Apple app'), int.parse(m[4]!) * ((m[5] ?? 'K').startsWith('M') ? 1048576 : 1024), !m[6]!.contains('restart')),
    ];

/// The programs from Homebrew that are apps: "Firefox.app" -> (name in Homebrew, version).
Map<String, (String, String)> parseCasks(dynamic j) => {
      for (final c in listOf(j is Map ? j['casks'] : null))
        for (final a in (c['artifacts'] as List? ?? const []))
          if (a is Map && a['app'] is List)
            for (final n in a['app'] as List)
              if (n is String) baseName(n): ('${c['token']}', '${c['installed'] ?? c['version'] ?? ''}'.split(',').first),
    };

class PcUpdates {
  static const _long = Duration(minutes: 3);

  /// Every app of yours, from A to Z. Null = nothing could be read.
  static Future<List<PcApp>?> apps() async {
    final all = await readApps(fresh: true);
    final casks = <String, (String, String)>{}, newer = <String, String>{}, shop = <String, (String, String)>{}; // App Store: name -> (number, new version)
    if (brew) {
      final b = which('brew')!;
      final r = await Future.wait([runJson(b, ['info', '--json=v2', '--installed', '--cask'], timeout: _long), runJson(b, ['outdated', '--json=v2', '--cask', '--greedy'], timeout: _long)]);
      casks.addAll(parseCasks(r[0]));
      for (final c in listOf(r[1] is Map ? (r[1] as Map)['casks'] : null)) {
        newer['${c['name']}'] = '${c['current_version'] ?? ''}'.split(',').first;
      }
    }
    if (has('mas')) {
      for (final m in RegExp(r'^\s*(\d+)\s+(.+?)\s+\((\S+)\s*->\s*(\S+)\)', multiLine: true).allMatches(await runText(which('mas')!, ['outdated'], timeout: _long))) {
        shop[m[2]!.trim().toLowerCase()] = (m[1]!, m[4]!);
      }
    }
    final out = [
      for (final a in all)
        if (!a.ofSystem && a.id != 'io.github.mdsabithossainsami.satas')
          if (casks[baseName(a.path)] case final c?)
            PcApp(a.name, c.$1, a.version, newer[c.$1] ?? '', 'brew')
          else if (a.store)
            PcApp(a.name, shop[a.name.toLowerCase()]?.$1 ?? a.path, a.version, shop[a.name.toLowerCase()]?.$2 ?? '', has('mas') ? 'mas' : '')
          else
            PcApp(a.name, a.path, a.version, '', ''),
    ];
    if (out.isEmpty && all.isEmpty) return null;
    return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  // ---------- programs you do not want to be updated
  static Set<String> get left => {...((Store.jsonOf('upd_left') as List?) ?? const []).cast<String>()};
  static void leave(String id, bool v) => Store.setJson('upd_left', (v ? (left..add(id)) : (left..remove(id))).toList());

  static String _short(String t) {
    final l = t.trim().split('\n').where((x) => x.trim().isNotEmpty).toList();
    return l.isEmpty ? '' : l.last.trim();
  }

  /// Updates one program and looks whether it worked. Null = it did.
  static Future<String?> updateApp(PcApp a) async {
    final (code, out, err) = switch (a.source) {
      'brew' => await run(which('brew')!, ['upgrade', '--cask', a.id], timeout: const Duration(minutes: 40)),
      'mas' => await run(which('mas')!, ['upgrade', a.id], timeout: const Duration(minutes: 40)),
      _ => (1, '', 'This app updates itself. Open it and look for "Check for updates".'),
    };
    if (code == 0) {
      log(a.name, a.have, a.latest);
      return null;
    }
    final e = _short('$out\n$err');
    return '${a.name}: ${e.isEmpty ? 'it did not work' : e}';
  }

  // ---------- macOS itself

  static Future<List<WinUpdate>> windows() async {
    final (_, out, err) = await run('/usr/sbin/softwareupdate', ['-l'], timeout: const Duration(minutes: 4));
    return parseSoftwareUpdate('$out\n$err');
  }

  /// Installs what was chosen. An update of macOS itself restarts the Mac, so that is left to System Settings.
  static Future<(bool, String)> installWindows(List<WinUpdate> l) async {
    final small = [for (final u in l) if (u.needed) u];
    if (small.isEmpty) {
      await openSettings('update');
      return (false, 'This one restarts the Mac. Start it in System Settings, which just opened, when you have saved your work.');
    }
    final (ok, text) = await runAdmin([for (final u in small) '/usr/sbin/softwareupdate -i ${quoted(u.id)}'].join('\n'), timeout: const Duration(minutes: 60));
    if (!ok) return (false, _short(text));
    for (final u in small) {
      log(u.title, '', '');
    }
    return (true, '${small.length} of ${l.length} installed.');
  }

  static bool restartNeeded() => false;

  static Future<PcState> state() async {
    final h = await runPlist('/usr/bin/plutil', ['-convert', 'xml1', '-o', '-', '/Library/Receipts/InstallHistory.plist'], timeout: const Duration(seconds: 15));
    DateTime? last(RegExp name) {
      DateTime? t;
      for (final x in listOf(h)) {
        final d = DateTime.tryParse('${x['date']}');
        if (d != null && name.hasMatch('${x['displayName']}') && (t == null || d.isAfter(t))) t = d;
      }
      return t?.toLocal();
    }

    final info = await PcInfo.load();
    return PcState('$distroName ($macBuild)', '${info['bios']}', 'Apple ${info['model']}', null, last(RegExp('XProtect|Gatekeeper|MRT')), last(RegExp(r'^macOS|Security')), false, const []);
  }

  /// Lets Apple's updater look again. It renews the virus list of macOS by itself.
  static Future<String?> virusList() async {
    await run('/usr/sbin/softwareupdate', ['-l', '--include-config-data'], timeout: const Duration(minutes: 4));
    return null;
  }

  // ---------- what was updated, and when
  static File get _log => File('${dataDir.path}/updates.jsonl');
  static void log(String what, String from, String to) {
    try {
      _log.writeAsStringSync('${jsonEncode({'t': DateTime.now().toIso8601String(), 'what': what, 'from': from, 'to': to})}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static List<Map> history() {
    try {
      return [for (final l in _log.readAsLinesSync().reversed.take(200)) jsonDecode(l) as Map];
    } catch (_) {
      return const [];
    }
  }
}
