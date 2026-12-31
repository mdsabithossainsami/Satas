// Counts key presses and clicks on Linux, for the background recorder. X11 tells every program that asks when a key or
// button goes down on any device (XInput 2 "raw" events), without the administrator's password. Wayland tells nobody.
// Only totals are kept: never the order, the time of a press, or what was typed. Pure Dart, through the small library
// that every X program uses.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'clicks.dart';

/// Linux' number of a key -> its place on the keyboard as Satas saves it (the same numbers as on Windows).
int placeOf(int key) {
  if (key >= 1 && key <= 83 || key >= 86 && key <= 88) return key;
  return const {
        96: 0x9C, 97: 0x9D, 98: 0xB5, 99: 0xB7, 100: 0xB8, 102: 0xC7, 103: 0xC8, 104: 0xC9, 105: 0xCB, 106: 0xCD, 107: 0xCF, 108: 0xD0, 109: 0xD1, 110: 0xD2, //
        111: 0xD3, 113: 0xA0, 114: 0xAE, 115: 0xB0, 116: 0xDE, 119: 0x7F, 125: 0xDB, 126: 0xDC, 127: 0xDD, 140: 0xA1, 142: 0xDF, 155: 0xEC, 158: 0xEA, 159: 0xE9,
        163: 0x99, 164: 0xA2, 165: 0x90, 166: 0xA4, 172: 0xB2, 173: 0xE7, 183: 0x64, 184: 0x65, 185: 0x66, 186: 0x67, 187: 0x68, 188: 0x69, 189: 0x6A, 190: 0x6B,
        191: 0x6C, 192: 0x6D, 193: 0x6E, 194: 0x76, 217: 0xE5, 224: 0xF0, 225: 0xF1, 228: 0xF4, 229: 0xF4, 230: 0xF4, 247: 0xF2, 248: 0xF3,
      }[key] ??
      0;
}

/// What a device is, by the name Linux gives it. The user can change it on the page.
ClickKind kindByName(String name, {required bool keyboard}) {
  final n = name.toLowerCase();
  if (n.contains('xtest')) return keyboard ? ClickKind.software : ClickKind.mouse;
  if (!keyboard) return RegExp(r'touchpad|trackpad|synaptics|glidepoint|clickpad').hasMatch(n) ? ClickKind.touchpad : ClickKind.mouse;
  // The built-in keyboard, and the parts of a laptop that send its special keys.
  return RegExp(r'^at (translated|raw) set|hotkey|wmi|video bus|power button|sleep button|lid switch|intel hid|extra buttons').hasMatch(n) ? ClickKind.laptopKeyboard : ClickKind.externalKeyboard;
}

/// Turns the events of the screen into numbers.
class InputBook {
  static const keyDown = 13, keyUp = 14, buttonDown = 15, changed = 11;

  /// Device number -> name, as the screen lists them now.
  Map<int, String> names = {};
  final counted = <String, (ClickKind, Tally)>{};
  final _held = <(int, int), int>{}; // keys down right now, and when they were last heard. In memory only
  bool dirty = false;

  /// One event: its first 32 bytes. [locked]: nothing typed on the lock screen is counted.
  void add(Uint8List e, {bool locked = false}) {
    final d = ByteData.sublistView(e);
    final what = d.getUint16(8, Endian.host), time = d.getUint32(12, Endian.host), detail = d.getUint32(16, Endian.host), dev = d.getUint16(20, Endian.host);
    if (what == keyUp) {
      _held.remove((dev, detail));
    } else if (what == keyDown) {
      // A held key may repeat. After a silence longer than any keyboard waits, it was let go unseen, and this is a new press.
      final before = _held[(dev, detail)];
      _held[(dev, detail)] = time;
      if (before != null && (time - before) & 0xffffffff < 1200) return;
      if (locked) return;
      final t = _of(dev, true);
      final place = placeOf(detail - 8);
      t.c[0]++;
      t.keys[place] = (t.keys[place] ?? 0) + 1;
    } else if (what == buttonDown && !locked) {
      final i = switch (detail) { 1 => 0, 3 => 1, 2 => 2, 8 => 3, 4 || 5 => 4, 9 => 5, _ => -1 };
      if (i >= 0) _of(dev, false).c[i]++;
    }
  }

