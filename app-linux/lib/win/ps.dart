// Running other programs and reading their answers.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';

/// Every helper answers in plain English, whatever language the desktop has: the answers are read by a machine.
const english = {'LC_ALL': 'C.UTF-8', 'LANGUAGE': 'C'};

/// Runs a small shell script and returns what it prints. Things from outside go in as [args] ($1, $2…), never into
/// the script itself, so no character in them can be taken for a command.
Future<String> sh(String script, {List<String> args = const [], Duration timeout = const Duration(seconds: 45)}) => runText('/bin/sh', ['-c', script, 'satas', ...args], timeout: timeout);

/// Runs a program and returns its text. Empty when this PC does not have it.
Future<String> runText(String exe, List<String> args, {Duration timeout = const Duration(seconds: 30)}) async => (await run(exe, args, timeout: timeout)).$2;

/// (exit code, text, error text). Code 127: the program is not there. Code -1: it took too long and was stopped.
Future<(int, String, String)> run(String exe, List<String> args, {Duration timeout = const Duration(seconds: 30), Map<String, String>? env}) async {
  final Process p;
  try {
    p = await Process.start(exe, args, environment: {...english, ...?env});
  } catch (e) {
    return (127, '', '$e');
  }
  const dec = Utf8Decoder(allowMalformed: true);
  final out = p.stdout.transform(dec).join(), err = p.stderr.transform(dec).join();
  unawaited(p.stdin.close().catchError((_) {}));
  final code = await p.exitCode.timeout(timeout, onTimeout: () {
    p.kill(ProcessSignal.sigkill);
    return -1;
  });
  // a program that it left running may hold the pipe open: do not wait for that for ever
  const grace = Duration(seconds: 3);
  return (code, await out.timeout(grace, onTimeout: () => ''), await err.timeout(grace, onTimeout: () => ''));
}

/// The same, for a program that answers in JSON. Null when there is no answer.
Future<dynamic> runJson(String exe, List<String> args, {Duration timeout = const Duration(seconds: 30)}) async {
  try {
    final s = (await runText(exe, args, timeout: timeout)).trim();
    return s.isEmpty ? null : jsonDecode(s);
  } catch (_) {
    return null;
  }
}

/// Starts a program that keeps running after Satas is closed.
Future<bool> startApart(String exe, [List<String> args = const []]) async {
  try {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
    return true;
  } catch (_) {
    return false;
  }
}

List<Map<String, dynamic>> listOf(dynamic v) {
  if (v is List) return v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  if (v is Map) return [v.cast<String, dynamic>()];
  return [];
}

num? numOf(dynamic v) => v is num ? v : num.tryParse('${v ?? ''}');

// ---------------------------------------------------------------- opening things

/// Opens a file, a folder or a web address with the program the user chose for it.
Future<bool> openThing(String what) async {
  for (final (exe, args) in [('xdg-open', <String>[]), ('gio', ['open'])]) {
    if (has(exe)) return startApart(which(exe)!, [...args, what]);
  }
  return false;
}

/// Opens the folder of a file with that file marked, where the file manager can do that.
Future<void> showInFolder(String path) async {
  if (has('gdbus')) {
    final (code, _, _) = await run('gdbus', [
      'call', '--session', '--dest', 'org.freedesktop.FileManager1', '--object-path', '/org/freedesktop/FileManager1', //
      '--method', 'org.freedesktop.FileManager1.ShowItems', "['${Uri.file(path)}']", '',
    ], timeout: const Duration(seconds: 6));
    if (code == 0) return;
  }
  await openThing(FileSystemEntity.isDirectorySync(path) ? path : File(path).parent.path);
}

/// Opens a page of the desktop's own settings. [page]: network, wifi, power, notifications, bluetooth, display, privacy, users.
Future<bool> openSettings(String page) async {
  final desk = '${Platform.environment['XDG_CURRENT_DESKTOP']}'.toLowerCase();
  const kde = {'network': 'kcm_networkmanagement', 'wifi': 'kcm_networkmanagement', 'power': 'kcm_powerdevilprofilesconfig', 'notifications': 'kcm_notifications', 'bluetooth': 'kcm_bluetooth', 'display': 'kcm_kscreen', 'users': 'kcm_users'};
  final tries = [
    if (desk.contains('kde')) ...[('systemsettings', [kde[page] ?? '']), ('systemsettings5', [kde[page] ?? ''])],
    if (desk.contains('cinnamon')) ('cinnamon-settings', [page]),
    if (desk.contains('gnome') || desk.contains('unity') || desk.contains('budgie') || desk.contains('pantheon')) ('gnome-control-center', [page]),
    if (desk.contains('xfce') && (page == 'network' || page == 'wifi')) ('nm-connection-editor', <String>[]),
    if (desk.contains('xfce')) ('xfce4-settings-manager', <String>[]),
    if (desk.contains('mate')) ('mate-control-center', <String>[]),
    if (desk.contains('lxqt')) ('lxqt-config', <String>[]),
    if (page == 'network' || page == 'wifi') ('nm-connection-editor', <String>[]),
    ('gnome-control-center', [page]),
    ('systemsettings', [kde[page] ?? '']),
  ];
  for (final (exe, args) in tries) {
    if (has(exe)) return startApart(which(exe)!, [for (final a in args) if (a.isNotEmpty) a]);
  }
  return false;
}

