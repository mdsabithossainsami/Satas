// One shared "heartbeat" for Home, Processor, Memory and Battery: a reading every second while one of
// those pages exists and the window is not minimised. Everything comes straight from Windows.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';

import 'disk.dart';
import 'native.dart';
import 'pdh.dart';
import 'sysinfo.dart';

/// One app: every process that runs the same program, added together.
class AppUse {
  final String name, path, exe;
  final List<Proc> procs;
  final bool critical;
  double cpu = 0; // % of the whole processor
  double diskRead = 0, diskWrite = 0, other = 0; // bytes per second
  int memory = 0, threads = 0, handles = 0, peak = 0;
  int windows = 0;
  AppUse(this.name, this.path, this.exe, this.procs, this.critical);
  /// Part of Windows itself (search box, widgets, services), not something the user opened.
  bool get partOfWindows {
    final p = path.toLowerCase();
    return critical || p.contains(r'\windows\systemapps\') || (windows == 0 && p.contains(r':\windows\'));
  }

  String get key => path.isEmpty ? exe.toLowerCase() : path.toLowerCase();
  Duration get cpuTime => Duration(microseconds: procs.fold<int>(0, (a, p) => a + p.cpu) ~/ 10);
  DateTime? get started => procs.map((p) => p.started).reduce((a, b) => a.isBefore(b) ? a : b);
}

/// Live speed of one disk.
class DiskSpeed {
  double read = 0, write = 0;
  final hist = <double>[], readHist = <double>[], writeHist = <double>[];
}

class Temp {
  final String name;
  final double c;
  const Temp(this.name, this.c);
}

class Live extends ChangeNotifier {
  Live._();
  static final i = Live._();

  int _users = 0;
  Timer? _t;
  int _tick = 0;
  DateTime? _last;

  // processor
  double cpu = 0, perf = 100, queue = 0, switches = 0, gpu = 0;
  int baseMhz = 0;
  List<double> cores = [];
  final cpuHist = <double>[], ramHist = <double>[], gpuHist = <double>[];
  double get ghz => baseMhz * perf / 100000;

  // apps
  List<AppUse> apps = [];
  int procCount = 0, threadCount = 0, handleCount = 0;

  // memory
  MemInfo? mem;
  double standby = 0, modified = 0, freeList = 0, pagesSec = 0;

  // disks and network
  List<DiskInfo> disks = [];
  final diskSpeed = <int, DiskSpeed>{};
  String netName = '';
  double down = 0, up = 0;
  final downHist = <double>[], upHist = <double>[];
  List<String> netApps = [];

  // battery: charging, on charger, mWh now, mWh full, mW (+ in, - out), seconds left
  ({bool present, bool ac, bool charging, int full, int remain, int rate, int secs}) battery =
      (present: false, ac: true, charging: false, full: 0, remain: 0, rate: 0, secs: -1);
  final wattHist = <double>[];
  final rateHist = <double>[]; // the same with a sign: + into the battery, - out of it

  Counters? _pc;
  var _cores = <(int, int)>[];
  var _cpuBefore = <String, (int, int, int, int)>{};
  final _diskBefore = <int, (int, int, int)>{};

  static const _perf = r'\Processor Information(_Total)\% Processor Performance';
  static const _freq = r'\Processor Information(_Total)\Processor Frequency';
  static const _queue = r'\System\Processor Queue Length';
  static const _switch = r'\System\Context Switches/sec';
  static const _gpu = r'\GPU Engine(*)\Utilization Percentage';
  static const _rx = r'\Network Interface(*)\Bytes Received/sec';
  static const _tx = r'\Network Interface(*)\Bytes Sent/sec';
  static const _sb = [
    r'\Memory\Standby Cache Normal Priority Bytes',
    r'\Memory\Standby Cache Reserve Bytes',
    r'\Memory\Standby Cache Core Bytes',
  ];
  static const _mod = r'\Memory\Modified Page List Bytes';
  static const _free = r'\Memory\Free & Zero Page List Bytes';
  static const _pages = r'\Memory\Pages/sec';

