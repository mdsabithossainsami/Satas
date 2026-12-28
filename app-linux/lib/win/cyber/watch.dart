import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/paths.dart';
import '../../core/safe_file.dart';
import '../../core/store.dart';
import '../alerts.dart';
import '../elevate.dart';
import '../journal.dart';
import '../net.dart' show NetInfo, parseSs, wellKnown;
import '../ps.dart';
import '../recorder.dart' show recorderFile;
import '../startup.dart';
import '../sysinfo.dart' as sys;
import 'origin.dart';
import 'tools.dart';
import 'x509.dart';

// Everything here only reads this PC. Nothing is sent anywhere.

// ---------------------------------------------------------------- processes + connections

class Proc {
  final int pid, ppid;
  final String name, path, cmd, sig;
  final DateTime? start;
  final List<String> flags = [];
  final bool gone; // its file is not there any more
  int level = 0; // 0 fine, 1 look at it, 2 suspicious
  Proc(Map<String, dynamic> m)
      : pid = (m['pid'] as num?)?.toInt() ?? 0,
        ppid = (m['ppid'] as num?)?.toInt() ?? 0,
        name = '${m['name'] ?? ''}',
        path = '${m['path'] ?? ''}',
        cmd = '${m['cmd'] ?? ''}',
        sig = '${m['sig'] ?? ''}',
        gone = m['gone'] == true,
        start = DateTime.tryParse('${m['start']}')?.toLocal();
  bool get signed => sig.startsWith('ok:');
  String get signer => signed ? 'From ${sig.substring(3)}' : (path.isEmpty ? 'Belongs to Linux or another account' : 'Not from the store of your Linux');
  Map<String, dynamic> toJson() => {'pid': pid, 'ppid': ppid, 'name': name, 'path': path, 'cmd': cmd, 'sig': sig, 'start': start?.toIso8601String()};
}

class Conn {
  final int pid, lp, rp;
  final String state, la, ra, proto;
  Conn(Map<String, dynamic> m)
      : pid = (m['pid'] as num?)?.toInt() ?? 0,
        lp = (m['lp'] as num?)?.toInt() ?? 0,
        rp = (m['rp'] as num?)?.toInt() ?? 0,
        state = '${m['state'] ?? ''}',
        la = '${m['la'] ?? ''}',
        ra = '${m['ra'] ?? ''}',
        proto = '${m['proto'] ?? 'TCP'}';
  bool get listening => state == 'Listen';
  bool get open => la == '0.0.0.0' || la == '::';
  bool get local => ra.startsWith('127.') || ra == '::1';
  Map<String, dynamic> toJson() => {'pid': pid, 'lp': lp, 'rp': rp, 'state': state, 'la': la, 'ra': ra, 'proto': proto};
}

const badPorts = {4444: 'Metasploit default', 1337: 'often used by hacking tools', 31337: '"elite" backdoor port', 6667: 'IRC (old botnets)', 6666: 'IRC', 5555: 'Android debug', 12345: 'NetBus trojan', 9001: 'Tor relay', 9050: 'Tor', 3389: 'Remote Desktop', 5900: 'VNC remote control', 23: 'Telnet (no encryption)'};

int _dist(String a, String b) {
  if ((a.length - b.length).abs() > 1) return 9;
  final d = List.generate(a.length + 1, (i) => List.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      d[i][j] = [d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min);
    }
  }
  return d[a.length][b.length];
}

/// Names that only the parts of Linux have. A program of another place with such a name wants to hide.
const _systemNames = {
  'systemd', 'init', 'sshd', 'cron', 'crond', 'dbus-daemon', 'dbus-broker', 'login', 'agetty', 'udevd', 'systemd-udevd', 'systemd-journald', 'systemd-logind', 'systemd-resolved', 'networkmanager', 'wpa_supplicant', //
  'polkitd', 'cupsd', 'rsyslogd', 'auditd', 'gdm3', 'sddm', 'lightdm', 'xorg', 'pipewire', 'wireplumber', 'bluetoothd', 'containerd', 'dockerd', 'kworker', 'ksoftirqd', 'kthreadd', 'migration', 'rcu_sched',
};
const _shells = {'sh', 'bash', 'dash', 'zsh', 'ksh', 'fish', 'nc', 'ncat', 'netcat', 'nc.openbsd', 'nc.traditional', 'socat'};
final _miners = RegExp(r'xmrig|xmr-stak|kinsing|kdevtmpfsi|minerd|cpuminer|cryptonight|stratum\+tcp|c3pool|nanominer', caseSensitive: false);
final _trick = RegExp(r'/dev/(tcp|udp)/|base64\s+(-d|--decode|-D)\b.*\|\s*\w*sh\b|(curl|wget)\b[^|;]*\|\s*(sudo\s+)?(ba|da|z)?sh\b|python[\d.]* -c .*(socket|pty\.spawn)|bash -i\s*[>&]');
final _hidden = RegExp(r'^(/tmp|/var/tmp|/dev/shm|/run/user/\d+)/');

