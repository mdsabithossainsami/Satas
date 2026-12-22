// Where things are on this PC, and which programs it has. Pure Dart: the window and the recorder both use it.
import 'dart:io';

final _env = Platform.environment;
final String home = _env['HOME'] ?? '/root';

String _xdg(String key, String usual) {
  final v = _env[key];
  return v != null && v.startsWith('/') ? v : '$home/$usual';
}

final String configHome = _xdg('XDG_CONFIG_HOME', '.config');
final String dataHome = _xdg('XDG_DATA_HOME', '.local/share');
final String cacheHome = _xdg('XDG_CACHE_HOME', '.cache');

/// Where Satas keeps its files. Only this account can open the folder.
final dataDir = () {
  final d = Directory('$dataHome/satas');
  if (!d.existsSync()) {
    d.createSync(recursive: true);
    try {
      Process.runSync('chmod', ['700', d.path]);
    } catch (_) {}
  }
  return d;
}();

/// The user's own folders. Their names depend on the language, so they are read from the file every desktop keeps.
String _userDir(String key, String usual) {
  try {
    final m = RegExp('^XDG_${key}_DIR="(.*)"', multiLine: true).firstMatch(File('$configHome/user-dirs.dirs').readAsStringSync());
    final p = m?[1]?.replaceFirst(r'$HOME', home);
    // "the home folder itself" is how a desktop says that it has no such folder
    if (p != null && p.startsWith('/') && p.replaceAll(RegExp(r'/+$'), '') != home) return p.replaceAll(RegExp(r'/+$'), '');
  } catch (_) {}
  return '$home/$usual';
}

final String downloadsDir = _userDir('DOWNLOAD', 'Downloads');
final String documentsDir = _userDir('DOCUMENTS', 'Documents');
final String desktopDir = _userDir('DESKTOP', 'Desktop');
final String picturesDir = _userDir('PICTURES', 'Pictures');

/// The file that starts Satas: the AppImage when there is one, else the program itself. (AppRun tells which.)
String get satasFile {
  final a = _env['SATAS_EXE'];
  return a != null && a.isNotEmpty && File(a).existsSync() ? a : Platform.resolvedExecutable;
}

final _which = <String, String?>{};

/// The full path of a program, or null when this PC does not have it.
String? which(String name) {
  if (_which.containsKey(name) && _which[name] != null) return _which[name];
  final dirs = {...(_env['PATH'] ?? '').split(':').where((d) => d.isNotEmpty), '/usr/local/bin', '/usr/bin', '/bin', '/usr/sbin', '/sbin', '$home/.local/bin'};
  for (final d in dirs) {
    final f = File('$d/$name');
    final s = f.statSync();
    if (s.type == FileSystemEntityType.file && s.mode & 0x49 != 0) return _which[name] = f.path;
  }
  return _which[name] = null;
}

bool has(String name) => which(name) != null;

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
