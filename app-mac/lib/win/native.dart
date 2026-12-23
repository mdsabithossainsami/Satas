// Small hand-written bindings to the system library of macOS: processor, memory, programs, disks and network counters.
// Everything here runs on this Mac only; nothing is sent anywhere.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import '../core/paths.dart';

final _c = DynamicLibrary.process();
final _getuid = _c.lookupFunction<Uint32 Function(), int Function()>('getuid');
final _access = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('access');
final _sysctl = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Uint8>, Pointer<Size>, Pointer<Void>, Size), int Function(Pointer<Utf8>, Pointer<Uint8>, Pointer<Size>, Pointer<Void>, int)>('sysctlbyname');
final _sysctlMib = _c.lookupFunction<Int32 Function(Pointer<Int32>, Uint32, Pointer<Uint8>, Pointer<Size>, Pointer<Void>, Size), int Function(Pointer<Int32>, int, Pointer<Uint8>, Pointer<Size>, Pointer<Void>, int)>('sysctl');

final int myUid = _getuid();

/// May this account start the program?
bool canRun(String path) => using((a) => _access(path.toNativeUtf8(allocator: a), 1) == 0);

/// A number or a text the kernel tells under a name, like "hw.memsize".
Uint8List? sysctl(String name) => using((a) {
      final n = name.toNativeUtf8(allocator: a), len = a<Size>();
      if (_sysctl(n, nullptr, len, nullptr, 0) != 0 || len.value == 0) return null;
      final room = len.value + 64, b = a<Uint8>(room);
      len.value = room;
      return _sysctl(n, b, len, nullptr, 0) != 0 ? null : Uint8List.fromList(b.asTypedList(len.value));
    });

String sysctlText(String name) {
  final b = sysctl(name);
  if (b == null) return '';
  final end = b.indexOf(0);
  return utf8.decode(end < 0 ? b : b.sublist(0, end), allowMalformed: true).trim();
}

