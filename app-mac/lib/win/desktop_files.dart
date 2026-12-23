// The apps on this Mac: name, id and place of every .app. Pure Dart; the system reads the little file each app has.
import 'dart:async';
import 'dart:convert';

import '../core/paths.dart';
import 'ps.dart';

class DesktopApp {
  final String id, name, version, path, program, maker;
  final bool store; // from the App Store
  const DesktopApp(this.id, this.name, this.version, this.path, this.program, this.maker, this.store);

  /// Came with macOS and cannot be removed.
  bool get ofSystem => path.startsWith('/System/');
}

List<DesktopApp> _apps = const [];
DateTime _at = DateTime(0);
Future<List<DesktopApp>>? _busy;

const _script = r'''
ObjC.import("Foundation");
function run(dirs) {
  const fm = $.NSFileManager.defaultManager, out = [];
  const s = (b, k) => { try { const v = ObjC.unwrap(b.objectForInfoDictionaryKey(k)); return typeof v === "string" ? v : ""; } catch (e) { return ""; } };
  const look = (d, deep) => {
    const l = ObjC.deepUnwrap(fm.contentsOfDirectoryAtPathError(d, null)) || [];
    for (const n of l) {
      const p = d + "/" + n;
      if (n.endsWith(".app")) {
        const b = $.NSBundle.bundleWithPath(p);
        if (!b.js) continue;
        out.push([s(b, "CFBundleIdentifier"), n.slice(0, -4), s(b, "CFBundleShortVersionString") || s(b, "CFBundleVersion"), p, s(b, "CFBundleExecutable"), s(b, "NSHumanReadableCopyright"), fm.fileExistsAtPath(p + "/Contents/_MASReceipt/receipt")]);
      } else if (deep && !n.startsWith(".") && !n.includes(".")) look(p, false);
    }
  };
  for (const d of dirs) look(d, true);
  return JSON.stringify(out);
}''';

String _maker(String copyright) => copyright.replaceAll(RegExp(r'©|\(c\)|copyright|all rights reserved\.?|\b(19|20)\d\d\b|[-–]\s*(present)?', caseSensitive: false), ' ').replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(RegExp(r'^[\s,.]+|[\s,.]+$'), '');

/// Every app on this Mac, read again after five minutes.
Future<List<DesktopApp>> readApps({bool fresh = false}) {
  if (!fresh && _apps.isNotEmpty && DateTime.now().difference(_at).inMinutes < 5) return Future.value(_apps);
  return _busy ??= () async {
    try {
      final t = await jxa(_script, ['/Applications', '$home/Applications', '/System/Applications']);
      final l = [
        for (final x in jsonDecode(t) as List)
          if (x is List) DesktopApp('${x[0]}', '${x[1]}', '${x[2]}', '${x[3]}', '${x[4]}', _maker('${x[5]}'), x[6] == true),
      ];
      if (l.isNotEmpty) _apps = l;
      _at = DateTime.now();
    } catch (_) {
    } finally {
      _busy = null;
    }
    return _apps;
  }();
}

/// The same without waiting: what is known now.
List<DesktopApp> desktopApps() {
  if (_apps.isEmpty || DateTime.now().difference(_at).inMinutes >= 5) unawaited(readApps());
  return _apps;
}

DesktopApp? appById(String id) => id.isEmpty ? null : desktopApps().where((a) => a.id.toLowerCase() == id.toLowerCase()).firstOrNull;
DesktopApp? appByProgram(String name) => name.isEmpty ? null : desktopApps().where((a) => a.program.toLowerCase() == name.toLowerCase() || a.name.toLowerCase() == name.toLowerCase()).firstOrNull;

/// Starts an app the way the Dock does.
Future<bool> openApp(DesktopApp a) async => (await run('/usr/bin/open', ['-a', a.path], timeout: const Duration(seconds: 15))).$1 == 0;
