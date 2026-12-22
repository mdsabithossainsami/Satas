// Small hand-written bindings to the C library, and the numbers Linux keeps in /proc and /sys.
// Everything here runs on this PC only; nothing is sent anywhere.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import '../core/paths.dart';

final _c = DynamicLibrary.process();
final _open = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Int32,)>), int Function(Pointer<Utf8>, int, int)>('open');
final _read = _c.lookupFunction<IntPtr Function(Int32, Pointer<Uint8>, IntPtr), int Function(int, Pointer<Uint8>, int)>('read');
final _close = _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _statvfs = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Uint8>), int Function(Pointer<Utf8>, Pointer<Uint8>)>('statvfs');
final _getuid = _c.lookupFunction<Uint32 Function(), int Function()>('getuid');
final _sysconf = _c.lookupFunction<Long Function(Int32), int Function(int)>('sysconf');

final int myUid = _getuid();

final _access = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('access');
final _getxattr = _c.lookupFunction<IntPtr Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, IntPtr), int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int)>('getxattr');

/// May this account start the program?
bool canRun(String path) => using((a) => _access(path.toNativeUtf8(allocator: a), 1) == 0);

/// Was the program given rights of the administrator ("capabilities")?
bool hasFileRights(String path) => using((a) => _getxattr(path.toNativeUtf8(allocator: a), 'security.capability'.toNativeUtf8(allocator: a), nullptr, 0) > 0);

/// Clock ticks in a second (100 on every PC) and the size of a page of memory.
final int clockTicks = max(1, _sysconf(2));
final int pageSize = max(4096, _sysconf(30));

const _bufSize = 1 << 16;
final Pointer<Uint8> _buf = malloc<Uint8>(_bufSize);
final Pointer<Uint8> _path = malloc<Uint8>(4200);

