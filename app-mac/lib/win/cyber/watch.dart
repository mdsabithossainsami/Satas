import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/paths.dart';
import '../../core/store.dart';
import '../alerts.dart';
import '../elevate.dart';
import '../native.dart' show pidPath;
import '../net.dart' show NetInfo, neighbours, sockets, wellKnown;
import '../ps.dart';
import '../recorder.dart' show recorderFile;
import '../startup.dart';
import '../sysinfo.dart' as sys;
import 'origin.dart';
import 'tools.dart';
import 'x509.dart';

// Everything here only reads this Mac. Nothing is sent anywhere.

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
  String get signer => signed ? 'Signed by ${sig.substring(3)}' : (path.isEmpty ? 'Belongs to macOS or another account' : 'No signature of a known maker');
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

/// Names that only the parts of macOS have. A program of another place with such a name wants to hide.
const _systemNames = {
  'launchd', 'kernel_task', 'windowserver', 'loginwindow', 'finder', 'dock', 'systemuiserver', 'controlcenter', 'spotlight', 'mds_stores', 'cfprefsd', 'coreaudiod', 'bluetoothd', 'securityd', 'trustd', //
  'opendirectoryd', 'configd', 'mdnsresponder', 'syspolicyd', 'launchservicesd', 'notifyd', 'powerd', 'logd', 'sshd', 'usernoted', 'softwareupdated', 'airportd', 'sharingd',
};
const _shells = {'sh', 'bash', 'dash', 'zsh', 'ksh', 'fish', 'nc', 'ncat', 'netcat', 'socat'};
final _miners = RegExp(r'xmrig|xmr-stak|kinsing|kdevtmpfsi|minerd|cpuminer|cryptonight|stratum\+tcp|c3pool|nanominer', caseSensitive: false);
final _trick = RegExp(r'/dev/(tcp|udp)/|base64\s+(-d|--decode|-D)\b.*\|\s*\w*sh\b|(curl|wget)\b[^|;]*\|\s*(sudo\s+)?(ba|da|z)?sh\b|python[\d.]* -c .*(socket|pty\.spawn)|bash -i\s*[>&]|osascript\b.*password');
final _hidden = RegExp(r'^(/private)?(/tmp|/var/tmp|/var/folders)/');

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

    final gone = p.gone;
    if (path.isNotEmpty && !p.signed) {
      if (_systemNames.contains(n) && !RegExp(r'^/(System|usr|bin|sbin|Library)/').hasMatch(path)) f('Has the name of a part of macOS but runs from another place', 2);
      for (final s in _systemNames) {
        if (n != s && n.length > 5 && _dist(n, s) == 1) f('Name looks like "$s" but is spelled differently', 2);
      }
    }
    if (_hidden.hasMatch(path) && !path.contains('/AppTranslocation/')) f('Runs from a folder for temporary files', RegExp(r'/\.[^/]').hasMatch(path) || gone ? 2 : 1);
    if (path.startsWith('$downloadsDir/')) f('Runs from the Downloads folder', 1);
    if (_miners.hasMatch('$n ${p.cmd}')) f('Looks like a program that digs for crypto money', 2);
    final net = (byPid[p.pid] ?? []).where((c) => !c.listening && !c.local && c.ra.isNotEmpty).toList();
    final out = net.where((c) => ipKind(c.ra) == 'internet').toList();
    if (_shells.contains(n) && net.isNotEmpty) f('A command line that is connected to another computer (attackers do this)', 2);
    if (_trick.hasMatch(p.cmd)) f('Started with a command that attackers use', 2);
    if (path.isNotEmpty && !p.signed) f(out.isEmpty ? 'No signature of a known maker' : 'No signature of a known maker, and it talks to the internet', 1);
    for (final c in net) {
      if (badPorts.containsKey(c.rp) && c.rp != 3389 && c.rp != 5900) f('Connected to port ${c.rp} (${badPorts[c.rp]})', 2);
    }
  }
}

