// The windows on the screen: which one is in front, whose they are, and how long nobody touched the PC.
//
// X11 tells this to every program. Wayland does not, on purpose; there Satas asks the window manager itself where it
// answers (Hyprland, Sway, and KDE or GNOME for the idle time). Pure Dart.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/paths.dart';
import 'ps.dart';

final _env = Platform.environment;

/// A window: whose it is, its class ("firefox") and its title.
class Win {
  final int id, pid;
  final String cls, title;
  const Win(this.id, this.pid, this.cls, this.title);
}

class Windows {
  static final bool wayland = (_env['WAYLAND_DISPLAY'] ?? '').isNotEmpty || _env['XDG_SESSION_TYPE'] == 'wayland';
  static final bool _hypr = (_env['HYPRLAND_INSTANCE_SIGNATURE'] ?? '').isNotEmpty && has('hyprctl');
  static final bool _sway = (_env['SWAYSOCK'] ?? '').isNotEmpty && has('swaymsg');

  /// Can Satas see which app is in front on this desktop?
  static bool get canSeeFront => _hypr || _sway || (!wayland && Xcb.i != null);

  /// Why not, in plain words; null when it can.
  static String? get whyNot => canSeeFront
      ? null
      : wayland
          ? 'Your desktop runs on Wayland, which does not tell any app what is in front. Choose the "Xorg" session on the sign-in screen (if it has one), or use Hyprland or Sway, to record screen time per app.'
          : 'No screen was found.';

  static List<Win> _wm = const [];
  static DateTime _at = DateTime(0);
  static Future<void>? _busy;

  static Future<List<Win>> _ask() async {
    final out = <Win>[];
    if (_hypr) {
      for (final c in listOf(await runJson('hyprctl', ['clients', '-j'], timeout: const Duration(seconds: 3)))) {
        out.add(Win(int.tryParse('${c['address']}'.replaceFirst('0x', ''), radix: 16) ?? 0, (c['pid'] as num?)?.toInt() ?? 0, '${c['class'] ?? ''}', '${c['title'] ?? ''}'));
      }
    } else if (_sway) {
      void walk(dynamic n) {
        if (n is! Map) return;
        if (n['pid'] is num && (n['app_id'] != null || n['window_properties'] != null)) {
          out.add(Win((n['id'] as num).toInt(), (n['pid'] as num).toInt(), '${n['app_id'] ?? (n['window_properties'] as Map?)?['class'] ?? ''}', '${n['name'] ?? ''}'));
        }
        for (final k in ['nodes', 'floating_nodes']) {
          for (final c in (n[k] as List? ?? const [])) {
            walk(c);
          }
        }
      }

      walk(await runJson('swaymsg', ['-t', 'get_tree'], timeout: const Duration(seconds: 3)));
    }
    return out;
  }

  /// Every open window Satas can see.
  static List<Win> all() {
    if (_hypr || _sway) {
      if (_busy == null && DateTime.now().difference(_at).inSeconds >= 2) {
        _busy = _ask().then((l) => _wm = l).catchError((_) => _wm).whenComplete(() {
          _at = DateTime.now();
          _busy = null;
        });
      }
      return _wm;
    }
    return Xcb.i?.windows() ?? const [];
  }

  /// The window in front, or null.
  static Future<Win?> front() async {
    if (_hypr) {
      final c = await runJson('hyprctl', ['activewindow', '-j'], timeout: const Duration(seconds: 3));
      return c is Map && c['pid'] is num ? Win(0, (c['pid'] as num).toInt(), '${c['class'] ?? ''}', '${c['title'] ?? ''}') : null;
    }
    if (_sway) {
      Win? w;
      void walk(dynamic n) {
        if (n is! Map || w != null) return;
        if (n['focused'] == true && n['pid'] is num) {
          w = Win(0, (n['pid'] as num).toInt(), '${n['app_id'] ?? (n['window_properties'] as Map?)?['class'] ?? ''}', '${n['name'] ?? ''}');
          return;
        }
        for (final k in ['nodes', 'floating_nodes']) {
          (n[k] as List? ?? const []).forEach(walk);
        }
      }

      walk(await runJson('swaymsg', ['-t', 'get_tree'], timeout: const Duration(seconds: 3)));
      return w;
    }
    return Xcb.i?.front();
  }

