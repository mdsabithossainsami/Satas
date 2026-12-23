// Where things are on this Mac, and which programs it has. Pure Dart: the window and the recorder both use it.
import 'dart:io';

final _env = Platform.environment;
final String home = _env['HOME'] ?? '/var/root';
final String library = '$home/Library';

final String configHome = '$library/Application Support';
final String dataHome = configHome;
final String cacheHome = '$library/Caches';

/// Where Satas keeps its files. Only this account can open the folder.
final dataDir = () {
  final own = _env['SATAS_DATA'] ?? '';
  final d = Directory(own.startsWith('/') ? own : '$dataHome/Satas');
  if (!d.existsSync()) {
    d.createSync(recursive: true);
    try {
      Process.runSync('/bin/chmod', ['700', d.path]);
    } catch (_) {}
  }
  return d;
}();

final String downloadsDir = '$home/Downloads';
final String documentsDir = '$home/Documents';
final String desktopDir = '$home/Desktop';
final String picturesDir = '$home/Pictures';

/// The program inside Satas.app.
String get satasFile => Platform.resolvedExecutable;

/// Satas.app itself, or null when it runs in another way (a test).
String? get satasApp {
  final at = satasFile.indexOf('.app/Contents/');
  return at < 0 ? null : satasFile.substring(0, at + 4);
}

final _which = <String, String?>{};

/// The full path of a program, or null when this Mac does not have it. An app that is opened from the Dock is not told
/// where Homebrew keeps its programs, so those folders are looked in as well.
String? which(String name) {
  if (_which.containsKey(name) && _which[name] != null) return _which[name];
  final dirs = {...(_env['PATH'] ?? '').split(':').where((d) => d.isNotEmpty), '/opt/homebrew/bin', '/opt/homebrew/sbin', '/usr/local/bin', '/usr/local/sbin', '/opt/local/bin', '/usr/bin', '/bin', '/usr/sbin', '/sbin', '$home/.local/bin'};
  for (final d in dirs) {
    final f = File('$d/$name');
    final s = f.statSync();
    if (s.type == FileSystemEntityType.file && s.mode & 0x49 != 0) return _which[name] = f.path;
  }
  return _which[name] = null;
}

/// python3, git and a few more are only a door to Apple's developer tools: starting one without them opens a question.
bool has(String name) => which(name) != null && !(_doors.contains(name) && which(name) == '/usr/bin/$name' && !_tools);
const _doors = {'python3', 'git', 'pip3'};
final bool _tools = Directory('/Library/Developer/CommandLineTools/usr/bin').existsSync() || Directory('/Applications/Xcode.app').existsSync();

/// The text of a small file, or '' when it is not there.
String readText(String path) {
  try {
    return File(path).readAsStringSync().trim();
  } catch (_) {
    return '';
  }
}

int? readInt(String path) => int.tryParse(readText(path));

/// The last part of a path.
String baseName(String p) => p.split('/').lastWhere((s) => s.isNotEmpty, orElse: () => p);

/// The numbers the recorder keeps, day by day.
final Directory usageDir = Directory('${dataDir.path}/usage');

/// Look again for a program that was just installed.
void forgetWhich(String name) => _which.remove(name);
