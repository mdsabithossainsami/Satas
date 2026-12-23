import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/store.dart';
import 'meters.dart' show isRealCard;
import 'native.dart' show cardBytes;
import 'ps.dart';
import 'sysinfo.dart' show readProcs, procName;

/// The network cards of this Mac: device -> (what macOS calls it, hardware address).
Map<String, (String, String)> portsFrom(String t) => {
      for (final m in RegExp(r'Hardware Port: (.+)\nDevice: (\S+)\nEthernet Address: (\S+)').allMatches(t)) m[2]!: (m[1]!.trim(), m[3]!.toUpperCase()),
    };

Map<String, (String, String)> _ports = {};
DateTime _portsAt = DateTime(0);
Map<String, (String, String)> hardwarePorts() {
  if (_ports.isEmpty || DateTime.now().difference(_portsAt).inMinutes > 5) {
    _portsAt = DateTime.now();
    try {
      _ports = portsFrom('${Process.runSync('/usr/sbin/networksetup', ['-listallhardwareports']).stdout}');
    } catch (_) {}
  }
  return _ports;
}

/// The Wi-Fi cards of this Mac.
List<String> wifiCards() => [for (final e in hardwarePorts().entries) if (e.value.$1 == 'Wi-Fi' || e.value.$1 == 'AirPort') e.key]..sort();
bool isWifiCard(String name) => wifiCards().contains(name);

/// macOS' word for how a Wi-Fi is protected -> (login kind, cipher), as [wifiSafety] knows them.
(String, String) wifiLock(String mode) {
  final s = mode.toLowerCase().replaceFirst('spairport_security_mode_', '');
  if (s.isEmpty) return ('', '');
  if (s == 'none' || s == 'open') return ('Open', 'None');
  if (s.contains('wep')) return ('WEP', 'WEP');
  if (s.contains('owe')) return ('OWE', 'CCMP');
  final end = s.contains('enterprise') || s.contains('802.1x') || s.contains('eap') ? '-Enterprise' : '-Personal';
  if (s.contains('wpa3_transition') || (s.contains('wpa3') && s.contains('wpa2'))) return ('WPA2/WPA3$end', 'CCMP');
  if (s.contains('wpa3') || s.contains('sae')) return ('WPA3$end', 'CCMP');
  if (s.contains('wpa2') || s.contains('wpa_personal_mixed') || s.contains('wpa_enterprise_mixed')) return ('WPA2$end', s.contains('mixed') ? 'CCMP/TKIP' : 'CCMP');
  return s.contains('wpa') ? ('WPA$end', 'TKIP') : (mode, '');
}

String _radio(String phy) => switch (phy.split('/').last.replaceAll('802.11', '').split(' ').first) {
      'be' => 'Wi-Fi 7 (802.11be)', 'ax' => 'Wi-Fi 6 (802.11ax)', 'ac' => 'Wi-Fi 5 (802.11ac)', 'n' => 'Wi-Fi 4 (802.11n)', '' => '', _ => phy, //
    };

/// macOS hides the names of Wi-Fi networks from programs that may not know where the Mac is.
const hiddenWifi = 'Wi-Fi (name hidden by macOS)';
bool _secret(String s) => s.isEmpty || s.contains('redacted');

/// Everything about the network that macOS can tell without administrator rights.
class NetInfo {
  final List<Map<String, dynamic>> adapters;
  final Map<String, String> wifi; // the Wi-Fi in use
  final List<Map<String, String>> nearby;
  final String? nearbyError;
  final List<String> saved; // saved Wi-Fi names
  NetInfo(this.adapters, this.wifi, this.nearby, this.nearbyError, this.saved);
  Map<String, dynamic> toJson() => {'adapters': adapters, 'wifi': wifi, 'nearby': nearby, 'nearbyError': nearbyError, 'saved': saved};
  static NetInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return NetInfo(
        [for (final a in (j['adapters'] as List? ?? [])) (a as Map).cast<String, dynamic>()],
        (j['wifi'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')),
        [for (final n in (j['nearby'] as List? ?? [])) (n as Map).map((k, v) => MapEntry('$k', '$v'))],
        j['nearbyError'] as String?,
        [for (final x in (j['saved'] as List? ?? [])) '$x'],
      );
    } catch (_) {
      return null;
    }
  }


