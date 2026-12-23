// Every running program, straight from macOS: processor time, memory, threads, open files and disk use.
// Also: end a program, change its priority, and find its name.
import 'dart:async';
import 'dart:io';

import '../core/paths.dart';
import 'elevate.dart';
import 'native.dart';
import 'ps.dart';
import 'windows.dart';

final int cpuCount = Platform.numberOfProcessors;

/// One running process at one moment. Times are in 100 ns units, sizes in bytes.
class Proc {
  final int id, parent, threads, handles, cpu, created, memory, privateMem, pageFaults;
  final int read, written, other, basePriority, session, peakMem;
  final String exe;
  final bool mine; // a program of this account: macOS tells its numbers exactly
  const Proc(this.id, this.parent, this.exe, this.threads, this.handles, this.cpu, this.created, this.memory, this.privateMem, this.pageFaults, this.read, this.written,
      this.other, this.basePriority, this.session, {this.peakMem = 0, this.mine = true});

  /// Same process in two readings (macOS uses process numbers again).
  String get key => '$id:$created';

  /// [created] is in milliseconds since 1970.
  DateTime get started => DateTime.fromMillisecondsSinceEpoch(created);
}

class ProcThread {
  final int tid, cpu, priority, state, reason, switches;
  const ProcThread(this.tid, this.cpu, this.priority, this.state, this.reason, this.switches);
  String get stateText => switch (state) { 1 => 'Running', 2 => 'Paused', 3 => 'Waiting', 4 => 'Waiting for a disk', 5 => 'Ended', _ => 'Waiting' };
}

/// The heart of macOS itself.
const kernelName = 'kernel_task';

// Programs of macOS and of other accounts: only "ps" may tell their numbers, so it is asked every few seconds.
var _others = <int, Proc>{};
DateTime _othersAt = DateTime(0);
Future<void>? _othersBusy;

int _clock(String s) {
  // "123:45.67" or "1-02:03:04"
  var days = 0;
  if (s.contains('-')) {
    days = int.tryParse(s.split('-').first) ?? 0;
    s = s.split('-').last;
  }
  var sec = 0.0;
  for (final p in s.split(':')) {
    sec = sec * 60 + (double.tryParse(p) ?? 0);
  }
  return ((days * 86400 + sec) * 1e7).round();
}

/// Asks "ps" for the programs of macOS itself. The next [readProcs] has them.
Future<void> askOthers() => _othersBusy ??= () async {
      try {
        final t = await runText('/bin/ps', ['-axo', 'pid=,ppid=,uid=,rss=,nice=,time=,etime=,comm='], timeout: const Duration(seconds: 8));
        final next = <int, Proc>{}, now = DateTime.now().millisecondsSinceEpoch;
        for (final l in t.split('\n')) {
          final m = RegExp(r'^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(-?\d+)\s+(\S+)\s+(\S+)\s+(.+)$').firstMatch(l);
          if (m == null || int.parse(m[3]!) == myUid && myUid != 0) continue;
          final id = int.parse(m[1]!), rss = int.parse(m[4]!) * 1024, old = _others[id];
          // the start time comes from "how long it runs", which jumps a second now and then: keep the first answer
          final born = now - _clock(m[7]!) ~/ 10000, same = old != null && (old.created - born).abs() < 5000;
          _paths['$id:${same ? old.created : born}'] ??= m[8]!.startsWith('/') ? _bundle(m[8]!) : '';
          next[id] = Proc(id, int.parse(m[2]!), id == 0 ? kernelName : baseName(m[8]!), 0, 0, _clock(m[6]!), same ? old.created : born, rss, rss, 0, 0, 0, 0, int.parse(m[5]!), 0, peakMem: rss, mine: false);
        }
        if (next.isNotEmpty) _others = next;
      } catch (_) {
      } finally {
        _othersAt = DateTime.now();
        _othersBusy = null;
      }
    }();

Proc? _one(int id) {
  final r = rawProc(id);
  if (r == null) return null;
  return Proc(id, r.parent, r.name, r.threads, r.files, r.cpu, r.startMs, r.memory, r.memory, r.faults, r.read, r.written, 0, r.nice, 0, peakMem: r.peak);
}

