// Running other programs and reading their answers.
import 'dart:async';
import 'dart:convert';
import 'dart:io';


/// Every helper answers in plain English, whatever language the Mac has: the answers are read by a machine.
const english = {'LC_ALL': 'en_US.UTF-8', 'LANG': 'en_US.UTF-8'};

/// Runs a small shell script and returns what it prints. Things from outside go in as [args] ($1, $2…), never into
/// the script itself, so no character in them can be taken for a command.
Future<String> sh(String script, {List<String> args = const [], Duration timeout = const Duration(seconds: 45)}) => runText('/bin/sh', ['-c', script, 'satas', ...args], timeout: timeout);

/// Is this program still there? ("kill -0" only asks, it stops nothing.)
bool stillRuns(int pid) => Process.runSync('/bin/kill', ['-0', '$pid']).exitCode == 0;

/// Runs a program and returns its text. Empty when this Mac does not have it.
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

/// A property list (the way macOS programs answer) as JSON. Null when there is no answer.
Future<dynamic> runPlist(String exe, List<String> args, {Duration timeout = const Duration(seconds: 30)}) async {
  final (_, text, _) = await run(exe, args, timeout: timeout);
  return plistJson(text);
}

/// Turns a property list into plain maps and lists. Written by hand because plutil refuses lists that hold dates or data.
dynamic plistJson(String xml) {
  final at = xml.indexOf('<plist');
  if (at < 0) return null;
  try {
    return _Plist(xml, xml.indexOf('>', at) + 1).value();
  } catch (_) {
    return null;
  }
}

class _Plist {
  final String s;
  int i;
  _Plist(this.s, this.i);

  static String _plain(String t) => t.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');

  /// The next tag: (name, is it closed at once).
  (String, bool) _tag() {
    final a = s.indexOf('<', i), b = s.indexOf('>', a);
    if (a < 0 || b < 0) throw const FormatException('cut off');
    i = b + 1;
    final t = s.substring(a + 1, b);
    if (t.startsWith('!--')) return _tag();
    return (t.replaceAll('/', '').split(' ').first.trim() == t.trim() ? t.trim() : (t.startsWith('/') ? '/${t.substring(1).trim()}' : t.replaceAll('/', '').split(' ').first), t.endsWith('/'));
  }

  String _until(String name) {
    final e = s.indexOf('</$name>', i), t = s.substring(i, e);
    i = e + name.length + 3;
    return _plain(t);
  }

  dynamic value([(String, bool)? known]) {
    final (name, closed) = known ?? _tag();
    switch (name) {
      case 'dict':
        final m = <String, dynamic>{};
        if (closed) return m;
        while (true) {
          final (k, _) = _tag();
          if (k == '/dict') return m;
          m[_until('key')] = value();
        }
      case 'array':
        final l = <dynamic>[];
        if (closed) return l;
        while (true) {
          final t = _tag();
          if (t.$1 == '/array') return l;
          l.add(value(t));
        }
      case 'true':
        return true;
      case 'false':
        return false;
    }
    if (closed) return '';
    final t = _until(name);
    return name == 'integer' ? (int.tryParse(t.trim()) ?? BigInt.tryParse(t.trim())?.toSigned(64).toInt() ?? 0) : (name == 'real' ? double.tryParse(t.trim()) ?? 0 : t);
  }
}

// ---------------------------------------------------------------- opening things

/// Opens a file, a folder or a web address with the program the user chose for it.
Future<bool> openThing(String what) async => (await run('/usr/bin/open', [what], timeout: const Duration(seconds: 15))).$1 == 0;

/// Opens the folder of a file with that file marked.
Future<void> showInFolder(String path) async {
  if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
    await openThing(File(path).parent.path);
  } else {
    await run('/usr/bin/open', ['-R', path], timeout: const Duration(seconds: 15));
  }
}

/// Opens a page of System Settings. [page]: network, wifi, power, notifications, bluetooth, display, privacy, users…
Future<bool> openSettings(String page) => openThing('x-apple.systempreferences:${switch (page) {
      'wifi' => 'com.apple.wifi-settings-extension',
      'network' => 'com.apple.Network-Settings.extension',
      'vpn' => 'com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension',
      'power' => 'com.apple.Battery-Settings.extension',
      'notifications' => 'com.apple.Notifications-Settings.extension',
      'bluetooth' => 'com.apple.BluetoothSettings',
      'display' => 'com.apple.Displays-Settings.extension',
      'users' => 'com.apple.Users-Groups-Settings.extension',
      'login' => 'com.apple.LoginItems-Settings.extension',
      'lock' => 'com.apple.Lock-Screen-Settings.extension',
      'update' => 'com.apple.Software-Update-Settings.extension',
      'sharing' => 'com.apple.Sharing-Settings.extension',
      'firewall' => 'com.apple.Network-Settings.extension?Firewall',
      'filevault' => 'com.apple.settings.PrivacySecurity.extension?FileVault',
      'camera' => 'com.apple.settings.PrivacySecurity.extension?Privacy_Camera',
      'microphone' => 'com.apple.settings.PrivacySecurity.extension?Privacy_Microphone',
      'files' => 'com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles',
      'storage' => 'com.apple.settings.Storage',
      _ => 'com.apple.settings.PrivacySecurity.extension',
    }}');

/// Puts text safely between quotes for AppleScript.
String appleText(String s) => '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';

/// Moves a file or folder to the Trash. Returns null when it is really gone from its place.
Future<String?> toRecycleBin(String path) async {
  if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.notFound) return 'The file is not there';
  // the "trash" program of newer Macs asks nothing; older ones go through a small script that knows the Trash as well
  final r = File('/usr/bin/trash').existsSync()
      ? await run('/usr/bin/trash', [path], timeout: const Duration(minutes: 2))
      : await run('/usr/bin/osascript', ['-l', 'JavaScript', '-e', _trashScript, path], timeout: const Duration(minutes: 2));
  if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.notFound) return null;
  final e = r.$3.trim().split('\n').last;
  return e.isEmpty ? 'The file is still there' : e;
}

const _trashScript = r'''
ObjC.import("Foundation");
function run(a) {
  const e = $(), ok = $.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError($.NSURL.fileURLWithPath(a[0]), null, e);
  if (!ok) throw new Error(e.js ? ObjC.unwrap(e.localizedDescription) : "The file is still there");
}''';

/// Runs a command in a Terminal window. Null when a window was opened.
Future<String?> inTerminal(List<String> cmd) async {
  // Terminal opens ".command" files by itself, without asking for any permission
  final dir = Directory.systemTemp.createTempSync('satas_run'), f = File('${dir.path}/Satas.command');
  f.writeAsStringSync("#!/bin/sh\nrm -rf '${dir.path}'\n${cmd.map((w) => "'${w.replaceAll("'", r"'\''")}'").join(' ')}\n", flush: true);
  await run('/bin/chmod', ['700', f.path]);
  return await openThing(f.path) ? null : 'The Terminal did not open.';
}

/// Runs a small script of the system (JavaScript for Automation); text goes in as arguments, never into the script.
Future<String> jxa(String script, [List<String> args = const []]) async => (await runText('/usr/bin/osascript', ['-l', 'JavaScript', '-e', script, ...args], timeout: const Duration(seconds: 12))).trim();
