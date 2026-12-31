// Key and click counter. The background recorder counts (windows/runner/input_counter.cpp); this file saves
// the numbers and adds them up. Kept for ever, one file a month: %LOCALAPPDATA%\Satas\usage\clicks-YYYY-MM.json.
// Saved: how many times each key and button was pressed, per device, day and hour of the day. Never saved: the
// order of the keys or anything that was typed.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'tracker.dart' show usageDir;

enum ClickKind { laptopKeyboard, externalKeyboard, mouse, touchpad, software }

extension ClickKindText on ClickKind {
  String get label => const ['Laptop keyboard', 'External keyboard', 'Mouse', 'Touchpad', 'On-screen / typed by apps'][index];
  bool get isKeyboard => this == ClickKind.laptopKeyboard || this == ClickKind.externalKeyboard || this == ClickKind.software;
}

/// keyboards: [0] keys. mice: left, right, middle, 4th button, wheel steps, 5th button;
/// touchpads also: left pressed, left tapped, right pressed, right tapped.
typedef Counts = List<int>;
const _n = 12;
Counts _zero() => List.filled(_n, 0);
Counts _counts(Object? v) => v is List ? [for (var i = 0; i < _n; i++) i < v.length ? (v[i] as num).toInt() : 0] : _zero();

/// Wheel steps are shown but are not clicks; 6-9 only say how the left and right clicks were made.
int clicksOf(Counts c) => c[0] + c[1] + c[2] + c[3] + c[5];

/// What one device did in one day (or in any stretch of time).
class Tally {
  Counts c;
  final Map<int, int> keys; // place on the keyboard -> presses
  final Map<int, int> hours; // hour of the day -> presses
  Tally([Counts? c, Map<int, int>? keys, Map<int, int>? hours])
      : c = c ?? _zero(),
        keys = keys ?? {},
        hours = hours ?? {};

  int get clicks => clicksOf(c);

  void add(Tally o) {
    c = [for (var i = 0; i < _n; i++) c[i] + o.c[i]];
    o.keys.forEach((k, v) => keys[k] = (keys[k] ?? 0) + v);
    o.hours.forEach((k, v) => hours[k] = (hours[k] ?? 0) + v);
  }

  static Map<int, int> _ints(Object? m) => m is Map ? m.map((k, v) => MapEntry(int.parse('$k'), (v as num).toInt())) : {};
  factory Tally.from(Object? j) => j is Map ? Tally(_counts(j['c']), _ints(j['k']), _ints(j['h'])) : Tally(_counts(j));
  Map<String, dynamic> toJson() => {'c': c, if (keys.isNotEmpty) 'k': keys.map((k, v) => MapEntry('$k', v)), if (hours.isNotEmpty) 'h': hours.map((k, v) => MapEntry('$k', v))};

  Tally minus(Tally? o) => o == null
      ? this
      : Tally([for (var i = 0; i < _n; i++) math.max(0, c[i] - o.c[i])], {
          for (final e in keys.entries)
            if (e.value > (o.keys[e.key] ?? 0)) e.key: e.value - (o.keys[e.key] ?? 0),
        });
  bool get empty => c.every((x) => x == 0);
}

