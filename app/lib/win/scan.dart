// What fills a drive: walks every folder in a background isolate and sorts the files by kind.
// Only names and sizes are read, never what is inside the files, and nothing is changed.
import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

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
const kindSystem = 'Windows system', kindApps = 'Apps & games', kindAppData = 'App data', kindBin = 'Recycle Bin', kindOther = 'Other files';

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
  final int denied; // folders Windows keeps closed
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

final class _Find extends Struct {
  @Uint32()
  external int attributes;
  @Array(6)
  external Array<Uint32> times;
  @Uint32()
  external int sizeHigh;
  @Uint32()
  external int sizeLow;
  @Uint32()
  external int tag;
  @Uint32()
  external int reserved;
  @Array(260)
  external Array<Uint16> name;
  @Array(14)
  external Array<Uint16> short;
}

/// Follows a scan of [drive] ("C:"): a picture a few times a second, then the finished one.
Stream<DriveScan> scanDrive(String drive) {
  final port = ReceivePort();
  Isolate? iso;
  late final StreamController<DriveScan> out;
  out = StreamController<DriveScan>(
    onListen: () async {
      iso = await Isolate.spawn(_walk, (drive, port.sendPort), onError: port.sendPort, onExit: port.sendPort);
      if (out.isClosed) iso!.kill(priority: Isolate.immediate);
    },
    onCancel: () {
      iso?.kill(priority: Isolate.immediate);
      port.close();
    },
  );
  port.listen((m) {
    if (m is DriveScan) {
      if (!out.isClosed) out.add(m);
    } else {
      if (m is List && !out.isClosed) out.addError('${m.first}');
      port.close();
      if (!out.isClosed) out.close();
    }
  });
  return out.stream;
}

void _walk((String, SendPort) a) {
  final (drive, port) = a;
  final k = DynamicLibrary.open('kernel32.dll');
  final first = k.lookupFunction<IntPtr Function(Pointer<Utf16>, Int32, Pointer<_Find>, Int32, Pointer, Uint32), int Function(Pointer<Utf16>, int, Pointer<_Find>, int, Pointer, int)>('FindFirstFileExW');
  final next = k.lookupFunction<Int32 Function(IntPtr, Pointer<_Find>), int Function(int, Pointer<_Find>)>('FindNextFileW');
  final close = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('FindClose');
  final f = calloc<_Find>();
  final namePtr = (f.cast<Uint8>() + 44).cast<Uint16>();

  final bytes = <String, int>{}, files = <String, int>{}, folders = <String, int>{};
  final big = <String, List<(String, int)>>{}, least = <String, int>{};
  var denied = 0;
  final watch = Stopwatch()..start();
  DriveScan snap(int at) => DriveScan(drive, Map.of(bytes), Map.of(files), Map.of(folders), {for (final e in big.entries) e.key: ([...e.value]..sort((x, y) => y.$2.compareTo(x.$2)))}, at, denied);

  // (folder, kind every file inside gets or null, your own folder it belongs to)
  final stack = <(String, String?, String?)>[(drive, null, null)];
  while (stack.isNotEmpty) {
    final (dir, forced, own) = stack.removeLast();
    final p = '\\\\?\\$dir\\*'.toNativeUtf16();
    final h = first(p, 1, f, 0, nullptr, 2); // basic info, large fetch
    calloc.free(p);
    if (h == -1) {
      denied++;
      continue;
    }
    do {
      var n = 0;
      while (n < 260 && namePtr[n] != 0) {
        n++;
      }
      final name = String.fromCharCodes(namePtr.asTypedList(n));
      if (name == '.' || name == '..') continue;
      final at = f.ref.attributes;
      if (at & 0x10 != 0) {
        // Folder. Links lead to places that are counted elsewhere, so they are not followed.
        if (at & 0x400 != 0 && !_cloud(f.ref.tag)) continue;
        final path = '$dir\\$name', low = name.toLowerCase(), depth = '\\'.allMatches(path).length;
        var kind = forced, mine = own;
        if (depth == 1) {
          if (const {'windows', 'recovery', 'system volume information', r'$windows.~bt', r'$windows.~ws', 'boot', 'efi', r'$sysreset', r'$winreagent'}.contains(low)) kind = kindSystem;
          if (low == r'$recycle.bin') kind = kindBin;
          if (const {'program files', 'program files (x86)', 'windowsapps', 'xboxgames'}.contains(low)) kind = kindApps;
          if (low == 'programdata') kind = kindAppData;
          if (kind == null && low != 'users') mine = path;
        } else if (depth == 3 && dir.toLowerCase().startsWith('$drive\\users'.toLowerCase())) {
          if (low == 'appdata') {
            kind = kindAppData;
          } else {
            mine = path;
          }
        }
        stack.add((path, kind, mine));
        continue;
      }
      if (at & 0x400000 != 0 || at & 0x1000 != 0) continue; // in the cloud only: takes no room here
      final size = f.ref.sizeHigh * 4294967296 + f.ref.sizeLow;
      var kind = forced;
      if (kind == null) {
        final dot = name.lastIndexOf('.');
        kind = _byExt[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()] ?? kindOther;
        if (dir == drive && const {'pagefile.sys', 'hiberfil.sys', 'swapfile.sys', 'dumpstack.log', 'dumpstack.log.tmp', 'bootmgr'}.contains(name.toLowerCase())) kind = kindSystem;
      }
      bytes[kind] = (bytes[kind] ?? 0) + size;
      files[kind] = (files[kind] ?? 0) + 1;
      if (own != null) folders[own] = (folders[own] ?? 0) + size;
      if (size > (least[kind] ?? 0)) {
        final l = big[kind] ??= [];
        l.add(('$dir\\$name', size));
        if (l.length > 60) {
          l.sort((x, y) => y.$2.compareTo(x.$2));
          l.length = 30;
          least[kind] = l.last.$2;
        }
      }
    } while (next(h, f) != 0);
    close(h);
    if (watch.elapsedMilliseconds > 350) {
      watch.reset();
      port.send(snap(0));
    }
  }
  calloc.free(f);
  port.send(snap(DateTime.now().millisecondsSinceEpoch));
}

/// OneDrive and other cloud folders are "links" too, but their files are really here.
bool _cloud(int tag) => tag & 0xFFFF0FFF == 0x9000001A || tag == 0x80000017 || tag == 0x8000001B;