/// Marks what looks odd: system names in the wrong place, look-alike names, programs from nowhere, programs running
/// from /tmp or Downloads, shells talking to the internet, known bad ports.
void flagProcs(List<Proc> ps, List<Conn> cs) {
  final byPid = <int, List<Conn>>{};
  for (final c in cs) {
    byPid.putIfAbsent(c.pid, () => []).add(c);
  }
  final names = {for (final p in ps) p.pid: p.name.toLowerCase()};
  for (final p in ps) {
    // Satas itself and the helpers it starts are known; don't alarm about them.
    final n = p.name.toLowerCase(), path = p.path;
    if (p.pid == pid || (names[p.ppid] ?? '').startsWith('satas') || n.startsWith('satas') && (path == satasFile || path == recorderFile.path)) continue;
    void f(String why, int lvl) {
      p.flags.add(why);
      p.level = max(p.level, lvl);
    }

    final gone = path.startsWith('/memfd:') || p.gone;
    if (path.isNotEmpty && !p.signed) {
      if (_systemNames.contains(n) && !RegExp(r'^/(usr|lib|lib64|bin|sbin|opt)/').hasMatch(path)) f('Has the name of a part of Linux but runs from another place', 2);
      for (final s in _systemNames) {
        if (n != s && n.length > 5 && _dist(n, s) == 1) f('Name looks like "$s" but is spelled differently', 2);
      }
    }
    if (p.cmd.startsWith('[') && path.isNotEmpty) f('Pretends to be a part of the kernel', 2);
    if (path.startsWith('/memfd:') && !path.contains('runc')) f('Runs from memory only, without a file', 2);
    if (path.startsWith('/dev/shm/')) f('Runs from memory (/dev/shm)', 2);
    if (_hidden.hasMatch(path) && !path.contains('/.mount_') && !path.startsWith('/dev/shm/')) f('Runs from a folder for temporary files', RegExp(r'/\.[^/]').hasMatch(path) || gone ? 2 : 1);
    if (path.startsWith('$downloadsDir/')) f('Runs from the Downloads folder', 1);
    if (_miners.hasMatch('$n ${p.cmd}')) f('Looks like a program that digs for crypto money', 2);
    final net = (byPid[p.pid] ?? []).where((c) => !c.listening && !c.local && c.ra.isNotEmpty).toList();
    final out = net.where((c) => ipKind(c.ra) == 'internet').toList();
    if (_shells.contains(n) && net.isNotEmpty) f('A command line that is connected to another computer (attackers do this)', 2);
    if (_trick.hasMatch(p.cmd)) f('Started with a command that attackers use', 2);
    if (path.isNotEmpty && !p.signed) f(out.isEmpty ? 'Not from the store of your Linux' : 'Not from the store of your Linux, and it talks to the internet', 1);
    for (final c in net) {
      if (badPorts.containsKey(c.rp) && c.rp != 3389 && c.rp != 5900) f('Connected to port ${c.rp} (${badPorts[c.rp]})', 2);
    }
  }
}

Future<(List<Proc>, List<Conn>)> readProcs() async {
  final cs = <Conn>[];
  for (final s in parseSs(await runText('ss', ['-tunapH']))) {
    final listen = s.state == 'LISTEN' || (s.proto == 'udp' && s.state == 'UNCONN');
    if (!listen && s.state != 'ESTAB' && s.state != 'SYN-SENT') continue;
    if (s.proto == 'udp' && listen && !const {'0.0.0.0', '::', '*'}.contains(s.local)) continue;
    cs.add(Conn({'pid': s.pid ?? 0, 'lp': s.lport, 'rp': s.fport, 'state': listen ? 'Listen' : (s.state == 'ESTAB' ? 'Established' : 'Asking'), 'la': s.local == '*' ? '0.0.0.0' : s.local, 'ra': listen ? '' : s.far, 'proto': s.proto.toUpperCase()}));
  }
  final ps = <Map<String, dynamic>>[], files = <String>{};
  for (final p in sys.readProcs()) {
    if (p.exe == sys.kernelName) continue;
    var path = sys.procPath(p), gone = false;
    try {
      gone = Link('/proc/${p.id}/exe').targetSync().endsWith(' (deleted)');
    } catch (_) {}
    final cmd = (sys.readCommand(p.id)).join(' ');
    if (inFlatpak(p.id)) path = '/app/flatpak$path';
    if (path.isNotEmpty) files.add(path);
    ps.add({'pid': p.id, 'ppid': p.parent, 'name': p.exe.startsWith('dart:') && path.isNotEmpty ? baseName(path) : p.exe, 'path': path, 'cmd': cmd.length > 400 ? cmd.substring(0, 400) : cmd, 'start': p.started.toIso8601String(), 'gone': gone});
  }
  final from = await origins(files);
  final procs = [for (final m in ps) Proc({...m, 'sig': from['${m['path']}'] ?? ''})];
  flagProcs(procs, cs);
  return (procs, cs);
}

/// The program of a connection. Linux names the programs of this account only.
String connName(Conn c, Map<int, Proc> by) => by[c.pid]?.name ?? (c.listening ? wellKnown[c.lp] ?? 'a service of Linux' : 'Linux itself or another account');

/// Address kind for a remote IP, in plain words.
String ipKind(String ip) {
  if (ip.startsWith('127.') || ip == '::1') return 'this PC';
  if (RegExp(r'^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|fd)').hasMatch(ip)) return 'your network';
  return 'internet';
}

// ---------------------------------------------------------------- things that start by themselves

List<File> _filesIn(String dir) {
  try {
    return [for (final f in Directory(dir).listSync()) if (FileSystemEntity.isFileSync(f.path)) File(f.path)]..sort((a, b) => a.path.compareTo(b.path));
  } catch (_) {
    return const [];
  }
}

