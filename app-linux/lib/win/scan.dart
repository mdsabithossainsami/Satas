// What fills a drive: walks every folder in a background isolate and sorts the files by kind.
// Only names and sizes are read, never what is inside the files, and nothing is changed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../core/paths.dart';

const kinds = <String, List<String>>{
  'Videos': ['mp4', 'mkv', 'webm', 'avi', 'mov', 'wmv', 'flv', 'm4v', 'mpg', 'mpeg', '3gp', 'vob', 'm2ts', 'ogv'],
  'Photos': ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp', 'raw', 'svg', 'psd', 'tif', 'tiff', 'cr2', 'nef', 'arw', 'dng', 'ico', 'avif'],
  'Audio': ['mp3', 'm4a', 'flac', 'wav', 'opus', 'ogg', 'aac', 'wma', 'mid', 'amr', 'aiff'],
  'Documents': ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'md', 'csv', 'epub', 'rtf', 'odt', 'ods', 'odp'],
  'Archives': ['zip', 'rar', '7z', 'tar', 'gz', 'xz', 'bz2', 'zst', 'cab'],
  'Installers & exe': ['exe', 'msi', 'appx', 'msix', 'msixbundle', 'appxbundle'],
  'Android apps': ['apk', 'xapk', 'apkm', 'apks', 'aab', 'obb'],
  'Linux files': ['deb', 'rpm', 'appimage', 'flatpak', 'snap', 'run', 'ko', 'so', 'squashfs', 'ext4'],
  'Disk images': ['iso', 'img', 'vhd', 'vhdx', 'vmdk', 'vdi', 'wim', 'esd', 'qcow2', 'dmg'],
  'Code': ['dart', 'js', 'ts', 'tsx', 'jsx', 'py', 'java', 'kt', 'c', 'cpp', 'h', 'hpp', 'cs', 'json', 'html', 'css', 'xml', 'yaml', 'yml', 'go', 'rs', 'php', 'sql', 'sh', 'ps1', 'ipynb'],
};
const kindSystem = 'Linux & its programs', kindApps = 'Apps & games', kindAppData = 'App data', kindBin = 'Trash', kindOther = 'Other files';

final _byExt = {for (final k in kinds.entries) for (final e in k.value) e: k.key};

/// What kind of file this is, by its name.
String kindOf(String name) {
  final n = name.split(RegExp(r'[\\/]')).last, i = n.lastIndexOf('.');
  return i < 0 ? kindOther : _byExt[n.substring(i + 1).toLowerCase()] ?? kindOther;
}

class DriveScan {
  final String drive;
  final Map<String, int> bytes, files; // kind -> bytes, number of files
  final Map<String, int> folders; // top folders of your own -> bytes
  final Map<String, List<(String, int)>> biggest; // kind -> biggest files
  final int at; // milliseconds, 0 = still running
  final int denied; // folders Linux keeps closed
  const DriveScan(this.drive, this.bytes, this.files, this.folders, this.biggest, this.at, this.denied);

