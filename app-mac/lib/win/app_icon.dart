// The picture of an app, as macOS itself shows it.
import 'dart:ui' as ui;

import 'desktop_files.dart';
import 'window.dart';

final _seen = <String, Future<ui.Image?>>{};

/// The icon of a running program or of an app by its name.
Future<ui.Image?> appIcon(String path, String name) => _seen['$path\n$name'] ??= _find(path, name).catchError((_) => null);

Future<ui.Image?> _find(String path, String name) async {
  var p = path;
  if (!p.endsWith('.app')) {
    final n = name.toLowerCase(), a = (await readApps()).where((d) => d.name.toLowerCase() == n).firstOrNull ?? appById(name);
    if (a != null) p = a.path;
  }
  if (!p.endsWith('.app')) return null;
  final png = await MacWindow.icon(p, 96);
  if (png == null || png.isEmpty) return null;
  return (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
}