  /// One network, from the words of "System Information".
  static Map<String, String> netFrom(Map n) {
    String v(String k) => '${n[k] ?? ''}'.trim();
    final ch = RegExp(r'^(\d+)\s*\((\d)\s*GHz').firstMatch(v('spairport_network_channel')), dbm = int.tryParse(RegExp(r'^(-\d+)').firstMatch(v('spairport_signal_noise'))?[1] ?? '');
    final (a, c) = wifiLock(v('spairport_security_mode'));
    final name = v('_name');
    return {
      'SSID': _secret(name) ? '' : name, 'BSSID': v('spairport_network_bssid').toUpperCase(), 'Channel': ch?[1] ?? '', 'Band': switch (ch?[2]) { '2' => '2.4 GHz', '5' => '5 GHz', '6' => '6 GHz', _ => '' }, //
      'Signal': dbm == null ? '' : '${((dbm + 110) * 100 / 70).round().clamp(0, 100)}%', 'Rssi': dbm == null ? '' : '$dbm', 'rate': v('spairport_network_rate'),
      'Radio type': _radio(v('spairport_network_phymode')), 'Authentication': a, 'Cipher': c,
    };
  }

  static (Map<String, String>, List<Map<String, String>>) airFrom(dynamic j) {
    var now = <String, String>{};
    final near = <Map<String, String>>[];
    for (final x in listOf(j is Map ? j['SPAirPortDataType'] : null)) {
      for (final i in listOf(x['spairport_airport_interfaces'])) {
        final card = '${i['_name']}', cur = i['spairport_current_network_information'];
        if (cur is Map && cur.isNotEmpty) {
          final m = netFrom(cur);
          near.add({...m, 'now': 'yes', 'card': card, 'SSID': m['SSID']!.isEmpty ? hiddenWifi : m['SSID']!});
          now = {
            'State': 'connected', 'card': card, 'SSID': m['SSID']!, 'Description': '${i['spairport_wireless_card_type'] ?? 'Wi-Fi'}'.replaceFirst('spairport_wireless_card_type_', ''), 'Signal': m['Signal']!, 'Rssi': m['Rssi']!, //
            'Channel': m['Channel']!, 'Band': m['Band']!, 'Radio type': m['Radio type']!, 'Receive rate (Mbps)': '', 'Transmit rate (Mbps)': m['rate']!, 'Authentication': m['Authentication']!, 'Cipher': m['Cipher']!, 'AP BSSID': m['BSSID']!,
          };
        }
        for (final n in listOf(i['spairport_airport_other_local_wireless_networks'])) {
          final m = netFrom(n);
          near.add({...m, 'now': '', 'card': card, 'SSID': m['SSID']!.isEmpty ? '(name hidden)' : m['SSID']!});
        }
      }
    }
    return (now, near);
  }

  static (Map<String, String>, List<Map<String, String>>) _air = (const {}, const []);
  static DateTime _airAt = DateTime(0);
  static Future<void>? _airBusy;

  static Future<(Map<String, String>, List<Map<String, String>>)> _look({int age = 25}) async {
    if (DateTime.now().difference(_airAt).inSeconds > age) {
      await (_airBusy ??= runJson('/usr/sbin/system_profiler', ['-json', 'SPAirPortDataType'], timeout: const Duration(seconds: 40)).then((j) async {
        final (now, near) = airFrom(j);
        if (now.isNotEmpty && now['SSID']!.isEmpty) now['SSID'] = await wifiName() ?? hiddenWifi;
        _air = (now, near);
      }).catchError((_) {}).whenComplete(() {
        _airAt = DateTime.now();
        _airBusy = null;
      }));
    }
    return _air;
  }