/// The program in a command line: what comes after "env", "sudo", "sh" and settings like A=b.
String programOf(String cmd) {
  cmd = cmd.replaceFirst(RegExp(r'^\s*cd\s+\S+\s*(&&|;)\s*'), ''); // "cd / && run-parts …": every Debian has this
  final words = [for (final m in RegExp(r'"([^"]*)"|' "'([^']*)'" r'|(\S+)').allMatches(cmd)) m[1] ?? m[2] ?? m[3]!];
  const skip = {'env', '/usr/bin/env', 'sudo', 'nice', 'ionice', 'exec', 'nohup', 'sh', 'bash', 'dash', '/bin/sh', '/bin/bash', '/usr/bin/sh', '/usr/bin/bash', 'python3', '/usr/bin/python3'};
  String? shell;
  for (final w in words) {
    if (w.startsWith('-') || RegExp(r'^\w+=').hasMatch(w)) continue;
    if (skip.contains(w)) {
      shell ??= w;
      continue;
    }
    if (w.startsWith('~/')) return '$home/${w.substring(2)}';
    return w.startsWith('/') ? w : (which(w) ?? w);
  }
  return shell == null ? '' : (which(baseName(shell)) ?? shell);
}

Future<List<Map<String, dynamic>>> readPersistence() async {
  final items = <Map<String, dynamic>>[];
  void add(String kind, String name, String cmd, String where, {String? file}) => items.add({'kind': kind, 'name': name, 'cmd': cmd.length > 600 ? cmd.substring(0, 600) : cmd, 'where': where, 'file': file ?? programOf(cmd)});

  for (final a in await startupApps()) {
    if (a.on) add('Starts at sign-in', a.name, a.command, a.file);
  }
  // services and timers of Linux, and of this account
  for (final user in [false, true]) {
    final me = user ? ['--user'] : <String>[];
    final list = await runText('systemctl', [...me, 'list-unit-files', '--type=service,timer', '--state=enabled', '--no-legend', '--plain', '--no-pager']);
    final units = [for (final l in list.split('\n')) if (l.trim().isNotEmpty && !l.contains('@.')) l.trim().split(RegExp(r'\s+')).first];
    if (units.isEmpty) continue;
    final text = await runText('systemctl', [...me, 'show', '--no-pager', '-p', 'Id,Description,FragmentPath,ExecStart,ActiveState,Unit,Triggers', ...units]);
    for (final b in text.split('\n\n')) {
      String of(String k) => RegExp('^$k=(.*)\$', multiLine: true).firstMatch(b)?[1]?.trim() ?? '';
      final id = of('Id');
      if (id.isEmpty) continue;
      final exec = RegExp(r'path=(\S+) ; argv\[\]=(.*?) ;').firstMatch(of('ExecStart'));
      final timer = id.endsWith('.timer');
      add(timer ? 'Timer' : (user ? 'Service of your account' : 'Service'), of('Description').isEmpty ? id : of('Description'), exec?[2] ?? (timer ? of('Triggers') : ''), of('FragmentPath'), file: exec?[1] ?? of('FragmentPath'));
    }
  }
  // cron, the old way to run things at a time
  void cron(String text, String where, bool named) {
    for (final l in text.split('\n')) {
      final m = RegExp('^\\s*(@\\w+|(?:[\\d*,/\\-\\w]+\\s+){5})\\s*${named ? r'\S+\s+' : ''}(.+)\$').firstMatch(l);
      if (m != null && !l.trimLeft().startsWith('#') && !RegExp(r'^\s*\w+\s*=').hasMatch(l)) add('Timed job (cron)', baseName(programOf(m[2]!)), m[2]!.trim(), '$where, ${m[1]!.trim()}');
    }
  }

  cron(readText('/etc/crontab'), '/etc/crontab', true);
  for (final f in _filesIn('/etc/cron.d')) {
    cron(readText(f.path), f.path, true);
  }
  for (final d in ['hourly', 'daily', 'weekly', 'monthly']) {
    for (final f in _filesIn('/etc/cron.$d')) {
      if (!f.path.endsWith('.placeholder')) add('Timed job (cron)', baseName(f.path), f.path, 'every ${const {'hourly': 'hour', 'daily': 'day', 'weekly': 'week', 'monthly': 'month'}[d]}', file: f.path);
    }
  }
  cron(await runText('crontab', ['-l'], timeout: const Duration(seconds: 5)), 'Your crontab', false);
  if (File('/etc/rc.local').existsSync()) add('Runs at the start', 'rc.local', '/etc/rc.local', '/etc/rc.local', file: '/etc/rc.local');

  // lines that run with every new terminal: only the odd ones
  for (final f in ['$home/.bashrc', '$home/.bash_profile', '$home/.profile', '$home/.zshrc', '$home/.zprofile', '$home/.config/fish/config.fish', '/etc/profile', '/etc/bash.bashrc', '/etc/bashrc', for (final x in _filesIn('/etc/profile.d')) x.path]) {
    for (final l in readText(f).split('\n')) {
      final t = l.trim();
      if (t.startsWith('#')) continue;
      if (RegExp(r'^(alias|function)\s+(sudo|su|ssh|passwd)\b').hasMatch(t)) add('Password trap', baseName(f), t, f, file: f);
      if (_trick.hasMatch(t) || RegExp(r'(/tmp|/dev/shm)/\S+').hasMatch(t) && RegExp(r'nohup|&\s*$|^(/tmp|/dev/shm)').hasMatch(t) || t.contains('LD_PRELOAD=')) add('Runs with every terminal', baseName(f), t, f, file: f);
    }
  }
  final pre = readText('/etc/ld.so.preload');
  if (pre.isNotEmpty) add('Program hijack', 'ld.so.preload', pre, '/etc/ld.so.preload is put into every program', file: pre.split(RegExp(r'\s+')).first);
  for (final f in ['/etc/environment', ..._filesIn('$configHome/environment.d').map((f) => f.path)]) {
    if (readText(f).contains(RegExp(r'^\s*LD_PRELOAD=', multiLine: true))) add('Program hijack', 'LD_PRELOAD', readText(f).split('\n').firstWhere((l) => l.contains('LD_PRELOAD')), f, file: f);
  }
  for (final l in readText('$home/.ssh/authorized_keys').split('\n')) {
    final f = l.trim().split(RegExp(r'\s+'));
    if (f.length > 1 && !l.trim().startsWith('#')) add('Key for remote sign-in', f.length > 2 ? f.skip(2).join(' ') : 'A key without a name', f.first, '~/.ssh/authorized_keys', file: '$home/.ssh/authorized_keys');
  }
  for (final f in _filesIn('/etc/udev/rules.d')) {
    for (final m in RegExp(r'^[^#\n]*RUN\+?="([^"]+)"', multiLine: true).allMatches(readText(f.path))) {
      add('Runs when a device is plugged in', baseName(f.path), m[1]!, f.path);
    }
  }

  final files = {for (final i in items) '${i['file']}'}..remove('');
  final from = await origins(files);
  for (final i in items) {
    final f = '${i['file']}';
    i['exists'] = f.startsWith('/') && FileSystemEntity.isFileSync(f);
    i['sig'] = f.isEmpty ? 'ok:Linux' : (i['exists'] == true ? (from[f]!.isEmpty ? 'not from a package' : from[f]) : 'missing');
  }
  return items;
}

