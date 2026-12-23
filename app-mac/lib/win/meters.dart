// Battery, graphics chip and network counters: read once, no window needed. Pure Dart, so the recorder uses it too.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart';
import 'native.dart';
import 'ps.dart';

typedef BatteryNow = ({bool present, bool ac, bool charging, int full, int remain, int rate, int secs});

// macOS answers through a small program, so the last answer is kept and a new one is asked for in the background.
Map<String, dynamic>? _bat;
DateTime _batAt = DateTime(0);
Future<void>? _batBusy;

/// Asks the battery again. The next [readBattery] has the answer.
Future<void> askBattery() => _batBusy ??= runPlist('/usr/sbin/ioreg', ['-rn', 'AppleSmartBattery', '-a', '-w', '0'], timeout: const Duration(seconds: 6)).then((v) {
      final m = v is List && v.isNotEmpty ? v.first : v;
      _bat = m is Map ? m.cast<String, dynamic>() : null;
    }).catchError((_) {}).whenComplete(() {
      _batAt = DateTime.now();
      _batBusy = null;
    });

double _signed(Object? v) {
  final n = (numOf(v) ?? 0).toInt();
  return (n > 0x7FFFFFFFFFFF || n < 0 ? n.toSigned(64) : n).toDouble();
}

/// Turns what the battery says into mWh and mW (+ goes in, - goes out).
BatteryNow batteryFrom(Map<String, dynamic>? b) {
  if (b == null || b['BatteryInstalled'] == false) return (present: false, ac: true, charging: false, full: 0, remain: 0, rate: 0, secs: -1);
  double n(String k) => (numOf(b[k]) ?? 0).toDouble();
  final volts = n('Voltage') / 1000, more = (b['BatteryData'] as Map?) ?? const {};
  // on Apple chips MaxCapacity is a percentage and the milliamp hours stand under another name
  final full = n('AppleRawMaxCapacity') > 0 ? n('AppleRawMaxCapacity') : (n('MaxCapacity') > 200 ? n('MaxCapacity') : (numOf(more['NominalChargeCapacity']) ?? n('NominalChargeCapacity')).toDouble());
  final now = n('AppleRawCurrentCapacity') > 0 ? n('AppleRawCurrentCapacity') : (n('MaxCapacity') > 200 ? n('CurrentCapacity') : full * n('CurrentCapacity') / 100);
  final nominal = math.max(1, (volts / 3.85).round()) * 3.85;
  final amps = _signed(b['InstantAmperage'] ?? b['Amperage']), rate = amps * volts;
  final ac = b['ExternalConnected'] == true, charging = b['IsCharging'] == true;
  final remain = now * nominal, w = ac && !charging && rate > 0 ? 0.0 : rate;
  return (present: true, ac: ac, charging: charging, full: (full * nominal).round(), remain: remain.round(), rate: w.round(), secs: w < -100 ? (remain / -w * 3600).round() : -1);
}

BatteryNow readBattery() {
  if (DateTime.now().difference(_batAt).inSeconds >= 3) unawaited(askBattery());
  return batteryFrom(_bat);
}

/// What the battery says about itself: made for how much, how often charged, by whom.
Map<String, dynamic>? batteryReport() {
  readBattery();
  final b = _bat;
  if (b == null || b['BatteryInstalled'] == false) return null;
  double n(String k) => (numOf(b[k]) ?? 0).toDouble();
  final volts = n('Voltage') / 1000, nominal = math.max(1, (volts / 3.85).round()) * 3.85, now = batteryFrom(b);
  final adapter = (b['AdapterDetails'] as Map?) ?? const {};
  return {
    'id': '${b['DeviceName'] ?? ''}', 'maker': '${b['Manufacturer'] ?? 'Apple'}', 'chem': 'Lithium-ion', 'design': n('DesignCapacity') * nominal, 'full': now.full.toDouble(), //
    'cycles': n('CycleCount').toInt(), 'volt': n('Voltage'), 'limit': null, 'temp': n('Temperature') > 0 ? n('Temperature') / 100 : null, 'watts': numOf(adapter['Watts'])?.toInt(), 'adapter': '${adapter['Name'] ?? adapter['Description'] ?? ''}',
  };
}

