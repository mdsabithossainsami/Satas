// The apps on this PC as the desktop knows them: name, icon and program of every .desktop file. Pure Dart.
import 'dart:io';

import '../core/paths.dart';

class DesktopApp {
  final String id, name, exec, icon, file, wmClass, categories;
  final bool hidden;
  const DesktopApp(this.id, this.name, this.exec, this.icon, this.file, this.wmClass, this.categories, this.hidden);

  /// The program it starts, without its folder: "firefox". For a flatpak its app id.
  String get program {
    final w = splitExec(exec);
    var i = 0;
    if (w.isNotEmpty && w[0].split('/').last == 'env') {
      i = 1;
      while (i < w.length && w[i].contains('=')) {
        i++;
      }
    }
    if (i >= w.length) return '';
    final p = w[i].split('/').last;
    if (p == 'flatpak') return w.skip(i + 1).firstWhere((x) => !x.startsWith('-') && x != 'run', orElse: () => '');
    return p;
  }
}

/// Splits an Exec line into words; quotes keep words together.
List<String> splitExec(String s) => [
      for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"|(\S+)').allMatches(s))
        if (!RegExp(r'^%[a-zA-Z]$').hasMatch(m[2] ?? '')) m[1]?.replaceAllMapped(RegExp(r'\\(.)'), (x) => x[1]!) ?? m[2]!,
    ];

/// Folders that hold "share"-type files, the user's own first.
final List<String> shareDirs = () {
  final d = (Platform.environment['XDG_DATA_DIRS'] ?? '').split(':').where((x) => x.startsWith('/')).map((x) => x.replaceAll(RegExp(r'/+$'), ''));
  return {dataHome, '$dataHome/flatpak/exports/share', ...d, '/usr/local/share', '/usr/share', '/var/lib/flatpak/exports/share', '/var/lib/snapd/desktop'}.toList();
}();

DesktopApp? readDesktopFile(String path) {
  final m = <String, String>{};
  var here = false;
  try {
    for (final l in File(path).readAsLinesSync()) {
      if (l.startsWith('[')) {
        if (here) break;
        here = l.trim() == '[Desktop Entry]';
        continue;
      }
      final at = l.indexOf('=');
      if (here && at > 0) m.putIfAbsent(l.substring(0, at).trim(), () => l.substring(at + 1).trim());
    }
  } catch (_) {
    return null;
  }
  if ((m['Type'] ?? 'Application') != 'Application' || (m['Name'] ?? '').isEmpty) return null;
  return DesktopApp(path.split('/').last.replaceFirst(RegExp(r'\.desktop$'), ''), m['Name']!, m['Exec'] ?? '', m['Icon'] ?? '', path, m['StartupWMClass'] ?? '', m['Categories'] ?? '',
      m['NoDisplay'] == 'true' || m['Hidden'] == 'true');
}

List<DesktopApp>? _apps;
DateTime _at = DateTime(0);
var _byProgram = <String, DesktopApp>{};
var _byId = <String, DesktopApp>{};

/// Every app, read again after ten minutes.
List<DesktopApp> desktopApps({bool fresh = false}) {
  if (!fresh && _apps != null && DateTime.now().difference(_at).inMinutes < 10) return _apps!;
  _at = DateTime.now();
  final seen = <String>{}, out = <DesktopApp>[];
  for (final s in shareDirs) {
    final d = Directory('$s/applications');
    try {
      if (!d.existsSync()) continue;
      for (final f in d.listSync(recursive: true)) {
        if (!f.path.endsWith('.desktop') || !seen.add(f.path.split('/').last)) continue; // the user's own copy wins
        final a = readDesktopFile(f.path);
        if (a != null) out.add(a);
      }
    } catch (_) {}
  }
  _byProgram = {};
  _byId = {};
  for (final a in out) {
    _byId[a.id.toLowerCase()] = a;
    final p = a.program.toLowerCase();
    if (p.isEmpty) continue;
    final old = _byProgram[p];
    // several entries for one program ("LibreOffice Writer", "Settings: Sound"): the shown one with the shortest line is the app
    if (old == null || (old.hidden && !a.hidden) || (old.hidden == a.hidden && a.exec.length < old.exec.length)) _byProgram[p] = a;
  }
  return _apps = out;
}

DesktopApp? appByProgram(String program) {
  desktopApps();
  final p = program.toLowerCase();
  return _byProgram[p] ?? _byProgram[p.replaceFirst(RegExp(r'[-.](bin|real|wrapped|stable)$'), '')];
}

DesktopApp? appById(String id) {
  desktopApps();
  return _byId[id.toLowerCase()];
}

DesktopApp? appByClass(String cls) {
  if (cls.isEmpty) return null;
  final c = cls.toLowerCase();
  for (final a in desktopApps()) {
    if (a.wmClass.toLowerCase() == c) return a;
  }
  return appById(c) ?? appByProgram(c);
}

/// The picture file of an icon name, the best size for [size]. Svg is fine too.
String? iconFile(String icon, {int size = 64}) {
  if (icon.isEmpty) return null;
  if (icon.startsWith('/')) return File(icon).existsSync() ? icon : null;
  final name = icon.replaceFirst(RegExp(r'\.(png|svg|xpm)$'), '');
  final sizes = ['${size}x$size', '96x96', '128x128', '64x64', '48x48', '256x256', '512x512', 'scalable', '32x32', '24x24'];
  for (final s in [...shareDirs, home]) {
    final roots = s == home ? ['$home/.icons/hicolor'] : ['$s/icons/hicolor'];
    for (final r in roots) {
      if (!Directory(r).existsSync()) continue;
      for (final z in sizes) {
        for (final e in ['png', 'svg']) {
          final f = '$r/$z/apps/$name.$e';
          if (File(f).existsSync()) return f;
        }
      }
    }
  }
  for (final d in ['/usr/share/pixmaps', '/usr/local/share/pixmaps']) {
    for (final e in ['png', 'svg', 'xpm']) {
      if (File('$d/$name.$e').existsSync()) return '$d/$name.$e';
    }
  }
  // the desktop's own icon themes (Papirus, breeze, Adwaita…)
  for (final s in shareDirs) {
    try {
      for (final t in Directory('$s/icons').listSync().whereType<Directory>()) {
        for (final z in ['64x64', '48x48', '48', '64', 'scalable', '32x32', '32']) {
          for (final p in ['$z/apps', 'apps/$z']) {
            for (final e in ['svg', 'png']) {
              final f = '${t.path}/$p/$name.$e';
              if (File(f).existsSync()) return f;
            }
          }
        }
      }
    } catch (_) {}
  }
  return null;
}

/// Starts an app the way its icon in the menu does.
Future<bool> openApp(DesktopApp a) async {
  if (has('gtk-launch')) {
    try {
      await Process.start(which('gtk-launch')!, [a.id], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {}
  }
  final w = splitExec(a.exec);
  if (w.isEmpty) return false;
  try {
    await Process.start(w.first, w.skip(1).toList(), mode: ProcessStartMode.detached);
    return true;
  } catch (_) {
    return false;
  }
}
