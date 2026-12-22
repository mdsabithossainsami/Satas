import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/paths.dart';
import '../elevate.dart';
import '../native.dart' show canRun, hasFileRights, myUid;
import '../net.dart' show isWifiCard, neighbours;
import '../pkg.dart';
import '../ps.dart';
import '../sysinfo.dart' as sys;

// Nmap, Wireshark (tshark/dumpcap) and tcpdump. Everything runs on this PC;
// scans and captures only touch the network you are on.

String? nmapExe() => which('nmap');
String? tsharkExe() => which('tshark');
String? dumpcapExe() => which('dumpcap');
String? wiresharkExe() => which('wireshark');

/// May this account record traffic? Linux lets a program do that when it is root, or when it was given the right
/// (then only people in the group "wireshark" may start it).
bool npcapOk() => myUid == 0 || (dumpcapExe() != null && _mayRecord(dumpcapExe()!) && (canRun(dumpcapExe()!) || _viaGroup()));

bool _mayRecord(String exe) => hasFileRights(exe) || FileStat.statSync(exe).mode & 0x800 != 0;

/// In the group since the last sign-in: Linux only tells new sign-ins, so the program is started through "sg".
bool _viaGroup() => has('sg') && _inGroup();

bool _inGroup() {
  final me = Platform.environment['USER'] ?? '';
  final g = RegExp(r'^wireshark:[^:]*:\d+:(.*)$', multiLine: true).firstMatch(readText('/etc/group'))?[1] ?? '';
  return me.isNotEmpty && g.split(',').contains(me);
}

Future<Process> _startCapture(String exe, List<String> args) {
  final direct = myUid == 0 || canRun(dumpcapExe() ?? exe) || !_viaGroup();
  return direct ? Process.start(exe, args, environment: english) : Process.start(which('sg')!, ['wireshark', '-c', 'exec ${[exe, ...args].map(quoted).join(' ')}'], environment: english);
}

/// Stops a program and everything it started.
void _stopTree(Process p) {
  final all = sys.readProcs(), stop = {p.pid};
  for (var more = true; more;) {
    more = false;
    for (final x in all) {
      if (stop.contains(x.parent) && stop.add(x.id)) more = true;
    }
  }
  for (final id in stop.toList().reversed) {
    Process.killPid(id, ProcessSignal.sigint);
  }
}

// ---------------------------------------------------------------- MAC vendors (from lists that are on this PC, offline)

Map<String, String>? _vendors;
Future<Map<String, String>> macVendors() async {
  if (_vendors != null) return _vendors!;
  final m = <String, String>{};
  for (final f in ['/usr/share/nmap/nmap-mac-prefixes', '/usr/local/share/nmap/nmap-mac-prefixes']) {
    try {
      for (final l in await File(f).readAsLines()) {
        if (l.length > 7 && !l.startsWith('#')) m[l.substring(0, 6).toUpperCase()] = l.substring(7).trim();
      }
    } catch (_) {}
    if (m.isNotEmpty) return _vendors = m;
  }
  // without Nmap: the list that the device service of Linux has
  for (final f in ['/usr/lib/udev/hwdb.d/20-OUI.hwdb', '/lib/udev/hwdb.d/20-OUI.hwdb', '/etc/udev/hwdb.d/20-OUI.hwdb']) {
    try {
      String? k;
      for (final l in await File(f).readAsLines()) {
        if (l.startsWith('OUI:')) {
          k = l.length == 11 && l.endsWith('*') ? l.substring(4, 10).toUpperCase() : null;
        } else if (k != null && l.startsWith(' ID_OUI_FROM_DATABASE=')) {
          m[k] = l.substring(22).trim();
        }
      }
    } catch (_) {}
    if (m.isNotEmpty) break;
  }
  return _vendors = m;
}

String vendorOf(String mac, Map<String, String> v) {
  final k = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  return k.length < 6 ? '' : (v[k.substring(0, 6)] ?? '');
}

// ---------------------------------------------------------------- Nmap