Future<(List<Proc>, List<Conn>)> readProcs() async {
  final cs = <Conn>[];
  for (final s in await sockets()) {
    final listen = s.state == 'LISTEN' || (s.proto == 'udp' && s.state == 'UNCONN');
    if (!listen && s.state != 'ESTAB' && s.state != 'SYN-SENT') continue;
    if (s.proto == 'udp' && listen && !const {'0.0.0.0', '::', '*'}.contains(s.local)) continue;
    cs.add(Conn({'pid': s.pid ?? 0, 'lp': s.lport, 'rp': s.fport, 'state': listen ? 'Listen' : (s.state == 'ESTAB' ? 'Established' : 'Asking'), 'la': s.local == '*' ? '0.0.0.0' : s.local, 'ra': listen ? '' : s.far, 'proto': s.proto.toUpperCase()}));
  }
  final ps = <Map<String, dynamic>>[], files = <String>{};
  for (final p in sys.readProcs()) {
    if (p.exe == sys.kernelName) continue;
    final path = pidPath(p.id), cmd = sys.readCommand(p.id).join(' ');
    if (path.isNotEmpty) files.add(path);
    ps.add({'pid': p.id, 'ppid': p.parent, 'name': path.isEmpty ? p.exe : baseName(path), 'path': path, 'cmd': cmd.length > 400 ? cmd.substring(0, 400) : cmd, 'start': p.started.toIso8601String(), 'gone': path.isNotEmpty && !File(path).existsSync()});
  }
  final from = await origins(files);
  final procs = [for (final m in ps) Proc({...m, 'sig': from['${m['path']}'] ?? ''})];
  flagProcs(procs, cs);
  return (procs, cs);
}

/// The program of a connection. macOS names the programs of this account only.
String connName(Conn c, Map<int, Proc> by) => by[c.pid]?.name ?? (c.listening ? wellKnown[c.lp] ?? 'a service of macOS' : 'macOS itself or another account');

/// Address kind for a remote IP, in plain words.
String ipKind(String ip) {
  if (ip.startsWith('127.') || ip == '::1') return 'this Mac';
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
  cmd = cmd.replaceFirst(RegExp(r'^\s*cd\s+\S+\s*(&&|;)\s*'), ''); // "cd / && something": looks at what comes after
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
    if (a.on) add(a.needsAdmin ? 'Starts with the Mac' : 'Starts at sign-in', a.name, a.command, a.file);
  }
  // cron, the old way to run things at a time
  void cron(String text, String where, bool named) {
    for (final l in text.split('\n')) {
      final m = RegExp('^\\s*(@\\w+|(?:[\\d*,/\\-\\w]+\\s+){5})\\s*${named ? r'\S+\s+' : ''}(.+)\$').firstMatch(l);
      if (m != null && !l.trimLeft().startsWith('#') && !RegExp(r'^\s*\w+\s*=').hasMatch(l)) add('Timed job (cron)', baseName(programOf(m[2]!)), m[2]!.trim(), '$where, ${m[1]!.trim()}');
    }
  }

  cron(readText('/etc/crontab'), '/etc/crontab', true);
  cron(await runText('crontab', ['-l'], timeout: const Duration(seconds: 5)), 'Your crontab', false);
  if (File('/etc/rc.local').existsSync()) add('Runs at the start', 'rc.local', '/etc/rc.local', '/etc/rc.local', file: '/etc/rc.local');

  // lines that run with every new terminal: only the odd ones
  for (final f in ['$home/.bashrc', '$home/.bash_profile', '$home/.profile', '$home/.zshrc', '$home/.zprofile', '$home/.config/fish/config.fish', '$home/.zshenv', '/etc/profile', '/etc/bashrc', '/etc/zshrc', '/etc/zprofile', '/etc/zshenv']) {
    for (final l in readText(f).split('\n')) {
      final t = l.trim();
      if (t.startsWith('#')) continue;
      if (RegExp(r'^(alias|function)\s+(sudo|su|ssh|passwd)\b').hasMatch(t)) add('Password trap', baseName(f), t, f, file: f);
      if (_trick.hasMatch(t) || RegExp(r'(/private)?/tmp/\S+').hasMatch(t) && RegExp(r'nohup|&\s*$|^(/private)?/tmp').hasMatch(t) || t.contains('DYLD_INSERT_LIBRARIES=')) add('Runs with every terminal', baseName(f), t, f, file: f);
    }
  }
  for (final l in readText('$home/.ssh/authorized_keys').split('\n')) {
    final f = l.trim().split(RegExp(r'\s+'));
    if (f.length > 1 && !l.trim().startsWith('#')) add('Key for remote sign-in', f.length > 2 ? f.skip(2).join(' ') : 'A key without a name', f.first, '~/.ssh/authorized_keys', file: '$home/.ssh/authorized_keys');
  }
  for (final f in _filesIn('/etc/sudoers.d')) {
    add('Administrator without a password?', baseName(f.path), f.path, '/etc/sudoers.d gives somebody more rights', file: f.path);
  }

  final files = {for (final i in items) '${i['file']}'}..remove('');
  final from = await origins(files);
  for (final i in items) {
    final f = '${i['file']}';
    i['exists'] = f.startsWith('/') && FileSystemEntity.isFileSync(f);
    i['sig'] = f.isEmpty ? 'ok:macOS' : (i['exists'] == true ? (from[f]!.isEmpty ? 'no known maker' : from[f]) : 'missing');
  }
  return items;
}