  /// The name of the Wi-Fi in use, asked in a quick way. Null when there is none.
  static Future<String?> wifiName() async {
    for (final card in wifiCards()) {
      final t = await runText('/usr/sbin/ipconfig', ['getsummary', card], timeout: const Duration(seconds: 6));
      final a = RegExp(r'^\s*SSID : (.+)$', multiLine: true).firstMatch(t)?[1]?.trim() ?? '';
      if (!_secret(a)) return a;
      final b = RegExp(r'^Current Wi-Fi Network: (.+)$', multiLine: true).firstMatch(await runText('/usr/sbin/networksetup', ['-getairportnetwork', card], timeout: const Duration(seconds: 6)))?[1]?.trim() ?? '';
      if (!_secret(b)) return b;
      if (a.isNotEmpty || (await runText('/sbin/ifconfig', [card])).contains('status: active')) return hiddenWifi;
    }
    return null;
  }

  /// The Wi-Fi this Mac is on. Empty when there is none.
  static Future<Map<String, String>> wifiNow() async => (await _look()).$1;

  /// Networks in the air that the card saw lately.
  static Future<List<Map<String, String>>> around() async => (await _look(age: 60)).$2;

  /// What macOS calls a network card.
  static Future<String> cardName(String card) async => hardwarePorts()[card]?.$1 ?? (isRealCard(card) ? 'Network card' : '');

  static Future<NetInfo> load() async {
    Future<String> ask(String exe, List<String> a, [int s = 8]) => runText(exe, a, timeout: Duration(seconds: s)).catchError((_) => '');
    final r = await Future.wait([
      ask('/sbin/ifconfig', ['-a']), // 0
      ask('/usr/sbin/netstat', ['-rn', '-f', 'inet']), // 1
      ask('/usr/sbin/scutil', ['--dns']), // 2
      ask('/usr/sbin/scutil', ['--nwi']), // 3
      ask('/usr/sbin/netstat', ['-ibn']), // 4
    ]);
    final (wifi, around) = await _look(age: 5);
    final routes = [for (final m in RegExp(r'^default\s+(\S+)\s+\S+\s+(\S+)', multiLine: true).allMatches(r[1])) (m[2]!, m[1]!)];
    final dns = dnsFrom(r[2]), counts = cardBytes(), adapters = <Map<String, dynamic>>[];
    for (final b in r[0].split(RegExp(r'^(?=\S)', multiLine: true))) {
      final h = RegExp(r'^(\w+): flags=\w+<([^>]*)> mtu (\d+)').firstMatch(b);
      if (h == null || h[1] == 'lo0') continue;
      final name = h[1]!, real = isRealCard(name);
      final v4 = [for (final m in RegExp(r'\binet (\S+)(?: --> \S+)? netmask 0x([0-9a-f]{8})').allMatches(b)) '${m[1]}/${BigInt.parse(m[2]!, radix: 16).toRadixString(2).replaceAll('0', '').length}'];
      final v6 = [for (final m in RegExp(r'\binet6 (\S+)').allMatches(b)) m[1]!.split('%').first];
      final up = h[2]!.split(',').contains('UP') && (b.contains('status: active') || (!b.contains('status:') && v4.isNotEmpty));
      if (!real && (!up || v4.isEmpty)) continue;
      final port = hardwarePorts()[name], wl = isWifiCard(name), gw = [for (final x in routes) if (x.$1 == name && !x.$2.startsWith('link#')) x.$2];
      final base = int.tryParse(RegExp(r'media: .*?\(?(\d+)(G?)base', caseSensitive: false).firstMatch(b)?[1] ?? ''), giga = RegExp(r'media: .*?\d+Gbase', caseSensitive: false).hasMatch(b);
      if (real && port == null && !up) continue; // inner parts of the Mac that never carry anything
      final e = RegExp('^${RegExp.escape(name)}\\s+\\d+\\s+<Link#\\d+>\\s+(?:[0-9a-f:]+\\s+)?(\\d+)\\s+(\\d+)\\s+(\\d+)\\s+(\\d+)\\s+(\\d+)\\s+(\\d+)', multiLine: true).firstMatch(r[4]);
      adapters.add({
        'name': name, 'desc': port?.$1 ?? (name.startsWith('utun') || name.startsWith('ipsec') || name.startsWith('ppp') ? 'VPN' : (name.startsWith('bridge') ? 'Bridge (shared internet or virtual machines)' : 'Virtual card')), //
        'status': up ? 'Up' : 'Not connected',
        'speed': wl ? (wifi['card'] == name && '${wifi['Transmit rate (Mbps)']}'.isNotEmpty ? '${wifi['Transmit rate (Mbps)']} Mbps' : '') : (base == null || !up ? '' : (giga ? '$base Gbps' : (base >= 1000 ? '${base ~/ 1000} Gbps' : '$base Mbps'))),
        'mac': RegExp(r'ether ([0-9a-f:]{17})').firstMatch(b)?[1]?.toUpperCase() ?? port?.$2 ?? '', 'media': wl ? 'Native 802.11' : '802.3', 'driver': '', 'driverBy': '', 'hw': real, 'virtual': !real, 'index': null,
        'ipv4': v4, 'ipv6': v6, 'gateway': gw, 'dns': dns[name] ?? (gw.isEmpty ? const <String>[] : dns[''] ?? const <String>[]),
        'dhcp': v4.isEmpty || !real ? '' : ((await ask('/usr/sbin/ipconfig', ['getpacket', name])).contains('yiaddr') ? 'Yes' : 'No'), 'mtu': int.tryParse(h[3]!),
        'network': wifi['card'] == name ? wifi['SSID'] : (up ? port?.$1 ?? '' : ''), 'category': '',
        'internet': gw.isEmpty ? '' : (RegExp('\\b$name\\s*:[\\s\\S]*?reach\\s*:.*Reachable').hasMatch(r[3]) ? 'Works' : ''),
        'rx': counts[name]?.$1, 'tx': counts[name]?.$2, 'rxErr': int.tryParse(e?[2] ?? '') ?? 0, 'txErr': int.tryParse(e?[5] ?? '') ?? 0, 'rxDrop': 0, 'txDrop': 0,
      });
    }
    int rank(Map m) => m['status'] == 'Up' ? ((m['gateway'] as List).isNotEmpty ? 0 : (m['hw'] == true ? 1 : 2)) : 3;
    adapters.sort((a, b) => rank(a).compareTo(rank(b)));
    final saved = <String>[];
    for (final c in wifiCards()) {
      saved.addAll([for (final l in (await ask('/usr/sbin/networksetup', ['-listpreferredwirelessnetworks', c])).split('\n').skip(1)) if (l.trim().isNotEmpty) l.trim()]);
    }
    return NetInfo(adapters, wifi, around, around.isNotEmpty ? null : (wifiCards().isEmpty ? 'This Mac has no Wi-Fi card' : 'None found, or Wi-Fi is off'), saved);
  }
}