/// A name that is only this Satas data folder's, so a test copy never mixes with the real one.
String _scope() {
  var h = 0x811c9dc5;
  for (final u in usageDir.path.toLowerCase().codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

class _Native {
  static final _exe = DynamicLibrary.executable();
  static final bool ok = _exe.providesSymbol('SatasInputView') && _exe.providesSymbol('SatasOnly');
  static final only = _exe.lookupFunction<Int32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('SatasOnly');
  static final start = _exe.lookupFunction<Int32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('SatasInputStart');
  static final stop = _exe.lookupFunction<Void Function(), void Function()>('SatasInputStop');
  static final view = _exe.lookupFunction<Pointer<Uint8> Function(Pointer<Utf16>), Pointer<Uint8> Function(Pointer<Utf16>)>('SatasInputView');
  static final name = 'Local\\SatasInput2-${_scope()}'.toNativeUtf16();
}

/// True when no other recorder works on this data folder. Windows keeps the answer until this process ends.
bool onlyRecorder() {
  if (!_Native.ok) return true;
  return using((a) => _Native.only('Local\\SatasRecorder-${_scope()}'.toNativeUtf16(allocator: a))) == 1;
}

/// Is a recorder working on this data folder?
bool recorderRuns() {
  if (!DynamicLibrary.executable().providesSymbol('SatasExists')) return true;
  final f = DynamicLibrary.executable().lookupFunction<Int32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('SatasExists');
  return using((a) => f('Local\\SatasRecorder-${_scope()}'.toNativeUtf16(allocator: a))) == 1;
}

/// What was counted since the recorder started: (session number, device -> (kind, tally)).
(int, Map<String, (int, Tally)>)? _readNative() {
  if (!_Native.ok) return null;
  final p = _Native.view(_Native.name);
  if (p == nullptr) return null;
  const head = 24, size = 1384;
  final d = ByteData.sublistView(p.asTypedList(head + size * 24));
  final n = math.min(d.getUint32(16, Endian.little), 24);
  final out = <String, (int, Tally)>{};
  for (var i = 0; i < n; i++) {
    final o = head + i * size;
    final keys = <int, int>{};
    for (var k = 0; k < 256; k++) {
      final v = d.getInt32(o + 360 + k * 4, Endian.little);
      if (v > 0) keys[k] = v;
    }
    out[(p + o).cast<Utf16>().toDartString()] = (
      d.getUint32(o + 256, Endian.little),
      Tally([for (var k = 0; k < _n; k++) d.getInt64(o + 264 + k * 8, Endian.little)], keys),
    );
  }
  return (d.getInt64(8, Endian.little), out);
}

File _monthFile(DateTime d) => File('${usageDir.path}\\clicks-${dayOf(d).substring(0, 7)}.json');
File get _old => File('${usageDir.path}\\clicks.json'); // version 0.3: one file for everything
File get _edits => File('${usageDir.path}\\clicks_edit.json');
File get _off => File('${usageDir.path}\\.noclicks');

Map<String, dynamic> _json(File f) {
  try {
    return (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
  } catch (_) {
    return {};
  }
}

void _write(File f, Object j) {
  usageDir.createSync(recursive: true);
  final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode(j), flush: true);
  tmp.renameSync(f.path);
}

/// "2026-12-20"
String dayOf(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// The recorder's side.
class ClickRecorder {
  static bool _running = false;
  static var _saved = <String, Tally>{};

  /// Keys and clicks of today as last saved, for the icon near the clock: (day, how many).
  static (String, int)? today;
  static bool get on => !_off.existsSync();

  static void set(bool v) {
    usageDir.createSync(recursive: true);
    if (v) {
      if (_off.existsSync()) _off.deleteSync();
    } else {
      _off.writeAsStringSync('off');
    }
  }

  /// Called by the recorder every few seconds: follows the switch, and saves when asked.
  static void tick({required bool save}) {
    if (!_Native.ok) return;
    if (on && !_running) {
      _saved = {};
      _running = _Native.start(_Native.name) == 1;
    } else if (!on && _running) {
      _save();
      _Native.stop();
      _running = false;
    } else if (_running && save) {
      _save();
    }
  }

  static void _save() {
    final n = _readNative();
    if (n == null) return;
    // Adds only what is new to what the file says now, so a restored backup is never overwritten.
    final add = <String, Tally>{};
    n.$2.forEach((name, v) {
      final diff = v.$2.minus(_saved[name]);
      if (!diff.empty) add[name] = diff;
    });
    if (add.isEmpty) return;
    final now = DateTime.now(), file = _monthFile(now);
    final j = _json(file);
    if (j.isEmpty && file.existsSync() && file.lengthSync() > 0) {
      file.copySync('${file.path}.damaged-${now.millisecondsSinceEpoch}'); // keep it, start a new one
    }
    final days = (j['days'] as Map?) ?? {}, devices = (j['devices'] as Map?) ?? {};
    final today = (days[dayOf(now)] as Map?) ?? {};
    add.forEach((name, t) {
      t.hours[now.hour] = t.clicks;
      today[name] = (Tally.from(today[name])..add(t)).toJson();
      devices[name] = {'kind': n.$2[name]!.$1};
    });
    days[dayOf(now)] = today;
    _write(file, {
      'days': days,
      'devices': devices,
      'session': n.$1,
      'snap': {for (final e in n.$2.entries) e.key: e.value.$2.toJson()},
    });
    _saved = {for (final e in n.$2.entries) e.key: e.value.$2};
    ClickRecorder.today = (dayOf(now), today.entries.fold(0, (a, e) => a + realOnly('${e.key}', e.value).clicks));
  }
}

/// The saved numbers of a device. Until 0.11.1 the counter also took keys that no keyboard has: docks and shortcut tools
/// send them to come to the front, and nobody pressed them. They stay in the file, but are not shown.
Tally realOnly(String device, Object? saved) {
  final t = Tally.from(saved);
  final ghosts = device == 'software' ? t.keys.remove(0) ?? 0 : 0;
  if (ghosts > 0) {
    final all = t.c[0];
    t.c[0] = math.max(0, all - ghosts);
    if (all > 0) t.hours.updateAll((_, v) => (v * t.c[0] / all).round());
  }
  return t;
}

class ClickDevice {
  final String id;
  final ClickKind kind;
  final Tally total, today;
  ClickDevice(this.id, this.kind, this.total, this.today);

  /// "\\?\HID#VID_046D&PID_C52B…" -> "USB 046D:C52B"
  String get model {
    final m = RegExp(r'VID[_&]([0-9A-F]+).*?PID[_&]([0-9A-F]+)', caseSensitive: false).firstMatch(id);
    if (m != null) return '${id.contains('{0000') ? 'Bluetooth' : 'USB'} ${m[1]}:${m[2]}'.toUpperCase();
    return id.contains('ACPI#') ? 'Built in' : (id == 'software' ? 'No device' : (id == 'touchpad' ? 'Built in' : 'Device'));
  }
}

typedef _Days = Map<String, Map<String, Tally>>;

/// The window's side: saved numbers + what was counted since the last save.
class ClickStats {
  final List<ClickDevice> devices;
  final _Days days; // date -> device -> numbers
  final Map<ClickKind, int> fix; // what the user added or took away by editing
  final bool counting;
  ClickStats._(this.devices, this.days, this.fix, this.counting);

  DateTime? get since => days.isEmpty ? null : DateTime.tryParse(days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b));

  ClickKind? kindOf(String device) => devices.where((d) => d.id == device).firstOrNull?.kind;
  int counted(ClickKind k) => devices.where((d) => d.kind == k).fold(0, (a, d) => a + d.total.clicks);
  int total(ClickKind k) => math.max(0, counted(k) + (fix[k] ?? 0));
  int today(ClickKind k) => devices.where((d) => d.kind == k).fold(0, (a, d) => a + d.today.clicks);
  int get all => ClickKind.values.fold(0, (a, k) => a + total(k));
  int get allToday => ClickKind.values.fold(0, (a, k) => a + today(k));
  int onDay(String day) => (days[day]?.values ?? const <Tally>[]).fold(0, (a, t) => a + t.clicks);

  /// Everything one kind of device did, from [from] to [to] (dates, both included; null = all time).
  Tally sum(ClickKind k, {String? from, String? to}) {
    final out = Tally();
    for (final e in days.entries) {
      if ((from != null && e.key.compareTo(from) < 0) || (to != null && e.key.compareTo(to) > 0)) continue;
      e.value.forEach((dev, t) {
        if (kindOf(dev) == k) out.add(t);
      });
    }
    return out;
  }

  static final _months = <String, (DateTime, Map<String, dynamic>)>{};
  static _Days _base = {};
  static Map<String, Tally> _totals = {};
  static Map<String, int> _kinds = {};
  static Map<String, dynamic> _edit = {}, _last = {};
  static String _stamp = '';

  static void _load() {
    final files = [
      if (_old.existsSync()) _old,
      if (usageDir.existsSync()) ...usageDir.listSync().whereType<File>().where((f) => RegExp(r'clicks-\d{4}-\d\d\.json$').hasMatch(f.path)),
    ]..sort((a, b) => a.path.compareTo(b.path));
    final stamps = {for (final f in files) f.path: f.statSync().modified};
    final edit = _edits.statSync().modified;
    final stamp = '${stamps.values.join()}$edit';
    if (stamp == _stamp) return;
    _edit = _json(_edits);
    _base = {};
    _totals = {};
    _kinds = {};
    _last = {};
    for (final f in files) {
      var m = _months[f.path];
      if (m == null || m.$1 != stamps[f.path]) {
        final j = _json(f);
        // the recorder may be writing at this very moment: keep what was read before
        m = (stamps[f.path]!, j.isEmpty && m != null ? m.$2 : j);
        _months[f.path] = m;
      }
      for (final d in ((m.$2['devices'] as Map?) ?? {}).entries) {
        _kinds['${d.key}'] = ((d.value as Map)['kind'] as num).toInt();
      }
      for (final d in ((m.$2['days'] as Map?) ?? {}).entries) {
        for (final x in (d.value as Map).entries) {
          final t = realOnly('${x.key}', x.value);
          ((_base['${d.key}'] ??= {})['${x.key}'] ??= Tally()).add(t);
          (_totals['${x.key}'] ??= Tally()).add(t);
        }
      }
      if (f.path != _old.path) _last = m.$2;
    }
    _stamp = stamp;
  }

  static ClickStats read() {
    _load();
    final now = dayOf(DateTime.now());
    final kinds = {..._kinds}, totals = {..._totals}, today = {...?_base[now]};
    // counted since the last save
    final n = _readNative();
    if (n != null) {
      final snap = _last['session'] == n.$1 ? ((_last['snap'] as Map?) ?? {}) : {};
      n.$2.forEach((name, v) {
        kinds[name] = v.$1;
        final diff = v.$2.minus(snap[name] == null ? null : Tally.from(snap[name]));
        if (diff.empty) return;
        totals[name] = Tally()
          ..add(totals[name] ?? Tally())
          ..add(diff);
        today[name] = Tally()
          ..add(today[name] ?? Tally())
          ..add(diff);
      });
    }
    final moved = (_edit['kinds'] as Map?) ?? {};
    return ClickStats._(
      [
        for (final k in kinds.entries)
          ClickDevice(k.key, ClickKind.values[(((moved[k.key] ?? k.value) as num).toInt() - 1).clamp(0, 4)], totals[k.key] ?? Tally(), today[k.key] ?? Tally()),
      ],
      {..._base, if (today.isNotEmpty) now: today},
      {for (final f in ((_edit['fix'] as Map?) ?? {}).entries) ClickKind.values.byName('${f.key}'): (f.value as num).toInt()},
      n != null && ClickRecorder.on,
    );
  }

  /// Makes the total of [k] show [value]. What was really counted stays in the file.
  void setTotal(ClickKind k, int value) {
    final e = _json(_edits);
    e['fix'] = {...((e['fix'] as Map?) ?? {}), k.name: value - counted(k)};
    _write(_edits, e);
  }

  /// Back to exactly what was counted.
  static void clearEdits() {
    final e = _json(_edits)..remove('fix');
    _write(_edits, e);
  }

  /// "This is my external keyboard": when the guess was wrong.
  static void setKind(String device, ClickKind k) {
    final e = _json(_edits);
    e['kinds'] = {...((e['kinds'] as Map?) ?? {}), device: k.index + 1};
    _write(_edits, e);
  }
}

/// Names of the keys by their place (US keyboard).
const keyNames = <int, String>{
  0x01: 'Esc', 0x3B: 'F1', 0x3C: 'F2', 0x3D: 'F3', 0x3E: 'F4', 0x3F: 'F5', 0x40: 'F6', 0x41: 'F7', 0x42: 'F8', 0x43: 'F9', 0x44: 'F10', 0x57: 'F11', 0x58: 'F12', //
  0x29: '`', 0x02: '1', 0x03: '2', 0x04: '3', 0x05: '4', 0x06: '5', 0x07: '6', 0x08: '7', 0x09: '8', 0x0A: '9', 0x0B: '0', 0x0C: '-', 0x0D: '=', 0x0E: 'Backspace',
  0x0F: 'Tab', 0x10: 'Q', 0x11: 'W', 0x12: 'E', 0x13: 'R', 0x14: 'T', 0x15: 'Y', 0x16: 'U', 0x17: 'I', 0x18: 'O', 0x19: 'P', 0x1A: '[', 0x1B: ']', 0x2B: '\\',
  0x3A: 'Caps', 0x1E: 'A', 0x1F: 'S', 0x20: 'D', 0x21: 'F', 0x22: 'G', 0x23: 'H', 0x24: 'J', 0x25: 'K', 0x26: 'L', 0x27: ';', 0x28: "'", 0x1C: 'Enter',
  0x2A: 'Shift', 0x2C: 'Z', 0x2D: 'X', 0x2E: 'C', 0x2F: 'V', 0x30: 'B', 0x31: 'N', 0x32: 'M', 0x33: ',', 0x34: '.', 0x35: '/', 0x36: 'Shift right', 0x56: '< >',
  0x1D: 'Ctrl', 0xDB: 'Win', 0x38: 'Alt', 0x39: 'Space', 0xB8: 'Alt right', 0xDC: 'Win right', 0xDD: 'Menu', 0x9D: 'Ctrl right',
  0xC8: 'Up', 0xD0: 'Down', 0xCB: 'Left', 0xCD: 'Right', 0xD2: 'Insert', 0xD3: 'Delete', 0xC7: 'Home', 0xCF: 'End', 0xC9: 'Page up', 0xD1: 'Page down',
  0xB7: 'Print screen', 0x46: 'Scroll lock', 0x7F: 'Pause', 0xC6: 'Break', 0x54: 'SysRq',
  0x45: 'Num lock', 0xC5: 'Num lock', 0xB5: 'Num /', 0x37: 'Num *', 0x4A: 'Num -', 0x4E: 'Num +', 0x9C: 'Num enter', 0x53: 'Num .',
  0x52: 'Num 0', 0x4F: 'Num 1', 0x50: 'Num 2', 0x51: 'Num 3', 0x4B: 'Num 4', 0x4C: 'Num 5', 0x4D: 'Num 6', 0x47: 'Num 7', 0x48: 'Num 8', 0x49: 'Num 9',
  0xA0: 'Mute', 0xAE: 'Volume down', 0xB0: 'Volume up', 0xA2: 'Play / pause', 0x99: 'Next', 0x90: 'Previous', 0xA4: 'Stop', 0xA1: 'Calculator',
  0xB2: 'Browser home', 0xE5: 'Search', 0xE6: 'Favourites', 0xE7: 'Refresh', 0xE9: 'Forward', 0xEA: 'Back', 0xEB: 'My PC', 0xEC: 'Mail', 0xED: 'Media',
  0x64: 'F13', 0x65: 'F14', 0x66: 'F15', 0x67: 'F16', 0x68: 'F17', 0x69: 'F18', 0x6A: 'F19', 0x6B: 'F20', 0x6C: 'F21', 0x6D: 'F22', 0x6E: 'Copilot / F23', 0x76: 'F24',
  0xF0: 'Brightness down', 0xF1: 'Brightness up', 0xF2: 'Airplane mode', 0xF3: 'Microphone off', 0xF4: 'Keyboard light', 0xF5: 'Language', 0xF6: 'Special key', 0xDF: 'Sleep', 0xDE: 'Power',
  0xF7: 'Letter from an app', 0x00: 'Other',
};
String keyName(int code) => keyNames[code] ?? 'Key $code';
