// Finds and deletes junk files. Used by the Clean page and the one-click button on Home.
import 'dart:io';

import 'package:flutter/material.dart';

import '../ui/theme.dart';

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

final _env = Platform.environment;
final _local = _env['LOCALAPPDATA'] ?? '';
final _roam = _env['APPDATA'] ?? '';

List<String> _browserCaches() {
  final out = <String>[];
  for (final root in [r'BraveSoftware\Brave-Browser\User Data', r'Google\Chrome\User Data', r'Microsoft\Edge\User Data', r'Vivaldi\User Data']) {
    final d = Directory('$_local\\$root');
    if (!d.existsSync()) continue;
    for (final p in d.listSync().whereType<Directory>()) {
      final n = p.path.split('\\').last;
      if (n == 'Default' || n.startsWith('Profile ')) {
        out.addAll(['${p.path}\\Cache', '${p.path}\\Code Cache', '${p.path}\\GPUCache', '${p.path}\\Service Worker\\CacheStorage']);
      }
    }
    out.addAll(['${d.path}\\ShaderCache', '${d.path}\\GrShaderCache']);
  }
  return out;
}

/// Real log files only. "000123.log" is NOT a log: browsers and many apps (LevelDB) keep live data in files
/// named like that, and deleting one can sign you out or lose messages.
bool isLogFile(String p) {
  final l = p.toLowerCase();
  if (RegExp(r'\\\d+\.log$').hasMatch(l)) return false;
  if (RegExp(r'leveldb|indexeddb|local storage|session storage|local extension settings|sync extension settings|\\databases?\\').hasMatch(l)) return false;
  return l.endsWith('.log') || RegExp(r'\.log\.\d+$').hasMatch(l) || l.endsWith('.etl');
}
List<JunkCat> junkCats() => [
      JunkCat('temp', 'Temp files', 'Older than 1 day', Icons.hourglass_bottom_rounded, AppColors.green, [_env['TEMP'] ?? '', '$_local\\Temp'], 1),
      JunkCat('cache', 'App caches', 'Browsers, Windows, graphics', Icons.layers_rounded, AppColors.cyan,
          [..._browserCaches(), '$_local\\Microsoft\\Windows\\INetCache', '$_local\\D3DSCache', '$_local\\NVIDIA\\DXCache', '$_local\\AMD\\DxCache',
            '$_roam\\discord\\Cache', '$_roam\\Code\\Cache', '$_roam\\Code\\CachedData', '$_local\\Spotify\\Data'],
          0),
      JunkCat('crash', 'Crash reports', 'Crash dumps and error reports', Icons.monitor_heart_rounded, AppColors.red,
          ['$_local\\CrashDumps', '$_local\\Microsoft\\Windows\\WER\\ReportArchive', '$_local\\Microsoft\\Windows\\WER\\ReportQueue'], 0),
      JunkCat('logs', 'Log files', 'App logs older than 7 days', Icons.description_rounded, AppColors.amber, [_local, _roam], 7, only: isLogFile),
      JunkCat('thumbs', 'Thumbnail cache', 'Windows remakes these', Icons.photo_library_rounded, AppColors.violet, ['$_local\\Microsoft\\Windows\\Explorer'], 0,
          only: (p) => p.split('\\').last.toLowerCase().startsWith('thumbcache_')),
      JunkCat('installers', 'Old installers in Downloads', 'Setup files older than 30 days • check before cleaning', Icons.install_desktop_rounded, AppColors.pink,
          ['${_env['USERPROFILE']}\\Downloads'], 30, only: (p) => RegExp(r'\.(exe|msi|msix|appx)$', caseSensitive: false).hasMatch(p), selected: false),
    ];

/// (size, count, files) for one group. Runs in the background.
(int, int, List<String>) scanJunk((List<String>, int, String) a) {
  final (dirs, age, id) = a;
  final cut = DateTime.now().subtract(Duration(days: age));
  final only = junkCats().firstWhere((c) => c.id == id).only;
  var size = 0;
  final files = <String>[];
  final seen = <String>{}; // %TEMP% is usually the same folder as AppData\Local\Temp: count it once
  for (final d in dirs) {
    final dir = Directory(d);
    if (d.isEmpty || !dir.existsSync()) continue;
    if (!seen.add(dir.resolveSymbolicLinksSync().toLowerCase())) continue;
    try {
      for (final e in dir.listSync(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        if (only != null && !only(e.path)) continue;
        try {
          final st = e.statSync();
          if (age > 0 && st.modified.isAfter(cut)) continue;
          size += st.size;
          files.add(e.path);
        } catch (_) {}
      }
    } catch (_) {}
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