// ---------------------------------------------------------------- who is on the internet

/// Bytes per program since the last look, as macOS itself counts them.
class NetUse {
  var _before = <int, (int, int)>{};
  bool _first = true;

  static Map<int, (int, int)> parse(String text) {
    final out = <int, (int, int)>{};
    for (final l in text.split('\n')) {
      final f = l.split(',');
      if (f.length < 3) continue;
      final pid = int.tryParse(f[0].split('.').last), rx = int.tryParse(f[1].trim()), tx = int.tryParse(f[2].trim());
      if (pid == null || rx == null || tx == null) continue;
      final had = out[pid] ?? (0, 0);
      out[pid] = (had.$1 + rx, had.$2 + tx);
    }
    return out;
  }

  Future<Map<int, (int, int)>> step() async {
    final now = parse(await runText('/usr/bin/nettop', ['-P', '-L', '1', '-x', '-n', '-t', 'external', '-J', 'bytes_in,bytes_out'], timeout: const Duration(seconds: 12)));
    if (now.isEmpty) return {};
    final out = <int, (int, int)>{};
    if (!_first) {
      now.forEach((pid, v) {
        final was = _before[pid] ?? (0, 0);
        // a connection that ended takes its bytes with it: then count from what is still open
        final d = v.$1 >= was.$1 ? v.$1 - was.$1 : 0, u = v.$2 >= was.$2 ? v.$2 - was.$2 : 0;
        if (d + u > 0) out[pid] = (d, u);
      });
    }
    _first = false;
    _before = now;
    return out;
  }
}

/// Bytes received and sent by the real network cards (not virtual ones, which would count twice): per card.
Map<String, (int, int)> netCounters() => {for (final e in cardBytes().entries) if (isRealCard(e.key)) e.key: e.value};

/// Wi-Fi, cables and phones are "en" on a Mac; VPN, AirDrop, bridges and virtual machines have other names.
bool isRealCard(String name) => RegExp(r'^en\d+$').hasMatch(name);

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

/// macOS keeps the temperature of the processor to itself. The battery tells its own.
class Temps {
  static double? cpu, ram, cpuWatts, board;
  static List<Temp> cpuParts = [], others = [];
  static bool connected = false;
  static final cpuHist = <double>[];
  static Timer? _t;
  static int _users = 0;

  static void start() {
    if (_users++ > 0) return;
    readOnce();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => readOnce());
  }

  static void stop() {
    if (--_users > 0) return;
    _users = 0;
    _t?.cancel();
  }

  static Future<void> readOnce() async {
    final t = batteryReport()?['temp'] as double?;
    others = [if (t != null && t > 0 && t < 90) Temp('Battery', t)];
    connected = others.isNotEmpty;
  }
}

// ---------------------------------------------------------------- graphics chip

double? _gpu;
DateTime _gpuAt = DateTime(0);
bool _gpuBusy = false;

/// How busy the graphics chip is, in %, or null when macOS does not say.
double? gpuBusy() {
  if (!_gpuBusy && DateTime.now().difference(_gpuAt).inSeconds >= 2) {
    _gpuBusy = true;
    runText('/usr/sbin/ioreg', ['-r', '-c', 'IOAccelerator', '-d', '1', '-w', '0'], timeout: const Duration(seconds: 5)).then((t) {
      final l = [for (final m in RegExp(r'"Device Utilization %"=(\d+)').allMatches(t)) double.parse(m[1]!)];
      _gpu = l.isEmpty ? null : l.reduce(math.max).clamp(0, 100);
    }).catchError((_) {}).whenComplete(() {
      _gpuAt = DateTime.now();
      _gpuBusy = false;
    });
  }
  return _gpu;
}

/// Files that a program keeps, or an empty list when they cannot be read.
List<String> filesIn(String dir) {
  try {
    return [for (final f in Directory(dir).listSync()) baseName(f.path)];
  } catch (_) {
    return const [];
  }
}