List<Proc> readProcs() {
  if (_othersBusy == null && DateTime.now().difference(_othersAt).inMilliseconds > 2500) unawaited(askOthers());
  final out = <Proc>[], seen = <int>{};
  for (final id in allPids()) {
    final p = _one(id) ?? _others[id];
    if (p != null && seen.add(p.id)) out.add(p);
  }
  if (_others[0] != null) out.add(_others[0]!);
  return out;
}

/// The threads of the given processes.
Map<int, List<ProcThread>> readThreads(Set<int> pids) => {
      for (final id in pids) id: [for (final (i, t) in rawThreads(id).indexed) ProcThread(i + 1, t.$1, t.$2, t.$3, 0, 0)],
    };

/// Busy and total time of every processor core since start.
List<(int, int)> readCores() => [for (final c in coreTicks()) (c.$1 + c.$2 + c.$4, c.$1 + c.$2 + c.$3 + c.$4)];

/// Totals for the whole Mac, in bytes.
class MemInfo {
  final int total, available, cache, free, app, wired, compressed, squeezed, swapTotal, swapUsed, handles, processes, threads, pageouts;
  const MemInfo(this.total, this.available, this.cache, this.free, this.app, this.wired, this.compressed, this.squeezed, this.swapTotal, this.swapUsed, this.handles, this.processes, this.threads, this.pageouts);
  int get used => total - available;
  int get swapFree => swapTotal - swapUsed;

  static MemInfo? read() {
    final v = readVm();
    if (v == null || memTotalBytes == 0) return null;
    final (st, su) = swapUse();
    return MemInfo(memTotalBytes, memTotalBytes - v.used, v.cached, v.free, v.app, v.wired, v.compressed, v.squeezed, st, su, sysctlInt('kern.num_files'), 0, sysctlInt('kern.num_threads'), v.pageouts);
  }
}

// ---------------------------------------------------------------- names

final _paths = <String, String>{}; // process key -> full path of the app or program
final _names = <String, String>{}; // process key -> friendly name

/// The parts of an app ("Google Chrome Helper") belong to the app around them.
String _bundle(String path) {
  final at = path.indexOf('.app/');
  return at < 0 ? path : path.substring(0, at + 4);
}

String procPath(Proc p) {
  if (p.exe == kernelName) return '';
  final known = _paths[p.key];
  if (known != null) return known;
  if (_paths.length > 6000) _paths.clear();
  return _paths[p.key] = _bundle(pidPath(p.id));
}

/// The words of the command that started a program.
List<String> readCommand(int id) => pidArgs(id);

final _runners = RegExp(r'^(python[\d.]*|perl|ruby|node|electron\d*|java|bash|dash|sh|zsh|fish|osascript)$', caseSensitive: false);

const _known = {
  'kernel_task': 'macOS kernel', 'launchd': 'System manager (launchd)', 'windowserver': 'Screen (WindowServer)', 'loginwindow': 'Sign-in window', 'dock': 'Dock', 'finder': 'Finder', 'systemuiserver': 'Menu bar', //
  'controlcenter': 'Control Centre', 'notificationcenter': 'Notification Centre', 'spotlight': 'Spotlight', 'mds': 'File search (Spotlight)', 'mds_stores': 'File search (Spotlight)', 'mdworker_shared': 'File search (Spotlight)', 'mdworker': 'File search (Spotlight)',
  'coreaudiod': 'Sound', 'bluetoothd': 'Bluetooth', 'airportd': 'Wi-Fi', 'configd': 'Network settings', 'mdnsresponder': 'Name lookup (DNS)', 'cloudd': 'iCloud', 'bird': 'iCloud Drive', 'photoanalysisd': 'Photos (finding faces)',
  'photolibraryd': 'Photos', 'backupd': 'Time Machine', 'softwareupdated': 'Updates', 'xprotect': 'Virus check (XProtect)', 'xprotectservice': 'Virus check (XProtect)', 'syspolicyd': 'App check (Gatekeeper)', 'trustd': 'Certificates',
  'cfprefsd': 'Settings of apps', 'distnoted': 'Messages between apps', 'usernoted': 'Notifications', 'fseventsd': 'File changes', 'powerd': 'Power', 'logd': 'System log', 'cupsd': 'Printing', 'sharingd': 'AirDrop and sharing',
  'rapportd': 'Your other Apple devices', 'nsurlsessiond': 'Downloads in the background', 'com.apple.webkit.webcontent': 'Web page (Safari)', 'com.apple.webkit.networking': 'Web network (Safari)', 'code': 'VS Code',
  'satas': 'Satas', 'satas-recorder': 'Satas recorder', 'dart': 'Dart', 'dartvm': 'Dart', 'java': 'Java',
};

