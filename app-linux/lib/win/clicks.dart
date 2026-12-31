// Key and click counter. The background recorder counts (input_x11.dart); this file saves the numbers and adds them up.
// Kept for ever, one file a month: usage/clicks-YYYY-MM.json, the same as on Windows, so a backup from there goes on.
// Saved: how many times each key and button was pressed, per device, day and hour of the day. Never saved: the order of
// the keys or anything that was typed. Works on X11; on Wayland no program is told about keys in other windows.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart' show usageDir;
import '../core/safe_file.dart';
import 'input_x11.dart';
import 'windows.dart' show Windows;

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

File get _old => File('${usageDir.path}/clicks.json'); // version 0.3: one file for everything
File get _edits => File('${usageDir.path}/clicks_edit.json');
File get _off => File('${usageDir.path}/.noclicks');
File _monthFile(DateTime d) => File('${usageDir.path}/clicks-${dayOf(d).substring(0, 7)}.json');

/// The numbers since the last save, for the open window. In the computer's memory ($XDG_RUNTIME_DIR), never on the disk;
/// only this account can read it. Null when this PC has no such place: then the window shows what is saved.
File? get _live {
  final d = Platform.environment['XDG_RUNTIME_DIR'] ?? '';
  if (!d.startsWith('/') || !Directory(d).existsSync()) return null;
  var h = 0x811c9dc5; // one per data folder, so a test copy never mixes with the real one
  for (final u in usageDir.path.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0xffffffff;
  }
  return File('$d/satas-clicks-${h.toRadixString(16)}.json');
}

Map<String, dynamic> _json(File f) {
  try {
    return (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
  } catch (_) {
    return {};
  }
}

void _write(File f, Object j) {
  usageDir.createSync(recursive: true);
  saveText(f, jsonEncode(j), flush: true);
}

/// "2026-12-20"
String dayOf(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// The recorder's side.
class ClickRecorder {
  static InputListener? _in;
  static var _saved = <String, Tally>{};
  static int _session = 0, _wait = 0;
  static bool get on => !_off.existsSync();

  /// Why nothing can be counted on this desktop, or null when it can.
  static String? get whyNot => Windows.wayland
      ? 'Your desktop runs on Wayland, which tells no app about keys and clicks in other windows. Choose the "Xorg" or "X11" session on the sign-in screen (if it has one) to count them.'
      : (Platform.environment['DISPLAY'] ?? '').isEmpty
          ? 'No screen was found.'
          : null;

  static void set(bool v) {
    usageDir.createSync(recursive: true);
    if (v) {
      if (_off.existsSync()) _off.deleteSync();
    } else {
      _off.writeAsStringSync('off');
    }
  }

  /// Called by the recorder every second: takes in what happened, follows the switch, and saves when asked.
  static void tick({required bool save, bool locked = false}) {
    if (_in != null) {
      final fine = _in!.look(locked: locked);
      if (_in!.book.dirty) _tell();
      if (!on || !fine) {
        try {
          _save();
        } finally {
          _in!.stop();
          _in = null;
          _wait = 30; // a screen that went away: asked again in half a minute
          _forget();
        }
      } else if (save) {
        _save();
      }
    } else if (_wait > 0) {
      _wait--;
    } else if (on && whyNot == null) {
      _in = InputListener.start();
      _saved = {};
      _session = DateTime.now().microsecondsSinceEpoch;
      _in == null ? _wait = 60 : _tell();
    }
  }

  /// The recorder ends.
  static void quit() {
    tick(save: true);
    _forget();
  }

  static void _forget() {
    try {
      _live?.deleteSync();
    } catch (_) {}
  }

  static void _tell() {
    _in!.book.dirty = false;
    final f = _live;
    if (f == null) return;
    try {
      final t = File('${f.path}.new')
        ..writeAsStringSync(jsonEncode({
          'pid': pid,
          'session': _session,
          'devices': {for (final e in _in!.book.counted.entries) e.key: {'kind': e.value.$1.index + 1, ...e.value.$2.toJson()}},
        }));
      t.renameSync(f.path);
    } catch (_) {}
  }

  static void _save() => _saved = saveClicks(_in!.book.counted, _saved, _session, DateTime.now());
}

/// Adds what is new since [saved] to the file of this month, and returns what is saved now. Adding to what the file says
/// keeps a restored backup.
Map<String, Tally> saveClicks(Map<String, (ClickKind, Tally)> counted, Map<String, Tally> saved, int session, DateTime now) {
  final add = <String, Tally>{};
  counted.forEach((name, v) {
    final diff = v.$2.minus(saved[name]);
    if (!diff.empty) add[name] = diff;
  });
  if (add.isEmpty) return saved;
  final file = _monthFile(now);
  final j = readKept(file, (j) => j) ?? {}; // throws while the file cannot be read: the numbers wait for the next save
  final days = (j['days'] as Map?) ?? {}, devices = (j['devices'] as Map?) ?? {};
  final today = (days[dayOf(now)] as Map?) ?? {};
  add.forEach((name, t) {
    t.hours[now.hour] = t.clicks;
    today[name] = (Tally.from(today[name])..add(t)).toJson();
    devices[name] = {'kind': counted[name]!.$1.index + 1};
  });
  days[dayOf(now)] = today;
  final snap = {for (final e in counted.entries) e.key: e.value.$2.toJson()};
  _write(file, {'days': days, 'devices': devices, 'session': session, 'snap': snap});
  return {for (final e in snap.entries) e.key: Tally.from(e.value)};
}

/// What the recorder counted since it started: (session number, device -> (kind, tally)). Null when none runs.
(int, Map<String, (int, Tally)>)? _readLive() {
  try {
    final j = jsonDecode(_live!.readAsStringSync()) as Map;
    if (!Directory('/proc/${j['pid']}').existsSync()) return null;
    return (j['session'] as int, {for (final e in (j['devices'] as Map).entries) '${e.key}': ((e.value as Map)['kind'] as int, Tally.from(e.value))});
  } catch (_) {
    return null;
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
    if (id.startsWith('linux:')) return id.split(':').skip(2).join(':');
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
    final n = _readLive();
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
