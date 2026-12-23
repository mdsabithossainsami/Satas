// Which app is in front, which apps have windows, and how long nobody touched the Mac. Pure Dart; no permission is needed,
// because only the names of apps are asked for, never the titles or the contents of windows.
import 'dart:async';

import 'native.dart';
import 'ps.dart';

/// An open app: its number, bundle id ("com.apple.Safari"), name and place.
class Win {
  final int id, pid;
  final String cls, title, path;
  const Win(this.id, this.pid, this.cls, this.title, [this.path = '']);
}

class Windows {
  /// macOS tells every program which app is in front.
  static bool get canSeeFront => true;
  static String? get whyNot => null;

  /// Asks an app to quit politely. Set by the window of Satas, which can do that without any permission.
  static Future<bool> Function(int pid)? quit;

  static List<Win> _open = const [];
  static DateTime _at = DateTime(0);
  static Future<void>? _busy;

  static List<Win> parse(String text) {
    final out = <Win>[];
    for (final b in text.split(RegExp(r'^\s*\d+\) ', multiLine: true)).skip(1)) {
      if (!b.contains('type="Foreground"')) continue;
      final pid = int.tryParse(RegExp(r'pid = (\d+)').firstMatch(b)?[1] ?? '') ?? 0;
      out.add(Win(pid, pid, RegExp(r'bundleID="([^"]*)"').firstMatch(b)?[1] ?? '', RegExp(r'^"([^"]*)"').firstMatch(b)?[1] ?? '', RegExp(r'bundle path="([^"]*)"').firstMatch(b)?[1] ?? ''));
    }
    return out;
  }

  static Future<void> refresh() => _busy ??= runText('/usr/bin/lsappinfo', ['list'], timeout: const Duration(seconds: 6)).then((t) {
        final l = parse(t);
        if (l.isNotEmpty) _open = l;
      }).catchError((_) {}).whenComplete(() {
        _at = DateTime.now();
        _busy = null;
      });

  /// Every open app that shows in the Dock.
  static List<Win> all() {
    if (DateTime.now().difference(_at).inSeconds >= 3) unawaited(refresh());
    return _open;
  }

  /// The app in front, or null.
  static Future<Win?> front() async {
    final asn = (await runText('/usr/bin/lsappinfo', ['front'], timeout: const Duration(seconds: 4))).trim();
    if (!asn.startsWith('ASN')) return null;
    final t = await runText('/usr/bin/lsappinfo', ['info', '-only', 'name', '-only', 'pid', '-only', 'bundleid', asn], timeout: const Duration(seconds: 4));
    String of(String k) => RegExp('"$k"\\s*=\\s*"?([^"\\n]*)"?').firstMatch(t)?[1] ?? '';
    final name = of('LSDisplayName'), pid = int.tryParse(of('pid')) ?? 0;
    return name.isEmpty ? null : Win(pid, pid, of('CFBundleIdentifier'), name);
  }

  static bool close(Set<int> pids) {
    var any = false;
    for (final w in all()) {
      if (!pids.contains(w.pid) || quit == null) continue;
      any = true;
      unawaited(quit!(w.pid));
    }
    return any;
  }

  /// Milliseconds since the last key press, click or move.
  static Future<int> idleMs() async => (idleSeconds() * 1000).round();

  /// Is the screen locked?
  static Future<bool> locked() async {
    final t = await runText('/usr/sbin/ioreg', ['-n', 'Root', '-d', '1', '-w', '0'], timeout: const Duration(seconds: 4));
    return RegExp(r'"IOConsoleLocked"\s*=\s*Yes').hasMatch(t) || RegExp(r'"CGSSessionScreenIsLocked"\s*=\s*Yes').hasMatch(t);
  }
}

/// Open apps by process number.
Map<int, List<int>> appWindows() => {for (final w in Windows.all()) if (w.pid > 0) w.pid: [w.id]};

Future<int> foregroundPid() async => (await Windows.front())?.pid ?? 0;