String procName(Proc p) {
  final had = _names[p.key];
  if (had != null) return had;
  if (_names.length > 6000) _names.clear();
  return _names[p.key] = _nameOf(p);
}

String _nameOf(Proc p) {
  final k = _known[p.exe.toLowerCase()];
  if (k != null) return k;
  final path = procPath(p);
  if (path.endsWith('.app')) return _known[baseName(path).replaceFirst('.app', '').toLowerCase()] ?? baseName(path).replaceFirst('.app', '');
  var exe = path.isEmpty ? p.exe : baseName(path);
  if (_runners.hasMatch(exe) && p.mine) {
    // a script: the name of the script says more than "python3"
    final s = pidArgs(p.id).skip(1).where((a) => !a.startsWith('-')).firstOrNull;
    if (s != null && !s.contains(' ')) {
      final b = baseName(s).replaceFirst(RegExp(r'\.(py|pl|rb|js|sh|jar)$'), '');
      if (b.isNotEmpty && b.length < 40 && b != 'app') exe = b;
    }
  }
  return _known[exe.toLowerCase()] ?? exe;
}

/// Parts of macOS that must keep running: ending one freezes the Mac or signs you out.
const _critical = {
  'kernel_task', 'launchd', 'windowserver', 'loginwindow', 'launchservicesd', 'opendirectoryd', 'securityd', 'configd', 'coreservicesd', 'diskarbitrationd', 'powerd', 'logd', 'notifyd', 'runningboardd', 'cfprefsd', 'distnoted', 'mdnsresponder', 'coreaudiod', 'bluetoothd', //
};
bool isCritical(Proc p) => p.id <= 1 || _critical.contains(p.exe.toLowerCase());

/// macOS itself and its services, not something the user opened.
bool isSystemPart(String path, String exe) {
  if (_critical.contains(exe.toLowerCase())) return true;
  return path.isEmpty || path.startsWith('/System/') || path.startsWith('/usr/') || path.startsWith('/sbin/') || path.startsWith('/bin/') || path.startsWith('/Library/Apple/') || path.startsWith('/private/var/db/');
}

// ---------------------------------------------------------------- control

/// Is this still the same process, not a new one that got the same number?
bool _same(Proc p) => p.mine ? _one(p.id)?.key == p.key : _others[p.id]?.key == p.key;

/// Asks an app to quit, like Command-Q. It can still ask to save. False when it is not an app with a window.
bool askClose(List<Proc> procs) {
  final ids = {for (final p in procs) if (!isCritical(p) && p.id != pid) p.id};
  return Windows.close(ids);
}

/// Ends processes at once. Returns how many ended and how many macOS refused.
(int, int) endNow(List<Proc> procs) {
  var ok = 0, no = 0;
  for (final p in procs) {
    if (isCritical(p) || p.id == pid || !_same(p)) continue;
    Process.killPid(p.id, ProcessSignal.sigkill) ? ok++ : no++;
  }
  return (ok, no);
}

/// "Nice" numbers: the lower, the sooner a program gets the processor. Going down needs the administrator.
const priorities = [(19, 'Low'), (10, 'Below normal'), (0, 'Normal'), (-5, 'Above normal'), (-10, 'High')];

int priorityOf(Proc p) {
  final v = _one(p.id)?.basePriority ?? p.basePriority;
  return priorities.map((x) => x.$1).reduce((a, b) => (a - v).abs() <= (b - v).abs() ? a : b);
}

/// Changes the priority of an app. Asks for the password when macOS wants one. Returns null when it worked.
Future<String?> setPriority(List<Proc> procs, int nice) async {
  final ids = [for (final p in procs) if (!isCritical(p) && _same(p)) '${p.id}'];
  if (ids.isEmpty) return 'It has ended';
  final args = ['$nice', '-p', ...ids];
  final (code, _, _) = await run('/usr/bin/renice', args);
  if (code == 0) return null;
  final (ok, text) = await runAdmin('/usr/bin/renice ${args.join(' ')} >/dev/null');
  return ok ? null : text;
}