/// 0 fine, 1 look, 2 suspicious.
int persistLevel(Map<String, dynamic> i) {
  final sig = '${i['sig']}', f = '${i['file']}', kind = '${i['kind']}';
  if (f == satasFile || f == recorderFile.path) return 0; // our own entries
  if (kind.contains('hijack') || kind == 'Password trap' || kind == 'Runs with every terminal') return 2;
  if (_hidden.hasMatch(f) || RegExp(r'/tmp/|/dev/shm/').hasMatch('${i['cmd']}') && !sig.startsWith('ok:')) return 2;
  if (_trick.hasMatch('${i['cmd']}') || _miners.hasMatch('${i['cmd']}')) return 2;
  return sig.startsWith('ok:') ? 0 : 1;
}

/// Came with Linux or its store.
bool isMicrosoft(Map<String, dynamic> i) => '${i['sig']}'.startsWith('ok:');

// ---------------------------------------------------------------- event timeline

/// (what, level, line of the diary) -> what a person should read about it. Null = nothing worth telling.
(String, int)? eventOf(String who, String m) {
  final w = who.toLowerCase();
  if (w == 'sudo' || w == 'su') {
    if (m.contains('NOT in sudoers')) return ('Somebody without the right tried to become administrator', 2);
    if (m.contains('incorrect password') || m.contains('authentication failure')) return ('Wrong password for administrator rights', 1);
    if (m.contains('COMMAND=')) return ('Administrator rights were used', 0);
  }
  if (w == 'pkexec' && m.contains('Executing command')) return ('Administrator rights were used', 0);
  if (w.startsWith('sshd')) {
    if (m.startsWith('Accepted ')) return ('Sign-in from another device (SSH)', 2);
    if (m.startsWith('Failed password') || m.startsWith('Invalid user')) return ('Wrong sign-in from another device (SSH)', 1);
  }
  if (w == 'useradd' && m.contains('new user')) return ('New user account created', 2);
  if ((w == 'usermod' || w == 'gpasswd') && RegExp(r"add(ed)? .*(sudo|wheel|admin)").hasMatch(m)) return ('Someone got administrator rights', 2);
  if (w == 'passwd' && m.contains('password changed')) return ('A password was changed', 1);
  if (w.startsWith('gdm') || w.startsWith('sddm') || w.startsWith('lightdm') || w == 'login') {
    if (m.contains('authentication failure')) return ('Wrong password at the sign-in screen', 1);
  }
  if (w.startsWith('clam') && m.contains(' FOUND')) return ('The virus scanner found something', 2);
  if (m.contains('apparmor="DENIED"') || w == 'setroubleshoot') return ('A program was stopped by the guard of Linux', 0);
  if (w == 'systemd-coredump' && m.contains('dumped core')) return ('A program crashed', 0);
  return null;
}

const _who = ['sudo', 'su', 'pkexec', 'sshd', 'sshd-session', 'useradd', 'usermod', 'gpasswd', 'passwd', 'gdm-password]', 'sddm-helper', 'lightdm', 'login', 'clamd', 'clamonacc', 'clamscan', 'systemd-coredump', 'setroubleshoot'];

/// False when this Linux lets only administrators read the whole diary.
bool eventsOpen = true;

List<Map<String, dynamic>> _events(Iterable<Map<String, dynamic>> lines) {
  final out = <Map<String, dynamic>>[], count = <String, int>{};
  for (final e in lines) {
    final t = journalTime(e), m = journalText(e);
    if (t == null) continue;
    final x = eventOf('${e['SYSLOG_IDENTIFIER'] ?? e['_COMM'] ?? ''}'.replaceAll(']', ''), m);
    if (x == null || (count[x.$1] = (count[x.$1] ?? 0) + 1) > 120) continue;
    out.add({'t': t.toIso8601String(), 'id': 0, 'what': x.$1, 'lvl': x.$2, 'msg': m.length > 600 ? m.substring(0, 600) : m});
  }
  return out;
}

List<String> get _journalArgs => ['--since=-30d', '-r', for (final w in _who) ...['-t', w]];

Future<List<Map<String, dynamic>>> readEvents() async {
  eventsOpen = await journalOpen();
  final r = await Future.wait([
    journal([..._journalArgs, '-n', '4000'], timeout: const Duration(seconds: 60)),
    if (eventsOpen) journal(['-k', '--since=-30d', '-r', '-n', '200', '-g', 'apparmor="DENIED"'], timeout: const Duration(seconds: 40)),
  ]);
  return _events(r.expand((l) => l));
}