  /// Asks windows to close, like their X button.
  static bool close(Set<int> pids) {
    var any = false;
    for (final w in all()) {
      if (!pids.contains(w.pid)) continue;
      any = true;
      if (_hypr) {
        run('hyprctl', ['dispatch', 'closewindow', 'address:0x${w.id.toRadixString(16)}']);
      } else if (_sway) {
        run('swaymsg', ['[con_id=${w.id}]', 'kill']);
      } else {
        Xcb.i?.close(w.id);
      }
    }
    return any;
  }

  /// The app that was used before Satas came to the front, or null when this desktop does not tell.
  static Future<int?> lastUsed() async {
    if (_hypr) {
      final l = [for (final c in listOf(await runJson('hyprctl', ['clients', '-j'], timeout: const Duration(seconds: 3)))) if (c['pid'] is num && c['focusHistoryID'] is num && c['pid'] != pid) c]
        ..sort((a, b) => (a['focusHistoryID'] as num).compareTo(b['focusHistoryID'] as num));
      return l.isEmpty ? null : (l.first['pid'] as num).toInt();
    }
    if (_sway || wayland) return null;
    return Xcb.i?.lastUsed(pid);
  }

  static int _idleWay = 0; // 0 try all, 1 GNOME, 2 X11, 3 KDE, 9 none

  /// Milliseconds since the last key press or mouse move. 0 when this desktop does not say.
  static Future<int> idleMs() async {
    if (_idleWay == 0 || _idleWay == 1) {
      final v = await dbus('org.gnome.Mutter.IdleMonitor', '/org/gnome/Mutter/IdleMonitor/Core', 'org.gnome.Mutter.IdleMonitor.GetIdletime', session: true, timeout: const Duration(seconds: 3));
      if (v is num) {
        _idleWay = 1;
        return v.toInt();
      }
    }
    if ((_idleWay == 0 || _idleWay == 2) && !wayland) {
      final v = Xcb.i?.idle();
      if (v != null) {
        _idleWay = 2;
        return v;
      }
    }
    if (_idleWay == 0 || _idleWay == 3) {
      final v = await dbus('org.freedesktop.ScreenSaver', '/ScreenSaver', 'org.freedesktop.ScreenSaver.GetSessionIdleTime', session: true, timeout: const Duration(seconds: 3));
      if (v is num) {
        _idleWay = 3;
        return v.toInt();
      }
    }
    if (_idleWay == 0) _idleWay = 9;
    return 0;
  }

  /// Is the screen locked?
  static Future<bool> locked() async {
    final s = await runText('loginctl', ['show-session', _env['XDG_SESSION_ID'] ?? 'auto', '-p', 'LockedHint', '--value'], timeout: const Duration(seconds: 3));
    return s.trim() == 'yes';
  }
}

/// Windows of each process, by process number.
Map<int, List<int>> appWindows() {
  final out = <int, List<int>>{};
  for (final w in Windows.all()) {
    if (w.pid > 0) (out[w.pid] ??= []).add(w.id);
  }
  return out;
}

Future<int> foregroundPid() async => (await Windows.front())?.pid ?? 0;

// ---------------------------------------------------------------- X11, through the small library every X program uses

final class _Cookie extends Struct {
  @Uint32()
  external int seq;
}

final class _ScreenIter extends Struct {
  external Pointer<Uint8> data;
  @Int32()
  external int rem;
  @Int32()
  external int index;
}

final class _Iovec extends Struct {
  external Pointer<Void> base;
  @IntPtr()
  external int len;
}

final class _Ext extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int id;
}

final class _Req extends Struct {
  @IntPtr()
  external int count;
  external Pointer<_Ext> ext;
  @Uint8()
  external int opcode;
  @Uint8()
  external int isvoid;
}

class Xcb {
  static final Xcb? i = _start();