  Tally _of(int dev, bool keyboard) {
    dirty = true;
    final name = names[dev] ?? (keyboard ? 'Keyboard' : 'Mouse');
    // Some devices are both; their keys and clicks are kept apart.
    final id = 'linux:${keyboard ? 'keys' : 'mouse'}:$name';
    return (counted[id] ??= (kindByName(name, keyboard: keyboard), Tally())).$2;
  }
}

/// The answer to "which devices are there": number -> name.
Map<int, String> readDevices(Uint8List r) {
  final d = ByteData.sublistView(r), out = <int, String>{};
  var at = 32;
  for (var i = d.getUint16(8, Endian.host); i > 0 && at + 12 <= r.length; i--) {
    final id = d.getUint16(at, Endian.host), parts = d.getUint16(at + 6, Endian.host), len = d.getUint16(at + 8, Endian.host);
    at += 12;
    if (at + len > r.length) break;
    out[id] = utf8.decode(r.sublist(at, at + len), allowMalformed: true).trim();
    at += (len + 3) & ~3;
    for (var p = 0; p < parts && at + 4 <= r.length; p++) {
      at += d.getUint16(at + 2, Endian.host) * 4;
    }
  }
  return out;
}

/// The bodies of the three questions (the first 4 bytes of each are filled in by the library).
Uint8List askVersion() => (ByteData(8)
      ..setUint16(4, 2, Endian.host)
      ..setUint16(6, 2, Endian.host))
    .buffer
    .asUint8List();
Uint8List askDevices() => ByteData(8).buffer.asUint8List(); // device 0: all of them
Uint8List askEvents(int root) => (ByteData(28)
      ..setUint32(4, root, Endian.host)
      ..setUint16(8, 2, Endian.host) // two lists follow
      ..setUint16(12, 1, Endian.host) // for the keyboard and the pointer as a whole ...
      ..setUint16(14, 1, Endian.host)
      ..setUint8(16 + 1, 1 << (InputBook.keyDown - 8) | 1 << (InputBook.keyUp - 8) | 1 << (InputBook.buttonDown - 8))
      ..setUint16(20, 0, Endian.host) // ... and for every device: when one comes or goes
      ..setUint16(22, 1, Endian.host)
      ..setUint8(24 + 1, 1 << (InputBook.changed - 8)))
    .buffer
    .asUint8List();

final class _Iter extends Struct {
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

typedef _Ptr = Pointer<Void>;

/// Its own line to the screen, so that these events never mix with the other questions Satas asks.
class InputListener {
  final DynamicLibrary _x;
  final _Ptr _c;
  final int _root;
  final Pointer<_Ext> _ext;
  int _major = 0;
  final book = InputBook();
  InputListener._(this._x, this._c, this._root, this._ext);

  static final _free = DynamicLibrary.process().lookupFunction<Void Function(Pointer), void Function(Pointer)>('free');

  late final _hasExt = _x.lookupFunction<Pointer<Uint8> Function(_Ptr, Pointer<_Ext>), Pointer<Uint8> Function(_Ptr, Pointer<_Ext>)>('xcb_get_extension_data');
  late final _sendReq = _x.lookupFunction<Uint32 Function(_Ptr, Int32, Pointer<_Iovec>, Pointer<_Req>), int Function(_Ptr, int, Pointer<_Iovec>, Pointer<_Req>)>('xcb_send_request');
  late final _wait = _x.lookupFunction<Pointer<Uint8> Function(_Ptr, Uint32, Pointer<_Ptr>), Pointer<Uint8> Function(_Ptr, int, Pointer<_Ptr>)>('xcb_wait_for_reply');
  late final _poll = _x.lookupFunction<Pointer<Uint8> Function(_Ptr), Pointer<Uint8> Function(_Ptr)>('xcb_poll_for_event');
  late final _error = _x.lookupFunction<Int32 Function(_Ptr), int Function(_Ptr)>('xcb_connection_has_error');
  late final _bye = _x.lookupFunction<Void Function(_Ptr), void Function(_Ptr)>('xcb_disconnect');