int sysctlInt(String name) {
  final b = sysctl(name);
  if (b == null) return 0;
  final d = ByteData.sublistView(b);
  return b.length >= 8 ? d.getInt64(0, Endian.host) : (b.length >= 4 ? d.getInt32(0, Endian.host) : 0);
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

/// Locks bytes with a key that lies beside them and that only this Mac account can read, so passwords never stand
/// open in a file. It does not protect against someone who can read the whole home folder (an administrator, or a disk
/// taken out of the Mac): for that, encrypt the disk.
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

// ---------------------------------------------------------------- processor and memory

final int _host = _c.lookupFunction<Uint32 Function(), int Function()>('mach_host_self')();
final int _self = _c.lookup<Uint32>('mach_task_self_').value;
final _cpuInfo = _c.lookupFunction<Int32 Function(Uint32, Int32, Pointer<Uint32>, Pointer<Pointer<Uint32>>, Pointer<Uint32>), int Function(int, int, Pointer<Uint32>, Pointer<Pointer<Uint32>>, Pointer<Uint32>)>('host_processor_info');
final _vmFree = _c.lookupFunction<Int32 Function(Uint32, Uint64, Uint64), int Function(int, int, int)>('vm_deallocate');
final _hostStats = _c.lookupFunction<Int32 Function(Uint32, Int32, Pointer<Uint8>, Pointer<Uint32>), int Function(int, int, Pointer<Uint8>, Pointer<Uint32>)>('host_statistics64');

/// Time each processor core spent since the start, in ticks: (user, system, idle, low priority).
List<(int, int, int, int)> coreTicks() => using((a) {
      final n = a<Uint32>(), info = a<Pointer<Uint32>>(), cnt = a<Uint32>();
      if (_cpuInfo(_host, 2, n, info, cnt) != 0) return const [];
      final l = info.value.asTypedList(cnt.value);
      final out = [for (var i = 0; i + 3 < l.length; i += 4) (l[i], l[i + 1], l[i + 2], l[i + 3])];
      _vmFree(_self, info.value.address, cnt.value * 4);
      return out;
    });

/// Idle, kernel and user CPU time since the start (100 ns units; kernel time includes idle, as on Windows).
(int, int, int)? systemTimes() {
  final c = coreTicks();
  if (c.isEmpty) return null;
  var user = 0, sys = 0, idle = 0;
  for (final x in c) {
    user += x.$1 + x.$4;
    sys += x.$2;
    idle += x.$3;
  }
  return (idle * 100000, (sys + idle) * 100000, user * 100000);
}

final int pageSize = max(4096, sysctlInt('hw.pagesize'));
final int memTotalBytes = sysctlInt('hw.memsize');

/// Memory of the whole Mac in bytes, counted the way Activity Monitor does.
typedef Vm = ({int app, int wired, int compressed, int squeezed, int cached, int free, int used, int pageouts, int faults});

Vm? readVm() => using((a) {
      final b = a<Uint8>(256), n = a<Uint32>()..value = 38;
      if (_hostStats(_host, 4, b, n) != 0) return null;
      final d = ByteData.sublistView(b.asTypedList(256));
      int p(int o) => d.getUint32(o, Endian.host) * pageSize;
      final free = p(0), purge = p(88), spec = p(92), wired = p(12), comp = p(128), ext = p(136), inn = p(140);
      final app = max(0, inn - purge);
      return (
        app: app, wired: wired, compressed: comp, squeezed: d.getUint64(144, Endian.host) * pageSize, cached: ext + purge, free: max(0, free - spec), used: min(memTotalBytes, app + wired + comp), //
        pageouts: d.getUint64(112, Endian.host) + d.getUint64(120, Endian.host), faults: d.getUint64(32, Endian.host),
      );
    });

/// (memory in use %, total bytes, free bytes)
(int, int, int) memory() {
  final v = readVm();
  if (v == null || memTotalBytes == 0) return (0, memTotalBytes, 0);
  return ((v.used * 100 / memTotalBytes).round(), memTotalBytes, memTotalBytes - v.used);
}

/// (size of the swap files, used part) in bytes.
(int, int) swapUse() {
  final b = sysctl('vm.swapusage');
  if (b == null || b.length < 24) return (0, 0);
  final d = ByteData.sublistView(b);
  return (d.getUint64(0, Endian.host), d.getUint64(16, Endian.host));
}

/// When the Mac started, in seconds since 1970.
final int bootTime = () {
  final b = sysctl('kern.boottime');
  return b == null ? DateTime.now().millisecondsSinceEpoch ~/ 1000 : ByteData.sublistView(b).getInt64(0, Endian.host);
}();

/// Milliseconds since the Mac started.
int getTickCount64() => DateTime.now().millisecondsSinceEpoch - bootTime * 1000;

// ---------------------------------------------------------------- programs

final _allPids = _c.lookupFunction<Int32 Function(Pointer<Int32>, Int32), int Function(Pointer<Int32>, int)>('proc_listallpids');
final _pidInfo = _c.lookupFunction<Int32 Function(Int32, Int32, Uint64, Pointer<Uint8>, Int32), int Function(int, int, int, Pointer<Uint8>, int)>('proc_pidinfo');
final _pidPath = _c.lookupFunction<Int32 Function(Int32, Pointer<Uint8>, Uint32), int Function(int, Pointer<Uint8>, int)>('proc_pidpath');
final _rusage = _c.lookupFunction<Int32 Function(Int32, Int32, Pointer<Uint8>), int Function(int, int, Pointer<Uint8>)>('proc_pid_rusage');
final Pointer<Uint8> _buf = malloc<Uint8>(65536);

/// How many nanoseconds one tick of the kernel's clock is.
final double _nano = using((a) {
  final t = a<Uint32>(2);
  _c.lookupFunction<Int32 Function(Pointer<Uint32>), int Function(Pointer<Uint32>)>('mach_timebase_info')(t);
  return t[1] == 0 ? 1.0 : t[0] / t[1];
});

List<int> allPids() {
  final n = _allPids(_buf.cast(), 65536);
  return n <= 0 ? const [] : (_buf.cast<Int32>().asTypedList(min(n, 16384)).where((p) => p > 0).toList()..sort());
}

String _name(ByteData d, int at, int len) {
  final b = Uint8List.sublistView(d, at, at + len), e = b.indexOf(0);
  return utf8.decode(e < 0 ? b : b.sublist(0, e), allowMalformed: true);
}

/// What the kernel tells about a program. Times in 100 ns, sizes in bytes. Only programs of this account tell their numbers.
typedef RawProc = ({int parent, String name, int files, int nice, int startMs, int cpu, int memory, int peak, int threads, int faults, int read, int written, int priority, int state});

RawProc? rawProc(int pid) {
  if (_pidInfo(pid, 2, 0, _buf, 232) < 232) return null;
  final d = ByteData.sublistView(Uint8List.fromList(_buf.asTypedList(232)));
  int u(int o) => d.getUint32(o, Endian.host);
  final name = _name(d, 64, 32), comm = _name(d, 48, 16);
  var mem = d.getUint64(136 + 8, Endian.host), top = mem, rd = 0, wr = 0;
  if (_rusage(pid, 4, _buf) == 0) {
    final r = ByteData.sublistView(_buf.asTypedList(296));
    mem = r.getUint64(72, Endian.host);
    rd = r.getUint64(144, Endian.host);
    wr = r.getUint64(152, Endian.host);
    top = r.getUint64(240, Endian.host);
  }
  return (
    parent: u(16), name: name.isEmpty ? comm : name, files: u(96), nice: d.getInt32(116, Endian.host), startMs: d.getUint64(120, Endian.host) * 1000 + d.getUint64(128, Endian.host) ~/ 1000, //
    cpu: ((d.getUint64(136 + 16, Endian.host) + d.getUint64(136 + 24, Endian.host)) * _nano / 100).round(), memory: mem, peak: max(mem, top), threads: u(136 + 84), faults: u(136 + 52), read: rd, written: wr,
    priority: u(136 + 92), state: u(4),
  );
}

/// The full path of a running program, or ''.
String pidPath(int pid) {
  final n = _pidPath(pid, _buf, 4096);
  return n <= 0 ? '' : utf8.decode(_buf.asTypedList(n), allowMalformed: true);
}

/// The threads of a program of this account: (time in 100 ns, priority, state).
List<(int, int, int)> rawThreads(int pid) {
  final n = _pidInfo(pid, 6, 0, _buf, 65536); // the list of threads
  if (n <= 0) return const [];
  final ids = [for (var i = 0; i < n ~/ 8; i++) _buf.cast<Uint64>()[i]], out = <(int, int, int)>[];
  for (final id in ids.take(600)) {
    if (_pidInfo(pid, 5, id, _buf, 112) < 112) continue; // user time, system time, use, policy, state, flags, sleep, current priority…
    final d = ByteData.sublistView(_buf.asTypedList(112));
    out.add((((d.getUint64(0, Endian.host) + d.getUint64(8, Endian.host)) / 100).round(), d.getInt32(36, Endian.host), d.getInt32(24, Endian.host)));
  }
  return out;
}

/// The words of the command that started a program of this account.
List<String> pidArgs(int pid) => using((a) {
      final m = a<Int32>(3)
        ..[0] = 1
        ..[1] = 49
        ..[2] = pid;
      final len = a<Size>()..value = 65536;
      if (_sysctlMib(m, 3, _buf, len, nullptr, 0) != 0 || len.value < 8) return const [];
      final b = _buf.asTypedList(len.value), n = ByteData.sublistView(b).getInt32(0, Endian.host);
      var i = b.indexOf(0, 4); // the path comes first, then zeros, then the words
      if (i < 0) return const [];
      while (i < b.length && b[i] == 0) {
        i++;
      }
      final out = <String>[];
      while (out.length < n && i < b.length) {
        final e = b.indexOf(0, i), end = e < 0 ? b.length : e;
        out.add(utf8.decode(b.sublist(i, end), allowMalformed: true));
        i = end + 1;
      }
      return out;
    });

// ---------------------------------------------------------------- disks in use, network counters

// Intel Macs keep an old and a new form of this call; the new one has a longer name there.
final _fsstat = () {
  for (final n in ['getfsstat\$INODE64', 'getfsstat']) {
    if (_c.providesSymbol(n)) return _c.lookupFunction<Int32 Function(Pointer<Uint8>, Int32, Int32), int Function(Pointer<Uint8>, int, int)>(n);
  }
  return null;
}();

/// One place where files are: the device, the place in the folder tree, the file system, and its sizes in bytes.
typedef Mount = ({String device, String place, String fs, int size, int free, bool local, bool hidden, bool readOnly});

List<Mount> readMounts() {
  final f = _fsstat;
  if (f == null) return const [];
  const one = 2168, most = 128;
  final b = malloc<Uint8>(one * most);
  try {
    final n = f(b, one * most, 2); // 2: answer at once with what is known
    final out = <Mount>[];
    for (var i = 0; i < n && i < most; i++) {
      final d = ByteData.sublistView(b.asTypedList(one * most), i * one, (i + 1) * one);
      final unit = d.getUint32(0, Endian.host), flags = d.getUint32(64, Endian.host);
      out.add((
        device: _name(d, 1112, 1024), place: _name(d, 88, 1024), fs: _name(d, 72, 16), size: d.getUint64(8, Endian.host) * unit, free: d.getUint64(24, Endian.host) * unit, //
        local: flags & 0x1000 != 0, hidden: flags & 0x100000 != 0, readOnly: flags & 1 != 0,
      ));
    }
    return out;
  } finally {
    malloc.free(b);
  }
}

/// Free and total bytes at a place in the folder tree ("/", "/Volumes/USB").
(int, int)? freeSpace(String place) {
  final all = readMounts();
  // your own files lie on the data part of the start disk; both parts share the same free space
  var best = '', at = -1;
  final want = place.length > 1 && place.endsWith('/') ? place.substring(0, place.length - 1) : place;
  for (final (i, m) in all.indexed) {
    if ((want == m.place || m.place == '/' || want.startsWith('${m.place}/')) && m.size > 0 && m.place.length >= best.length) {
      best = m.place;
      at = i;
    }
  }
  return at < 0 ? null : (all[at].free, all[at].size);
}

/// Bytes every network card received and sent since the start.
Map<String, (int, int)> cardBytes() => using((a) {
      final m = a<Int32>(6), len = a<Size>();
      for (final (i, v) in const [4, 17, 0, 0, 6, 0].indexed) {
        m[i] = v; // network, routes, any, any, list of cards with 64-bit counters, all
      }
      if (_sysctlMib(m, 6, nullptr, len, nullptr, 0) != 0) return const {};
      final room = len.value + 4096, b = a<Uint8>(room);
      len.value = room;
      if (_sysctlMib(m, 6, b, len, nullptr, 0) != 0) return const {};
      final d = ByteData.sublistView(b.asTypedList(len.value)), out = <String, (int, int)>{};
      for (var i = 0; i + 4 < len.value;) {
        final size = d.getUint16(i, Endian.host);
        if (size == 0) break;
        if (d.getUint8(i + 3) == 0x12 && size >= 160) {
          final n = using((x) {
            final s = x<Uint8>(32);
            return _indexName(d.getUint16(i + 12, Endian.host), s) == nullptr ? '' : s.cast<Utf8>().toDartString();
          });
          // the counters start 32 bytes in: packets, errors, then bytes in and out
          if (n.isNotEmpty) out[n] = (d.getUint64(i + 32 + 64, Endian.host), d.getUint64(i + 32 + 72, Endian.host));
        }
        i += size;
      }
      return out;
    });
final _indexName = _c.lookupFunction<Pointer<Uint8> Function(Uint32, Pointer<Uint8>), Pointer<Uint8> Function(int, Pointer<Uint8>)>('if_indextoname');

// ---------------------------------------------------------------- keys, clicks and idle time (only how many, never which)

final _cg = () {
  try {
    return DynamicLibrary.open('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics');
  } catch (_) {
    return null;
  }
}();
final _counter = _cg?.lookupFunction<Uint32 Function(Int32, Uint32), int Function(int, int)>('CGEventSourceCounterForEventType');
final _idle = _cg?.lookupFunction<Double Function(Int32, Uint32), double Function(int, int)>('CGEventSourceSecondsSinceLastEventType');

/// How many times something happened since you signed in: 1 left click, 3 right click, 25 other button, 10 key, 22 scroll.
int eventCount(int type) => _counter?.call(1, type) ?? 0;

/// Seconds since the keyboard, mouse or trackpad was last used.
double idleSeconds() => _idle?.call(1, 0xFFFFFFFF) ?? 0;

/// How many programs want the processor at the same time, over the last minute.
double loadNow() {
  final b = sysctl('vm.loadavg');
  if (b == null || b.length < 24) return 0;
  final d = ByteData.sublistView(b), scale = d.getInt64(16, Endian.host);
  return scale <= 0 ? 0 : d.getUint32(0, Endian.host) / scale;
}
