// Every running program, straight from Linux (/proc): processor time, memory, threads, open files and disk use.
// Also: end a program, change its priority, free its unused memory, and find its name.
import 'dart:async';
import 'dart:io';

import '../core/paths.dart';
import 'desktop_files.dart';
import 'elevate.dart';
import 'native.dart';
import 'ps.dart';
import 'windows.dart';

final int cpuCount = Platform.numberOfProcessors;

/// One running process at one moment. Times are in 100 ns units, sizes in bytes.
class Proc {
  final int id, parent, threads, handles, cpu, created, memory, privateMem, pageFaults;
  final int read, written, other, basePriority, session;
  final String exe;
  const Proc(this.id, this.parent, this.exe, this.threads, this.handles, this.cpu, this.created, this.memory, this.privateMem, this.pageFaults, this.read, this.written,
      this.other, this.basePriority, this.session);

  /// The most memory it ever had. Read only when somebody looks.
  int get peakMem => procTable('/proc/$id/status')['VmHWM'] ?? memory;

  /// Same process in two readings (Linux uses process numbers again).
  String get key => '$id:$created';

  /// [created] counts from the start of the PC.
  DateTime get started => DateTime.fromMillisecondsSinceEpoch(bootTime * 1000 + created ~/ 10000);
}

class ProcThread {
  final int tid, cpu, priority, state, reason, switches;
  const ProcThread(this.tid, this.cpu, this.priority, this.state, this.reason, this.switches);
  String get stateText => switch (String.fromCharCode(state)) {
        'R' => 'Running', 'S' => 'Waiting', 'D' => 'Waiting for a disk', 'T' || 't' => 'Paused', 'Z' || 'X' => 'Ended', 'I' => 'Idle', _ => 'Waiting', //
      };
}

/// Parts of Linux itself (kernel threads) all go under this name.
const kernelName = 'kernel';
final int _tick100ns = 10000000 ~/ clockTicks;

int _round = 0;
final _fds = <String, int>{}; // process -> open files

int _openFiles(int id) {
  final s = FileStat.statSync('/proc/$id/fd');
  if (s.type == FileSystemEntityType.notFound) return 0;
  if (s.size > 0) return s.size; // new kernels say it at once
  try {
    return Directory('/proc/$id/fd').listSync(followLinks: false).length;
  } catch (_) {
    return 0; // another account's program
  }
}

List<int> _pids() {
  try {
    return [for (final e in Directory('/proc').listSync(followLinks: false)) ?int.tryParse(e.path.substring(6))]..sort();
  } catch (_) {
    return const [];
  }
}

Proc? _one(int id) {
  final s = readProc('/proc/$id/stat');
  if (s == null) return null;
  final a = s.indexOf('('), b = s.lastIndexOf(')');
  if (a < 0 || b < a) return null;
  final f = s.substring(b + 2).trimRight().split(' ');
  if (f.length < 22) return null;
  int n(int i) => int.tryParse(f[i]) ?? 0;
  final parent = n(1), kernel = id == 2 || parent == 2, created = n(19) * _tick100ns, key = '$id:$created';
  var rd = 0, wr = 0, shared = 0;
  if (!kernel) {
    final io = readProc('/proc/$id/io'); // only of this account's own programs
    if (io != null) {
      for (final l in io.split('\n')) {
        if (l.startsWith('read_bytes: ')) rd = int.tryParse(l.substring(12)) ?? 0;
        if (l.startsWith('write_bytes: ')) wr = int.tryParse(l.substring(13)) ?? 0;
      }
    }
    final m = readProc('/proc/$id/statm')?.split(' ');
    if (m != null && m.length > 2) shared = int.tryParse(m[2]) ?? 0;
    // counting open files is the slow part, so each program has its turn
    if (!_fds.containsKey(key) || id % 8 == _round % 8) _fds[key] = _openFiles(id);
  }
  final rss = n(21);
  return Proc(id, parent, kernel ? kernelName : s.substring(a + 1, b), n(17), kernel ? 0 : _fds[key] ?? 0, (n(11) + n(12)) * _tick100ns, created, (rss - shared).clamp(0, rss) * pageSize,
      rss * pageSize, n(7) + n(9), rd, wr, 0, n(16), n(3));
}

List<Proc> readProcs() {
  _round++;
  if (_fds.length > 6000) _fds.clear();
  return [for (final id in _pids()) ?_one(id)];
}

