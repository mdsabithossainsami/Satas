// Disk speed test like CrystalDiskMark: the cache of macOS is skipped (F_NOCACHE), so the numbers are the drive's own.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

import '../core/paths.dart';
import 'native.dart' show readMounts;

final _c = DynamicLibrary.process();
final _open = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Int32,)>), int Function(Pointer<Utf8>, int, int)>('open');
final _close = _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _pwrite = _c.lookupFunction<IntPtr Function(Int32, Pointer, IntPtr, Int64), int Function(int, Pointer, int, int)>('pwrite');
final _pread = _c.lookupFunction<IntPtr Function(Int32, Pointer, IntPtr, Int64), int Function(int, Pointer, int, int)>('pread');
final _fcntl = _c.lookupFunction<Int32 Function(Int32, Int32, VarArgs<(Int32,)>), int Function(int, int, int)>('fcntl');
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
  for (final m in readMounts()) {
    final p = m.place;
    if (p.startsWith('/Volumes/') && (path == p || path.startsWith('$p/')) && p.length > best.length) best = p;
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
  int open() {
    final p = path.toNativeUtf8();
    try {
      const rw = 2, create = 0x200, closeOnExec = 0x1000000;
      final h = _open(p, rw | create | closeOnExec, 384); // 384 = only this account
      if (h < 0) throw Exception('Could not create the test file');
      _fcntl(h, 48, 1); // F_NOCACHE: straight to the drive
      return h;
    } finally {
      calloc.free(p);
    }
  }

  double seconds(Stopwatch s) => s.elapsedMicroseconds / 1e6;
  void say(String s) => progress?.send(s);

  int? h;
  try {
    // 1. sequential write (also makes the file)
    say('Writing $mb MB in 1 MB blocks…');
    h = open();
    var sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_pwrite(h, buf, seqBlock, i * seqBlock) != seqBlock) throw Exception('Writing failed: the drive may be full');
    }
    _fcntl(h, 51, 0); // F_FULLFSYNC: until it is really on the drive
    sw.stop();
    final seqW = mb * 1.048576 / seconds(sw);

    // 2. sequential read
    say('Reading it back…');
    sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_pread(h, buf, seqBlock, i * seqBlock) != seqBlock) throw Exception('Reading failed');
    }
    sw.stop();
    final seqR = mb * 1.048576 / seconds(sw);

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
