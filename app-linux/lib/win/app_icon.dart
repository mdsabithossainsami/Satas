// The picture of an app, drawn by the same library the desktop uses (it also reads svg, which Flutter cannot).
import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';

import '../core/paths.dart';
import 'desktop_files.dart';

final _px = () {
  for (final n in const ['libgdk_pixbuf-2.0.so.0', 'libgdk_pixbuf-2.0.so']) {
    try {
      return DynamicLibrary.open(n);
    } catch (_) {}
  }
  return null;
}();

final _load = _px!.lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32, Int32, Pointer<Void>), Pointer<Void> Function(Pointer<Utf8>, int, int, Pointer<Void>)>('gdk_pixbuf_new_from_file_at_size');
int Function(Pointer<Void>) _int(String n) => _px!.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('gdk_pixbuf_get_$n');
final _w = _int('width'), _h = _int('height'), _row = _int('rowstride'), _ch = _int('n_channels');
final _pixels = _px!.lookupFunction<Pointer<Uint8> Function(Pointer<Void>), Pointer<Uint8> Function(Pointer<Void>)>('gdk_pixbuf_get_pixels');
final _free = DynamicLibrary.open('libgobject-2.0.so.0').lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('g_object_unref');

/// A picture file as an image of at most [size] points, or null.
Future<ui.Image?> pictureOf(String file, {int size = 96}) async {
  if (_px == null) return null;
  final name = file.toNativeUtf8();
  final p = _load(name, size, size, nullptr);
  malloc.free(name);
  if (p == nullptr) return null;
  final w = _w(p), h = _h(p), row = _row(p), ch = _ch(p), from = _pixels(p);
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final a = y * row + x * ch, b = (y * w + x) * 4, alpha = ch == 4 ? from[a + 3] : 255;
      // Flutter wants the colours already mixed with how see-through a point is
      out[b] = from[a] * alpha ~/ 255;
      out[b + 1] = from[a + 1] * alpha ~/ 255;
      out[b + 2] = from[a + 2] * alpha ~/ 255;
      out[b + 3] = alpha;
    }
  }
  _free(p);
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(out, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

final _seen = <String, Future<ui.Image?>>{};

/// The icon of a running program or of an app by its name.
Future<ui.Image?> appIcon(String path, String name) => _seen['$path\n$name'] ??= _find(path, name).catchError((_) => null);

Future<ui.Image?> _find(String path, String name) async {
  final n = name.toLowerCase();
  final a = (path.isEmpty ? null : appByProgram(baseName(path))) ?? desktopApps().where((d) => d.name.toLowerCase() == n).firstOrNull ?? appById(name) ?? appByProgram(name);
  final f = a == null ? null : iconFile(a.icon);
  return f == null ? null : pictureOf(f);
}