/// The threads of the given processes.
Map<int, List<ProcThread>> readThreads(Set<int> pids) {
  final out = <int, List<ProcThread>>{};
  for (final id in pids) {
    final l = <ProcThread>[];
    try {
      for (final t in Directory('/proc/$id/task').listSync(followLinks: false)) {
        final s = readProc('${t.path}/stat');
        if (s == null) continue;
        final f = s.substring(s.lastIndexOf(')') + 2).split(' ');
        if (f.length < 20) continue;
        l.add(ProcThread(int.parse(baseName(t.path)), ((int.tryParse(f[11]) ?? 0) + (int.tryParse(f[12]) ?? 0)) * _tick100ns, int.tryParse(f[16]) ?? 0, f[0].codeUnitAt(0), 0, 0));
      }
    } catch (_) {}
    out[id] = l;
  }
  return out;
}

/// Busy and total time of every processor thread since start.
List<(int, int)> readCores() {
  final out = <(int, int)>[];
  for (final l in (readProc('/proc/stat') ?? '').split('\n')) {
    if (!RegExp(r'^cpu\d').hasMatch(l)) continue;
    final f = [for (final x in l.split(' ').skip(1)) int.tryParse(x) ?? 0];
    if (f.length < 7) continue;
    var total = 0;
    for (final x in f.take(8)) {
      total += x;
    }
    out.add((total - f[3] - f[4], total)); // idle, and waiting for a disk
  }
  return out;
}

/// Totals for the whole PC, in bytes.
class MemInfo {
  final int commit, commitLimit, commitPeak, total, available, cache, kernelPaged, kernelNonpaged, handles, processes, threads;
  final int free, dirty, swapTotal, swapFree, zram;
  const MemInfo(this.commit, this.commitLimit, this.commitPeak, this.total, this.available, this.cache, this.kernelPaged, this.kernelNonpaged, this.handles,
      this.processes, this.threads, {this.free = 0, this.dirty = 0, this.swapTotal = 0, this.swapFree = 0, this.zram = 0});
  int get used => total - available;
  static int _peak = 0;

  static MemInfo? read() {
    final m = procTable('/proc/meminfo');
    final total = m['MemTotal'] ?? 0;
    if (total == 0) return null;
    int v(String k) => m[k] ?? 0;
    final commit = v('Committed_AS');
    if (commit > _peak) _peak = commit;
    final load = (readProc('/proc/loadavg') ?? '').split(' ');
    final threads = load.length > 3 ? int.tryParse(load[3].split('/').last) ?? 0 : 0;
    return MemInfo(commit, v('CommitLimit'), _peak, total, m['MemAvailable'] ?? v('MemFree'), v('Cached') + v('SReclaimable') + v('Buffers'), v('SReclaimable'),
        v('SUnreclaim') + v('KernelStack') + v('PageTables'), int.tryParse((readProc('/proc/sys/fs/file-nr') ?? '0').split(RegExp(r'\s')).first) ?? 0, 0, threads,
        free: v('MemFree'), dirty: v('Dirty') + v('Writeback'), swapTotal: v('SwapTotal'), swapFree: v('SwapFree'), zram: v('Zswapped'));
  }
}

/// What went between the memory and the drives since the PC started: everything read and written, and what was moved to
/// swap and back. Linux has no counter for the bytes that go in and out of the memory chips themselves.
class IoTotals {
  final int bytesRead, bytesWritten, pagesIn, pagesOut;
  const IoTotals(this.bytesRead, this.bytesWritten, this.pagesIn, this.pagesOut);
  static final page = pageSize;

  static IoTotals? read() => parse(readProc('/proc/vmstat') ?? '');

  static IoTotals? parse(String text) {
    final m = <String, int>{
      for (final l in text.split('\n'))
        if (l.startsWith('pgpg') || l.startsWith('pswp')) l.split(' ').first: int.tryParse(l.split(' ').last) ?? 0,
    };
    if (!m.containsKey('pgpgin')) return null;
    return IoTotals(m['pgpgin']! * 1024, (m['pgpgout'] ?? 0) * 1024, m['pswpin'] ?? 0, m['pswpout'] ?? 0); // the first two are in KB
  }

  /// Bytes since [b]: read, written, back from swap, moved to swap. After a restart it counts from 0.
  List<double> since(IoTotals b) => [
        for (final (now, old, size) in [(bytesRead, b.bytesRead, 1), (bytesWritten, b.bytesWritten, 1), (pagesIn, b.pagesIn, page), (pagesOut, b.pagesOut, page)])
          (now >= old ? now - old : now) * size.toDouble(),
      ];
}

// ---------------------------------------------------------------- names

final _paths = <String, String>{}; // process key -> full path ('' = kept private by Linux)
final _names = <String, String>{}; // process key -> friendly name

