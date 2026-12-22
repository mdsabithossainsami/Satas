// Disk speed test like CrystalDiskMark: Linux' cache is skipped (O_DIRECT), so the numbers are the drive's own.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

import '../core/paths.dart';

final _c = DynamicLibrary.process();
final _open = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Int32,)>), int Function(Pointer<Utf8>, int, int)>('open');
final _close = _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _pwrite = _c.lookupFunction<IntPtr Function(Int32, Pointer, IntPtr, Int64), int Function(int, Pointer, int, int)>('pwrite');
final _pread = _c.lookupFunction<IntPtr Function(Int32, Pointer, IntPtr, Int64), int Function(int, Pointer, int, int)>('pread');
final _sync = _c.lookupFunction<Int32 Function(Int32), int Function(int)>('fdatasync');
final _forget = _c.lookupFunction<Int32 Function(Int32, Int64, Int64, Int32), int Function(int, int, int, int)>('posix_fadvise');
final _aligned = _c.lookupFunction<Int32 Function(Pointer<Pointer<Void>>, IntPtr, IntPtr), int Function(Pointer<Pointer<Void>>, int, int)>('posix_memalign');
final _free = _c.lookupFunction<Void Function(Pointer), void Function(Pointer)>('free');

class BenchResult {
  final double seqRead, seqWrite, rndRead, rndWrite; // MB/s
  final double rndReadIops, rndWriteIops;
  BenchResult(this.seqRead, this.seqWrite, this.rndRead, this.rndWrite, this.rndReadIops, this.rndWriteIops);
  Map<String, dynamic> toJson() => {'sr': seqRead, 'sw': seqWrite, 'rr': rndRead, 'rw': rndWrite, 'ri': rndReadIops, 'wi': rndWriteIops};
}

/// The place in the folder tree where the drive of [path] starts.
String _mountOf(String path) {
  var best = '/';
  for (final l in readText('/proc/self/mounts').split('\n')) {
    final f = l.split(' ');
    if (f.length < 2) continue;
    final m = f[1].replaceAllMapped(RegExp(r'\\(\d{3})'), (x) => String.fromCharCode(int.parse(x[1]!, radix: 8)));
    if ((path == m || path.startsWith(m == '/' ? '/' : '$m/')) && m.length >= best.length) best = m;
  }
  return best;
}

bool _writable(String dir) {
  try {
    final f = File('$dir/.satas-try-$pid')..writeAsStringSync('');
    f.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// Where the test file goes on the drive that starts at [place]: its top folder, or a folder of yours on it.
String testPath(String place) {
  for (final d in [place, dataDir.path, home, '/var/tmp', '/tmp']) {
    if (Directory(d).existsSync() && (d == place || _mountOf(Directory(d).resolveSymbolicLinksSync()) == place) && _writable(d)) return '${d == '/' ? '' : d}/satas-speed-test.tmp';
  }
  throw Exception('There is no folder on this drive that you may write in, so its speed cannot be tested.');
}

/// Runs in a separate isolate so the window stays smooth. [mb] = size of the test file.
Future<BenchResult> runBench(String path, int mb, SendPort? progress) => Isolate.run(() => _bench(path, mb, progress));

BenchResult _bench(String path, int mb, SendPort? progress) {
  const seqBlock = 1 << 20, rndBlock = 4096;
  final size = mb * seqBlock;
  final at = calloc<Pointer<Void>>();
  if (_aligned(at, 4096, seqBlock) != 0) throw Exception('Not enough memory for the test');
  final buf = at.value;
  final rnd = Random();
  final bytes = buf.cast<Uint8>().asTypedList(seqBlock);
  for (var i = 0; i < seqBlock; i++) {
    bytes[i] = rnd.nextInt(256); // random data, so drives that compress can't cheat
  }
  final arm = Abi.current() == Abi.linuxArm64, direct = arm ? 0x10000 : 0x4000;
  var skips = true; // some drives (network folders, NTFS) do not take O_DIRECT
  int open() {
    final p = path.toNativeUtf8();
    try {
      const rw = 2, create = 0x40, writeThrough = 0x1000, closeOnExec = 0x80000;
      var h = _open(p, rw | create | writeThrough | closeOnExec | (skips ? direct : 0), 384); // 384 = only this account
      if (h < 0 && skips) {
        skips = false;
        h = _open(p, rw | create | closeOnExec, 384);
      }
      if (h < 0) throw Exception('Could not create the test file');
      return h;
    } finally {
      calloc.free(p);
    }
  }

  double seconds(Stopwatch s) => s.elapsedMicroseconds / 1e6;
  void say(String s) => progress?.send(s);
  void clean(int h) {
    if (skips) return;
    _sync(h);
    _forget(h, 0, 0, 4); // what is in the cache does not count
  }

  int? h;
  try {
    // 1. sequential write (also makes the file)
    say('Writing $mb MB in 1 MB blocks…');
    h = open();
    var sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_pwrite(h, buf, seqBlock, i * seqBlock) != seqBlock) throw Exception('Writing failed: the drive may be full');
    }
    _sync(h);
    sw.stop();
    final seqW = mb * 1.048576 / seconds(sw);
    clean(h);

    // 2. sequential read
    say('Reading it back…');
    sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_pread(h, buf, seqBlock, i * seqBlock) != seqBlock) throw Exception('Reading failed');
    }
    sw.stop();
    final seqR = mb * 1.048576 / seconds(sw);
    clean(h);

    // 3. random 4 KB reads for ~3 s
    say('Random 4 KB reads…');
    final blocks = size ~/ rndBlock;
    var n = 0;
    sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 3000) {
      _pread(h, buf, rndBlock, rnd.nextInt(blocks) * rndBlock);
      n++;
    }
    final rr = n / seconds(sw);

    // 4. random 4 KB writes for ~3 s
    say('Random 4 KB writes…');
    n = 0;
    sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 3000) {
      _pwrite(h, buf, rndBlock, rnd.nextInt(blocks) * rndBlock);
      if (!skips) _sync(h);
      n++;
    }
    final rw = n / seconds(sw);
    return BenchResult(seqR, seqW, rr * rndBlock / 1e6, rw * rndBlock / 1e6, rr, rw);
  } finally {
    if (h != null) _close(h);
    _free(buf);
    calloc.free(at);
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}