  /// Null when there is no X11 screen, or it does not know XInput 2.
  static InputListener? start() {
    if ((Platform.environment['DISPLAY'] ?? '').isEmpty) return null;
    InputListener? l;
    try {
      final x = DynamicLibrary.open('libxcb.so.1');
      final c = x.lookupFunction<_Ptr Function(Pointer<Utf8>, Pointer<Int32>), _Ptr Function(Pointer<Utf8>, Pointer<Int32>)>('xcb_connect')(nullptr, nullptr);
      if (x.lookupFunction<Int32 Function(_Ptr), int Function(_Ptr)>('xcb_connection_has_error')(c) != 0) {
        x.lookupFunction<Void Function(_Ptr), void Function(_Ptr)>('xcb_disconnect')(c);
        return null;
      }
      final setup = x.lookupFunction<_Ptr Function(_Ptr), _Ptr Function(_Ptr)>('xcb_get_setup')(c);
      final it = x.lookupFunction<_Iter Function(_Ptr), _Iter Function(_Ptr)>('xcb_setup_roots_iterator')(setup);
      l = InputListener._(x, c, it.data.cast<Uint32>().value, calloc<_Ext>()..ref.name = 'XInputExtension'.toNativeUtf8());
      if (l._listen()) return l;
    } catch (_) {}
    l?.stop();
    return null;
  }

  bool _listen() {
    final e = _hasExt(_c, _ext);
    if (e == nullptr || e[8] == 0) return false;
    _major = e[9];
    final v = _ask(47, askVersion());
    if (v == null || ByteData.sublistView(v).getUint16(8, Endian.host) < 2) return false;
    _ask(46, askEvents(_root), answer: false);
    return _devices(); // its answer also shows that the question before it arrived
  }

  bool _devices() {
    final r = _ask(48, askDevices());
    if (r != null) book.names = readDevices(r);
    return r != null;
  }

  Uint8List? _ask(int opcode, Uint8List body, {bool answer = true}) {
    return using((a) {
      final b = a<Uint8>(body.length)..asTypedList(body.length).setAll(0, body);
      final v = a<_Iovec>(4); // the library uses the two places before the first itself
      (v + 2).ref
        ..base = b.cast()
        ..len = body.length;
      (v + 3).ref
        ..base = nullptr
        ..len = 0;
      final req = a<_Req>()
        ..ref.count = 2
        ..ref.ext = _ext
        ..ref.opcode = opcode
        ..ref.isvoid = answer ? 0 : 1;
      final n = _sendReq(_c, answer ? 1 : 0, v + 2, req);
      if (!answer) return null;
      final err = a<_Ptr>();
      final r = _wait(_c, n, err);
      if (err.value != nullptr) _free(err.value);
      if (r == nullptr) return null;
      final out = Uint8List.fromList(r.asTypedList(32 + 4 * (r + 4).cast<Uint32>().value));
      _free(r);
      return out;
    });
  }

  /// Takes in everything that happened since the last time. False: the screen is gone, or it refused.
  bool look({bool locked = false}) {
    var again = false;
    while (true) {
      final e = _poll(_c);
      if (e == nullptr) break;
      final head = Uint8List.fromList(e.asTypedList(32));
      _free(e);
      if (head[0] == 0 && head[10] == _major) return false;
      if (head[0] & 0x7f != 35 || head[1] != _major) continue;
      if (ByteData.sublistView(head).getUint16(8, Endian.host) == InputBook.changed) {
        again = true;
      } else {
        // a device that was plugged in a moment ago
        if (again || !book.names.containsKey(ByteData.sublistView(head).getUint16(20, Endian.host))) _devices();
        again = false;
        book.add(head, locked: locked);
      }
    }
    if (again) _devices();
    return _error(_c) == 0;
  }

  void stop() {
    _bye(_c);
    calloc.free(_ext.ref.name);
    calloc.free(_ext);
  }
}