String procPath(Proc p) {
  if (p.exe == kernelName) return '';
  final known = _paths[p.key];
  if (known != null) return known;
  if (_paths.length > 4000) _paths.clear();
  var path = '';
  try {
    path = Link('/proc/${p.id}/exe').targetSync().replaceFirst(RegExp(r' \(deleted\)$'), '');
  } catch (_) {
    final first = _args(p.id).firstOrNull ?? '';
    if (first.startsWith('/')) path = first.split(' ').first;
  }
  if (path.contains('/.mount_')) {
    // an AppImage is mounted in another folder every time: its own file is the lasting place
    path = RegExp(r'(?:^|\x00)APPIMAGE=([^\x00]+)').firstMatch(readProc('/proc/${p.id}/environ') ?? '')?[1] ?? path;
  }
  return _paths[p.key] = path;
}

List<String> _args(int id) => (readProc('/proc/$id/cmdline') ?? '').split('\x00')..removeWhere((s) => s.isEmpty);

/// The words of the command that started a program.
List<String> readCommand(int id) => _args(id);

final _runners = RegExp(r'^(python[\d.]*|perl|ruby|node|nodejs|electron\d*|java|bash|dash|sh|zsh|fish|gjs|gjs-console|mono|wine\d*(-preloader)?)$');

const _known = {
  kernelName: 'Linux kernel', 'systemd': 'System manager (systemd)', 'init': 'System manager', 'dbus-daemon': 'Message bus (D-Bus)', 'dbus-broker': 'Message bus (D-Bus)', //
  'gnome-shell': 'GNOME desktop', 'plasmashell': 'KDE Plasma desktop', 'kwin_wayland': 'KDE window manager', 'kwin_x11': 'KDE window manager', 'cinnamon': 'Cinnamon desktop',
  'xfwm4': 'Xfce window manager', 'xfce4-panel': 'Xfce panel', 'xorg': 'Display server (Xorg)', 'xwayland': 'Display for older apps (Xwayland)', 'sway': 'Sway', 'hyprland': 'Hyprland',
  'pipewire': 'Sound (PipeWire)', 'pipewire-pulse': 'Sound (PipeWire)', 'wireplumber': 'Sound (WirePlumber)', 'pulseaudio': 'Sound (PulseAudio)', 'networkmanager': 'Network (NetworkManager)',
  'wpa_supplicant': 'Wi-Fi', 'iwd': 'Wi-Fi', 'bluetoothd': 'Bluetooth', 'cupsd': 'Printing', 'polkitd': 'Permission questions (polkit)', 'packagekitd': 'Updates (PackageKit)', 'snapd': 'Snap apps service',
  'systemd-journal': 'System log', 'systemd-journald': 'System log', 'systemd-logind': 'Sign-in service', 'systemd-resolved': 'Name lookup (DNS)', 'systemd-udevd': 'Devices service',
  'tracker-miner-fs-3': 'File search (Tracker)', 'localsearch-3': 'File search', 'baloo_file': 'File search (Baloo)', 'dockerd': 'Docker', 'containerd': 'Docker (containerd)', 'code': 'VS Code',
  'satas': 'Satas', 'satas-recorder': 'Satas recorder', 'dart': 'Dart', 'dartvm': 'Dart', 'java': 'Java', 'msedge': 'Edge', 'webkitwebprocess': 'Web view (inside apps)',
};

String procName(Proc p) {
  final had = _names[p.key];
  if (had != null) return had;
  if (_names.length > 4000) _names.clear();
  return _names[p.key] = _name(p);
}

String _name(Proc p) {
  final k = _known[p.exe.toLowerCase()];
  if (k != null) return k;
  final path = procPath(p);
  var exe = path.isEmpty ? p.exe : baseName(path);
  if (_runners.hasMatch(exe)) {
    // a script: the name of the script says more than "python3"
    final s = _args(p.id).skip(1).where((a) => !a.startsWith('-')).firstOrNull;
    if (s != null && !s.contains(' ')) {
      final b = baseName(s).replaceFirst(RegExp(r'\.(py|pl|rb|js|sh|jar|asar|exe)$'), '');
      if (b.isNotEmpty && b.length < 40 && b != 'app') exe = b;
    }
  }
  final low = exe.toLowerCase();
  return _known[low] ?? appByProgram(low)?.name ?? appByProgram(p.exe)?.name ?? exe;
}

/// Parts of Linux that must keep running: ending one freezes the PC or signs you out.
const _critical = {
  kernelName, 'systemd', 'init', 'dbus-daemon', 'dbus-broker', 'dbus-broker-launch', 'dbus-broker-lau', 'xorg', 'xwayland', 'gnome-shell', 'plasmashell', 'kwin_wayland', 'kwin_x11', 'cinnamon', //
  'gnome-session-binary', 'gnome-session-b', 'ksmserver', 'startplasma-wayland', 'startplasma-x11', 'xfce4-session', 'xfwm4', 'mate-session', 'marco', 'lxqt-session', 'sway', 'hyprland', 'i3', 'mutter', 'budgie-wm', 'gala',
  'gdm3', 'gdm', 'gdm-session-worker', 'sddm', 'sddm-helper', 'lightdm', 'login', 'systemd-logind', 'systemd-journald', 'systemd-udevd', 'systemd-journal', 'polkitd', 'networkmanager', 'elogind', 'elogind-daemon', 'runit', 'openrc-init',
};
bool isCritical(Proc p) => p.id == 1 || _critical.contains(p.exe.toLowerCase());