class NmapPort {
  final int port;
  final String proto, state, service, product, version, extra;
  final List<String> scripts;
  NmapPort(this.port, this.proto, this.state, this.service, this.product, this.version, this.extra, this.scripts);
  String get what => [service, product, version, extra].where((s) => s.isNotEmpty).join(' ');
}

class NmapHost {
  String ip = '', mac = '', vendor = '', name = '', state = '', os = '';
  int osAcc = 0;
  final ports = <NmapPort>[];
  double? latency;
}

String _attr(String tag, String name) => _unx(RegExp('$name="([^"]*)"').firstMatch(tag)?.group(1) ?? '');
String _unx(String s) => s.replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&#xa;', '\n').replaceAll('&amp;', '&');

/// Reads Nmap's XML report (no XML library needed for its simple layout).
List<NmapHost> parseNmapXml(String xml) {
  final out = <NmapHost>[];
  for (final m in RegExp(r'<host[ >][\s\S]*?</host>').allMatches(xml)) {
    final b = m.group(0)!;
    final h = NmapHost();
    h.state = _attr(RegExp(r'<status [^>]*>').firstMatch(b)?.group(0) ?? '', 'state');
    for (final a in RegExp(r'<address [^>]*>').allMatches(b)) {
      final t = a.group(0)!;
      if (_attr(t, 'addrtype') == 'mac') {
        h.mac = _attr(t, 'addr');
        h.vendor = _attr(t, 'vendor');
      } else if (h.ip.isEmpty) {
        h.ip = _attr(t, 'addr');
      }
    }
    h.name = _attr(RegExp(r'<hostname [^>]*>').firstMatch(b)?.group(0) ?? '', 'name');
    final os = RegExp(r'<osmatch [^>]*>').firstMatch(b)?.group(0);
    if (os != null) {
      h.os = _attr(os, 'name');
      h.osAcc = int.tryParse(_attr(os, 'accuracy')) ?? 0;
    }
    final rtt = RegExp(r'<times srtt="(\d+)"').firstMatch(b)?.group(1);
    if (rtt != null) h.latency = int.parse(rtt) / 1000;
    for (final p in RegExp(r'<port [\s\S]*?</port>').allMatches(b)) {
      final t = p.group(0)!;
      final open = RegExp(r'<port [^>]*>').firstMatch(t)!.group(0)!;
      final st = RegExp(r'<state [^>]*>').firstMatch(t)?.group(0) ?? '';
      final sv = RegExp(r'<service [^>]*>').firstMatch(t)?.group(0) ?? '';
      final scripts = [for (final s in RegExp(r'<script [^>]*>').allMatches(t)) '${_attr(s.group(0)!, 'id')}: ${_attr(s.group(0)!, 'output').trim()}'];
      h.ports.add(NmapPort(int.tryParse(_attr(open, 'portid')) ?? 0, _attr(open, 'protocol'), _attr(st, 'state'), _attr(sv, 'name'), _attr(sv, 'product'), _attr(sv, 'version'),
          _attr(sv, 'extrainfo'), scripts));
    }
    if (h.ip.isNotEmpty) out.add(h);
  }
  return out;
}