  int get total => bytes.values.fold(0, (a, b) => a + b);
  int get count => files.values.fold(0, (a, b) => a + b);
  List<MapEntry<String, int>> get sorted => bytes.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));

  Map<String, dynamic> toJson() => {
        'drive': drive, 'bytes': bytes, 'files': files, 'folders': folders, 'at': at, 'denied': denied, //
        'biggest': {for (final e in biggest.entries) e.key: [for (final f in e.value) [f.$1, f.$2]]},
      };
  static DriveScan? from(Object? j) {
    if (j is! Map) return null;
    Map<String, int> m(Object? x) => {for (final e in ((x as Map?) ?? {}).entries) '${e.key}': (e.value as num).toInt()};
    try {
      return DriveScan('${j['drive']}', m(j['bytes']), m(j['files']), m(j['folders']),
          {for (final e in ((j['biggest'] as Map?) ?? {}).entries) '${e.key}': [for (final f in e.value as List) ('${(f as List)[0]}', (f[1] as num).toInt())]}, (j['at'] as num).toInt(), (j['denied'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return null;
    }
  }
}

/// Follows a scan of a place ("/", "/home"): a picture a few times a second, then the finished one.
Stream<DriveScan> scanDrive(String place) {
  final port = ReceivePort();
  Isolate? iso;
  int? find;
  late final StreamController<DriveScan> out;
  out = StreamController<DriveScan>(
    onListen: () async {
      iso = await Isolate.spawn(_walk, (place, _roots(place), port.sendPort), onError: port.sendPort, onExit: port.sendPort);
      if (out.isClosed) iso!.kill(priority: Isolate.immediate);
    },
    onCancel: () {
      if (find != null) Process.killPid(find!);
      iso?.kill(priority: Isolate.immediate);
      port.close();
    },
  );
  port.listen((m) {
    if (m is int) {
      find = m;
      if (out.isClosed) Process.killPid(m);
    } else if (m is DriveScan) {
      if (!out.isClosed) out.add(m);
    } else {
      find = null;
      if (m is List && !out.isClosed) out.addError('${m.first}');
      port.close();
      if (!out.isClosed) out.close();
    }
  });
  return out.stream;
}

/// One disk can show in several places (btrfs has "/" and "/home" as two parts of the same one).
List<String> _roots(String place) {
  final l = [for (final x in readText('/proc/self/mounts').split('\n')) x.split(' ')].where((f) => f.length > 2 && f[0].startsWith('/dev/')).toList();
  String real(String s) => s.replaceAllMapped(RegExp(r'\\(\d{3})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 8)));
  final dev = l.where((f) => real(f[1]) == place).firstOrNull?[0];
  return {place, for (final f in l) if (f[0] == dev && !RegExp(r'^/(snap|proc|sys|run/credentials|var/lib/(docker|containers)|\.snapshots)(/|$)').hasMatch(real(f[1]))) real(f[1])}.toList();
}

/// What a folder is for, and the folder of your own it belongs to.
(String?, String?) placeKind(String root, String dir) {
  final p = dir.split('/'); // "/home/me/Videos" -> ["", home, me, Videos]
  if (p.contains('Trash') && dir.contains('/.local/share/Trash') || p.any((x) => x.startsWith('.Trash-')) || dir.contains(r'/$RECYCLE.BIN')) return (kindBin, null);
  if (root != '/' && root != '/home' && !dir.startsWith('/home/')) {
    final rest = dir.length > root.length ? dir.substring(root.length + 1).split('/') : const <String>[];
    if (rest.isEmpty) return (null, null);
    final low = rest.first.toLowerCase();
    // a drive with Windows on it
    if (const {'windows', 'recovery', 'system volume information', 'boot', 'efi', 'lost+found'}.contains(low)) return (kindSystem, null);
    if (const {'program files', 'program files (x86)', 'xboxgames', 'steamlibrary'}.contains(low)) return (kindApps, null);
    if (low == 'programdata' || (low == 'users' && rest.length > 2 && rest[2].toLowerCase() == 'appdata')) return (kindAppData, null);
    return (null, low == 'users' && rest.length > 2 ? '$root/${rest.take(3).join('/')}' : '$root/${rest.first}');
  }
  if (dir.contains('/steamapps/') || dir.endsWith('/steamapps') || dir.contains('/.local/share/flatpak') || dir.startsWith('/var/lib/flatpak') || dir.startsWith('/var/lib/snapd') || dir.startsWith('/opt/') || dir.startsWith('/usr/local/') || dir.startsWith('/usr/games')) {
    return (kindApps, null);
  }
  final at = p.length > 1 && p[1] == 'var' && p.length > 2 && p[2] == 'home' ? 2 : 1; // some keep the homes in /var/home
  if (p.length > at && (p[at] == 'home' || (at == 1 && p[1] == 'root'))) {
    final me = p[at] == 'home' ? at + 2 : 2;
    if (p.length <= me) return (null, null);
    if (p[me].startsWith('.') || p[me] == 'snap') return (kindAppData, null);
    return (null, p.take(me + 1).join('/'));
  }
  if (p.length < 2 || p[1].isEmpty) return (null, null);
  if (const {'usr', 'boot', 'etc', 'bin', 'sbin', 'lib', 'lib64', 'lib32', 'libx32', 'lost+found', 'efi', 'nix', 'gnu', 'ostree', 'sysroot', 'dev', 'run'}.contains(p[1])) return (kindSystem, null);
  if (p[1] == 'var' || p[1] == 'tmp') return (kindAppData, null);
  return (null, '/${p[1]}');
}

Future<void> _walk((String, List<String>, SendPort) a) async {
  final (place, roots, port) = a;
  final bytes = <String, int>{}, files = <String, int>{}, folders = <String, int>{};
  final big = <String, List<(String, int)>>{}, least = <String, int>{};
  final seen = <int>{}; // one file can have several names, and one folder can show in two places
  var denied = 0;
  final watch = Stopwatch()..start();
  DriveScan snap(int at) => DriveScan(place, Map.of(bytes), Map.of(files), Map.of(folders), {for (final e in big.entries) e.key: ([...e.value]..sort((x, y) => y.$2.compareTo(x.$2)))}, at, denied);

  // "find" stays on this disk (-xdev). Sizes are the room a file really takes.
  final p = await Process.start('find', [...roots, '-xdev', '-type', 'f', '-printf', r'%D %i %b %p\0'], environment: {'LC_ALL': 'C'});
  port.send(p.pid);
  final errors = p.stderr.listen((b) => denied += b.where((c) => c == 10).length);
  var lastDir = '';
  (String?, String?) here = (null, null);

  void one(String l) {
    final s1 = l.indexOf(' '), s2 = l.indexOf(' ', s1 + 1), s3 = l.indexOf(' ', s2 + 1);
    if (s1 < 0 || s2 < 0 || s3 < 0) return;
    final dev = int.tryParse(l.substring(0, s1)) ?? 0, node = int.tryParse(l.substring(s1 + 1, s2)) ?? 0, size = (int.tryParse(l.substring(s2 + 1, s3)) ?? 0) * 512;
    if (!seen.add(dev << 42 ^ node)) return;
    final path = l.substring(s3 + 1), cut = path.lastIndexOf('/'), dir = cut <= 0 ? '/' : path.substring(0, cut), name = path.substring(cut + 1);
    if (dir != lastDir) {
      lastDir = dir;
      here = placeKind(place, dir);
    }
    var kind = here.$1;
    if (kind == null) {
      final dot = name.lastIndexOf('.');
      kind = _byExt[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()] ?? kindOther;
      if (dir == '/' || (dir == place && RegExp(r'^(swapfile|swap\.img|pagefile\.sys|hiberfil\.sys|swapfile\.sys)$').hasMatch(name))) kind = kindSystem;
    }
    bytes[kind] = (bytes[kind] ?? 0) + size;
    files[kind] = (files[kind] ?? 0) + 1;
    if (here.$2 case final own?) folders[own] = (folders[own] ?? 0) + size;
    if (size > (least[kind] ?? 0)) {
      final b = big[kind] ??= [];
      b.add((path, size));
      if (b.length > 60) {
        b.sort((x, y) => y.$2.compareTo(x.$2));
        b.length = 30;
        least[kind] = b.last.$2;
      }
    }
  }

  var rest = <int>[];
  await for (final chunk in p.stdout) {
    final b = rest.isEmpty ? chunk : [...rest, ...chunk];
    var from = 0;
    for (var i = b.indexOf(0); i >= 0; i = b.indexOf(0, from)) {
      one(utf8.decode(b.sublist(from, i), allowMalformed: true));
      from = i + 1;
    }
    rest = b.sublist(from);
    if (watch.elapsedMilliseconds > 350) {
      watch.reset();
      port.send(snap(0));
    }
  }
  await p.exitCode;
  await errors.cancel();
  port.send(snap(DateTime.now().millisecondsSinceEpoch));
}