/// 0 fine, 1 look, 2 suspicious.
int persistLevel(Map<String, dynamic> i) {
  final sig = '${i['sig']}', f = '${i['file']}', kind = '${i['kind']}';
  if (f == satasFile || f == recorderFile.path) return 0; // our own entries
  if (kind.contains('hijack') || kind == 'Password trap' || kind == 'Runs with every terminal') return 2;
  if (_hidden.hasMatch(f) || RegExp('/tmp/').hasMatch('${i['cmd']}') && !sig.startsWith('ok:')) return 2;
  if (_trick.hasMatch('${i['cmd']}') || _miners.hasMatch('${i['cmd']}')) return 2;
  return sig.startsWith('ok:') ? 0 : 1;
}

/// Signed by a maker Apple knows.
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
  if (w.startsWith('sshd')) {
    if (m.startsWith('Accepted ')) return ('Sign-in from another device (SSH)', 2);
    if (m.startsWith('Failed password') || m.startsWith('Invalid user')) return ('Wrong sign-in from another device (SSH)', 1);
  }
  if (w == 'screensharingd' && m.contains('Authentication:')) return m.contains('SUCCEEDED') ? ('Sign-in from another device (Screen Sharing)', 2) : ('Wrong sign-in from another device (Screen Sharing)', 1);
  if (w == 'sysadminctl' && m.toLowerCase().contains('creating user')) return ('New user account created', 2);
  if (w == 'syspolicyd' && m.contains('GK evaluateScanResult') && RegExp(r'evaluateScanResult: [1-9]').hasMatch(m)) return ('Gatekeeper asked about a new program', 0);
  if (w.startsWith('xprotect') && RegExp(r'"?status_message"?\s*:\s*"?(Remediated|FoundThreat|Threat)', caseSensitive: false).hasMatch(m)) return ('macOS found and removed something bad', 2);
  return null;
}

const _which = '(process == "sudo" AND eventMessage CONTAINS "TTY=") OR (process BEGINSWITH "sshd" AND (eventMessage BEGINSWITH "Accepted" OR eventMessage BEGINSWITH "Failed password" OR eventMessage BEGINSWITH "Invalid user"))'
    ' OR (process == "screensharingd" AND eventMessage CONTAINS "Authentication:") OR (process == "sysadminctl" AND eventMessage CONTAINS[c] "creating user") OR (process BEGINSWITH "XProtectRemediator" AND eventMessage CONTAINS "status_message")';

/// False when macOS does not show its diary to this account (only administrators may read it).
bool eventsOpen = true;

/// Lines of "log show --style ndjson".
List<Map<String, dynamic>> parseLog(String text) {
  final out = <Map<String, dynamic>>[], count = <String, int>{};
  for (final l in text.split('\n').reversed) {
    if (!l.startsWith('{')) continue;
    try {
      final e = jsonDecode(l) as Map, m = '${e['eventMessage'] ?? ''}';
      final t = DateTime.tryParse('${e['timestamp']}'.replaceFirst(' ', 'T')), x = eventOf(baseName('${e['processImagePath'] ?? ''}'), m);
      if (t == null || x == null || (count[x.$1] = (count[x.$1] ?? 0) + 1) > 120) continue;
      out.add({'t': t.toLocal().toIso8601String(), 'id': 0, 'what': x.$1, 'lvl': x.$2, 'msg': m.length > 600 ? m.substring(0, 600) : m});
    } catch (_) {}
  }
  return out;
}

List<String> _logArgs(String last) => ['show', '--last', last, '--style', 'ndjson', '--predicate', _which];

/// The last week. macOS needs a while to look through its diary.
Future<List<Map<String, dynamic>>> readEvents() async {
  final (code, out, _) = await run('/usr/bin/log', _logArgs('3d'), timeout: const Duration(seconds: 100));
  eventsOpen = code == 0;
  return parseLog(out);
}