/// Moves a file or folder to the trash. Returns null when it is really gone from its place.
Future<String?> toRecycleBin(String path) async {
  if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.notFound) return 'The file is not there';
  String? e = 'This PC has no trash program (gio)';
  for (final (exe, args) in [('gio', ['trash', '--']), ('kioclient', ['move']), ('trash-put', ['--'])]) {
    if (!has(exe)) continue;
    final (code, _, err) = await run(exe, [...args, path, if (exe == 'kioclient') 'trash:/'], timeout: const Duration(minutes: 2));
    if (code == 0) {
      e = null;
      break;
    }
    e = err.trim().split('\n').last;
  }
  if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound) return e ?? 'The file is still there';
  return null;
}

// ---------------------------------------------------------------- D-Bus: how Linux programs talk to each other

/// Asks a system or desktop service something. Null when it is not there or says no.
Future<dynamic> dbus(String dest, String path, String method, {List<String> args = const [], bool session = false, Duration timeout = const Duration(seconds: 10)}) async {
  final exe = which('gdbus');
  if (exe == null) return null;
  final (code, out, _) = await run(exe, ['call', session ? '--session' : '--system', '--dest', dest, '--object-path', path, '--method', method, ...args], timeout: timeout);
  if (code != 0) return null;
  final v = GVariant.parse(out.trim());
  return v is List && v.length == 1 ? v.first : v;
}

Future<Map<String, dynamic>> dbusProps(String dest, String path, String iface, {bool session = false}) async {
  final v = await dbus(dest, path, 'org.freedesktop.DBus.Properties.GetAll', args: [iface], session: session);
  return v is Map ? v.cast<String, dynamic>() : {};
}

/// Reads GLib's text form of a value: ({'Name': <'sda'>, 'Size': <uint64 512>},)
class GVariant {
  final String s;
  int i = 0;
  GVariant._(this.s);

  static dynamic parse(String text) {
    try {
      return GVariant._(text)._value();
    } catch (_) {
      return null;
    }
  }

  void _space() {
    while (i < s.length && ' \n\t\r'.contains(s[i])) {
      i++;
    }
  }

  List<dynamic> _many(String end) {
    final out = <dynamic>[];
    i++;
    while (true) {
      _space();
      if (s[i] == end) {
        i++;
        return out;
      }
      if (s[i] == ',') {
        i++;
        continue;
      }
      out.add(_value());
    }
  }

  String _text() {
    final q = s[i++], b = StringBuffer();
    while (s[i] != q) {
      if (s[i] == r'\') {
        i++;
        final c = s[i];
        if (c == 'u' || c == 'U') {
          final n = c == 'u' ? 4 : 8;
          b.writeCharCode(int.parse(s.substring(i + 1, i + 1 + n), radix: 16));
          i += n;
        } else {
          b.write(const {'n': '\n', 't': '\t', 'r': '\r', 'a': '', 'b': '', 'f': '', 'v': ''}[c] ?? c);
        }
        i++;
        continue;
      }
      b.write(s[i++]);
    }
    i++;
    return '$b';
  }

  static final _word = RegExp(r'[A-Za-z0-9_.+\-]+');
  static const _types = {'byte', 'int16', 'uint16', 'int32', 'uint32', 'handle', 'int64', 'uint64', 'double', 'string', 'objectpath', 'signature', 'boolean'};

  dynamic _value() {
    _space();
    switch (s[i]) {
      case '(':
        return _many(')');
      case '[':
        return _many(']');
      case '<':
        i++;
        final v = _value();
        _space();
        i++; // >
        return v;
      case '@': // the type of an empty list, written out
        while (s[i] != ' ') {
          i++;
        }
        return _value();
      case '{':
        final m = <String, dynamic>{};
        i++;
        while (true) {
          _space();
          if (s[i] == '}') {
            i++;
            return m;
          }
          if (s[i] == ',') {
            i++;
            continue;
          }
          final k = _value();
          _space();
          i++; // :
          m['$k'] = _value();
        }
      case "'" || '"':
        return _text();
    }
    if (s[i] == 'b' && i + 1 < s.length && (s[i + 1] == "'" || s[i + 1] == '"')) {
      i++;
      return _text();
    }
    final w = _word.matchAsPrefix(s, i)![0]!;
    i += w.length;
    if (_types.contains(w)) return _value();
    if (w == 'true') return true;
    if (w == 'false') return false;
    if (w == 'nothing') return null;
    return w.startsWith('0x') ? int.parse(w.substring(2), radix: 16) : num.parse(w);
  }
}

/// Runs a command in a window of the terminal program this desktop has. Null when a window was opened.
Future<String?> inTerminal(List<String> cmd) async {
  const known = [
    ('xdg-terminal-exec', <String>[]), ('gnome-terminal', ['--']), ('ptyxis', ['--']), ('kgx', ['--']), ('konsole', ['-e']), ('xfce4-terminal', ['-x']), ('mate-terminal', ['-x']), ('lxterminal', ['-e']), ('qterminal', ['-e']), //
    ('tilix', ['-e']), ('kitty', <String>[]), ('alacritty', ['-e']), ('foot', <String>[]), ('wezterm', ['start', '--']), ('ghostty', ['-e']), ('terminator', ['-x']), ('x-terminal-emulator', ['-e']), ('xterm', ['-e']),
  ];
  for (final (exe, args) in known) {
    if (has(exe) && await startApart(which(exe)!, [...args, ...cmd])) return null;
  }
  return 'No terminal program was found on this PC.';
}