/// Runs Nmap and returns the hosts. [onLine] gets Nmap's normal text as it works.
/// If Nmap says it needs the administrator (OS detection), [asAdmin] runs it after the question for the password.
Future<List<NmapHost>> nmapScan(List<String> args, {void Function(String)? onLine, Duration timeout = const Duration(minutes: 30), bool asAdmin = false, void Function(Process)? started}) async {
  final exe = nmapExe();
  if (exe == null) throw Exception('Nmap is not installed.');
  final dir = Directory.systemTemp.createTempSync('satas_nmap');
  final xml = File('${dir.path}/scan.xml');
  try {
    if (asAdmin && myUid != 0) {
      onLine?.call('Waiting for the password…');
      final r = await runAdmin('${[exe, ...args, '-oX', xml.path].map(quoted).join(' ')}; chmod 644 ${quoted(xml.path)}', timeout: timeout);
      for (final l in r.$2.split('\n')) {
        onLine?.call(l.trimRight());
      }
    } else {
      final p = await Process.start(exe, [...args, '-oX', xml.path], environment: english);
      started?.call(p);
      final done = Completer<void>();
      var pending = 2;
      void end() {
        if (--pending == 0 && !done.isCompleted) done.complete();
      }

      const dec = Utf8Decoder(allowMalformed: true);
      p.stdout.transform(dec).transform(const LineSplitter()).listen((l) => onLine?.call(l), onDone: end);
      p.stderr.transform(dec).transform(const LineSplitter()).listen((l) => onLine?.call(l), onDone: end);
      await p.exitCode.timeout(timeout, onTimeout: () {
        p.kill();
        return -1;
      });
      await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    if (!xml.existsSync()) return [];
    final hosts = parseNmapXml(await xml.readAsString());
    if (hosts.any((h) => h.mac.isEmpty)) {
      // without administrator rights Nmap does not see the hardware addresses, but Linux knows them now
      final macs = {for (final (ip, mac) in await neighbours().catchError((_) => <(String, String)>[])) ip: mac}, makers = await macVendors();
      for (final h in hosts) {
        if (h.mac.isNotEmpty) continue;
        h.mac = macs[h.ip] ?? '';
        if (h.vendor.isEmpty) h.vendor = vendorOf(h.mac, makers);
      }
    }
    return hosts;
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

// ---------------------------------------------------------------- live capture with tshark

class CapIface {
  final String id, name;
  CapIface(this.id, this.name);
}

/// The network cards of this PC. (tshark's own list also has a dozen things nobody records.)
Future<List<CapIface>> captureInterfaces() async {
  if (tsharkExe() == null) return [];
  final out = <CapIface>[];
  for (final l in listOf(await runJson('ip', ['-j', 'link']))) {
    final n = '${l['ifname']}', up = l['operstate'] == 'UP' || l['operstate'] == 'UNKNOWN';
    final kind = n == 'lo'
        ? 'inside this PC'
        : (isWifiCard(n) ? 'Wi-Fi' : (RegExp(r'^(en|eth)').hasMatch(n) ? 'cable' : (RegExp(r'^(tun|tap|wg|proton|nordlynx|ppp)').hasMatch(n) ? 'VPN' : (RegExp(r'^(docker|br-|veth|virbr|vmnet|vboxnet)').hasMatch(n) ? 'virtual' : 'other'))));
    out.add(CapIface(n, '$n ($kind${up ? '' : ', off'})'));
  }
  int rank(CapIface i) => i.name.contains(', off') ? 3 : (i.name.contains('Wi-Fi') ? 0 : (i.name.contains('cable') ? 1 : 2));
  return out..sort((a, b) => rank(a).compareTo(rank(b)));
}

/// What a live capture has seen so far.
class CapStats {
  int packets = 0, bytes = 0;
  final talkers = <String, List<int>>{}; // ip -> [packets, bytes]
  final flows = <String, List<int>>{}; // "from|to" -> [packets, bytes, last]
  final protos = <String, int>{};
  final dns = <String, int>{}; // names looked up
  final sni = <String, int>{}; // HTTPS sites (from the TLS hello)
  final http = <String, int>{}; // plain HTTP hosts (not encrypted!)
  final names = <String, String>{}; // ip -> name heard (DHCP / NetBIOS / mDNS)
  final ipName = <String, String>{}; // ip -> domain from DNS answers
  final recent = <String>[]; // last lines for the "raw" view
  DateTime started = DateTime.now();
}

class LiveCapture {
  Process? _p, _dump;
  final stats = CapStats();
  String? file; // .pcapng saved alongside, if asked
  String? error;
  bool get running => _p != null;

  static bool _oldName = false; // Wireshark before 4.4 writes "Protocol" with a capital
  static List<String> get _fields => [
        'ip.src', 'ip.dst', 'ipv6.src', 'ipv6.dst', _oldName ? '_ws.col.Protocol' : '_ws.col.protocol', 'frame.len', 'dns.qry.name', 'dns.a', //
        'tls.handshake.extensions_server_name', 'http.host', 'dhcp.option.hostname', 'nbns.name', 'dns.flags.response',
      ];

  Future<void> start(String iface, {String? saveTo, required void Function() onChange, String filter = ''}) async {
    final exe = tsharkExe();
    if (exe == null) throw Exception('Wireshark is not installed.');
    final args = [for (final i in iface.split(',')) ...['-i', i], '-l', '-n', '-T', 'fields', '-E', 'separator=|', '-E', 'occurrence=f'];
    for (final f in _fields) {
      args.addAll(['-e', f]);
    }
    if (filter.trim().isNotEmpty) args.addAll(['-f', filter.trim()]);
    final p = _p = await _startCapture(exe, args);
    if (saveTo != null && dumpcapExe() != null && _dump == null) {
      file = saveTo;
      _dump = await _startCapture(dumpcapExe()!, ['-i', iface, '-q', '-w', saveTo]);
    }
    stats.started = DateTime.now();
    Timer? tick;
    var again = false;
    const dec = Utf8Decoder(allowMalformed: true);
    p.stderr.transform(dec).listen((e) {
      if (e.contains('_ws.col') && !_oldName) again = _oldName = true;
      if (!again && RegExp('error|permission|aren\'t valid|no such device', caseSensitive: false).hasMatch(e)) error = e.trim();
    });
    p.stdout.transform(dec).transform(const LineSplitter()).listen((l) {
      _add(l);
      tick ??= Timer(const Duration(milliseconds: 500), () {
        tick = null;
        onChange();
      });
    }, onDone: () async {
      await p.exitCode;
      if (_p != p) return; // stopped by the user
      _p = null;
      if (again) return start(iface, saveTo: saveTo, onChange: onChange, filter: filter);
      onChange();
    });
  }

  void _add(String l) {
    final f = l.split('|');
    if (f.length < _fields.length) return;
    final src = f[0].isNotEmpty ? f[0] : f[2], dst = f[1].isNotEmpty ? f[1] : f[3];
    final len = int.tryParse(f[5]) ?? 0;
    final s = stats;
    s.packets++;
    s.bytes += len;
    final proto = f[4].isEmpty ? '?' : f[4];
    if (src.isNotEmpty && dst.isNotEmpty) {
      // both directions together
      final k = src.compareTo(dst) < 0 ? '$src|$dst' : '$dst|$src';
      if (s.flows.length < 5000 || s.flows.containsKey(k)) {
        final w = s.flows.putIfAbsent(k, () => [0, 0, 0]);
        w[0]++;
        w[1] += len;
        w[2] = DateTime.now().millisecondsSinceEpoch;
      }
    }
    if (f[8].isNotEmpty) s.ipName[dst] = f[8];
    s.protos[proto] = (s.protos[proto] ?? 0) + 1;
    for (final ip in [src, dst]) {
      if (ip.isEmpty) continue;
      final t = s.talkers.putIfAbsent(ip, () => [0, 0]);
      t[0]++;
      t[1] += len;
    }
    if (f[6].isNotEmpty && f[12] != '1' && f[12] != 'True') s.dns[f[6]] = (s.dns[f[6]] ?? 0) + 1;
    if (f[6].isNotEmpty && f[7].isNotEmpty) {
      for (final a in f[7].split(',')) {
        s.ipName[a] = f[6];
      }
    }
    if (f[8].isNotEmpty) s.sni[f[8]] = (s.sni[f[8]] ?? 0) + 1;
    if (f[9].isNotEmpty) s.http[f[9]] = (s.http[f[9]] ?? 0) + 1;
    if (f[10].isNotEmpty && src.isNotEmpty) s.names[src] = f[10];
    if (f[11].isNotEmpty && src.isNotEmpty) s.names[src] = f[11].split('<').first.trim();
    if (proto == 'MDNS' && f[6].endsWith('.local') && src.isNotEmpty && !f[6].startsWith('_')) s.names[src] ??= f[6];
    s.recent.add('$proto  $src → $dst  ${len}B${f[6].isNotEmpty ? '  ${f[6]}' : ''}${f[8].isNotEmpty ? '  ${f[8]}' : ''}');
    if (s.recent.length > 200) s.recent.removeAt(0);
  }

  Future<void> stop() async {
    for (final p in [?_p, ?_dump]) {
      _stopTree(p);
    }
    _p = null;
    _dump = null;
  }
}

// ---------------------------------------------------------------- recording as the administrator (no Wireshark needed)

/// Records [seconds] of traffic with tcpdump and saves a .pcap file that Wireshark opens. Installs tcpdump when it is missing.
Future<(bool, String)> rootCapture(String outFile, int seconds) async {
  final get = has('tcpdump') || has('dumpcap') ? null : installCommand(['tcpdump']);
  final f = quoted(outFile);
  final body = '''
${get == null ? '' : '$get >/dev/null 2>&1'}
if command -v tcpdump >/dev/null; then timeout -s INT $seconds tcpdump -i any -s 0 -Z root -w $f 2>&1 | tail -n 3
elif command -v dumpcap >/dev/null; then dumpcap -q -P -a duration:$seconds -w $f 2>&1 | tail -n 3
else echo "tcpdump is not on this PC. ${installHint(['tcpdump'])}"; exit 1; fi
[ -s $f ] || exit 1
chown $myUid $f
echo saved''';
  final r = await runAdmin(body, timeout: Duration(seconds: seconds + 180));
  return (r.$1 && r.$2.contains('saved'), r.$2);
}

// ---------------------------------------------------------------- installing the tools

/// Installs Nmap from the store of this Linux.
Future<String> installNmap(void Function(String) say) async {
  say('Installing Nmap from the store of your Linux…');
  final e = await installPackages(['nmap']);
  _vendors = null;
  return nmapExe() != null ? 'ok' : (e ?? 'Install did not finish.');
}

/// Installs Wireshark from the store of this Linux and lets this account record traffic.
Future<String> installWireshark(void Function(String) say) async {
  say('Installing Wireshark from the store of your Linux…');
  final names = switch (pm) { Pm.apt => ['tshark', 'wireshark'], Pm.dnf => ['wireshark-cli', 'wireshark'], Pm.pacman => ['wireshark-cli', 'wireshark-qt'], Pm.zypper => ['wireshark', 'wireshark-ui-qt'], _ => ['wireshark'] };
  final c = installCommand(names), me = Platform.environment['USER'] ?? '';
  if (sealedSystem || c == null) return await installPackages(names) ?? 'ok';
  final (_, text) = await runAdmin('''
${pm == Pm.apt ? 'echo "wireshark-common wireshark-common/install-setuid boolean true" | debconf-set-selections' : ''}
$c
${_letMe(me)}''', timeout: const Duration(minutes: 20));
  names.followedBy(['dumpcap', 'tshark']).forEach(forgetWhich);
  return tsharkExe() != null ? 'ok' : 'Install did not finish: ${text.trim().split('\n').last}';
}

/// Wireshark is there, but this account may not record yet.
Future<String> allowCapture() async {
  final (ok, text) = await runAdmin(_letMe(Platform.environment['USER'] ?? ''));
  return ok && npcapOk() ? 'ok' : (text.trim().isEmpty ? 'It did not work. Try to sign out and in again.' : text.trim().split('\n').last);
}

/// The way the makers of Wireshark advise: only the small recorder gets the right, and only for people in one group.
String _letMe(String me) => '''
d=\$(command -v dumpcap) || exit 1
getent group wireshark >/dev/null || groupadd -r wireshark
${me.isEmpty || me == 'root' ? '' : 'usermod -a -G wireshark ${quoted(me)}'}
chgrp wireshark "\$d" && chmod 750 "\$d"
setcap cap_net_raw,cap_net_admin=eip "\$d" || chmod u+s "\$d"
''';