/// The same for a longer time, as the administrator.
Future<(bool, List<Map<String, dynamic>>, String)> readSecurityLog() async {
  final (ok, text) = await runAdmin('/usr/bin/log ${_logArgs('14d').map(quoted).join(' ')}');
  return ok ? (true, parseLog(text), '') : (false, <Map<String, dynamic>>[], text);
}

// ---------------------------------------------------------------- USB history

File get _usbFile => File('${cyberDir.path}/usb.json');

/// USB drives, phones and cameras in the answer of "ioreg" about USB devices.
List<Map<String, dynamic>> usbFrom(dynamic plist) {
  final out = <Map<String, dynamic>>[];
  void look(Map d) {
    if (d['idVendor'] is num) {
      final parts = listOf(d['IORegistryEntryChildren']);
      String? kind;
      for (final i in parts) {
        final cls = numOf(i['bInterfaceClass'])?.toInt();
        if (cls == 8) kind = 'Drive';
        if (cls == 6 || '${i['kUSBString'] ?? i['USB Interface Name'] ?? i['IORegistryEntryName']}'.toUpperCase().contains('MTP')) kind = 'WPD';
        if (cls == 14) kind ??= 'Camera';
      }
      final built = d['Built-In'] == true, name = [d['USB Vendor Name'] ?? d['kUSBVendorString'], d['USB Product Name'] ?? d['kUSBProductString']].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(' ');
      String hex(Object? n) => ((numOf(n) ?? 0).toInt() & 0xffff).toRadixString(16).padLeft(4, '0');
      final id = '${hex(d['idVendor'])}:${hex(d['idProduct'])}';
      if (RegExp('iPhone|iPad|iPod').hasMatch(name)) kind = 'WPD';
      if (kind != null && !built) out.add({'name': name.isEmpty ? 'USB device $id' : name, 'kind': kind, 'id': '$id ${d['USB Serial Number'] ?? d['kUSBSerialNumberString'] ?? ''}'.trim()});
    }
  }

  for (final d in listOf(plist)) {
    look(d);
  }
  return out;
}

Future<List<Map<String, dynamic>>> usbNow() async => usbFrom(await runPlist('/usr/sbin/ioreg', ['-r', '-c', 'IOUSBHostDevice', '-l', '-a'], timeout: const Duration(seconds: 15)));