  void start() {
    if (_users++ > 0) return;
    _pc = Counters([_perf, _freq, _queue, _switch, _gpu, _rx, _tx, ..._sb, _mod, _free, _pages]);
    _cores = readCores();
    _last = null;
    _step();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => _step());
    Temps.start();
  }

  void stop() {
    if (--_users > 0) return;
    _users = 0;
    _t?.cancel();
    _t = null;
    _pc?.close();
    _pc = null;
    Temps.stop();
  }

  static void _push(List<double> l, double v, [int keep = 60]) {
    l.add(v);
    if (l.length > keep) l.removeAt(0);
  }

  void _step() {
    final s = WidgetsBinding.instance.lifecycleState;
    if (_tick > 2 && (s == AppLifecycleState.hidden || s == AppLifecycleState.paused)) return; // minimised: rest
    final now = DateTime.now();
    final secs = _last == null ? 1.0 : (now.difference(_last!).inMicroseconds / 1e6).clamp(0.2, 60.0);
    _last = now;
    try {
      _pc?.collect();
      _processor();
      _apps(secs);
      _memory();
      _disks(secs);
      _network();
      _battery();
    } catch (_) {
      // one bad reading must not stop the next ones
    }
    _tick++;
    notifyListeners();
  }

  @visibleForTesting
  void debugStep() => _step();

  void _processor() {
    final c = readCores();
    if (c.length == _cores.length && c.isNotEmpty) {
      var busy = 0, total = 0;
      final per = <double>[];
      for (var k = 0; k < c.length; k++) {
        final b = c[k].$1 - _cores[k].$1, t = c[k].$2 - _cores[k].$2;
        busy += b;
        total += t;
        per.add(t <= 0 ? 0 : (b / t * 100).clamp(0, 100).toDouble());
      }
      if (total > 0) {
        cores = per;
        cpu = (busy / total * 100).clamp(0, 100).toDouble();
        _push(cpuHist, cpu);
      }
    }
    _cores = c;
    perf = _pc?[_perf] ?? perf;
    final f = _pc?[_freq];
    if (f != null && f > 0 && baseMhz == 0) baseMhz = f.round();
    queue = _pc?[_queue] ?? 0;
    switches = _pc?[_switch] ?? 0;
    // GPU: busiest engine type (3D, video…), as Task Manager does
    final eng = <String, double>{};
    for (final g in _pc?.all(_gpu) ?? const <(String, double)>[]) {
      final at = g.$1.indexOf('luid_');
      final phys = at < 0 ? g.$1 : g.$1.substring(at);
      eng[phys] = (eng[phys] ?? 0) + g.$2;
    }
    gpu = eng.values.fold<double>(0, (a, b) => b > a ? b : a).clamp(0, 100).toDouble();
    _push(gpuHist, gpu);
  }

  void _apps(double secs) {
    final procs = readProcs();
    final before = _cpuBefore;
    final next = <String, (int, int, int, int)>{};
    final wins = appWindows();
    final groups = <String, AppUse>{};
    for (final p in procs) {
      if (p.id == 0) continue;
      next[p.key] = (p.cpu, p.read, p.written, p.other);
      final path = procPath(p);
      final g = groups[path.isEmpty ? p.exe.toLowerCase() : path.toLowerCase()] ??= AppUse(procName(p), path, p.exe, [], isCritical(p));
      g.procs.add(p);
      g.memory += p.memory;
      g.peak += p.peakMem;
      g.threads += p.threads;
      g.handles += p.handles;
      g.windows += wins[p.id]?.length ?? 0;
      final b = before[p.key];
      if (b != null) {
        g.cpu += ((p.cpu - b.$1) / (secs * 1e7 * cpuCount) * 100).clamp(0, 100);
        g.diskRead += (p.read - b.$2) / secs;
        g.diskWrite += (p.written - b.$3) / secs;
        g.other += (p.other - b.$4) / secs;
      }
    }
    _cpuBefore = next;
    apps = groups.values.toList()..sort((a, b) => b.cpu.compareTo(a.cpu));
    procCount = procs.length - 1;
    threadCount = procs.fold(0, (a, p) => a + p.threads) - (procs.isEmpty ? 0 : procs.first.threads);
    handleCount = procs.fold(0, (a, p) => a + p.handles);
  }

