// Battery, temperatures, disk and network counters: read once, no window needed. Pure Dart, so the recorder uses it too.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart';
import 'native.dart';
import 'ps.dart';

typedef BatteryNow = ({bool present, bool ac, bool charging, int full, int remain, int rate, int secs});

int? _micro(String dir, String name) => procInt('$dir/$name');

/// The battery now: mWh, and mW (+ goes in, - goes out).
BatteryNow readBattery() {
  final dirs = <String>[];
  try {
    for (final d in Directory('/sys/class/power_supply').listSync()) {
      if (readText('${d.path}/type') == 'Battery' && readText('${d.path}/scope') != 'Device' && readText('${d.path}/present') != '0') dirs.add(d.path);
    }
  } catch (_) {}
  final ac = onCharger();
  if (dirs.isEmpty) return (present: false, ac: ac, charging: false, full: 0, remain: 0, rate: 0, secs: -1);
  var full = 0.0, now = 0.0, rate = 0.0, charging = false;
  for (final d in dirs) {
    // some batteries count energy (µWh), others charge (µAh) that has to be multiplied by the volts
    final v = (_micro(d, 'voltage_now') ?? _micro(d, 'voltage_min_design') ?? 11400000) / 1e6;
    final vd = (_micro(d, 'voltage_min_design') ?? _micro(d, 'voltage_now') ?? 11400000) / 1e6;
    final ef = _micro(d, 'energy_full'), cf = _micro(d, 'charge_full');
    final f = ef != null ? ef / 1000 : (cf ?? 0) * vd / 1000;
    final en = _micro(d, 'energy_now'), cn = _micro(d, 'charge_now'), pc = _micro(d, 'capacity');
    full += f;
    now += en != null ? en / 1000 : (cn != null ? cn * vd / 1000 : f * (pc ?? 0) / 100);
    final p = _micro(d, 'power_now'), c = _micro(d, 'current_now');
    final w = (p != null ? p / 1000 : (c ?? 0) * v / 1000).abs();
    final st = readText('$d/status');
    if (st == 'Charging') {
      charging = true;
      rate += w;
    } else if (st == 'Discharging') {
      rate -= w;
    }
  }
  final secs = rate < -100 ? (now / -rate * 3600).round() : -1;
  return (present: true, ac: ac, charging: charging, full: full.round(), remain: now.round(), rate: rate.round(), secs: secs);
}

/// What the battery says about itself: made for how much, how often charged, by whom.
Map<String, dynamic>? batteryReport() {
  final d = batteryDir();
  if (d == null) return null;
  final vd = (_micro(d, 'voltage_min_design') ?? _micro(d, 'voltage_now') ?? 11400000) / 1e6;
  double? wh(String e, String c) {
    final a = _micro(d, 'energy_$e'), b = _micro(d, 'charge_$c');
    return a != null ? a / 1000 : (b != null ? b * vd / 1000 : null);
  }

  return {
    'id': readText('$d/model_name'),
    'maker': readText('$d/manufacturer'),
    'chem': readText('$d/technology'),
    'design': wh('full_design', 'full_design') ?? 0,
    'full': wh('full', 'full') ?? 0,
    'cycles': math.max(0, _micro(d, 'cycle_count') ?? 0),
    'volt': (_micro(d, 'voltage_now') ?? 0) / 1000, // millivolts
    'limit': _micro(d, 'charge_control_end_threshold'),
  };
}

// ---------------------------------------------------------------- who is on the internet

/// Bytes per program since the last look. A connection that ended in between is missed: the numbers are a good guess, not a bill.
class NetUse {
  final _before = <String, (int, int)>{};