/// macOS keeps no list of USB drives, so Satas does: the recorder looks every two minutes.
Future<List<Map<String, dynamic>>> readUsb({bool diary = true}) async {
  final m = <String, Map<String, dynamic>>{};
  try {
    for (final e in jsonDecode(_usbFile.readAsStringSync()) as List) {
      final x = (e as Map).cast<String, dynamic>()..['now'] = false;
      m['${x['id']}'] = x;
    }
  } catch (_) {}
  final had = jsonEncode(m.values.toList()), now = DateTime.now().toIso8601String();
  for (final d in await usbNow()) {
    final x = m['${d['id']}'] ??= {...d, 'first': now};
    x['last'] = now;
    x['now'] = true;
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
  Future<List<CertInfo>> certs(String chain) async => readCerts(utf8.encode(await runText('/usr/bin/security', ['find-certificate', '-a', '-p', chain], timeout: const Duration(seconds: 20))));
  // certificates that somebody added on this Mac stand in a keychain of their own; the others belong to macOS
  final own = <String>{}, roots = <Map<String, dynamic>>[];
  for (final c in [...await certs('/Library/Keychains/System.keychain'), ...await certs('$home/Library/Keychains/login.keychain-db')]) {
    // only the ones that vouch for others (their own maker), and not those macOS makes for itself
    if (c.subject != c.issuer || RegExp(r'com\.apple\.|Apple Root|^Satas').hasMatch(c.subject)) continue;
    if (own.add(c.thumb)) roots.add({...c.toMap(), 'store': 'Added on this Mac'});
  }
  for (final c in await certs('/System/Library/Keychains/SystemRootCertificates.keychain')) {
    if (!own.contains(c.thumb)) roots.add({...c.toMap(), 'store': 'macOS'});
  }
  final me = Platform.localHostname.toLowerCase();
  final hosts = [
    for (final l in readText('/etc/hosts').split('\n'))
      if (l.trim() case final t when t.isNotEmpty && !t.startsWith('#'))
        if (!t.split('#').first.trim().split(RegExp(r'\s+')).skip(1).every((n) => RegExp(r'^(localhost|broadcasthost)').hasMatch(n) || n.toLowerCase() == me)) t,
  ];
  final p = await runText('/usr/sbin/scutil', ['--proxy'], timeout: const Duration(seconds: 8));
  String of(String k) => RegExp('\\b$k : (\\S+)').firstMatch(p)?[1] ?? '';
  final proxy = [
    for (final k in const ['HTTPS', 'HTTP', 'SOCKS']) if (of('${k}Enable') == '1') '${k.toLowerCase()} ${of('${k}Proxy')}:${of('${k}Port')}',
  ];
  final env = {
    for (final n in ['http_proxy', 'https_proxy', 'all_proxy'])
      if (Platform.environment[n] ?? Platform.environment[n.toUpperCase()] case final v? when v.isNotEmpty) '$n=$v',
  };
  return {'roots': roots, 'hosts': hosts, 'proxyOn': proxy.isNotEmpty, 'proxy': proxy.join('  '), 'pac': of('ProxyAutoConfigEnable') == '1' ? of('ProxyAutoConfigURLString') : '', 'env': env.join('  ')};
}

final _mitm = RegExp(r'fiddler|charles|mitmproxy|portswigger|burp|superfish|edellroot|komodia|privdog|netfilter|zscaler|netskope|fortinet|sophos|kaspersky|eset|avast|avg|bitdefender|norton|mcafee|umbrella|proxy|do_not_trust',
    caseSensitive: false);

/// Why a root certificate is worth a look, or null.
String? rootNote(Map<String, dynamic> r) {
  final s = '${r['subject']}';
  if (_mitm.hasMatch(s)) return 'Can read inside your HTTPS traffic (antivirus, school/work filter or a debugging proxy). Fine only if you put it there.';
  if (r['store'] != 'macOS') return 'Added on this Mac. It did not come with macOS.';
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

/// The network this Mac is on: name and lock of the Wi-Fi, router, own address, devices seen, networks around.
Future<Map<String, dynamic>> _network() async {
  final route = await runText('/sbin/route', ['-n', 'get', 'default'], timeout: const Duration(seconds: 6));
  final near = await NetInfo.around().catchError((_) => <Map<String, String>>[]);
  final wifi = await NetInfo.wifiNow().catchError((_) => <String, String>{});
  final dev = RegExp(r'interface: (\S+)').firstMatch(route)?[1], gw = RegExp(r'gateway: (\d[\d.]+)').firstMatch(route)?[1];
  if (dev == null) return {};
  final ip = RegExp(r'\binet (\S+) netmask 0x(\w+)').firstMatch(await runText('/sbin/ifconfig', [dev], timeout: const Duration(seconds: 6)));
  final onWifi = wifi.isNotEmpty && wifi['card'] == dev;
  return {
    'ssid': onWifi ? wifi['SSID'] : '', 'bssid': onWifi ? wifi['AP BSSID'] : '', 'auth': onWifi ? wifi['Authentication'] : '', //
    'gw': gw ?? '', 'me': ip?[1], 'prefix': ip == null ? null : int.parse(ip[2]!, radix: 16).toRadixString(2).replaceAll('0', '').length, 'around': near,
    'neigh': [
      for (final (a, mac) in await neighbours())
        if (!RegExp(r'^(00:00:00:00:00:00|ff:ff:ff:ff:ff:ff|01:00:5e)').hasMatch(mac) && !a.endsWith('.255')) {'ip': a, 'mac': mac},
    ],
  };
}

File get _guardFile => File('${cyberDir.path}/guard.json');

Map<String, dynamic> guardData() {
  try {
    return (jsonDecode(_guardFile.readAsStringSync()) as Map).cast<String, dynamic>();
  } catch (_) {
    return {'nets': <String, dynamic>{}, 'alerts': <dynamic>[]};
  }
}

void saveGuard(Map<String, dynamic> d) {
  try {
    final t = File('${_guardFile.path}.tmp')..writeAsStringSync(jsonEncode(d));
    t.renameSync(_guardFile.path);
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
      log.insert(0, {'t': now, 'text': 'Bait file touched: $b', 'net': 'This Mac'});
    }
    d['alerts'] = log.take(300).toList();
    saveGuard(d);
    if (fresh.isNotEmpty) await showToast('Satas: bait file touched!', '${fresh.join('\n')}\nRansomware or someone may be going through your files.');
  }
}