  void _memory() {
    mem = MemInfo.read();
    final m = mem;
    if (m != null && m.total > 0) _push(ramHist, m.used / m.total * 100);
    standby = _sb.fold(0.0, (a, k) => a + (_pc?[k] ?? 0));
    modified = _pc?[_mod] ?? 0;
    freeList = _pc?[_free] ?? 0;
    pagesSec = _pc?[_pages] ?? 0;
  }

  void _disks(double secs) {
    if (_tick % 15 == 0) disks = readDisks();
    for (final d in disks) {
      final h = openDisk('\\\\.\\PhysicalDrive${d.number}');
      if (h == invalidHandle) continue;
      final r = deviceIo(h, 0x70020, Uint8List(0), 96); // IOCTL_DISK_PERFORMANCE
      closeHandle(h);
      if (r == null || r.length < 64) continue;
      final b = ByteData.sublistView(r);
      final rd = b.getInt64(0, Endian.little), wr = b.getInt64(8, Endian.little), at = b.getInt64(56, Endian.little);
      final s = diskSpeed[d.number] ??= DiskSpeed();
      final o = _diskBefore[d.number];
      if (o != null && at > o.$3) {
        final dt = (at - o.$3) / 1e7;
        s.read = (rd - o.$1) / dt;
        s.write = (wr - o.$2) / dt;
        _push(s.hist, (s.read + s.write) / 1e6);
        _push(s.readHist, s.read);
        _push(s.writeHist, s.write);
      }
      _diskBefore[d.number] = (rd, wr, at);
    }
  }

  void _network() {
    final rx = _pc?.all(_rx) ?? const <(String, double)>[], tx = {for (final t in _pc?.all(_tx) ?? const <(String, double)>[]) t.$1: t.$2};
    // The same traffic shows on a VPN and on the real adapter under it, so take the busiest one instead of a sum.
    (String, double, double)? best;
    for (final r in rx) {
      final u = tx[r.$1] ?? 0;
      if (best == null || r.$2 + u > best.$2 + best.$3) best = (r.$1, r.$2, u);
    }
    if (best != null) {
      down = best.$2;
      up = best.$3;
      if (best.$2 + best.$3 > 0 || netName.isEmpty) netName = best.$1;
    }
    _push(downHist, down);
    _push(upHist, up);
    if (_tick % 2 == 0) {
      // Windows gives bytes per app only to admins. Good guess without it: apps that have an internet
      // connection open, ordered by how much non-disk data they move right now.
      final online = onlinePids();
      final l = [for (final a in apps) if (a.other > 2000 && a.procs.any((p) => online.contains(p.id))) a]..sort((a, b) => b.other.compareTo(a.other));
      netApps = [for (final a in l.take(3)) a.name];
    }
  }

  void _battery() {
    final ac = battery.ac;
    battery = readBattery();
    if (battery.ac != ac) rateHist.clear(); // the charger went in or out: start again
    if (battery.present) _push(rateHist, battery.rate / 1000, 120);
    if (battery.present) _push(wattHist, (battery.rate / 1000).abs(), 120);
  }
}

// ---------------------------------------------------------------- small readers

final _pow = DynamicLibrary.open('powrprof.dll');
final _ntPower = _pow.lookupFunction<Int32 Function(Int32, Pointer, Uint32, Pointer<Uint8>, Uint32), int Function(int, Pointer, int, Pointer<Uint8>, int)>(
    'CallNtPowerInformation');