  Future<Map<int, (int, int)>> step() async {
    final out = <int, (int, int)>{}, next = <String, (int, int)>{};
    final first = _before.isEmpty;
    final lines = (await runText('ss', ['-tuinpHO'], timeout: const Duration(seconds: 6))).split('\n');
    for (final l in lines) {
      final pid = int.tryParse(RegExp(r'pid=(\d+)').firstMatch(l)?[1] ?? '');
      final ends = RegExp(r'(\S+:\d+)\s+(\S+:\d+)\s').firstMatch(l);
      if (pid == null || ends == null || ends[2]!.startsWith('127.') || ends[2]!.startsWith('[::1]')) continue;
      int n(String k) => int.tryParse(RegExp('\\b$k:(\\d+)').firstMatch(l)?[1] ?? '') ?? 0;
      final now = (n('bytes_received'), math.max(n('bytes_acked'), n('bytes_sent'))), key = '$pid ${ends[1]} ${ends[2]}';
      next[key] = now;
      final was = _before[key] ?? (first ? now : (0, 0));
      final d = math.max(0, now.$1 - was.$1), u = math.max(0, now.$2 - was.$2);
      final had = out[pid] ?? (0, 0);
      out[pid] = (had.$1 + d, had.$2 + u);
    }
    _before
      ..clear()
      ..addAll(next);
    return out;
  }
}

/// Bytes received and sent by the real network cards (not virtual ones, which would count twice): per card.
Map<String, (int, int)> netCounters() {
  final out = <String, (int, int)>{};
  for (final l in (readProc('/proc/net/dev') ?? '').split('\n').skip(2)) {
    final at = l.indexOf(':');
    if (at < 0) continue;
    final name = l.substring(0, at).trim(), f = l.substring(at + 1).trim().split(RegExp(r'\s+'));
    if (name == 'lo' || f.length < 9 || !isRealCard(name)) continue;
    out[name] = (int.tryParse(f[0]) ?? 0, int.tryParse(f[8]) ?? 0);
  }
  return out;
}

final _real = <String, bool>{};

/// A card that is really in (or on) the PC, not one made by a VPN, Docker or a virtual machine.
bool isRealCard(String name) => _real[name] ??= FileSystemEntity.typeSync('/sys/class/net/$name/device') != FileSystemEntityType.notFound || RegExp(r'^(eth|wwan|usb)\d').hasMatch(name);

(int, int) netBytes() {
  var rx = 0, tx = 0;
  for (final v in netCounters().values) {
    rx += v.$1;
    tx += v.$2;
  }
  return (rx, tx);
}

// ---------------------------------------------------------------- temperatures

class Temp {
  final String name;
  final double c;
  const Temp(this.name, this.c);
}

/// Temperatures from the sensors Linux knows (hwmon). No helper program and no password needed.
class Temps {
  static double? cpu; // processor package, °C
  static double? ram;
  static double? cpuWatts; // what the processor chip uses
  static List<Temp> cpuParts = [], others = [];
  static double? board; // the mainboard's own sensor, when it really moves
  static bool connected = false;
  static final cpuHist = <double>[];
  static final boardSeen = <double>{};

  static Timer? _t;
  static int _users = 0;

