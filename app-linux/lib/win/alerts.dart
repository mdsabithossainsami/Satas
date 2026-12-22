import 'dart:io';

import '../core/paths.dart';
import 'ps.dart';
import 'recorder.dart';

/// A notification of the desktop. Title and text travel as separate words, never as part of a command.
Future<void> showToast(String title, String text) async {
  if (has('notify-send')) {
    final (code, _, _) = await run('notify-send', ['-a', 'Satas', '-i', 'app.satas.satas', '--', title, text], timeout: const Duration(seconds: 10));
    if (code == 0) return;
  }
  String q(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll('\n', r'\n')}'";
  await dbus('org.freedesktop.Notifications', '/org/freedesktop/Notifications', 'org.freedesktop.Notifications.Notify',
      args: ["'Satas'", 'uint32 0', "'app.satas.satas'", q(title), q(text), '@as []', '@a{sv} {}', 'int32 8000'], session: true);
}

/// A timer that adds a disk reading every 15 minutes, even when Satas is closed. It belongs to this account only.
class BackgroundTask {
  static const name = 'satas-disks';
  static Directory get _dir => Directory('$configHome/systemd/user');

  static Future<bool> isOn() async => File('${_dir.path}/$name.timer').existsSync() && (await runText('systemctl', ['--user', 'is-enabled', '$name.timer'])).trim() == 'enabled';

  /// Returns an error text, or null when it worked.
  static Future<String?> set(bool on) async {
    if (!has('systemctl') || !Directory('/run/systemd/system').existsSync()) return on ? 'This Linux has no systemd timers. The recorder (Activity) saves the disks every minute instead.' : null;
    final t = File('${_dir.path}/$name.timer'), s = File('${_dir.path}/$name.service');
    if (on) {
      _dir.createSync(recursive: true);
      final exe = installRecorder().replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('%', '%%').replaceAll(r'$', r'$$');
      final unit = '[Unit]\nDescription=Satas: one reading of the disks\n\n[Service]\nType=oneshot\nExecStart="$exe" --record\n';
      if (t.existsSync() && s.existsSync() && s.readAsStringSync() == unit && await isOn()) return null; // nothing new
      s.writeAsStringSync(unit);
      t.writeAsStringSync('[Unit]\nDescription=Satas: look at the disks every 15 minutes\n\n[Timer]\nOnBootSec=5min\nOnUnitActiveSec=15min\n\n[Install]\nWantedBy=timers.target\n');
      await run('systemctl', ['--user', 'daemon-reload']);
      final (code, _, err) = await run('systemctl', ['--user', 'enable', '--now', '$name.timer']);
      return code == 0 ? null : (err.trim().isEmpty ? 'Linux said no (code $code)' : err.trim());
    }
    await run('systemctl', ['--user', 'disable', '--now', '$name.timer']);
    for (final f in [t, s]) {
      if (f.existsSync()) f.deleteSync();
    }
    await run('systemctl', ['--user', 'daemon-reload']);
    return null;
  }
}
