// Everything on this PC that can be updated: the apps from A to Z, Linux itself, drivers and the BIOS. It asks the
// stores this Linux has: its own packages (apt, dnf, pacman, zypper), Flatpak, Snap and the firmware service.
// Reading needs no password.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/store.dart';
import 'elevate.dart';
import 'pkg.dart';
import 'ps.dart';
import 'system.dart';

/// One program on this PC.
class PcApp {
  final String name, id, have, latest, source; // latest empty = nothing newer known; source: system, flatpak, snap or empty
  const PcApp(this.name, this.id, this.have, this.latest, this.source);
  bool get behind => latest.isNotEmpty;

  /// A store on this PC knows its newest version. The others (AppImages, own installers) update themselves.
  bool get tracked => source.isNotEmpty;
  bool get store => source == 'flatpak' || source == 'snap';
  factory PcApp.from(Map m) => PcApp('${m['n']}', '${m['i']}', '${m['h']}', '${m['l']}', '${m['s']}');
  Map<String, String> toJson() => {'n': name, 'i': id, 'h': have, 'l': latest, 's': source};
}

/// One update of Linux itself.
class WinUpdate {
  final String id, title, kind; // Linux, Security, Driver, Firmware
  final int size;
  final bool needed;
  const WinUpdate(this.id, this.title, this.kind, this.size, this.needed);
}

class DriverInfo {
  final String name, maker, version, kind;
  final DateTime? date;
  const DriverInfo(this.name, this.maker, this.version, this.kind, this.date);
}

class PcState {
  final String windows, bios, model;
  final DateTime? biosDate, virusAt, windowsAt; // virusAt: when the list of new versions was last asked for
  final bool restart;
  final List<DriverInfo> drivers;
  const PcState(this.windows, this.bios, this.model, this.biosDate, this.virusAt, this.windowsAt, this.restart, this.drivers);
}

/// A package with something newer: (name, old version, new version, is it a security fix?).
typedef Newer = (String, String, String, bool);

/// `apt list --upgradable`: "firefox/noble-updates,noble-security 130 amd64 [upgradable from: 129]"
List<Newer> parseApt(String t) => [
      for (final m in RegExp(r'^([^/\s]+)/(\S+) (\S+) \S+ \[upgradable from: ([^\]]+)\]', multiLine: true).allMatches(t)) (m[1]!, m[4]!, m[3]!, m[2]!.contains('security')),
    ];

/// `dnf check-update`: "firefox.x86_64   130.0-1.fc44   updates". What it replaces stands after "Obsoleting".
List<Newer> parseDnf(String t, Map<String, String> have, Set<String> security) => [
      for (final m in RegExp(r'^(\S+)\.(?:x86_64|aarch64|noarch|i686)\s+(\S+)\s+\S+\s*$', multiLine: true).allMatches(t.split(RegExp(r'^Obsolet', multiLine: true)).first))
        (m[1]!, have[m[1]!] ?? '', m[2]!, security.contains(m[1]!)),
    ];

/// `checkupdates` and `pacman -Qu`: "linux 6.17.1-1 -> 6.17.2-1"
List<Newer> parsePacman(String t) => [for (final m in RegExp(r'^(\S+) (\S+) -> (\S+)', multiLine: true).allMatches(t)) (m[1]!, m[2]!, m[3]!, false)];

/// `zypper list-updates`: "v | repo-oss | bash | 5.2-1 | 5.2-2 | x86_64"
List<Newer> parseZypper(String t) => [
      for (final l in t.split('\n'))
        if (l.split('|').map((x) => x.trim()).toList() case final f when f.length >= 6 && f[0].startsWith('v')) (f[2], f[3], f[4], false),
    ];

class PcUpdates {
  static const _long = Duration(minutes: 3);
  static List<Newer>? _newer;
  static DateTime _newerAt = DateTime(0);
  static Future<List<Newer>>? _asking;

  static Future<Map<String, String>> _rpms() async => {
        for (final l in (await runText('rpm', ['-qa', '--qf', r'%{NAME}\t%{VERSION}-%{RELEASE}\n'], timeout: _long)).split('\n'))
          if (l.split('\t') case [final n, final v]) n: v,
      };