/// "scutil --dns": card -> its DNS servers; '' = the ones used for everything.
Map<String, List<String>> dnsFrom(String t) {
  final out = <String, List<String>>{};
  for (final b in t.split('resolver #').skip(1)) {
    if (b.contains('mdns') || b.contains('domain   :')) continue;
    final l = [for (final m in RegExp(r'nameserver\[\d+\] : (\S+)').allMatches(b)) m[1]!], card = RegExp(r'if_index : \d+ \((\w+)\)').firstMatch(b)?[1];
    if (l.isEmpty) continue;
    out.putIfAbsent('', () => l);
    if (card != null) out.putIfAbsent(card, () => l);
  }
  return out;
}

/// How to read the time in an answer of "ping".
final pingTime = RegExp(r'time[=<]([\d.]+) ?ms', caseSensitive: false);

/// Route to a host, hop by hop: "3  10.0.0.1  4.2 ms".
Stream<String> traceRoute(String host) async* {
  final p = await Process.start('/usr/sbin/traceroute', ['-n', '-w', '1', '-q', '3', '-m', '24', host], environment: english);
  unawaited(p.stderr.drain<void>());
  await for (final x in p.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    final m = RegExp(r'^\s*(\d+)\s+(.*)$').firstMatch(x);
    if (m != null) yield '${m[1]}   ${m[2]}';
  }
}

/// How to install a small program by hand.
String installWord(String name) => 'with Homebrew: brew install $name';

