// One shared "heartbeat" for Home, Processor, Memory and Battery: a reading every second while one of
// those pages exists and the window is not minimised. Everything comes straight from Linux.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/paths.dart';
import 'disk.dart';
import 'meters.dart';
import 'native.dart';
import 'ps.dart';
import 'sysinfo.dart';
import 'windows.dart';

export 'meters.dart';

/// One app: every process that runs the same program, added together.
class AppUse {
  final String name, path, exe;
  final List<Proc> procs;
  final bool critical;
  double cpu = 0; // % of the whole processor
  double busy = 0; // the same, evened out over about ten seconds, so a short peak does not count
  double diskRead = 0, diskWrite = 0, other = 0; // bytes per second; other: over the internet
  int memory = 0, threads = 0, handles = 0;
  int windows = 0;
  AppUse(this.name, this.path, this.exe, this.procs, this.critical);

  int get peak => procs.fold<int>(0, (a, p) => a + p.peakMem);

  /// Part of the desktop or of Linux itself, not something the user opened.
  late final bool _part = isSystemPart(path, exe);
  bool get partOfWindows => critical || (windows == 0 && _part);

  String get key => path.isEmpty ? exe.toLowerCase() : path;
  Duration get cpuTime => Duration(microseconds: procs.fold<int>(0, (a, p) => a + p.cpu) ~/ 10);
  DateTime? get started => procs.map((p) => p.started).reduce((a, b) => a.isBefore(b) ? a : b);
}

/// Live speed of one disk.
class DiskSpeed {
  double read = 0, write = 0;
  final hist = <double>[], readHist = <double>[], writeHist = <double>[];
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
  bool gpuKnown = false; // Intel chips tell their load only to the administrator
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
  bool netWifi = false;
  double down = 0, up = 0;
  final downHist = <double>[], upHist = <double>[];
  List<String> netApps = [];

  // battery: charging, on charger, mWh now, mWh full, mW (+ in, - out), seconds left
  BatteryNow battery = (present: false, ac: true, charging: false, full: 0, remain: 0, rate: 0, secs: -1);
  final wattHist = <double>[];
  final rateHist = <double>[]; // the same with a sign: + into the battery, - out of it

  var _cores = <(int, int)>[];
  var _cpuBefore = <String, (int, int, int)>{};
  var _busy = <String, double>{};
  final _diskBefore = <int, (int, int)>{};
  var _netBefore = <String, (int, int)>{};
  int _ctxt = 0, _paged = 0;
  final _net = NetUse();
  bool _netBusy = false;
  var _online = <int, (int, int)>{};
  DateTime? _netAt;

