// Windows performance counters (the numbers behind Performance Monitor), read directly. No admin.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final _pdh = DynamicLibrary.open('pdh.dll');
final _openQuery = _pdh.lookupFunction<Uint32 Function(Pointer, IntPtr, Pointer<IntPtr>), int Function(Pointer, int, Pointer<IntPtr>)>('PdhOpenQueryW');
final _add = _pdh.lookupFunction<Uint32 Function(IntPtr, Pointer<Utf16>, IntPtr, Pointer<IntPtr>), int Function(int, Pointer<Utf16>, int, Pointer<IntPtr>)>(
    'PdhAddEnglishCounterW');
final _collect = _pdh.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('PdhCollectQueryData');
final _value = _pdh.lookupFunction<Uint32 Function(IntPtr, Uint32, Pointer<Uint32>, Pointer<Uint8>), int Function(int, int, Pointer<Uint32>, Pointer<Uint8>)>(
    'PdhGetFormattedCounterValue');
final _array = _pdh.lookupFunction<Uint32 Function(IntPtr, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>),
    int Function(int, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>)>('PdhGetFormattedCounterArrayW');
final _closeQuery = _pdh.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('PdhCloseQuery');

/// A set of counters that are read together. Counters this PC does not have simply give null.
class Counters {
  int _q = 0;
  final _c = <String, int>{};

  Counters(Iterable<String> paths) {
    final h = calloc<IntPtr>();
    try {
      if (_openQuery(nullptr, 0, h) != 0) return;
      _q = h.value;
      for (final p in paths) {
        final s = p.toNativeUtf16();
        if (_add(_q, s, 0, h) == 0) _c[p] = h.value;
        calloc.free(s);
      }
    } finally {
      calloc.free(h);
    }
    collect();
  }

  /// Takes a new reading. "Per second" counters need two.
  void collect() {
    if (_q != 0) _collect(_q);
  }

  static const _double = 0x00000200 | 0x00008000; // PDH_FMT_DOUBLE | PDH_FMT_NOCAP100

  double? operator [](String path) {
    final c = _c[path];
    if (c == null) return null;
    final v = calloc<Uint8>(16);
    try {
      if (_value(c, _double, nullptr, v) != 0) return null;
      final d = (v + 8).cast<Double>().value;
      return d.isFinite ? d : null;
    } finally {
      calloc.free(v);
    }
  }

  /// Every instance of a wildcard counter: (name, value). Names can repeat.
  List<(String, double)> all(String path) {
    final c = _c[path];
    if (c == null) return const [];
    final size = calloc<Uint32>(), count = calloc<Uint32>();
    Pointer<Uint8> buf = nullptr;
    try {
      _array(c, _double, size, count, nullptr);
      if (size.value == 0) return const [];
      buf = calloc<Uint8>(size.value);
      if (_array(c, _double, size, count, buf) != 0) return const [];
      final d = ByteData.sublistView(buf.asTypedList(size.value));
      final out = <(String, double)>[];
      for (var i = 0; i < count.value; i++) {
        final st = d.getUint32(i * 24 + 8, Endian.little);
        if (st != 0 && st != 1) continue; // no valid reading yet
        final v = d.getFloat64(i * 24 + 16, Endian.little);
        if (v.isFinite) out.add((Pointer<Utf16>.fromAddress(d.getInt64(i * 24, Endian.little)).toDartString(), v));
      }
      return out;
    } finally {
      if (buf != nullptr) calloc.free(buf);
      calloc.free(size);
      calloc.free(count);
    }
  }

  void close() {
    if (_q != 0) _closeQuery(_q);
    _q = 0;
    _c.clear();
  }
}