/// One device on the home network.
class LanDevice {
  final String ip;
  String? mac, name;
  double? ms;
  bool isNew = false;
  LanDevice(this.ip);
}

/// Finds devices on the same /24 network: ping every address, then read the list of neighbours.
Future<List<LanDevice>> scanLan(String myIp, void Function(double) progress) async {
  final base = myIp.substring(0, myIp.lastIndexOf('.'));
  final found = <String, LanDevice>{};
  const batch = 48;
  for (var start = 1; start < 255; start += batch) {
    await Future.wait([
      for (var i = start; i < start + batch && i < 255; i++)
        runText('/sbin/ping', ['-n', '-c', '1', '-W', '1000', '$base.$i'], timeout: const Duration(seconds: 4)).then((t) {
          final m = pingTime.firstMatch(t);
          if (m != null) found['$base.$i'] = LanDevice('$base.$i')..ms = double.parse(m.group(1)!);
        }).catchError((_) {}),
    ]);
    progress(((start + batch) / 255).clamp(0, 1));
  }
  // macOS also lists devices that ignore ping. Wait until it has given up on those that are gone.
  await Future<void>.delayed(const Duration(seconds: 2));
  for (final (ip, mac) in await neighbours()) {
    if (!ip.startsWith('$base.') || ip.endsWith('.255')) continue;
    (found[ip] ??= LanDevice(ip)).mac = mac;
  }
  found.putIfAbsent(myIp, () => LanDevice(myIp));
  await Future.wait([
    for (final d in found.values)
      InternetAddress(d.ip).reverse().timeout(const Duration(seconds: 2)).then((a) {
        if (a.host != d.ip) d.name = a.host;
      }).catchError((_) {}),
  ]);
  final known = ((Store.jsonOf('lan_known') as List?) ?? []).cast<String>().toSet();
  final firstScan = known.isEmpty;
  for (final d in found.values) {
    final key = d.mac ?? d.ip;
    d.isNew = !firstScan && !known.contains(key);
    known.add(key);
  }
  Store.setJson('lan_known', known.toList());
  final list = found.values.toList()..sort((a, b) => int.parse(a.ip.split('.').last).compareTo(int.parse(b.ip.split('.').last)));
  return list;
}

/// Lines of "arp -an": "? (192.168.1.7) at a4:2:b0:1:c:9 on en0 ...". macOS leaves the zeros in front out.
List<(String, String)> arpFrom(String t) => [
      for (final m in RegExp(r'\((\d+\.\d+\.\d+\.\d+)\) at ([0-9a-f:]+) on (\S+)', multiLine: true).allMatches(t))
        if (m[2]!.split(':') case final p when p.length == 6) (m[1]!, [for (final x in p) x.padLeft(2, '0')].join(':').toUpperCase()),
    ];

/// The devices this Mac has seen on its networks: (IP address, hardware address in capitals).
Future<List<(String, String)>> neighbours() async => arpFrom(await runText('/usr/sbin/arp', ['-an'], timeout: const Duration(seconds: 8)));

/// One end-to-end line of a program: protocol, state, own end, far end, process.
typedef Sock = ({String proto, String state, String local, int lport, String far, int fport, int? pid, String name});

/// The answer of "lsof -F": one letter in front of every line says what it is.
List<Sock> parseLsof(String t) {
  final out = <Sock>[];
  int? pid;
  var name = '', proto = '', ends = '', state = '';
  (String, int) end(String s) {
    final i = s.lastIndexOf(':');
    return (i < 0 ? s : s.substring(0, i).replaceAll(RegExp(r'[\[\]]|%.*'), ''), i < 0 ? 0 : int.tryParse(s.substring(i + 1)) ?? 0);
  }

  void flush() {
    if (ends.isNotEmpty) {
      final p = ends.split('->');
      final (la, lp) = end(p[0]);
      final (fa, fp) = p.length > 1 ? end(p[1]) : ('', 0);
      out.add((proto: proto.toLowerCase(), state: switch (state) { 'ESTABLISHED' => 'ESTAB', '' => p.length > 1 ? 'ESTAB' : 'UNCONN', _ => state }, local: la, lport: lp, far: fa, fport: fp, pid: pid, name: name));
    }
    ends = proto = state = '';
  }

  for (final l in t.split('\n')) {
    if (l.isEmpty) continue;
    final v = l.substring(1);
    switch (l[0]) {
      case 'p':
        flush();
        pid = int.tryParse(v);
      case 'c':
        name = v;
      case 'f':
        flush();
      case 'P':
        proto = v;
      case 'n':
        ends = v;
      case 'T':
        if (v.startsWith('ST=')) state = v.substring(3);
    }
  }
  flush();
  return out;
}