/// The same as the administrator, who may read everything, plus the list of wrong sign-ins.
Future<(bool, List<Map<String, dynamic>>, String)> readSecurityLog() async {
  final (ok, text) = await runAdmin('LC_ALL=C.UTF-8 journalctl --no-pager -q -o json --output-fields=MESSAGE,SYSLOG_IDENTIFIER,_COMM -n 4000 ${_journalArgs.map(quoted).join(' ')}\necho "##bad"\nLC_ALL=C lastb -F -w -n 200 2>/dev/null\nexit 0');
  if (!ok) return (false, <Map<String, dynamic>>[], text);
  final (a, b) = switch (text.split('##bad')) { [final a, final b, ...] => (a, b), final l => (l.first, '') };
  final lines = <Map<String, dynamic>>[];
  for (final l in a.split('\n')) {
    try {
      lines.add((jsonDecode(l) as Map).cast<String, dynamic>());
    } catch (_) {}
  }
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return (
    true,
    [
      ..._events(lines),
      for (final m in RegExp(r'^(\S*)\s+(\S+)\s+(.*?)\s*\w{3} (\w{3}) +(\d+) (\d\d:\d\d:\d\d) (\d{4})', multiLine: true).allMatches(b))
        if (months.contains(m[4])) {'t': '${m[7]}-${'${months.indexOf(m[4]!) + 1}'.padLeft(2, '0')}-${m[5]!.padLeft(2, '0')}T${m[6]}', 'id': 0, 'what': 'Wrong sign-in', 'lvl': 1, 'msg': 'User: ${m[1]}  Where: ${m[2]} ${m[3]}'},
    ],
    '',
  );
}

// ---------------------------------------------------------------- USB history

File get _usbFile => File('${cyberDir.path}/usb.json');

/// USB drives, phones and cameras that are plugged in now.
List<Map<String, dynamic>> usbNow() {
  final out = <Map<String, dynamic>>[];
  try {
    for (final d in Directory('/sys/bus/usb/devices').listSync()) {
      if (baseName(d.path).contains(':') || !File('${d.path}/idVendor').existsSync()) continue;
      String at(String f) => readText('${d.path}/$f');
      String? kind;
      for (final i in Directory(d.path).listSync()) {
        final cls = readText('${i.path}/bInterfaceClass'), name = readText('${i.path}/interface');
        if (cls == '08') kind = 'Drive';
        if (cls == '06' || name.toUpperCase().contains('MTP') || name.toLowerCase().contains('android')) kind = 'WPD';
        if (cls == '0e') kind ??= 'Camera';
      }
      if (kind == null || kind == 'Camera' && readText('${d.path}/removable') == 'fixed') continue; // the camera of the laptop
      final name = [at('manufacturer'), at('product')].where((s) => s.isNotEmpty).join(' ');
      out.add({'name': name.isEmpty ? 'USB device ${at('idVendor')}:${at('idProduct')}' : name, 'kind': kind, 'id': '${at('idVendor')}:${at('idProduct')} ${at('serial')}'.trim()});
    }
  } catch (_) {}
  return out;
}

/// USB devices in lines of the kernel: "usb 1-2: Product: X".
List<Map<String, dynamic>> usbEvents(List<(DateTime, String)> lines) {
  final open = <String, Map<String, dynamic>>{}, out = <Map<String, dynamic>>[];
  for (final (t, l) in lines) {
    final m = RegExp(r'^(?:usb|usb-storage|uas) ([\d.-]+)(?::[\d.]+)?: (.*)$').firstMatch(l);
    if (m == null) continue;
    final at = m[1]!, s = m[2]!;
    final id = RegExp(r'idVendor=(\w+), idProduct=(\w+)').firstMatch(s);
    if (id != null) open[at] = {'id': '${id[1]}:${id[2]}', 'name': 'USB device ${id[1]}:${id[2]}', 'kind': '', 'first': t.toIso8601String(), 'last': t.toIso8601String()};
    final d = open[at];
    if (d == null) continue;
    if (s.startsWith('Product: ')) d['name'] = s.substring(9);
    if (s.startsWith('Manufacturer: ') && !'${d['name']}'.contains(s.substring(14))) d['name'] = '${s.substring(14)} ${d['name']}';
    if (s.startsWith('SerialNumber: ')) d['id'] = '${d['id']} ${s.substring(14)}';
    if (s.contains('Mass Storage device detected') || l.startsWith('uas ')) {
      d['kind'] = 'Drive';
      if (!out.contains(d)) out.add(d);
    }
  }
  return out;
}

/// Linux keeps no list of USB drives, so Satas does: the recorder looks every two minutes, and the diary of the kernel
/// tells about the weeks before.
Future<List<Map<String, dynamic>>> readUsb({bool diary = true}) async {
  final m = <String, Map<String, dynamic>>{};
  try {
    for (final e in jsonDecode(_usbFile.readAsStringSync()) as List) {
      final x = (e as Map).cast<String, dynamic>()..['now'] = false;
      m['${x['id']}'] = x;
    }
  } catch (_) {}
  void put(Map<String, dynamic> d, String first, String last, bool now) {
    final x = m['${d['id']}'] ??= {...d, 'first': first, 'last': last};
    if (first.compareTo('${x['first']}') < 0) x['first'] = first;
    if (last.compareTo('${x['last']}') > 0) x['last'] = last;
    x['now'] = now || x['now'] == true;
  }

  final had = jsonEncode(m.values.toList());
  if (diary) {
    final l = await journal(['-k', '--since=-90d', '-g', r'^(usb|usb-storage|uas) [\d.-]+']);
    for (final d in usbEvents([for (final e in l) if (journalTime(e) != null) (journalTime(e)!, journalText(e))])) {
      put(d, '${d['first']}', '${d['last']}', false);
    }
  }
  final now = DateTime.now().toIso8601String();
  for (final d in usbNow()) {
    put(d, now, now, true);
  }
  final out = m.values.toList(), text = jsonEncode(out);
  if (text != had && out.isNotEmpty) {
    try {
      File('${_usbFile.path}.$pid').writeAsStringSync(text);
      File('${_usbFile.path}.$pid').renameSync(_usbFile.path);
    } catch (_) {}
  }
  return out;
}