({bool present, bool ac, bool charging, int full, int remain, int rate, int secs}) readBattery() {
  final p = calloc<Uint8>(32);
  try {
    _ntPower(5, nullptr, 0, p, 32); // SystemBatteryState
    final d = ByteData.sublistView(p.asTypedList(32));
    final rate = d.getInt32(16, Endian.little), secs = d.getUint32(20, Endian.little);
    return (
      present: d.getUint8(1) != 0,
      ac: d.getUint8(0) != 0,
      charging: d.getUint8(2) != 0,
      full: d.getUint32(8, Endian.little),
      remain: d.getUint32(12, Endian.little),
      rate: rate == -2147483648 ? 0 : rate,
      secs: secs == 0xFFFFFFFF ? -1 : secs,
    );
  } finally {
    calloc.free(p);
  }
}

final _ip = DynamicLibrary.open('iphlpapi.dll');
final _tcpTable = _ip.lookupFunction<Uint32 Function(Pointer<Uint8>, Pointer<Uint32>, Int32, Uint32, Int32, Uint32),
    int Function(Pointer<Uint8>, Pointer<Uint32>, int, int, int, int)>('GetExtendedTcpTable');
final _udpTable = _ip.lookupFunction<Uint32 Function(Pointer<Uint8>, Pointer<Uint32>, Int32, Uint32, Int32, Uint32),
    int Function(Pointer<Uint8>, Pointer<Uint32>, int, int, int, int)>('GetExtendedUdpTable');

/// Processes that have a connection to another computer open right now (TCP), or use UDP (QUIC, calls).
Set<int> onlinePids() {
  final out = <int>{};
  final size = calloc<Uint32>();
  void table(bool tcp, int family, int row, int pidAt) {
    size.value = 0;
    final f = tcp ? _tcpTable : _udpTable;
    final kind = tcp ? 5 : 1; // ..._OWNER_PID_ALL / UDP_TABLE_OWNER_PID
    f(nullptr, size, 0, family, kind, 0);
    if (size.value == 0) return;
    size.value += 4096;
    final b = calloc<Uint8>(size.value);
    if (f(b, size, 0, family, kind, 0) == 0) {
      final d = ByteData.sublistView(b.asTypedList(size.value));
      final n = d.getUint32(0, Endian.little);
      for (var i = 0; i < n && 4 + (i + 1) * row <= size.value; i++) {
        final o = 4 + i * row;
        if (tcp) {
          final state = d.getUint32(family == 2 ? o : o + 48, Endian.little);
          if (state != 5) continue; // established
          if (family == 2 && d.getUint8(o + 12) == 127) continue; // this PC talking to itself
        }
        out.add(d.getUint32(o + pidAt, Endian.little));
      }
    }
    calloc.free(b);
  }

  try {
    table(true, 2, 24, 20);
    table(true, 23, 56, 52);
    table(false, 2, 12, 8);
    table(false, 23, 28, 24);
  } finally {
    calloc.free(size);
  }
  return out;
}

/// Temperatures. Windows itself has no real processor temperature without a driver, so Satas reads it from
/// LibreHardwareMonitor (free, open source) when that runs on this PC with its "Remote web server" on.
/// The address is this PC only (127.0.0.1); nothing leaves it.
class Temps {
  static double? cpu; // processor package, °C
  static double? ram;
  static double? cpuWatts; // what the processor chip uses
  static List<Temp> cpuParts = [], others = [];
  static double? board; // Windows' own sensor on the mainboard, when it really moves
  static bool connected = false;
  static final cpuHist = <double>[];
  static final boardSeen = <double>{};

  static Timer? _t;
  static int _n = 0;
  static Counters? _zone;
  static const _z = r'\Thermal Zone Information(*)\High Precision Temperature';
  static final _http = HttpClient()..connectionTimeout = const Duration(milliseconds: 800);