  /// Every package of this Linux that has a newer version. Asked once for the two lists that need it.
  static Future<List<Newer>> _packages() {
    if (_newer != null && DateTime.now().difference(_newerAt).inSeconds < 60) return Future.value(_newer);
    return _asking ??= () async {
      final l = switch (pm) {
        Pm.apt => parseApt(await runText('apt', ['list', '--upgradable'], timeout: _long)),
        Pm.dnf => await _dnf(),
        Pm.pacman => parsePacman(has('checkupdates') ? await runText('checkupdates', [], timeout: _long) : await runText('pacman', ['-Qu'], timeout: _long)),
        Pm.zypper => parseZypper(await runText('zypper', ['--non-interactive', '--no-refresh', 'list-updates'], timeout: _long)),
        _ => <Newer>[],
      };
      _newerAt = DateTime.now();
      return _newer = l;
    }()
        .whenComplete(() => _asking = null);
  }

  static Future<List<Newer>> _dnf() async {
    final exe = has('dnf') ? 'dnf' : (has('dnf5') ? 'dnf5' : 'yum');
    final r = await Future.wait([
      runText(exe, ['check-update', '-q'], timeout: _long),
      runText(exe, exe == 'yum' ? ['updateinfo', 'list', 'security', '-q'] : ['updateinfo', 'list', '--security', '-q'], timeout: _long),
    ]);
    final sec = {for (final m in RegExp(r'\s(\S+?)-[^-\s]+-[^-\s]+\.(?:x86_64|aarch64|noarch|i686)\b').allMatches(r[1])) m[1]!};
    return parseDnf(r[0], await _rpms(), sec);
  }

  /// The packages that put an app in the menu: package -> name in the menu.
  static Future<Map<String, String>> _owners() async {
    final files = <String>[];
    for (final d in ['/usr/share/applications', '/usr/local/share/applications']) {
      try {
        files.addAll([for (final f in Directory(d).listSync()) if (f.path.endsWith('.desktop')) f.path]);
      } catch (_) {}
    }
    if (files.isEmpty) return {};
    final out = <String, String>{};
    void add(String pkg, String file) {
      if (pkg.isEmpty) return;
      try {
        final t = File(file).readAsStringSync(), first = t.split(RegExp(r'^\[Desktop Action', multiLine: true)).first;
        if (RegExp(r'^(NoDisplay|Hidden)=true', multiLine: true).hasMatch(first)) return;
        final n = RegExp(r'^Name=(.+)$', multiLine: true).firstMatch(first)?[1]?.trim();
        // a package with many entries (LibreOffice) keeps the shortest name
        if (n != null && (out[pkg] == null || n.length < out[pkg]!.length)) out[pkg] = n;
      } catch (_) {}
    }

    switch (pm) {
      case Pm.apt:
        for (final l in (await runText('dpkg-query', ['-S', ...files], timeout: _long)).split('\n')) {
          final at = l.lastIndexOf(': ');
          if (at > 0) add(l.substring(0, at).split(',').first.split(':').first.trim(), l.substring(at + 2).trim());
        }
      case Pm.dnf || Pm.zypper:
        final l = (await runText('rpm', ['-qf', '--qf', r'%{NAME}\n', ...files], timeout: _long)).split('\n');
        for (var i = 0; i < files.length && i < l.length; i++) {
          if (!l[i].contains(' ')) add(l[i].trim(), files[i]);
        }
      case Pm.pacman:
        for (final m in RegExp(r'^(\S+) is owned by (\S+) ', multiLine: true).allMatches(await runText('pacman', ['-Qo', ...files], timeout: _long))) {
          add(m[2]!, m[1]!);
        }
      default:
    }
    return out;
  }

  static Future<Map<String, String>> _versions() async => switch (pm) {
        Pm.apt => {
            for (final l in (await runText('dpkg-query', ['-W', '-f', r'${Package}\t${Version}\n'], timeout: _long)).split('\n'))
              if (l.split('\t') case [final n, final v]) n: v,
          },
        Pm.dnf || Pm.zypper => await _rpms(),
        Pm.pacman => {
            for (final l in (await runText('pacman', ['-Q'], timeout: _long)).split('\n'))
              if (l.split(' ') case [final n, final v]) n: v,
          },
        _ => {},
      };

