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
      // the pictures and pages of a profile lie in ~/.cache under the same name (flatpak: in the app's own cache folder)
      final rel = root.startsWith('$configHome/') ? root.substring(configHome.length + 1) : null;
      final flat = RegExp(r'^(.*/\.var/app/[^/]+)/config/(.*)$').firstMatch(root);
      if (rel != null) out.add('$cacheHome/$rel');
      if (flat != null) out.add('${flat[1]}/cache/${flat[2]}');
      try {
        for (final p in d.listSync().whereType<Directory>()) {
          final n = baseName(p.path);
          if (n == 'Default' || n.startsWith('Profile ')) out.addAll(['${p.path}/Code Cache', '${p.path}/GPUCache', '${p.path}/Service Worker/CacheStorage']);
        }
      } catch (_) {}
      out.addAll(['$root/ShaderCache', '$root/GrShaderCache']);
    }
  }
  return [...out, '$cacheHome/mozilla/firefox', '$cacheHome/librewolf', '$home/snap/firefox/common/.cache/mozilla', '$home/.var/app/org.mozilla.firefox/cache/mozilla'];
}

/// Real log files only. "000123.log" is NOT a log: browsers and many apps (LevelDB) keep live data in files
/// named like that, and deleting one can sign you out or lose messages.
bool isLogFile(String p) {
  final l = p.toLowerCase();
  if (RegExp(r'/\d+\.log$').hasMatch(l)) return false;
  if (RegExp(r'leveldb|indexeddb|local storage|session storage|local extension settings|sync extension settings|/databases?/').hasMatch(l)) return false;
  return l.endsWith('.log') || RegExp(r'\.log\.\d+(\.gz)?$').hasMatch(l);
}

/// Things in /tmp that programs still hold on to: their size is small and they come back wrong.
bool _loose(String p) => !RegExp(r'^/(var/)?tmp/(\.|systemd-private|snap-private|snap\.|dbus-|ssh-|runtime-|pulse-|kde-|gvfs)').hasMatch(p);

List<JunkCat> junkCats() => [
      JunkCat('temp', 'Temp files', 'Yours, older than 1 day', Icons.hourglass_bottom_rounded, AppColors.green, const ['/tmp', '/var/tmp'], 1, only: _loose),
      JunkCat('cache', 'App caches', 'Browsers, graphics, apps', Icons.layers_rounded, AppColors.cyan,
          [..._browserCaches(), for (final n in const ['mesa_shader_cache', 'mesa_shader_cache_db', 'nvidia', 'radv_builtin_shaders64', 'gstreamer-1.0', 'spotify', 'vlc', 'pip/http', 'pip/http-v2', 'yarn', 'go-build', 'gnome-software', 'discover', 'tracker3', 'wine']) '$cacheHome/$n',
            '$home/.nv/GLCache', '$home/.npm/_cacache', '$configHome/discord/Cache', '$configHome/discord/Code Cache', '$configHome/Code/Cache', '$configHome/Code/CachedData', '$configHome/Slack/Cache', '$home/.var/app/com.spotify.Client/cache/spotify'],
          0),
      JunkCat('crash', 'Crash reports', 'What crashed programs left behind', Icons.monitor_heart_rounded, AppColors.red,
          ['$cacheHome/abrt', '$dataHome/drkonqi', '$cacheHome/drkonqi', '$cacheHome/kcrash-metadata', '$configHome/google-chrome/Crash Reports', '$configHome/BraveSoftware/Brave-Browser/Crash Reports', '$home/.mozilla/firefox/Crash Reports'], 0),
      JunkCat('logs', 'Log files', 'App logs older than 7 days', Icons.description_rounded, AppColors.amber, [configHome, dataHome, cacheHome, '$home/.local/state', '$home/.npm/_logs'], 7, only: isLogFile),
      JunkCat('thumbs', 'Thumbnail cache', 'The desktop remakes these', Icons.photo_library_rounded, AppColors.violet, ['$cacheHome/thumbnails', '$home/.thumbnails'], 0),
      JunkCat('installers', 'Old installers in Downloads', 'Setup files older than 30 days • check before cleaning', Icons.install_desktop_rounded, AppColors.pink,
          [downloadsDir], 30, only: (p) => p != satasFile && RegExp(r'\.(deb|rpm|appimage|flatpakref|snap|run|pkg\.tar\.\w+|exe|msi)$', caseSensitive: false).hasMatch(p), selected: false),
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
    r = Process.runSync('find', [...l, '-xdev', '-type', 'f', '-user', '$myUid', if (age > 0) ...['-mtime', '+${age - 1}'], '-printf', r'%s\t%p\0'], stdoutEncoding: null);
  } catch (_) {
    return (0, 0, const []);
  }
  var size = 0;
  final files = <String>[];
  for (final x in utf8.decode(r.stdout as List<int>, allowMalformed: true).split('\x00')) {
    final at = x.indexOf('\t');
    if (at < 0) continue;
    final p = x.substring(at + 1);
    if (only != null && !only(p)) continue;
    size += int.tryParse(x.substring(0, at)) ?? 0;
    files.add(p);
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
  var bin = 0;
  final t = await run('du', ['-sb', '--', '$dataHome/Trash']);
  bin = int.tryParse(t.$2.split('\t').first) ?? 0;
  return (f.$1, f.$2, bin < 20000 ? 0 : bin); // the empty folders alone take a few kB
}

/// Empties the trash for good.
Future<void> emptyTrash() async {
  if (has('gio')) {
    await run('gio', ['trash', '--empty'], timeout: const Duration(minutes: 5));
    return;
  }
  for (final d in ['files', 'info', 'expunged']) {
    final f = Directory('$dataHome/Trash/$d');
    if (f.existsSync()) await run('find', [f.path, '-mindepth', '1', '-delete'], timeout: const Duration(minutes: 5));
  }
}