// ---------------------------------------------------------------- trust (certificates, hosts, proxy)

Future<Map<String, dynamic>> readTrust() async {
  // certificates that somebody added on this PC stand in folders of their own
  final own = <String>{};
  final roots = <Map<String, dynamic>>[];
  for (final d in ['/usr/local/share/ca-certificates', '/etc/pki/ca-trust/source/anchors', '/etc/ca-certificates/trust-source/anchors', '/etc/pki/trust/anchors', '/usr/share/pki/trust/anchors']) {
    if (d.startsWith('/usr/share') || !Directory(d).existsSync()) continue;
    try {
      for (final f in Directory(d).listSync(recursive: true).whereType<File>()) {
        for (final c in readCerts(f.readAsBytesSync())) {
          if (own.add(c.thumb)) roots.add({...c.toMap(), 'store': 'Added on this PC'});
        }
      }
    } catch (_) {}
  }
  for (final f in ['/etc/ssl/certs/ca-certificates.crt', '/etc/pki/tls/certs/ca-bundle.crt', '/etc/ssl/ca-bundle.pem', '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem', '/etc/ssl/cert.pem']) {
    if (!File(f).existsSync()) continue;
    for (final c in readCerts(File(f).readAsBytesSync())) {
      if (!own.contains(c.thumb)) roots.add({...c.toMap(), 'store': 'Linux'});
    }
    break;
  }
  final me = Platform.localHostname.toLowerCase();
  final hosts = [
    for (final l in readText('/etc/hosts').split('\n'))
      if (l.trim() case final t when t.isNotEmpty && !t.startsWith('#'))
        if (!t.split('#').first.trim().split(RegExp(r'\s+')).skip(1).every((n) => RegExp(r'^(localhost|ip6-|broadcasthost|.*\.localdomain|localhost\d?\..*)').hasMatch(n) || n.toLowerCase() == me || n.toLowerCase().startsWith('$me.') || n == 'ff02::1')) t,
  ];
  Future<String> gs(String schema, String key) async => (await runText('gsettings', ['get', schema, key], timeout: const Duration(seconds: 5))).trim().replaceAll("'", '');
  final mode = await gs('org.gnome.system.proxy', 'mode');
  var on = mode == 'manual', proxy = '', pac = mode == 'auto' ? await gs('org.gnome.system.proxy', 'autoconfig-url') : '';
  if (on) {
    for (final k in ['https', 'http', 'socks']) {
      final h = await gs('org.gnome.system.proxy.$k', 'host');
      if (h.isNotEmpty) proxy = '$proxy $k $h:${await gs('org.gnome.system.proxy.$k', 'port')}'.trim();
    }
  }
  final kde = RegExp(r'\[Proxy Settings\]([^\[]*)').firstMatch(readText('$configHome/kioslaverc'))?[1] ?? '';
  String k(String n) => RegExp('^$n=(.*)\$', multiLine: true).firstMatch(kde)?[1]?.trim() ?? '';
  if (k('ProxyType') == '1') {
    on = true;
    proxy = [k('httpsProxy'), k('httpProxy'), k('socksProxy')].where((s) => s.isNotEmpty).toSet().join(' ');
  }
  if (k('ProxyType') == '2') pac = k('Proxy Config Script');
  final env = {
    for (final n in ['http_proxy', 'https_proxy', 'all_proxy'])
      if (Platform.environment[n] ?? Platform.environment[n.toUpperCase()] case final v? when v.isNotEmpty) '$n=$v',
    for (final m in RegExp(r'^\s*(?:export\s+)?((?:https?|all)_proxy=\S+)', multiLine: true, caseSensitive: false).allMatches(readText('/etc/environment'))) m[1]!,
  };
  return {'roots': roots, 'hosts': hosts, 'proxyOn': on, 'proxy': proxy, 'pac': pac, 'env': env.join('  ')};
}

final _mitm = RegExp(r'fiddler|charles|mitmproxy|portswigger|burp|superfish|edellroot|komodia|privdog|netfilter|zscaler|netskope|fortinet|sophos|kaspersky|eset|avast|avg|bitdefender|norton|mcafee|umbrella|proxy|do_not_trust',
    caseSensitive: false);

/// Why a root certificate is worth a look, or null.
String? rootNote(Map<String, dynamic> r) {
  final s = '${r['subject']}';
  if (_mitm.hasMatch(s)) return 'Can read inside your HTTPS traffic (antivirus, school/work filter or a debugging proxy). Fine only if you put it there.';
  if (r['store'] != 'Linux') return 'Added on this PC. It did not come with Linux.';
  return null;
}

// ---------------------------------------------------------------- honeypot (bait) files

Directory get cyberDir => Directory('${dataDir.path}/cyber')..createSync(recursive: true);