  static Future<List<PcApp>> _system() async {
    final own = await _owners();
    if (own.isEmpty) return [];
    final r = await Future.wait([_versions(), _packages()]);
    final have = r[0] as Map<String, String>, newer = {for (final n in r[1] as List<Newer>) n.$1: n.$3};
    return [for (final e in own.entries) PcApp(e.value, e.key, have[e.key] ?? '', newer[e.key] ?? '', 'system')];
  }

  static Future<List<PcApp>> _flatpak() async {
    if (!has('flatpak')) return [];
    final r = await Future.wait([
      runText('flatpak', ['list', '--app', '--columns=name,application,version'], timeout: _long),
      runText('flatpak', ['remote-ls', '--updates', '--app', '--columns=application,version'], timeout: _long),
    ]);
    final newer = {for (final l in r[1].split('\n')) if (l.split('\t') case [final id, ...final v] when id.contains('.')) id: v.isEmpty ? '' : v.first};
    return [
      for (final l in r[0].split('\n'))
        if (l.split('\t') case [final n, final id, ...final v] when id.contains('.'))
          PcApp(n, id, v.isEmpty ? '' : v.first, newer.containsKey(id) ? (newer[id]!.isEmpty || newer[id] == (v.isEmpty ? '' : v.first) ? 'newer build' : newer[id]!) : '', 'flatpak'),
    ];
  }

  static Future<List<PcApp>> _snap() async {
    if (!has('snap')) return [];
    List<List<String>> rows(String t) => [for (final l in t.split('\n').skip(1)) if (l.trim().isNotEmpty) l.trim().split(RegExp(r'\s+'))];
    final r = await Future.wait([runText('snap', ['list']), runText('snap', ['refresh', '--list'], timeout: _long)]);
    final newer = {for (final f in rows(r[1])) if (f.length > 1) f[0]: f[1]};
    const inside = {'base', 'snapd', 'gadget', 'kernel', 'core'};
    return [
      for (final f in rows(r[0]))
        if (f.length > 2 && !inside.contains(f.last.split(',').first) && !RegExp(r'^(core\d*|bare|snapd|gnome-\d|gtk-common|kf\d)').hasMatch(f[0])) PcApp(f[0][0].toUpperCase() + f[0].substring(1), f[0], f[1], newer[f[0]] ?? '', 'snap'),
    ];
  }

  /// AppImages in the usual places: they update themselves, or not at all.
  static List<PcApp> _images() {
    final out = <PcApp>[];
    for (final d in ['$home/Applications', '$home/.local/bin', '$home/AppImages', downloadsDir, desktopDir, '/opt']) {
      try {
        for (final f in Directory(d).listSync().whereType<File>()) {
          final n = baseName(f.path);
          if (!n.toLowerCase().endsWith('.appimage')) continue;
          final v = RegExp(r'[-_]v?(\d+(?:\.\d+)+)').firstMatch(n)?[1] ?? '';
          out.add(PcApp(n.replaceFirst(RegExp(r'\.appimage$', caseSensitive: false), '').split(RegExp(r'[-_]v?\d')).first, f.path, v, '', ''));
        }
      } catch (_) {}
    }
    return out;
  }

  /// Every app in the menu, from A to Z. Null = this Linux has no store Satas knows.
  static Future<List<PcApp>?> apps() async {
    final r = await Future.wait([
      for (final f in [_system, _flatpak, _snap]) f().catchError((_) => <PcApp>[]),
    ]);
    final l = [...r[0], ...r[1], ...r[2], ..._images()];
    if (l.isEmpty) return null;
    return l..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  // ---------- programs you do not want to be updated
  static Set<String> get left => {...((Store.jsonOf('upd_left') as List?) ?? const []).cast<String>()};
  static void leave(String id, bool v) => Store.setJson('upd_left', (v ? (left..add(id)) : (left..remove(id))).toList());

  static final _safe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.+_:@-]*$');

  /// The command that updates just these packages. Arch updates everything together: a part alone would break things.
  static String? _update(List<String> names) {
    final n = names.where(_safe.hasMatch).join(' ');
    if (n.isEmpty) return null;
    return switch (pm) {
      Pm.apt => 'export DEBIAN_FRONTEND=noninteractive; apt-get install -y --only-upgrade -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold $n',
      Pm.dnf => '${has('dnf') ? 'dnf' : (has('dnf5') ? 'dnf5' : 'yum')} upgrade -y $n',
      Pm.pacman => 'pacman -Syu --noconfirm',
      Pm.zypper => 'zypper --non-interactive update $n',
      _ => null,
    };
  }

