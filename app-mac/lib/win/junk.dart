// Finds and deletes junk files. Used by the Clean page and the one-click button on Home.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/browsers.dart';
import '../core/paths.dart';
import '../ui/theme.dart';
import 'native.dart' show freeSpace, myUid;
import 'ps.dart' show run;

/// A junk group: folders to look in, which files count, and how old they must be.
class JunkCat {
  final String id, title, sub;
  final IconData icon;
  final Color color;
  final List<String> dirs;
  final int minAgeDays;
  final bool Function(String path)? only;
  final bool selected;
  const JunkCat(this.id, this.title, this.sub, this.icon, this.color, this.dirs, this.minAgeDays, {this.only, this.selected = true});
}

List<String> _browserCaches() {
  final out = <String>[];
  for (final roots in browserRoots.values) {
    for (final root in roots) {
      final d = Directory(root);
      if (!d.existsSync()) continue;
      // the pictures and pages of a profile lie in Library/Caches under the same name
      if (root.startsWith('$configHome/')) out.add('$cacheHome/${root.substring(configHome.length + 1)}');
      try {
        for (final p in d.listSync().whereType<Directory>()) {
          final n = baseName(p.path);
          if (n == 'Default' || n.startsWith('Profile ')) out.addAll(['${p.path}/Code Cache', '${p.path}/GPUCache', '${p.path}/Service Worker/CacheStorage']);
        }
      } catch (_) {}
      out.addAll(['$root/ShaderCache', '$root/GrShaderCache']);
    }
  }
  return [...out, '$cacheHome/Firefox', '$cacheHome/LibreWolf'];
}

/// Real log files only. "000123.log" is NOT a log: browsers and many apps (LevelDB) keep live data in files
/// named like that, and deleting one can sign you out or lose messages.
bool isLogFile(String p) {
  final l = p.toLowerCase();
  if (RegExp(r'/\d+\.log$').hasMatch(l)) return false;
  if (RegExp(r'leveldb|indexeddb|local storage|session storage|local extension settings|sync extension settings|/databases?/').hasMatch(l)) return false;
  return l.endsWith('.log') || RegExp(r'\.log\.\d+(\.gz)?$').hasMatch(l);
}

/// Caches of macOS itself (com.apple...) are left alone: it looks after them and does not let others in.
bool _notApple(String p) => !p.startsWith('$cacheHome/com.apple.') && !p.startsWith('$cacheHome/CloudKit');

List<JunkCat> junkCats() => [
      JunkCat('temp', 'Temp files', 'Yours, older than 1 day', Icons.hourglass_bottom_rounded, AppColors.green, [Directory.systemTemp.path, '/private/tmp'], 1, only: (p) => !RegExp(r'/(com\.apple\.|\.)[^/]*').hasMatch(p.replaceFirst('/private/tmp', ''))),
      JunkCat('cache', 'App caches', 'Browsers, graphics, apps', Icons.layers_rounded, AppColors.cyan,
          [..._browserCaches(), cacheHome, '$home/.npm/_cacache', for (final n in const ['discord', 'Slack', 'Code']) ...['$configHome/$n/Cache', '$configHome/$n/Code Cache', '$configHome/$n/CachedData']], 0, only: _notApple),
      JunkCat('crash', 'Crash reports', 'What crashed programs left behind', Icons.monitor_heart_rounded, AppColors.red, ['$library/Logs/DiagnosticReports', '$configHome/CrashReporter'], 7),
      JunkCat('logs', 'Log files', 'App logs older than 7 days', Icons.description_rounded, AppColors.amber, ['$library/Logs', '$home/.npm/_logs'], 7, only: isLogFile),
      JunkCat('installers', 'Old installers in Downloads', 'Setup files older than 30 days • check before cleaning', Icons.install_desktop_rounded, AppColors.pink,
          [downloadsDir], 30, only: (p) => RegExp(r'\.(dmg|pkg|mpkg|xip|iso|exe|msi)$', caseSensitive: false).hasMatch(p), selected: false),
    ];

/// (size, count, files) for one group. Runs in the background. "find" stays on one drive (-xdev), so a mounted folder
/// inside is never touched, and it only gives files of this account.
(int, int, List<String>) scanJunk((List<String>, int, String) a) {
  final (dirs, age, id) = a;
  final only = junkCats().firstWhere((c) => c.id == id).only;
  final places = <String>{};
  for (final d in dirs) {
    try {
      if (d.isNotEmpty && Directory(d).existsSync()) places.add(Directory(d).resolveSymbolicLinksSync());
    } catch (_) {}
  }
  // a folder inside another one of the list counts once
  final l = [for (final d in places) if (!places.any((o) => o != d && d.startsWith('$o/'))) d];
  if (l.isEmpty) return (0, 0, const []);
  final ProcessResult r;
  try {
    r = Process.runSync('/usr/bin/find', [...l, '-xdev', '-type', 'f', '-user', '$myUid', if (age > 0) ...['-mtime', '+${age - 1}'], '-print0'], stdoutEncoding: null);
  } catch (_) {
    return (0, 0, const []);
  }
  var size = 0;
  final files = <String>[];
  for (final x in utf8.decode(r.stdout as List<int>, allowMalformed: true).split('\x00')) {
    if (x.isEmpty || (only != null && !only(x))) continue;
    final n = File(x).statSync().size;
    if (n < 0) continue;
    size += n;
    files.add(x);
  }
  return (size, files.length, files);
}

int deleteFiles(List<String> files) {
  var freed = 0;
  for (final f in files) {
    try {
      final file = File(f);
      final l = file.lengthSync();
      file.deleteSync();
      freed += l;
    } catch (_) {} // in use: skip
  }
  return freed;
}

/// Free and total bytes of the drive with your files, and what waits in the trash.
Future<(int, int, int)> cleanState() async {
  final f = freeSpace(home) ?? (0, 0);
  // macOS shows the Trash only to programs that may see the whole disk
  final t = await run('/usr/bin/du', ['-sk', '$home/.Trash']);
  final bin = (int.tryParse(t.$2.split('\t').first.trim()) ?? 0) * 1024;
  return (f.$1, f.$2, bin < 20000 ? 0 : bin); // an empty folder alone takes a few kB
}

/// Empties the trash for good.
Future<void> emptyTrash() async {
  await run('/usr/bin/osascript', ['-e', 'tell application "Finder" to empty trash'], timeout: const Duration(minutes: 5));
}
