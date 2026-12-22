// Disk speed test like CrystalDiskMark: Windows cache is skipped (FILE_FLAG_NO_BUFFERING), so the numbers are the drive's own.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';

import 'native.dart';

final _k32 = DynamicLibrary.open('kernel32.dll');
final _writeFile = _k32.lookupFunction<Int32 Function(IntPtr, Pointer, Uint32, Pointer<Uint32>, Pointer), int Function(int, Pointer, int, Pointer<Uint32>, Pointer)>('WriteFile');
final _readFile = _k32.lookupFunction<Int32 Function(IntPtr, Pointer, Uint32, Pointer<Uint32>, Pointer), int Function(int, Pointer, int, Pointer<Uint32>, Pointer)>('ReadFile');
final _setPointer = _k32.lookupFunction<Int32 Function(IntPtr, Int64, Pointer, Uint32), int Function(int, int, Pointer, int)>('SetFilePointerEx');
final _virtualAlloc = _k32.lookupFunction<Pointer Function(Pointer, IntPtr, Uint32, Uint32), Pointer Function(Pointer, int, int, int)>('VirtualAlloc');
final _virtualFree = _k32.lookupFunction<Int32 Function(Pointer, IntPtr, Uint32), int Function(Pointer, int, int)>('VirtualFree');

class BenchResult {
  final double seqRead, seqWrite, rndRead, rndWrite; // MB/s
  final double rndReadIops, rndWriteIops;
  BenchResult(this.seqRead, this.seqWrite, this.rndRead, this.rndWrite, this.rndReadIops, this.rndWriteIops);
  Map<String, dynamic> toJson() => {'sr': seqRead, 'sw': seqWrite, 'rr': rndRead, 'rw': rndWrite, 'ri': rndReadIops, 'wi': rndWriteIops};
}

/// Where the test file goes: the TEMP folder for the Windows drive (its root needs admin), the root for others.
String testPath(String letter) {
  final sys = (Platform.environment['SystemDrive'] ?? 'C:').toUpperCase();
  final dir = letter.toUpperCase() == sys ? (Platform.environment['TEMP'] ?? '$letter\\') : '$letter\\';
  return '$dir\\satas-speed-test.tmp';
}

/// Runs in a separate isolate so the window stays smooth. [mb] = size of the test file.
Future<BenchResult> runBench(String path, int mb, SendPort? progress) => Isolate.run(() => _bench(path, mb, progress));

BenchResult _bench(String path, int mb, SendPort? progress) {
  const seqBlock = 1 << 20, rndBlock = 4096;
  final size = mb * seqBlock;
  final buf = _virtualAlloc(nullptr, seqBlock, 0x3000, 0x04); // committed, aligned to a page
  final done = calloc<Uint32>();
  final rnd = Random();
  final bytes = buf.cast<Uint8>().asTypedList(seqBlock);
  for (var i = 0; i < seqBlock; i++) {
    bytes[i] = rnd.nextInt(256); // random data, so drives that compress can't cheat
  }
  int open(bool write) {
    final p = path.toNativeUtf16();
    // GENERIC_READ|WRITE, no sharing, OPEN_ALWAYS, NO_BUFFERING|WRITE_THROUGH|RANDOM_ACCESS?
    final h = createFile(p, 0xC0000000, 0, nullptr, 4, 0x20000000 | 0x80000000, 0);
    calloc.free(p);
    if (h == invalidHandle) throw Exception('Could not create the test file (Windows error ${getLastError()})');
    return h;
  }

  double seconds(Stopwatch s) => s.elapsedMicroseconds / 1e6;
  void say(String s) => progress?.send(s);
  try {
    // 1. sequential write (also makes the file)
    say('Writing $mb MB in 1 MB blocks…');
    var h = open(true);
    var sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_writeFile(h, buf, seqBlock, done, nullptr) == 0) throw Exception('Write failed (Windows error ${getLastError()})');
    }
    sw.stop();
    final seqW = mb * 1.048576 / seconds(sw);
    closeHandle(h);

    // 2. sequential read
    say('Reading it back…');
    h = open(false);
    sw = Stopwatch()..start();
    for (var i = 0; i < mb; i++) {
      if (_readFile(h, buf, seqBlock, done, nullptr) == 0) throw Exception('Read failed (Windows error ${getLastError()})');
    }
    sw.stop();
    final seqR = mb * 1.048576 / seconds(sw);

    // 3. random 4 KB reads for ~3 s
    say('Random 4 KB reads…');
    final blocks = size ~/ rndBlock;
    var n = 0;
    sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 3000) {
      _setPointer(h, rnd.nextInt(blocks) * rndBlock, nullptr, 0);
      _readFile(h, buf, rndBlock, done, nullptr);
      n++;
    }
    final rr = n / seconds(sw);

    // 4. random 4 KB writes for ~3 s
    say('Random 4 KB writes…');
    n = 0;
    sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 3000) {
      _setPointer(h, rnd.nextInt(blocks) * rndBlock, nullptr, 0);
      _writeFile(h, buf, rndBlock, done, nullptr);
      n++;
    }
    final rw = n / seconds(sw);
    closeHandle(h);
    return BenchResult(seqR, seqW, rr * rndBlock / 1e6, rw * rndBlock / 1e6, rr, rw);
  } finally {
    _virtualFree(buf, 0, 0x8000);
    calloc.free(done);
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}