List<Map<String, dynamic>> baitFiles() => ((Store.jsonOf('bait_files') as List?) ?? []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

String _sha(File f) => sha256.convert(f.readAsBytesSync()).toString();

/// Puts tempting-looking fake files where ransomware and snoops look first.
List<String> placeBait() {
  final spots = {
    '$documentsDir/Passwords backup.txt': 'Gmail password: Example#2024\nFacebook: same as Gmail\nBank PIN: 4417\nWi-Fi: Home_5G  /  example1234\n',
    '$desktopDir/bank details.txt': 'Account: 0000 1234 5678 000\nBranch: Main\nInternet banking user: example.user\nPass: Example@1988\n',
    '$picturesDir/private/IMG_0417.txt': 'Private photos moved to cloud. Login password: Example@1988\n',
  };
  final made = <Map<String, dynamic>>[];
  for (final e in spots.entries) {
    try {
      final f = File(e.key);
      f.parent.createSync(recursive: true);
      if (!f.existsSync()) f.writeAsStringSync('${e.value}\n(Satas bait file: everything here is fake.)\n');
      made.add({'path': f.path, 'sha': _sha(f), 'at': DateTime.now().toIso8601String()});
    } catch (_) {}
  }
  Store.setJson('bait_files', made);
  return [for (final m in made) '${m['path']}'];
}

void removeBait() {
  for (final b in baitFiles()) {
    try {
      final f = File('${b['path']}');
      if (f.existsSync() && f.readAsStringSync().contains('Satas bait file')) f.deleteSync();
      final dir = f.parent;
      if (dir.path.endsWith('/private') && dir.listSync().isEmpty) dir.deleteSync();
    } catch (_) {}
  }
  Store.put('bait_files', null);
}

/// Returns what happened to each bait file that is no longer the same.
List<String> checkBait() {
  final bad = <String>[];
  for (final b in baitFiles()) {
    final f = File('${b['path']}');
    if (!f.existsSync()) {
      bad.add('${f.path} was deleted or renamed');
    } else {
      try {
        if (_sha(f) != b['sha']) bad.add('${f.path} was changed');
      } catch (_) {
        bad.add('${f.path} is locked by another program');
      }
    }
  }
  return bad;
}

// ---------------------------------------------------------------- Wi-Fi guard

/// The network this PC is on: name and lock of the Wi-Fi, router, own address, devices seen, networks around.
Future<Map<String, dynamic>> _network() async {
  final route = listOf(await runJson('ip', ['-j', '-4', 'route', 'show', 'default'])).firstOrNull;
  final near = await NetInfo.around().catchError((_) => <Map<String, String>>[]);
  final wifi = await NetInfo.wifiNow(near).catchError((_) => <String, String>{});
  if (route == null) return {};
  final dev = '${route['dev']}', addr = listOf(await runJson('ip', ['-j', '-4', 'addr', 'show', 'dev', dev])).firstOrNull;
  final ip = listOf(addr?['addr_info']).firstOrNull;
  final onWifi = wifi.isNotEmpty && wifi['card'] == dev;
  return {
    'ssid': onWifi ? wifi['SSID'] : '', 'bssid': onWifi ? wifi['AP BSSID'] : '', 'auth': onWifi ? wifi['Authentication'] : '', //
    'gw': '${route['gateway'] ?? ''}', 'me': ip?['local'], 'prefix': ip?['prefixlen'], 'around': near,
    'neigh': [
      for (final n in listOf(await runJson('ip', ['-j', '-4', 'neigh', 'show', 'dev', dev])))
        if (n['lladdr'] != null && !RegExp(r'^(00:00:00:00:00:00|ff:ff:ff:ff:ff:ff|01:00:5e)').hasMatch('${n['lladdr']}') && !'${n['state']}'.contains('FAILED') && !'${n['dst']}'.endsWith('.255')) {'ip': n['dst'], 'mac': n['lladdr']},
    ],
  };
}

File get _guardFile => File('${cyberDir.path}/guard.json');

Map<String, dynamic> guardData() {
  try {
    return readKept(_guardFile, (j) => j) ?? {'nets': <String, dynamic>{}, 'alerts': <dynamic>[]};
  } catch (_) {
    // it cannot be read right now: this empty answer is only for showing, it must never be saved
    return {'nets': <String, dynamic>{}, 'alerts': <dynamic>[], 'unread': true};
  }
}

void saveGuard(Map<String, dynamic> d) {
  if (d['unread'] == true) return;
  try {
    saveText(_guardFile, jsonEncode(d));
  } catch (_) {}
}

bool isRandomMac(String mac) {
  final b = int.tryParse(mac.replaceAll(':', '-').split('-').first, radix: 16) ?? 0;
  return b & 2 == 2;
}

/// Wi-Fi networks around with the same name as ours but different security (a possible fake twin).
List<String> evilTwins(List<Map<String, String>> nets, String ssid, String auth) {
  if (ssid.isEmpty) return [];
  final out = <String>[];
  // many routers offer WPA2 on one band and WPA2/WPA3 on the other: only a weaker lock is a warning
  int strength(String a) => a.contains('WPA3') || a.contains('WPA2') ? 3 : (a.contains('WPA') || a == 'OWE' ? 2 : (a.contains('WEP') ? 1 : 0));
  for (final a in {for (final n in nets) if (n['SSID'] == ssid) n['Authentication'] ?? ''}) {
    if (a.isNotEmpty && auth.isNotEmpty && strength(a) < strength(auth)) out.add('"$ssid" is also on the air with "$a" security (yours uses "$auth")');
  }
  return out;
}

/// One look at the network: router hardware address, new devices, fake twins.
/// Returns new alerts (also saved and, when [notify], shown as notifications).
Future<List<String>> guardTick({bool notify = true, List<Map<String, dynamic>>? extra}) async {
  final j = await _network();
  if (j.isEmpty) return [];
  final ssid = '${j['ssid'] ?? ''}'.isEmpty ? 'Wired network' : '${j['ssid']}';
  final gw = '${j['gw'] ?? ''}';
  final neigh = [...listOf(j['neigh']), ...?extra];
  final d = guardData();
  final nets = (d['nets'] as Map? ?? {}).cast<String, dynamic>();
  final n = (nets[ssid] as Map? ?? {}).cast<String, dynamic>();
  final devices = (n['devices'] as Map? ?? {}).cast<String, dynamic>();
  // The first look, and the first full Nmap sweep of a network, only learn what is normal (no alerts).
  final first = devices.isEmpty || ((extra?.isNotEmpty ?? false) && n['swept'] != true);
  if (extra?.isNotEmpty ?? false) n['swept'] = true;
  final now = DateTime.now().toIso8601String();
  final alerts = <String>[];
  final vendors = await macVendors();

  String? gwMac;
  final macIps = <String, Set<String>>{};
  for (final e in neigh) {
    final mac = '${e['mac']}'.toUpperCase().replaceAll(':', '-');
    final ip = '${e['ip']}';
    if (mac.isEmpty || ip.isEmpty) continue;
    macIps.putIfAbsent(mac, () => {}).add(ip);
    if (ip == gw) gwMac = mac;
    final old = (devices[mac] as Map?)?.cast<String, dynamic>();
    if (old == null) {
      final v = vendorOf(mac, vendors);
      devices[mac] = {'ip': ip, 'first': now, 'last': now, 'vendor': v, 'name': e['name'] ?? ''};
      if (!first && ip != gw) alerts.add('New device on $ssid: $ip${v.isEmpty ? '' : ' ($v)'}${isRandomMac(mac) ? ', private MAC (likely a phone)' : ''}');
    } else {
      old['ip'] = ip;
      old['last'] = now;
      if ('${e['name'] ?? ''}'.isNotEmpty) old['name'] = e['name'];
    }
  }
  if (gwMac != null) {
    final known = '${n['gwMac'] ?? ''}';
    if (known.isEmpty) {
      n['gwMac'] = gwMac;
      n['gw'] = gw;
    } else if (known != gwMac && n['gw'] == gw && isRandomMac(known) && isRandomMac(gwMac)) {
      n['gwMac'] = gwMac; // a phone hotspot: it takes a new hidden address each time
    } else if (known != gwMac && n['gw'] == gw) {
      alerts.add('Router address on $ssid changed from $known to $gwMac. Someone may be pretending to be the router (ARP spoofing).');
      n['gwMacNew'] = gwMac;
    }
    final same = macIps[gwMac]!.where((ip) => ip != gw).toList();
    if (same.isNotEmpty) alerts.add('Device ${same.join(', ')} uses the router\'s hardware address $gwMac. This is how ARP spoofing looks.');
  }
  alerts.addAll(evilTwins((j['around'] as List).cast<Map<String, String>>(), '${j['ssid'] ?? ''}', '${j['auth'] ?? ''}'));
  n['devices'] = devices;
  n['last'] = now;
  n['me'] = j['me'];
  n['prefix'] = j['prefix'];
  n['gw'] = gw;
  n['bssid'] = j['bssid'];
  n['auth'] = j['auth'];
  nets[ssid] = n;
  d['nets'] = nets;
  d['current'] = ssid;
  final log = (d['alerts'] as List? ?? []).toList();
  // Do not repeat the same alert within 6 hours.
  final fresh = alerts.where((a) => !log.any((l) => l is Map && l['text'] == a && DateTime.now().difference(DateTime.tryParse('${l['t']}') ?? DateTime(2000)).inHours < 6)).toList();
  for (final a in fresh) {
    log.insert(0, {'t': now, 'text': a, 'net': ssid});
  }
  d['alerts'] = log.take(300).toList();
  saveGuard(d);
  if (notify && fresh.isNotEmpty && Store.flagOf('guard_alerts', def: true)) {
    await showToast('Satas Wi-Fi guard', fresh.take(3).join('\n'));
  }
  return fresh;
}

/// Background run (from the screen-time tracker): every 2 minutes, plus an Nmap sweep every 20 minutes if allowed.
int _guardRuns = 0;
Future<void> guardBackground() async {
  if (!Store.flagOf('guard_on', def: true)) return;
  List<Map<String, dynamic>>? extra;
  if (_guardRuns++ % 10 == 0 && Store.flagOf('guard_nmap') && nmapExe() != null) {
    try {
      final d = guardData();
      final n = ((d['nets'] as Map?)?[d['current']] as Map?) ?? {};
      if (n['me'] != null) {
        final hosts = await nmapScan(['-sn', '-T4', '${n['me']}/${n['prefix'] ?? 24}'], timeout: const Duration(minutes: 4));
        extra = [for (final h in hosts) if (h.mac.isNotEmpty) {'ip': h.ip, 'mac': h.mac, 'name': h.name}];
      }
    } catch (_) {}
  }
  try {
    await guardTick(extra: extra);
  } catch (_) {}
  await readUsb(diary: false).catchError((_) => <Map<String, dynamic>>[]);
  final bait = checkBait();
  if (bait.isNotEmpty) {
    final d = guardData();
    final log = (d['alerts'] as List? ?? []).toList();
    final now = DateTime.now().toIso8601String();
    final fresh = bait.where((b) => !log.any((l) => l is Map && l['text'] == 'Bait file touched: $b')).toList();
    for (final b in fresh) {
      log.insert(0, {'t': now, 'text': 'Bait file touched: $b', 'net': 'This PC'});
    }
    d['alerts'] = log.take(300).toList();
    saveGuard(d);
    if (fresh.isNotEmpty) await showToast('Satas: bait file touched!', '${fresh.join('\n')}\nRansomware or someone may be going through your files.');
  }
}