  void start() {
    if (_users++ > 0) return;
    _rested();
    _step();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => _step());
    Temps.start();
  }

  void stop() {
    if (--_users > 0) return;
    _users = 0;
    _t?.cancel();
    _t = null;
    Temps.stop();
  }

  /// After a pause (another tab, minimised) the old counts would all fall into one second and look like full load.
  void _rested() {
    if (_last != null && DateTime.now().difference(_last!).inSeconds < 10) return;
    _last = null;
    _cores = readCores();
    _cpuBefore = {};
    _netBefore = {};
    _diskBefore.clear();
  }

  static void _push(List<double> l, double v, [int keep = 60]) {
    l.add(v);
    if (l.length > keep) l.removeAt(0);
  }

  void _step() {
    final s = WidgetsBinding.instance.lifecycleState;
    if (_tick > 2 && (s == AppLifecycleState.hidden || s == AppLifecycleState.paused)) return; // minimised: rest
    _rested();
    final now = DateTime.now();
    final secs = _last == null ? 1.0 : (now.difference(_last!).inMicroseconds / 1e6).clamp(0.2, 60.0);
    final first = _last == null;
    _last = now;
    // one bad reading must not stop the others
    for (final f in [() => _processor(secs, first), () => _apps(secs), () => _memory(secs, first), () => _disks(secs), () => _network(secs), _battery]) {
      try {
        f();
      } catch (_) {}
    }
    _tick++;
    notifyListeners();
  }

  @visibleForTesting
  void debugStep() => _step();

  void _processor(double secs, bool first) {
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
    _speed();
    for (final l in (readProc('/proc/stat') ?? '').split('\n')) {
      if (l.startsWith('procs_running ')) queue = ((int.tryParse(l.substring(14)) ?? 1) - 1).clamp(0, 9999).toDouble();
      if (l.startsWith('ctxt ')) {
        final n = int.tryParse(l.substring(5)) ?? 0;
        if (!first) switches = (n - _ctxt) / secs;
        _ctxt = n;
      }
    }
    if (_tick % 2 == 0) _graphics();
    if (gpuKnown) _push(gpuHist, gpu);
  }

  void _speed() {
    const dir = '/sys/devices/system/cpu';
    var sum = 0.0, n = 0;
    for (var k = 0; k < cpuCount; k++) {
      final f = procInt('$dir/cpu$k/cpufreq/scaling_cur_freq');
      if (f == null) break;
      sum += f / 1000;
      n++;
    }
    if (n == 0) {
      for (final m in RegExp(r'^cpu MHz\s*:\s*([\d.]+)', multiLine: true).allMatches(readProc('/proc/cpuinfo') ?? '')) {
        sum += double.parse(m[1]!);
        n++;
      }
    }
    if (n == 0) return;
    if (baseMhz == 0) {
      final named = RegExp(r'@ ([\d.]+)GHz').firstMatch(readProc('/proc/cpuinfo') ?? '')?[1];
      final b = procInt('$dir/cpu0/cpufreq/base_frequency') ?? procInt('$dir/cpu0/acpi_cppc/nominal_freq');
      baseMhz = b != null ? (b > 100000 ? b ~/ 1000 : b) : (named != null ? (double.parse(named) * 1000).round() : (procInt('$dir/cpu0/cpufreq/cpuinfo_max_freq') ?? (sum / n * 1000).round()) ~/ 1000);
    }
    if (baseMhz > 0) perf = sum / n / baseMhz * 100;
  }

  bool _nvidia = false;
  void _graphics() {
    final g = gpuBusy();
    if (g != null) {
      gpu = g;
      gpuKnown = true;
    } else if (!_nvidia && has('nvidia-smi')) {
      _nvidia = true;
      runText('nvidia-smi', ['--query-gpu=utilization.gpu', '--format=csv,noheader,nounits'], timeout: const Duration(seconds: 5)).then((s) {
        final v = double.tryParse(s.trim().split('\n').first.trim());
        if (v != null) {
          gpu = v;
          gpuKnown = true;
        }
      }).whenComplete(() => _nvidia = false);
    }
  }

  void _apps(double secs) {
    final procs = readProcs();
    final before = _cpuBefore;
    final next = <String, (int, int, int)>{};
    final wins = appWindows();
    final groups = <String, AppUse>{};
    for (final p in procs) {
      next[p.key] = (p.cpu, p.read, p.written);
      final path = procPath(p);
      final g = groups[path.isEmpty ? p.exe.toLowerCase() : path] ??= AppUse(procName(p), path, p.exe, [], isCritical(p));
      g.procs.add(p);
      g.memory += p.memory;
      g.threads += p.threads;
      g.handles += p.handles;
      g.windows += wins[p.id]?.length ?? 0;
      g.other += _online[p.id] == null ? 0 : (_online[p.id]!.$1 + _online[p.id]!.$2).toDouble();
      final b = before[p.key];
      if (b != null) {
        g.cpu += ((p.cpu - b.$1) / (secs * 1e7 * cpuCount) * 100).clamp(0, 100);
        g.diskRead += (p.read - b.$2) / secs;
        g.diskWrite += (p.written - b.$3) / secs;
      }
    }
    for (final g in groups.values) {
      final was = _busy[g.key];
      g.busy = was == null ? g.cpu : was * 0.82 + g.cpu * 0.18;
    }
    _busy = {for (final g in groups.values) g.key: g.busy};
    _cpuBefore = next;
    apps = groups.values.toList()..sort((a, b) => b.cpu.compareTo(a.cpu));
    procCount = procs.length;
    threadCount = procs.fold(0, (a, p) => a + p.threads);
  }

  void _memory(double secs, bool first) {
    mem = MemInfo.read();
    final m = mem;
    if (m == null) return;
    _push(ramHist, m.used / m.total * 100);
    handleCount = m.handles;
    modified = m.dirty.toDouble();
    freeList = m.free.toDouble();
    standby = (m.available - m.free).clamp(0, m.total).toDouble();
    var paged = 0;
    for (final l in (readProc('/proc/vmstat') ?? '').split('\n')) {
      if (l.startsWith('pswpin ') || l.startsWith('pswpout ') || l.startsWith('pgmajfault ')) paged += int.tryParse(l.split(' ').last) ?? 0;
    }
    if (!first) pagesSec = (paged - _paged) / secs;
    _paged = paged;
  }

  void _disks(double secs) {
    if (_tick % 15 == 0) disks = readDisks();
    final all = diskCounters();
    for (final d in disks) {
      final now = all[d.device];
      if (now == null) continue;
      final s = diskSpeed[d.number] ??= DiskSpeed();
      final o = _diskBefore[d.number];
      if (o != null) {
        s.read = (now.$1 - o.$1).clamp(0, 1 << 60) / secs;
        s.write = (now.$2 - o.$2).clamp(0, 1 << 60) / secs;
        _push(s.hist, (s.read + s.write) / 1e6);
        _push(s.readHist, s.read);
        _push(s.writeHist, s.write);
      }
      _diskBefore[d.number] = now;
    }
  }

  void _network(double secs) {
    // The same traffic shows on a VPN and on the real card under it, so only real cards count, and the busiest one is shown.
    final now = netCounters();
    (String, double, double)? best;
    for (final e in now.entries) {
      final b = _netBefore[e.key];
      if (b == null) continue;
      final d = (e.value.$1 - b.$1).clamp(0, 1 << 60) / secs, u = (e.value.$2 - b.$2).clamp(0, 1 << 60) / secs;
      if (best == null || d + u > best.$2 + best.$3) best = (e.key, d, u);
    }
    _netBefore = now;
    if (best != null) {
      down = best.$2;
      up = best.$3;
      if (best.$2 + best.$3 > 0 || netName.isEmpty) {
        netName = best.$1;
        netWifi = Directory('/sys/class/net/$netName/wireless').existsSync() || Directory('/sys/class/net/$netName/phy80211').existsSync();
      }
    }
    _push(downHist, down);
    _push(upHist, up);
    if (_tick % 3 == 0 && !_netBusy) {
      _netBusy = true;
      _net.step().then((m) {
        final at = DateTime.now(), dt = _netAt == null ? 3.0 : (at.difference(_netAt!).inMilliseconds / 1000).clamp(0.5, 60.0);
        _netAt = at;
        _online = {for (final e in m.entries) e.key: ((e.value.$1 / dt).round(), (e.value.$2 / dt).round())};
        final l = [for (final a in apps) if (a.other > 2000) a]..sort((a, b) => b.other.compareTo(a.other));
        netApps = [for (final a in l.take(3)) a.name];
      }).catchError((_) {}).whenComplete(() => _netBusy = false);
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