  static String _short(String t) {
    final l = t.trim().split('\n').where((x) => x.trim().isNotEmpty).toList();
    return l.isEmpty ? '' : l.last.trim();
  }

  static Future<String?> _system2(List<String> names) async {
    if (sealedSystem) return 'This Linux updates itself as a whole (for example with rpm-ostree upgrade), not one program at a time.';
    final c = _update(names);
    if (c == null) return 'Satas does not know how this Linux updates its programs.';
    final (ok, text) = await runAdmin(c, timeout: const Duration(minutes: 40));
    _newer = null;
    if (ok) return null;
    if (text.contains('Could not get lock') || text.contains('unable to lock database') || text.contains('is locked')) return 'Another program is installing something right now. Try again when it is done.';
    return _short(text).isEmpty ? 'It did not work.' : _short(text);
  }

  /// Updates one program and looks whether it worked. Null = it did.
  static Future<String?> updateApp(PcApp a) async {
    String? e;
    switch (a.source) {
      case 'flatpak':
        final (code, out, err) = await run('flatpak', ['update', '-y', '--noninteractive', a.id], timeout: const Duration(minutes: 30));
        if (code != 0) e = _short('$out\n$err');
      case 'snap':
        final (code, out, err) = await run('pkexec', [askInWindow, 'snap', 'refresh', a.id], timeout: const Duration(minutes: 30));
        if (code != 0) e = lacksWindow(code, err) ? noWindow : code == 126 ? 'The password window was closed.' : _short('$out\n$err');
      default:
        e = await _system2([a.id]);
    }
    if (e == null) {
      log(a.name, a.have, a.latest);
      return null;
    }
    if (e.contains('running') && a.source == 'snap') return 'Close ${a.name} first, then try again.';
    return '${a.name}: ${e.isEmpty ? 'it did not work' : e}';
  }

  // ---------- Linux itself, firmware

  static String _kind(Newer n) => RegExp(r'^(linux(-|$)|kernel(-|$)|nvidia|mesa|xserver-xorg-video|xf86-video|firmware-|linux-firmware|akmod|dkms|intel-media|libva|vulkan-)').hasMatch(n.$1)
      ? (n.$4 ? 'Security' : 'Driver')
      : (n.$4 ? 'Security' : 'Linux');

  /// What Linux itself has waiting: every package that is not an app in the menu, and new firmware.
  static Future<List<WinUpdate>> windows() async {
    final r = await Future.wait([_packages(), _owners(), _firmware()]);
    final own = r[1] as Map<String, String>;
    final l = [for (final n in r[0] as List<Newer>) if (!own.containsKey(n.$1)) WinUpdate(n.$1, '${n.$1}  ${n.$2.isEmpty ? '' : '${n.$2}  →  '}${n.$3}', _kind(n), 0, true)];
    int rank(String k) => const {'Security': 0, 'Driver': 1, 'Linux': 2}[k] ?? 3;
    l.sort((a, b) => rank(a.kind) != rank(b.kind) ? rank(a.kind) - rank(b.kind) : a.title.compareTo(b.title));
    return [...l, ...r[2] as List<WinUpdate>];
  }

  static Future<List<WinUpdate>> _firmware() async {
    final j = await runJson('fwupdmgr', ['get-updates', '--json', '--no-unreported-check'], timeout: const Duration(seconds: 60));
    return [
      for (final d in listOf(j is Map ? j['Devices'] : null))
        if (listOf(d['Releases']).firstOrNull case final rel?) WinUpdate('${d['DeviceId']}', '${d['Name']}  ${d['Version'] ?? ''}  →  ${rel['Version'] ?? ''}', 'Firmware', numOf(rel['Size'])?.toInt() ?? 0, true),
    ];
  }

  /// Installs what was chosen. The desktop asks for the password once.
  static Future<(bool, String)> installWindows(List<WinUpdate> l) async {
    final names = [for (final u in l) if (u.kind != 'Firmware') u.id];
    if (names.isEmpty) return (false, 'Firmware is best done with the program of your desktop (GNOME Software, Discover) or "fwupdmgr update", with the charger in.');
    final e = await _system2(names);
    if (e != null) return (false, e);
    for (final u in l) {
      if (u.kind != 'Firmware') log(u.title.split('  ').first, '', u.title.split('  →  ').last);
    }
    return (true, '${pm == Pm.pacman ? 'Everything was' : '${names.length} of ${names.length}'} installed.${restartNeeded() ? ' Restart the PC to finish.' : ''}');
  }