  static void start() {
    _zone = Counters([_z]);
    _read();
    _t = Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  static void stop() {
    _t?.cancel();
    _zone?.close();
    _zone = null;
  }

  static Future<void> _read() async {
    _zone?.collect();
    double? z;
    for (final e in _zone?.all(_z) ?? const <(String, double)>[]) {
      final c = e.$2 / 10 - 273.15;
      if (c > 5 && c < 115 && (z == null || c > z)) z = c;
    }
    if (z != null) boardSeen.add((z * 10).roundToDouble() / 10);
    board = boardSeen.length > 1 ? z : null; // a sensor that never changes is a placeholder, not a reading
    if (!connected && _n++ % 5 != 0) return; // not there: look again every 10 seconds
    await readOnce();
    if (cpu != null) Live._push(cpuHist, cpu!, 150);
  }

  /// One reading from LibreHardwareMonitor.
  static Future<void> readOnce() async {
    try {
      final r = await (await _http.getUrl(Uri.parse('http://127.0.0.1:8085/data.json'))).close().timeout(const Duration(seconds: 2));
      if (r.statusCode != 200) throw const HttpException('');
      parse(jsonDecode(await r.transform(utf8.decoder).join()));
      connected = cpu != null || others.isNotEmpty;
    } catch (_) {
      connected = false;
      cpu = null;
      ram = null;
      cpuWatts = null;
      cpuParts = [];
      others = [];
    }
  }

  /// Reads LibreHardwareMonitor's sensor tree.
  static void parse(Object? root) {
    final cpuL = <Temp>[], rest = <Temp>[];
    double? pack, mem, watts;
    void walk(Object? n, String hardware) {
      if (n is! Map) return;
      final text = '${n['Text'] ?? ''}', id = '${n['SensorId'] ?? ''}'.toLowerCase();
      if ('${n['Type'] ?? ''}' == 'Power' && id.contains('cpu/') && text.toLowerCase().contains('package')) {
        watts = double.tryParse('${n['Value']}'.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9.]'), ''));
      }
      if ('${n['Type'] ?? ''}' == 'Temperature') {
        final v = double.tryParse('${n['Value']}'.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9.\-]'), ''));
        final low = text.toLowerCase();
        // "Distance to TjMax" and limits are not temperatures of anything
        if (v != null && v > 0 && v < 150 && !low.contains('distance') && !low.contains('limit') && !low.contains('resolution')) {
          if (id.startsWith('/intelcpu') || id.startsWith('/amdcpu')) {
            cpuL.add(Temp(text, v));
            if (low.contains('package') || low.contains('tctl') || (pack == null && low.contains('max'))) pack = v;
          } else if (id.startsWith('/memory') || id.startsWith('/ram')) {
            mem = mem == null || v > mem! ? v : mem;
          } else {
            rest.add(Temp(hardware.isEmpty ? text : '$hardware: $text', v));
          }
        }
      }
      final isHw = n['HardwareId'] != null;
      for (final c in (n['Children'] as List? ?? const [])) {
        walk(c, isHw ? text : hardware);
      }
    }

    walk(root, '');
    if (pack == null && cpuL.isNotEmpty) pack = cpuL.map((t) => t.c).reduce((a, b) => a > b ? a : b);
    cpu = pack;
    ram = mem;
    cpuWatts = watts == null || watts! <= 0 || watts! > 400 ? null : watts;
    cpuParts = cpuL;
    others = rest;
  }
}

/// Rebuilds its child on every reading, and keeps the readings running while it is on screen.
mixin LiveState<W extends StatefulWidget> on State<W> {
  Live get live => Live.i;
  void _changed() {
    if (mounted) setState(() {});
  }

  bool _on = false;

  void _run(bool on) {
    if (on == _on) return;
    _on = on;
    if (on) {
      live.addListener(_changed);
      live.start();
    } else {
      live.removeListener(_changed);
      live.stop();
    }
  }

  /// Reads only while this page is the one on screen: not under another page or on another tab.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final seen = TickerMode.valuesOf(context).enabled;
    // the first reading comes at once, which must not happen while the page is being built
    scheduleMicrotask(() {
      if (mounted) _run(seen);
    });
  }

  @override
  void dispose() {
    _run(false);
    super.dispose();
  }
}
