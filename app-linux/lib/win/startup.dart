// Apps that start when you sign in, and turning each one on or off. Every desktop keeps them the same way: small files
// in /etc/xdg/autostart (for all) and ~/.config/autostart (yours, which win).
import 'dart:io';

import '../core/paths.dart';

class StartupApp {
  final String name, command, place; // place: user, pc
  final bool on;
  final String file;
  const StartupApp(this.name, this.command, this.place, this.on, [this.file = '']);

  /// Your own file wins over the one for everybody, so no password is needed.
  bool get needsAdmin => false;
}

final _mine = Directory('$configHome/autostart');
final List<String> _all = [for (final d in (Platform.environment['XDG_CONFIG_DIRS'] ?? '/etc/xdg').split(':')) if (d.isNotEmpty) '$d/autostart'];

Map<String, String> _read(File f) {
  final m = <String, String>{};
  try {
    var here = false;
    for (final l in f.readAsLinesSync()) {
      if (l.startsWith('[')) here = l.trim() == '[Desktop Entry]';
      final at = l.indexOf('=');
      if (here && at > 0) m.putIfAbsent(l.substring(0, at).trim(), () => l.substring(at + 1).trim());
    }
  } catch (_) {}
  return m;
}

Future<List<StartupApp>> startupApps() async {
  final desk = (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase().split(':');
  bool lists(String? v) => (v ?? '').toLowerCase().split(';').any((x) => x.isNotEmpty && desk.contains(x));
  final files = <String, (File, String)>{};
  for (final d in _all) {
    if (!Directory(d).existsSync()) continue;
    for (final f in Directory(d).listSync().whereType<File>()) {
      if (f.path.endsWith('.desktop')) files.putIfAbsent(baseName(f.path), () => (f, 'pc'));
    }
  }
  if (_mine.existsSync()) {
    for (final f in _mine.listSync()) {
      if (f.path.endsWith('.desktop')) files[baseName(f.path)] = (File(f.path), files.containsKey(baseName(f.path)) ? 'pc' : 'user');
    }
  }
  final out = <StartupApp>[];
  for (final e in files.entries) {
    var m = _read(e.value.$1);
    final off = m['Hidden'] == 'true' || m['X-GNOME-Autostart-enabled'] == 'false';
    if (m['Name'] == null) {
      // only a small "off" file of our own: the rest stands in the file for everybody
      for (final d in _all) {
        final f = File('$d/${e.key}');
        if (f.existsSync()) m = {..._read(f), ...m};
      }
    }
    if ((m['OnlyShowIn'] ?? '').isNotEmpty && !lists(m['OnlyShowIn'])) continue; // for another desktop
    if (lists(m['NotShowIn'])) continue;
    if (e.value.$2 == 'pc' && m['NoDisplay'] == 'true' && !off) continue; // a part of the desktop itself
    out.add(StartupApp(m['Name'] ?? e.key.replaceFirst('.desktop', ''), m['Exec'] ?? '', e.value.$2, !off, e.key));
  }
  return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Returns null when it worked, or what went wrong.
Future<String?> setStartup(StartupApp a, bool on) async {
  try {
    final f = File('${_mine.path}/${a.file}');
    _mine.createSync(recursive: true);
    if (!f.existsSync()) {
      final from = _all.map((d) => File('$d/${a.file}')).where((x) => x.existsSync()).firstOrNull;
      if (from == null) return 'The file of this app is gone.';
      f.writeAsStringSync(from.readAsStringSync());
    }
    final out = <String>[];
    var here = false, set = false;
    void put() {
      out.addAll(['Hidden=${!on}', 'X-GNOME-Autostart-enabled=$on']);
      set = true;
    }

    for (final l in f.readAsLinesSync()) {
      if (l.startsWith('[')) {
        if (here && !set) put();
        here = l.trim() == '[Desktop Entry]';
      }
      if (here && RegExp(r'^(Hidden|X-GNOME-Autostart-enabled)\s*=').hasMatch(l)) continue;
      out.add(l);
    }
    if (here && !set) put();
    if (!set) return 'The file of this app is not in order.';
    f.writeAsStringSync('${out.join('\n')}\n');
    return null;
  } catch (e) {
    return '$e';
  }
}