/// The desktop and its services, not something the user opened.
bool isSystemPart(String path, String exe) {
  final p = path.toLowerCase();
  if (_critical.contains(exe.toLowerCase())) return true;
  if (RegExp(r'^/(usr/)?(s?bin|lib(exec|64)?)/(systemd|dbus|gvfs|at-spi|xdg-|gsd-|evolution-|ibus|fcitx|pipewire|wireplumber|pulse)').hasMatch(p)) return true;
  return p.isEmpty || p.contains('/libexec/') || p.startsWith('/usr/lib/systemd') || p.startsWith('/usr/sbin/') || (p.startsWith('/usr/lib/') && appByProgram(baseName(p)) == null);
}

// ---------------------------------------------------------------- control

/// Is this still the same process, not a new one that got the same number?
bool _same(Proc p) => _one(p.id)?.key == p.key;
bool isSame(Proc p) => _same(p);

/// Asks an app to close, like pressing its X. It can still ask to save. False when it has no window Satas can reach.
bool askClose(List<Proc> procs) {
  final ids = {for (final p in procs) if (!isCritical(p) && p.id != pid) p.id};
  return Windows.close(ids);
}

/// Ends processes at once. Returns how many ended and how many Linux refused.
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
  final v = _one(p.id)?.basePriority ?? 0;
  return priorities.map((x) => x.$1).reduce((a, b) => (a - v).abs() <= (b - v).abs() ? a : b);
}

/// Changes the priority of an app. Asks for the password when Linux wants one. Returns null when it worked.
Future<String?> setPriority(List<Proc> procs, int nice) async {
  // Linux keeps a number for every thread, so each one has to be told, not only the first
  Map<int, int> threads() => {
        for (final l in readThreads({for (final p in procs) if (!isCritical(p) && _same(p)) p.id}).values)
          for (final t in l) t.tid: t.priority,
      };
  final all = threads();
  if (all.isEmpty) return 'It has ended';
  final args = ['-n', '$nice', '-p', for (final t in all.keys) '$t'];
  await run('renice', args);
  // a thread that ended in the meantime is no reason to ask for the password
  if (threads().entries.every((e) => e.value == nice || !all.containsKey(e.key))) return null;
  final (ok, text) = await runAdmin('renice ${args.join(' ')} >/dev/null 2>&1\nexit 0');
  if (!ok) return text;
  return threads().entries.every((e) => e.value == nice || !all.containsKey(e.key)) ? null : 'Linux did not change it for every part of the app';
}

/// Asks Linux to take back memory that apps are not using right now. Nothing is closed and no data is lost: it goes to
/// swap (or compressed memory) and comes back when the app needs it. Works where systemd gives each account its own part.
/// Returns (bytes that became free, apps touched).
Future<(int, int)> freeMemory({Set<int>? only}) async {
  final before = memory().$3;
  final groups = <String>{};
  if (only != null) {
    for (final id in only) {
      final g = RegExp(r'^0::(.+)$', multiLine: true).firstMatch(readProc('/proc/$id/cgroup') ?? '')?[1];
      if (g != null && RegExp(r'\.(scope|service)$').hasMatch(g)) groups.add('/sys/fs/cgroup$g');
    }
  } else {
    final front = await foregroundPid();
    final mine = RegExp(r'^0::(.+)$', multiLine: true).firstMatch(readProc('/proc/$front/cgroup') ?? '')?[1];
    for (final s in ['app.slice', 'background.slice', 'session.slice']) {
      final d = Directory('/sys/fs/cgroup/user.slice/user-$myUid.slice/user@$myUid.service/$s');
      if (!d.existsSync()) continue;
      for (final g in d.listSync().whereType<Directory>()) {
        if (mine == null || !g.path.endsWith(mine)) groups.add(g.path);
      }
    }
  }
  var n = 0;
  for (final g in groups) {
    final use = procInt('$g/memory.current') ?? 0;
    if (use < 8 << 20 || !File('$g/memory.reclaim').existsSync()) continue;
    // half of it: what is in use right now stays or comes back at once
    await sh(r'echo "$2" > "$1/memory.reclaim"', args: [g, '${use ~/ 2}'], timeout: const Duration(seconds: 8));
    n++;
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final after = memory().$3;
  return (after > before ? after - before : 0, n);
}