  final DynamicLibrary _x;
  final Pointer<Void> _c;
  final int _root;
  Xcb._(this._x, this._c, this._root);

  static Xcb? _start() {
    if ((_env['DISPLAY'] ?? '').isEmpty) return null;
    try {
      final x = DynamicLibrary.open('libxcb.so.1');
      final c = x.lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Pointer<Int32>), Pointer<Void> Function(Pointer<Utf8>, Pointer<Int32>)>('xcb_connect')(nullptr, nullptr);
      if (x.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('xcb_connection_has_error')(c) != 0) return null;
      final setup = x.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('xcb_get_setup')(c);
      final it = x.lookupFunction<_ScreenIter Function(Pointer<Void>), _ScreenIter Function(Pointer<Void>)>('xcb_setup_roots_iterator')(setup);
      return Xcb._(x, c, it.data.cast<Uint32>().value);
    } catch (_) {
      return null;
    }
  }

  late final _intern = _x.lookupFunction<_Cookie Function(Pointer<Void>, Uint8, Uint16, Pointer<Utf8>), _Cookie Function(Pointer<Void>, int, int, Pointer<Utf8>)>('xcb_intern_atom');
  late final _internR = _x.lookupFunction<Pointer<Uint8> Function(Pointer<Void>, _Cookie, Pointer<Pointer<Void>>), Pointer<Uint8> Function(Pointer<Void>, _Cookie, Pointer<Pointer<Void>>)>('xcb_intern_atom_reply');
  late final _get = _x.lookupFunction<_Cookie Function(Pointer<Void>, Uint8, Uint32, Uint32, Uint32, Uint32, Uint32), _Cookie Function(Pointer<Void>, int, int, int, int, int, int)>('xcb_get_property');
  late final _getR = _x.lookupFunction<Pointer<Uint8> Function(Pointer<Void>, _Cookie, Pointer<Pointer<Void>>), Pointer<Uint8> Function(Pointer<Void>, _Cookie, Pointer<Pointer<Void>>)>('xcb_get_property_reply');
  late final _send = _x.lookupFunction<_Cookie Function(Pointer<Void>, Uint8, Uint32, Uint32, Pointer<Uint8>), _Cookie Function(Pointer<Void>, int, int, int, Pointer<Uint8>)>('xcb_send_event');
  late final _flush = _x.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('xcb_flush');
  late final _sendReq = _x.lookupFunction<Uint32 Function(Pointer<Void>, Int32, Pointer<_Iovec>, Pointer<_Req>), int Function(Pointer<Void>, int, Pointer<_Iovec>, Pointer<_Req>)>('xcb_send_request');
  late final _wait = _x.lookupFunction<Pointer<Uint8> Function(Pointer<Void>, Uint32, Pointer<Pointer<Void>>), Pointer<Uint8> Function(Pointer<Void>, int, Pointer<Pointer<Void>>)>('xcb_wait_for_reply');
  late final _hasExt = _x.lookupFunction<Pointer<Uint8> Function(Pointer<Void>, Pointer<_Ext>), Pointer<Uint8> Function(Pointer<Void>, Pointer<_Ext>)>('xcb_get_extension_data');

  // the C library gave the answers, so the C library takes them back
  static final _free = DynamicLibrary.process().lookupFunction<Void Function(Pointer), void Function(Pointer)>('free');
  final Pointer<Pointer<Void>> _err = calloc<Pointer<Void>>();
  void _dropErr() {
    if (_err.value != nullptr) _free(_err.value);
    _err.value = nullptr;
  }

  final _atoms = <String, int>{};
  int _atom(String name) => _atoms[name] ??= () {
        final p = name.toNativeUtf8();
        final r = _internR(_c, _intern(_c, 0, name.length, p), _err);
        calloc.free(p);
        _dropErr();
        if (r == nullptr) return 0;
        final a = (r + 8).cast<Uint32>().value;
        _free(r);
        return a;
      }();

  /// A property of a window: (bits per item, bytes).
  (int, Uint8List)? _prop(int win, String name) {
    final a = _atom(name);
    if (a == 0) return null;
    final r = _getR(_c, _get(_c, 0, win, a, 0, 0, 4096), _err);
    _dropErr();
    if (r == nullptr) return null;
    final bits = r[1], n = (r + 16).cast<Uint32>().value;
    final out = bits == 0 ? null : (bits, Uint8List.fromList((r + 32).asTypedList(n * (bits ~/ 8))));
    _free(r);
    return out;
  }

  List<int> _numbers(int win, String name) {
    final p = _prop(win, name);
    if (p == null || p.$1 != 32) return const [];
    final d = ByteData.sublistView(p.$2);
    return [for (var i = 0; i + 4 <= p.$2.length; i += 4) d.getUint32(i, Endian.host)];
  }

  String _string(int win, String name) => utf8.decode(_prop(win, name)?.$2 ?? const [], allowMalformed: true);

  Win _read(int w) => Win(w, _numbers(w, '_NET_WM_PID').firstOrNull ?? 0, _string(w, 'WM_CLASS').split('\x00').lastWhere((s) => s.isNotEmpty, orElse: () => ''),
      _string(w, '_NET_WM_NAME').isNotEmpty ? _string(w, '_NET_WM_NAME') : _string(w, 'WM_NAME'));

  List<Win> windows() {
    final skip = _atom('_NET_WM_STATE_SKIP_TASKBAR');
    return [
      for (final w in _numbers(_root, '_NET_CLIENT_LIST'))
        if (!_numbers(w, '_NET_WM_STATE').contains(skip)) _read(w),
    ];
  }

  /// Whose window lies highest, apart from those of [self] and of panels, docks and the desktop.
  int? lastUsed(int self) {
    final skip = _atom('_NET_WM_STATE_SKIP_TASKBAR');
    for (final w in _numbers(_root, '_NET_CLIENT_LIST_STACKING').reversed) {
      final p = _numbers(w, '_NET_WM_PID').firstOrNull ?? 0;
      if (p == 0 || p == self || _numbers(w, '_NET_WM_STATE').contains(skip)) continue;
      return p;
    }
    return null;
  }

  Win? front() {
    final w = _numbers(_root, '_NET_ACTIVE_WINDOW').firstOrNull ?? 0;
    return w == 0 ? null : _read(w);
  }

  void close(int w) {
    final e = calloc<Uint8>(32), d = ByteData.sublistView(e.asTypedList(32));
    d.setUint8(0, 33); // a message for the window manager
    d.setUint8(1, 32);
    d.setUint32(4, w, Endian.host);
    d.setUint32(8, _atom('_NET_CLOSE_WINDOW'), Endian.host);
    d.setUint32(16, 2, Endian.host); // asked by the user
    _send(_c, 0, _root, 0x180000, e);
    _flush(_c);
    calloc.free(e);
  }

  Pointer<_Ext>? _saver;

  /// Milliseconds nobody touched the PC (the screen saver keeps this number), or null.
  int? idle() {
    final ext = _saver ??= () {
      final p = calloc<_Ext>();
      p.ref.name = 'MIT-SCREEN-SAVER'.toNativeUtf8();
      return p;
    }();
    final e = _hasExt(_c, ext);
    if (e == nullptr || e[8] == 0) return null; // this screen has no such part
    final v = calloc<_Iovec>(4), body = calloc<Uint8>(8), req = calloc<_Req>();
    try {
      (body + 4).cast<Uint32>().value = _root;
      (v + 2).ref
        ..base = body.cast()
        ..len = 8;
      (v + 3).ref
        ..base = nullptr
        ..len = 0;
      req.ref
        ..count = 2
        ..ext = ext
        ..opcode = 1
        ..isvoid = 0;
      final r = _wait(_c, _sendReq(_c, 1, v + 2, req), _err);
      _dropErr();
      if (r == nullptr) return null;
      final ms = (r + 16).cast<Uint32>().value;
      _free(r);
      return ms;
    } finally {
      calloc.free(v);
      calloc.free(body);
      calloc.free(req);
    }
  }
}