  static void start() {
    if (_users++ > 0) return;
    _read();
    _t = Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  static void stop() {
    if (--_users > 0) return;
    _users = 0;
    _t?.cancel();
  }

  static Future<void> _read() async {
    await readOnce();
    if (cpu != null) {
      cpuHist.add(cpu!);
      if (cpuHist.length > 150) cpuHist.removeAt(0);
    }
  }

  static const _cpuChips = {'coretemp', 'k10temp', 'zenpower', 'cpu_thermal', 'cpu-thermal', 'fam15h_power', 'soc_thermal', 'cputemp', 'x86_pkg_temp'};
  static const _chipNames = {
    'nvme': 'NVMe SSD', 'drivetemp': 'Disk', 'amdgpu': 'Graphics chip', 'nouveau': 'Graphics chip', 'i915': 'Graphics chip', 'xe': 'Graphics chip', 'acpitz': 'Mainboard', 'iwlwifi_1': 'Wi-Fi card', //
    'ath11k_hwmon': 'Wi-Fi card', 'mt7921_phy0': 'Wi-Fi card', 'jc42': 'Memory', 'spd5118': 'Memory', 'pch_cannonlake': 'Chipset', 'thinkpad': 'ThinkPad', 'dell_smm': 'Dell', 'asus': 'ASUS', 'hp': 'HP', 'BAT0': 'Battery', 'BAT1': 'Battery',
  };

  static (int, DateTime)? _joules;

  static Future<void> readOnce([String root = '/sys/class/hwmon']) async {
    final parts = <Temp>[], rest = <Temp>[];
    double? pack, mem, brd;
    try {
      for (final h in Directory(root).listSync()) {
        final chip = readText('${h.path}/name'), isCpu = _cpuChips.contains(chip);
        for (var n = 1; n < 40; n++) {
          final raw = procInt('${h.path}/temp${n}_input');
          if (raw == null) {
            if (n > 3 && !isCpu) break;
            continue;
          }
          final c = raw / 1000;
          if (c <= 0 || c >= 150) continue;
          final label = readText('${h.path}/temp${n}_label'), low = label.toLowerCase();
          if (isCpu) {
            parts.add(Temp(label.isEmpty ? 'Processor' : label, c));
            if (low.contains('package') || low == 'tdie' || (low == 'tctl' && pack == null) || label.isEmpty) pack = c;
          } else if (chip == 'jc42' || chip == 'spd5118') {
            if (mem == null || c > mem) mem = c;
          } else {
            if (chip == 'acpitz') brd = brd == null || c > brd ? c : brd;
            final who = _chipNames[chip] ?? (chip.startsWith('pch') ? 'Chipset' : (chip.startsWith('iwlwifi') || chip.startsWith('ath') || chip.startsWith('mt7') ? 'Wi-Fi card' : chip));
            rest.add(Temp(label.isEmpty || low == 'composite' ? who : '$who: $label', c));
          }
        }
      }
    } catch (_) {}
    if (pack == null && parts.isNotEmpty) pack = parts.map((t) => t.c).reduce(math.max);
    if (pack == null) {
      // a small PC or a virtual one: the general list of warm places
      try {
        for (final z in Directory('/sys/class/thermal').listSync()) {
          final t = readText('${z.path}/type').toLowerCase(), v = procInt('${z.path}/temp');
          if (v != null && v > 1000 && v < 150000 && (t.contains('pkg') || t.contains('cpu') || t.contains('soc'))) pack = pack == null ? v / 1000 : math.max(pack, v / 1000);
        }
      } catch (_) {}
    }
    if (brd != null) boardSeen.add((brd * 10).roundToDouble() / 10);
    if (boardSeen.length > 500) boardSeen.clear();
    board = boardSeen.length > 1 ? brd : null; // a sensor that never changes is a placeholder, not a reading
    cpu = pack;
    ram = mem;
    cpuParts = parts;
    others = rest;
    connected = pack != null || rest.isNotEmpty;
    // the chip's own meter of energy; most Linuxes let only the administrator read it
    final uj = procInt('/sys/class/powercap/intel-rapl:0/energy_uj'), now = DateTime.now();
    if (uj != null) {
      final was = _joules;
      if (was != null && uj > was.$1) {
        final w = (uj - was.$1) / now.difference(was.$2).inMicroseconds;
        cpuWatts = w > 0 && w < 400 ? w : null;
      }
      _joules = (uj, now);
    }
  }
}

// ---------------------------------------------------------------- graphics chip

/// How busy the graphics chip is, in %, or null when Linux does not say (Intel tells only the administrator).
double? gpuBusy() {
  try {
    for (final d in Directory('/sys/class/drm').listSync()) {
      if (!RegExp(r'/card\d+$').hasMatch(d.path)) continue;
      final v = procInt('${d.path}/device/gpu_busy_percent');
      if (v != null) return v.toDouble();
    }
  } catch (_) {}
  return null;
}