/// Everything the programs of this account have open to the network.
Future<List<Sock>> sockets() async => parseLsof(await runText('/usr/sbin/lsof', ['-nP', '-i', '-F', 'pcfPnT'], timeout: const Duration(seconds: 15)));

Map<int, String> _names() => {for (final p in readProcs()) p.id: procName(p)};

/// Which programs are talking to the internet right now. macOS names the programs of this account only.
Future<List<Map<String, dynamic>>> liveConnections() async {
  final names = _names(), by = <String, Map<String, dynamic>>{};
  for (final s in await sockets()) {
    if (s.state != 'ESTAB' || s.fport == 0 || s.far.startsWith('127.') || s.far == '::1') continue;
    final app = names[s.pid] ?? s.name;
    final m = by[app] ??= {'pid': s.pid, 'app': app, 'count': 0, 'remote': <String>[]};
    m['count'] = (m['count'] as int) + 1;
    final r = m['remote'] as List<String>, to = '${s.far}:${s.fport}';
    if (r.length < 6 && !r.contains(to)) r.add(to);
  }
  return by.values.toList()..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
}

/// Ports of "netstat -an" that wait for other computers: also those of macOS itself.
Set<int> listenFrom(String t) => {for (final m in RegExp(r'^tcp\S*\s+\d+\s+\d+\s+(\S+)\.(\d+)\s+\S+\s+LISTEN', multiLine: true).allMatches(t)) if (!m[1]!.startsWith('127.') && m[1] != '::1') int.parse(m[2]!)};

/// Ports this Mac is listening on (open to the network if the firewall allows).
Future<List<Map<String, dynamic>>> listeningPorts() async {
  final names = _names(), out = <int, Map<String, dynamic>>{};
  for (final s in await sockets()) {
    if (s.proto != 'tcp' || s.state != 'LISTEN' || s.local.startsWith('127.') || s.local == '::1') continue;
    out.putIfAbsent(s.lport, () => {'port': s.lport, 'addr': s.local, 'app': names[s.pid] ?? s.name});
  }
  for (final p in listenFrom(await runText('/usr/sbin/netstat', ['-an', '-p', 'tcp'], timeout: const Duration(seconds: 8)))) {
    out.putIfAbsent(p, () => {'port': p, 'addr': '*', 'app': wellKnown[p] ?? 'a service of macOS'});
  }
  return out.values.toList()..sort((a, b) => (a['port'] as int).compareTo(b['port'] as int));
}

/// Services macOS does not name without administrator rights, by their usual port.
const wellKnown = {88: 'Kerberos (sharing)', 548: 'File sharing (AFP)', 3283: 'Remote Management', 5000: 'AirPlay', 5900: 'Screen Sharing', 7000: 'AirPlay', 22: 'SSH (remote login)', 25: 'Mail', 53: 'DNS', 80: 'Web server', 111: 'RPC', 139: 'File sharing (Samba)', 443: 'Web server', 445: 'File sharing (Samba)', 631: 'Printing (CUPS)', 2049: 'File sharing (NFS)', 3306: 'MySQL', 3389: 'Remote desktop', 5355: 'Names on the network', 5432: 'PostgreSQL', 6379: 'Redis', 8080: 'Web server'};

/// Time to look up a name with the current DNS server.
Future<int?> dnsTime(String host) async {
  final sw = Stopwatch()..start();
  try {
    await InternetAddress.lookup(host).timeout(const Duration(seconds: 4));
    return sw.elapsedMilliseconds;
  } catch (_) {
    return null;
  }
}