/// Reads a small file of /proc or /sys. Much quicker than File, which matters with hundreds of programs every second.
String? readProc(String path) {
  final b = utf8.encode(path);
  if (b.length > 4000) return null;
  final p = _path.asTypedList(b.length + 1);
  p.setAll(0, b);
  p[b.length] = 0;
  final fd = _open(_path.cast(), 0x80000, 0); // read only, close on exec
  if (fd < 0) return null;
  try {
    var n = _read(fd, _buf, _bufSize);
    if (n < 0) return null;
    if (n < _bufSize && n > 0 && _buf[n - 1] != 10) return utf8.decode(_buf.asTypedList(n), allowMalformed: true);
    final out = BytesBuilder()..add(_buf.asTypedList(n));
    while (n > 0 && out.length < 4 << 20) {
      n = _read(fd, _buf, _bufSize);
      if (n > 0) out.add(_buf.asTypedList(n));
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  } finally {
    _close(fd);
  }
}

int? procInt(String path) {
  final s = readProc(path);
  return s == null ? null : int.tryParse(s.trim());
}

/// "Name:   123 kB" lines of a /proc file, in bytes when they are in kB.
Map<String, int> procTable(String path) {
  final out = <String, int>{};
  for (final l in (readProc(path) ?? '').split('\n')) {
    final at = l.indexOf(':');
    if (at < 0) continue;
    final v = l.substring(at + 1).trim().split(RegExp(r'\s+'));
    final n = int.tryParse(v.first);
    if (n != null) out[l.substring(0, at)] = v.length > 1 && v[1] == 'kB' ? n * 1024 : n;
  }
  return out;
}

// ---------------------------------------------------------------- the lock on the settings file

Uint8List _key() {
  final f = File('${dataDir.path}/key');
  try {
    final k = f.readAsBytesSync();
    if (k.length == 32) return k;
  } catch (_) {}
  final rnd = Random.secure(), k = Uint8List.fromList(List.generate(32, (_) => rnd.nextInt(256)));
  // made closed from the start, then given its name; another copy of Satas may be doing the same this moment
  final t = File('${f.path}.$pid')..writeAsBytesSync(const []);
  Process.runSync('chmod', ['600', t.path]);
  t.writeAsBytesSync(k, flush: true);
  if (f.existsSync() && f.lengthSync() == 32) {
    t.deleteSync();
    return f.readAsBytesSync();
  }
  t.renameSync(f.path);
  return k;
}

Uint8List? _k;

/// Locks bytes with a key that lies beside them and that only this Linux account can read, so passwords never stand
/// open in a file. It does not protect against someone who can read the whole home folder (an administrator, or a disk
/// taken out of the PC): for that, encrypt the disk.
Uint8List? seal(Uint8List data, {bool open = false}) {
  final key = _k ??= _key();
  final mac = Hmac(sha256, sha256.convert([...key, 1]).bytes), stream = Hmac(sha256, sha256.convert([...key, 2]).bytes);
  Uint8List mix(List<int> nonce, List<int> x) {
    final out = Uint8List(x.length);
    for (var i = 0, n = 0; i < x.length; i += 32, n++) {
      final pad = stream.convert([...nonce, n & 255, (n >> 8) & 255, (n >> 16) & 255, (n >> 24) & 255]).bytes;
      for (var j = 0; j < 32 && i + j < x.length; j++) {
        out[i + j] = x[i + j] ^ pad[j];
      }
    }
    return out;
  }

  if (open) {
    if (data.length < 48) return null;
    final body = Uint8List.sublistView(data, 32), tag = mac.convert(body).bytes;
    var diff = 0;
    for (var i = 0; i < 32; i++) {
      diff |= tag[i] ^ data[i];
    }
    return diff != 0 ? null : mix(Uint8List.sublistView(body, 0, 16), Uint8List.sublistView(body, 16));
  }
  final rnd = Random.secure(), nonce = List.generate(16, (_) => rnd.nextInt(256));
  final body = Uint8List.fromList([...nonce, ...mix(nonce, data)]);
  return Uint8List.fromList([...mac.convert(body).bytes, ...body]);
}

// ---------------------------------------------------------------- processor, memory, battery

/// Idle, kernel and user CPU time since the start (100 ns units; kernel time includes idle, as on Windows).
(int, int, int)? systemTimes() {
  final l = (readProc('/proc/stat') ?? '').split('\n').first.split(RegExp(r'\s+'));
  if (l.length < 8) return null;
  int n(int i) => (i < l.length ? int.tryParse(l[i]) ?? 0 : 0) * (10000000 ~/ clockTicks);
  final idle = n(4) + n(5), user = n(1) + n(2), sys = n(3) + n(6) + n(7) + n(8);
  return (idle, sys + idle, user);
}

/// (memory in use %, total bytes, free bytes)
(int, int, int) memory() {
  final m = procTable('/proc/meminfo');
  final total = m['MemTotal'] ?? 0, free = m['MemAvailable'] ?? m['MemFree'] ?? 0;
  return (total == 0 ? 0 : ((total - free) * 100 / total).round(), total, free);
}

/// The folder of the laptop's own battery (not of a mouse or a headset), or null.
String? batteryDir() {
  try {
    for (final d in Directory('/sys/class/power_supply').listSync()..sort((a, b) => a.path.compareTo(b.path))) {
      if (readText('${d.path}/type') == 'Battery' && readText('${d.path}/scope') != 'Device' && readText('${d.path}/present') != '0') return d.path;
    }
  } catch (_) {}
  return null;
}

/// Is the charger in?
bool onCharger() {
  bool? on;
  try {
    for (final d in Directory('/sys/class/power_supply').listSync()) {
      final t = readText('${d.path}/type');
      if (t != 'Mains' && !t.startsWith('USB')) continue;
      if (readText('${d.path}/scope') == 'Device') continue;
      final v = readText('${d.path}/online');
      if (v.isNotEmpty) on = (on ?? false) || v != '0';
    }
  } catch (_) {}
  if (on != null) return on;
  final b = batteryDir();
  return b == null || readText('$b/status') != 'Discharging';
}

/// Milliseconds since the PC started.
int getTickCount64() => ((double.tryParse((readProc('/proc/uptime') ?? '0').split(' ').first) ?? 0) * 1000).round();

/// When the PC started, in seconds since 1970.
final int bootTime = () {
  for (final l in (readProc('/proc/stat') ?? '').split('\n')) {
    if (l.startsWith('btime ')) return int.tryParse(l.substring(6).trim()) ?? 0;
  }
  return DateTime.now().millisecondsSinceEpoch ~/ 1000 - getTickCount64() ~/ 1000;
}();

/// Free and total bytes at a place in the folder tree ("/", "/home").
(int, int)? freeSpace(String place) {
  final p = place.toNativeUtf8(), b = calloc<Uint8>(256);
  try {
    if (_statvfs(p, b) != 0) return null;
    final d = ByteData.sublistView(b.asTypedList(256));
    int n(int i) => d.getUint64(i * 8, Endian.host);
    final unit = n(1); // f_frsize; then blocks, free, free for normal users
    return (n(4) * unit, n(2) * unit);
  } finally {
    calloc.free(p);
    calloc.free(b);
  }
}