  /// Is a newer kernel installed than the one that runs, or does Linux say so itself?
  static bool restartNeeded() {
    if (File('/run/reboot-required').existsSync() || File('/var/run/reboot-required').existsSync()) return true;
    final now = readText('/proc/sys/kernel/osrelease');
    if (now.isEmpty || now.contains('microsoft') || !Directory('/usr/lib/modules').existsSync()) return false;
    // Arch deletes the parts of the old kernel at once
    return pm == Pm.pacman && !Directory('/usr/lib/modules/$now').existsSync();
  }

  static Future<PcState> state() async {
    DateTime? date(String p) {
      try {
        final s = FileStat.statSync(p);
        return s.type == FileSystemEntityType.notFound ? null : s.modified;
      } catch (_) {
        return null;
      }
    }

    final last = switch (pm) {
      Pm.apt => date('/var/log/dpkg.log') ?? date('/var/lib/dpkg/status'),
      Pm.pacman => date('/var/lib/pacman/local'),
      _ => date('/var/lib/rpm/rpmdb.sqlite') ?? date('/usr/lib/sysimage/rpm/rpmdb.sqlite'),
    };
    final asked = switch (pm) { Pm.apt => date('/var/lib/apt/periodic/update-success-stamp') ?? date('/var/lib/apt/lists/partial'), Pm.pacman => date('/var/lib/pacman/sync'), _ => null };
    final b = RegExp(r'^(\d\d)/(\d\d)/(\d{4})$').firstMatch(readText('/sys/class/dmi/id/bios_date'));
    final lenovo = dmi('sys_vendor').toLowerCase().contains('lenovo');
    return PcState('$distroName (kernel ${readText('/proc/sys/kernel/osrelease')})', dmi('bios_version'), [dmi('sys_vendor'), if (lenovo) dmi('product_version'), dmi('product_name')].where((s) => s.isNotEmpty).join(' '),
        b == null ? null : DateTime(int.parse(b[3]!), int.parse(b[1]!), int.parse(b[2]!)), asked, last, restartNeeded(), await _drivers());
  }

  /// The parts of the PC and the driver each one uses. Drivers are part of the kernel, so they carry its version.
  static Future<List<DriverInfo>> _drivers() async {
    final out = <DriverInfo>[], seen = <String>{};
    final kernel = readText('/proc/sys/kernel/osrelease');
    for (final block in (await runText('lspci', ['-vmmk'])).split('\n\n')) {
      final m = {for (final l in block.split('\n')) if (l.contains(':')) l.substring(0, l.indexOf(':')): l.substring(l.indexOf(':') + 1).trim()};
      final drv = m['Driver'];
      if (drv == null || drv == 'pcieport' || !seen.add('${m['Device']}$drv')) continue;
      final own = readText('/sys/module/${drv.replaceAll('-', '_')}/version');
      out.add(DriverInfo('${m['Device']}', '${m['Vendor']}'.replaceFirst(' Corporation', ''), own.isEmpty ? '$drv (kernel ${kernel.split('-').first})' : '$drv $own', '${m['Class']}', null));
    }
    return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Asks the servers of this Linux for the newest list. Needs the password, except on Arch and Fedora.
  static Future<String?> virusList() async {
    _newer = null;
    final c = switch (pm) { Pm.apt => 'apt-get update', Pm.zypper => 'zypper --non-interactive refresh', _ => null };
    if (c == null) return null;
    final (ok, text) = await runAdmin(c);
    return ok ? null : _short(text);
  }

  // ---------- what was updated, and when
  static File get _log => File('${dataDir.path}/updates.jsonl');
  static void log(String what, String from, String to) {
    try {
      _log.writeAsStringSync('${jsonEncode({'t': DateTime.now().toIso8601String(), 'what': what, 'from': from, 'to': to})}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static List<Map> history() {
    try {
      return [for (final l in _log.readAsLinesSync().reversed.take(200)) jsonDecode(l) as Map];
    } catch (_) {
      return const [];
    }
  }
}
