// Key and click counter. macOS keeps a total of all keys and clicks since you signed in; the recorder looks at it every few
// seconds and writes down how much it grew. WHICH key was pressed is never known to Satas: only "how many".
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart' show usageDir;
import '../core/store.dart';
import 'native.dart' show eventCount;
import 'system.dart' show laptop;
import 'tracker.dart' show Tracker;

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

/// The recorder's side: adds what was typed and clicked since the last look.
class ClickCounter {
  static List<int>? _was; // keys, left, right, other buttons, wheel
  static final _today = <String, Tally>{};
  static DateTime _saved = DateTime.now();
  static String _day = '';

  static void tick() {
    final now = [for (final t in const [10, 1, 3, 25, 22]) eventCount(t)], was = _was;
    _was = now;
    if (was == null) return;
    final t = DateTime.now(), day = dayOf(t);
    if (_day != day && _day.isNotEmpty) save();
    _day = day;
    // after signing out the totals start again from zero
    final d = [for (var i = 0; i < 5; i++) now[i] >= was[i] ? now[i] - was[i] : now[i]];
    void add(String dev, Counts c) {
      final n = clicksOf(c);
      if (n + c[4] == 0) return;
      (_today[dev] ??= Tally()).add(Tally(c, {}, n == 0 ? {} : {t.hour: n}));
    }

    add('mac-keys', _zero()..[0] = d[0]);
    add('mac-pointer', _zero()
      ..[0] = d[1]
      ..[1] = d[2]
      ..[2] = d[3]
      ..[4] = d[4]);
    if (t.difference(_saved).inSeconds >= 60) save();
  }

  /// Writes to the file of the month.
  static void save() {
    _saved = DateTime.now();
    if (!Store.flagOf('clicks_on', def: true)) _today.clear();
    if (_today.isEmpty || _day.isEmpty) return;
    final f = File('${usageDir.path}/clicks-${_day.substring(0, 7)}.json'), j = _json(f);
    if (j.isEmpty && f.existsSync() && f.lengthSync() > 2) return; // cannot be read just now: try again in a minute
    final kinds = (j['devices'] as Map?) ?? {}, days = (j['days'] as Map?) ?? {}, mine = (days[_day] as Map?) ?? {};
    for (final e in _today.entries) {
      final kind = e.key == 'mac-keys' ? (laptop ? ClickKind.laptopKeyboard : ClickKind.externalKeyboard) : (laptop ? ClickKind.touchpad : ClickKind.mouse);
      kinds.putIfAbsent(e.key, () => {'kind': kind.index + 1});
      mine[e.key] = (Tally.from(mine[e.key] ?? const [])..add(e.value)).toJson();
    }
    days[_day] = mine;
    _write(f, {...j, 'devices': kinds, 'days': days});
    _today.clear();
  }
}

/// "2026-12-20"
String dayOf(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

class ClickDevice {
  final String id;
  final ClickKind kind;
  final Tally total, today;
  ClickDevice(this.id, this.kind, this.total, this.today);

  /// "/?\HID#VID_046D&PID_C52B…" -> "USB 046D:C52B"
  String get model {
    final m = RegExp(r'VID[_&]([0-9A-F]+).*?PID[_&]([0-9A-F]+)', caseSensitive: false).firstMatch(id);
    if (m != null) return '${id.contains('{0000') ? 'Bluetooth' : 'USB'} ${m[1]}:${m[2]}'.toUpperCase();
    if (id.startsWith('mac-')) return 'This Mac';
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
  static Map<String, dynamic> _edit = {};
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
          final t = Tally.from(x.value);
          ((_base['${d.key}'] ??= {})['${x.key}'] ??= Tally()).add(t);
          (_totals['${x.key}'] ??= Tally()).add(t);
        }
      }
    }
    _stamp = stamp;
  }

  static ClickStats read() {
    _load();
    final now = dayOf(DateTime.now());
    final kinds = {..._kinds}, totals = {..._totals}, today = {...?_base[now]};
    final moved = (_edit['kinds'] as Map?) ?? {};
    return ClickStats._(
      [
        for (final k in kinds.entries)
          ClickDevice(k.key, ClickKind.values[(((moved[k.key] ?? k.value) as num).toInt() - 1).clamp(0, 4)], totals[k.key] ?? Tally(), today[k.key] ?? Tally()),
      ],
      {..._base, if (today.isNotEmpty) now: today},
      {for (final f in ((_edit['fix'] as Map?) ?? {}).entries) ClickKind.values.byName('${f.key}'): (f.value as num).toInt()},
      Store.flagOf('clicks_on', def: true) && Tracker.on,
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
  0x0F: 'Tab', 0x10: 'Q', 0x11: 'W', 0x12: 'E', 0x13: 'R', 0x14: 'T', 0x15: 'Y', 0x16: 'U', 0x17: 'I', 0x18: 'O', 0x19: 'P', 0x1A: '[', 0x1B: ']', 0x2B: '/',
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
  0x00: 'Other',
};
String keyName(int code) => keyNames[code] ?? 'Key $code';
