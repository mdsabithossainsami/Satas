import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/store.dart';
import 'datause.dart' show nmFields;
import 'journal.dart';
import 'meters.dart' show isRealCard;
import 'ps.dart';
import 'sysinfo.dart' show readProcs, procName;

/// The Wi-Fi cards of this PC.
List<String> wifiCards() {
  try {
    return [for (final d in Directory('/sys/class/net').listSync()) if (Directory('${d.path}/wireless').existsSync() || Directory('${d.path}/phy80211').existsSync()) baseName(d.path)]..sort();
  } catch (_) {
    return const [];
  }
}

bool isWifiCard(String name) => Directory('/sys/class/net/$name/wireless').existsSync() || Directory('/sys/class/net/$name/phy80211').existsSync();

/// Channel and band of a frequency in MHz.
(String, String) wifiChannel(int mhz) => switch (mhz) {
      2484 => ('14', '2.4 GHz'),
      >= 2400 && < 2500 => ('${(mhz - 2407) ~/ 5}', '2.4 GHz'),
      >= 5925 => ('${(mhz - 5950) ~/ 5}', '6 GHz'),
      >= 5000 => ('${(mhz - 5000) ~/ 5}', '5 GHz'),
      _ => ('', ''),
    };

/// NetworkManager's words for how a Wi-Fi is protected -> (login kind, cipher), as [wifiSafety] knows them.
(String, String) wifiLock(String security, String rsn, [String wpa = '']) {
  final s = security.toUpperCase();
  final cipher = {for (final m in RegExp(r'pair_(ccmp|tkip|gcmp|wep\d*)').allMatches('$rsn $wpa')) m[1]!.toUpperCase()}.join('/');
  if (s.isEmpty || s == '--') return ('Open', 'None');
  final kinds = [
    if (s.contains('WPA3')) 'WPA3',
    if (s.contains('WPA2')) 'WPA2',
    if (RegExp(r'WPA1|WPA(?!\d)').hasMatch(s)) 'WPA',
    if (s.contains('OWE')) 'OWE',
    if (s.contains('WEP')) 'WEP',
  ];
  final a = kinds.isEmpty ? security : '${kinds.join('/')}${s.contains('802.1X') ? '-Enterprise' : (kinds.first.startsWith('WPA') ? '-Personal' : '')}';
  return (a, cipher.isEmpty ? (s.contains('WEP') ? 'WEP' : (s.contains('WPA3') || s.contains('WPA2') ? 'CCMP' : '')) : cipher);
}

/// Everything about the network that Linux can tell without administrator rights.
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


  /// The Wi-Fi this PC is on. Empty when there is none.
  static Future<Map<String, String>> wifiNow([List<Map<String, String>>? around]) async {
    for (final card in wifiCards()) {
      final link = await runText('iw', ['dev', card, 'link'], timeout: const Duration(seconds: 6));
      String? of(String re) => RegExp(re, multiLine: true).firstMatch(link)?[1]?.trim();
      final near = (around ?? await _around(false)).where((x) => x['now'] == 'yes' && (x['card'] ?? card) == card).firstOrNull;
      final ssid = of(r'^\s*SSID: (.*)$') ?? near?['SSID'];
      if (ssid == null) continue;
      final dbm = double.tryParse(of(r'signal: (-?[\d.]+)') ?? '')?.round() ?? _dbm(card);
      final (ch, band) = wifiChannel(double.tryParse(of(r'freq: ([\d.]+)') ?? '')?.round() ?? 0);
      final rx = of(r'rx bitrate: ([\d.]+)'), tx = of(r'tx bitrate: ([\d.]+)'), how = '${of(r'rx bitrate: (.*)$')} ${of(r'tx bitrate: (.*)$')}';
      return {
        'State': 'connected', 'card': card, 'SSID': _ssid(ssid), 'Description': await cardName(card), //
        'Signal': near?['Signal'] ?? (dbm == null ? '' : '${((dbm + 110) * 100 / 70).round().clamp(0, 100)}%'),
        'Rssi': dbm == null ? '' : '$dbm', 'Channel': ch.isEmpty ? (near?['Channel'] ?? '') : ch, 'Band': band.isEmpty ? (near?['Band'] ?? '') : band,
        'Radio type': how.contains('EHT') ? 'Wi-Fi 7 (802.11be)' : (how.contains('HE-') ? 'Wi-Fi 6 (802.11ax)' : (how.contains('VHT') ? 'Wi-Fi 5 (802.11ac)' : (how.contains('MCS') ? 'Wi-Fi 4 (802.11n)' : ''))),
        'Receive rate (Mbps)': rx ?? '', 'Transmit rate (Mbps)': tx ?? near?['rate']?.split(' ').first ?? '',
        'Authentication': near?['Authentication'] ?? '', 'Cipher': near?['Cipher'] ?? '',
        'AP BSSID': (of(r'^Connected to ([0-9a-f:]{17})') ?? near?['BSSID'] ?? '').toUpperCase(),
      };
    }
    return {};
  }

  /// iw writes odd letters as \xe2.
  static String _ssid(String s) {
    if (!s.contains(r'\x')) return s;
    final b = <int>[];
    for (var i = 0; i < s.length; i++) {
      final m = RegExp(r'^\\x([0-9a-f]{2})').firstMatch(s.substring(i));
      if (m != null) {
        b.add(int.parse(m[1]!, radix: 16));
        i += 3;
      } else {
        b.addAll(utf8.encode(s[i]));
      }
    }
    return utf8.decode(b, allowMalformed: true);
  }

  static int? _dbm(String card) {
    for (final l in readText('/proc/net/wireless').split('\n')) {
      if (l.trim().startsWith('$card:')) return double.tryParse(l.trim().split(RegExp(r'\s+')).elementAtOrNull(3)?.replaceAll(RegExp(r'\.$'), '') ?? '')?.round();
    }
    return null;
  }

  /// Networks in the air that the card saw lately.
  static Future<List<Map<String, String>>> around() => _around(false);

  /// Networks in the air, from NetworkManager. [fresh] = let the card look again.
  static Future<List<Map<String, String>>> _around(bool fresh) async {
    final t = await runText('nmcli', ['-t', '-f', 'IN-USE,DEVICE,SSID,BSSID,CHAN,FREQ,RATE,SIGNAL,SECURITY,WPA-FLAGS,RSN-FLAGS', 'device', 'wifi', 'list', '--rescan', fresh ? 'auto' : 'no'],
        timeout: const Duration(seconds: 20));
    final out = <Map<String, String>>[];
    for (final l in t.split('\n')) {
      final f = nmFields(l);
      if (f.length < 11 || f[3].length != 17) continue;
      final mhz = int.tryParse(f[5].split(' ').first) ?? 0;
      final (a, c) = wifiLock(f[8], f[10], f[9]);
      out.add({'now': f[0] == '*' ? 'yes' : '', 'card': f[1], 'SSID': f[2].isEmpty ? '(hidden)' : f[2], 'BSSID': f[3].toUpperCase(), 'Channel': f[4], 'Band': wifiChannel(mhz).$2, 'rate': f[6], 'Signal': '${f[7]}%', //
        'Radio type': 'up to ${f[6].replaceAll('Mbit/s', 'Mbps')}', 'Authentication': a, 'Cipher': c});
    }
    return out;
  }

  /// The maker's name of a network card.
  static Future<String> cardName(String card) async => _cardNames[card] ??= await () async {
        final at = '/sys/class/net/$card/device', slot = RegExp(r'PCI_SLOT_NAME=(\S+)').firstMatch(readText('$at/uevent'))?[1];
        if (slot != null) {
          final m = RegExp(r'^\S+ [^:]+: (.*?)(?: \(rev \w+\))?$', multiLine: true).firstMatch(await runText('lspci', ['-s', slot]));
          if (m != null) return m[1]!;
        }
        final usb = [readText('$at/../manufacturer'), readText('$at/../product')].where((s) => s.isNotEmpty).join(' ');
        return usb.isNotEmpty ? usb : (isRealCard(card) ? 'Network card' : '');
      }();
  static final _cardNames = <String, String>{};

  static String? _driver(String card) {
    try {
      return baseName(Link('/sys/class/net/$card/device/driver').resolveSymbolicLinksSync());
    } catch (_) {
      return null;
    }
  }

  static Future<NetInfo> load() async {
    final r = await Future.wait<dynamic>([
      runJson('ip', ['-j', '-s', '-d', 'addr']),
      runJson('ip', ['-j', 'route', 'show', 'default']),
      runText('resolvectl', ['dns'], timeout: const Duration(seconds: 8)),
      runText('nmcli', ['-t', '-f', 'DEVICE,TYPE,STATE,CONNECTION', 'device'], timeout: const Duration(seconds: 8)),
      runText('nmcli', ['networking', 'connectivity'], timeout: const Duration(seconds: 8)),
      _around(true).catchError((_) => <Map<String, String>>[]),
      runText('nmcli', ['-t', '-f', 'NAME,TYPE', 'connection', 'show'], timeout: const Duration(seconds: 8)),
    ]);
    final around = r[5] as List<Map<String, String>>;
    final wifi = await wifiNow(around);
    final nm = {for (final l in (r[3] as String).split('\n')) if (nmFields(l) case final f when f.length > 3) f[0]: f};
    final dns = {for (final m in RegExp(r'^Link \d+ \(([^)]+)\): *(.*)$', multiLine: true).allMatches(r[2] as String)) m[1]!: m[2]!.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList()};
    final common = [for (final m in RegExp(r'^nameserver\s+(\S+)', multiLine: true).allMatches(readText('/etc/resolv.conf'))) if (!m[1]!.startsWith('127.')) m[1]!];
    final global = [for (final m in RegExp(r'^Global: *(.*)$', multiLine: true).allMatches(r[2] as String)) ...m[1]!.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty)];
    final routes = listOf(r[1]), adapters = <Map<String, dynamic>>[];
    for (final a in listOf(r[0])) {
      final name = '${a['ifname']}';
      if (name == 'lo') continue;
      final real = isRealCard(name), up = a['operstate'] == 'UP' || (a['operstate'] == 'UNKNOWN' && listOf(a['addr_info']).any((x) => x['family'] == 'inet'));
      final ip = listOf(a['addr_info']), v4 = ip.where((x) => x['family'] == 'inet').toList();
      if (!real && (!up || v4.isEmpty)) continue;
      final gw = [for (final x in routes) if (x['dev'] == name && x['gateway'] != null) '${x['gateway']}'];
      final st = (a['stats64'] as Map?) ?? const {}, rx = (st['rx'] as Map?) ?? const {}, tx = (st['tx'] as Map?) ?? const {};
      final wl = wifiCards().contains(name), mbit = int.tryParse(readText('/sys/class/net/$name/speed')) ?? 0, drv = _driver(name);
      final kind = '${(a['linkinfo'] as Map?)?['info_kind'] ?? ''}';
      adapters.add({
        'name': name, 'desc': (await cardName(name)).ifEmpty(switch (kind) { 'wireguard' => 'WireGuard VPN', 'tun' => 'VPN', 'bridge' => 'Bridge for virtual machines or containers', '' => 'Virtual card', _ => 'Virtual card ($kind)' }),
        'status': up ? 'Up' : 'Not connected',
        'speed': wl ? (wifi['card'] == name && '${wifi['Transmit rate (Mbps)']}'.isNotEmpty ? '${wifi['Transmit rate (Mbps)']} Mbps' : '') : (mbit > 0 ? (mbit >= 1000 ? '${(mbit / 1000).toStringAsFixed(mbit % 1000 == 0 ? 0 : 1)} Gbps' : '$mbit Mbps') : ''),
        'mac': '${a['address'] ?? ''}'.toUpperCase(), 'media': wl ? 'Native 802.11' : (name.startsWith('ww') ? 'Mobile' : '802.3'),
        'driver': drv ?? '', 'driverBy': drv == null ? '' : 'Linux', 'hw': real, 'virtual': !real, 'index': a['ifindex'],
        'ipv4': [for (final x in v4) '${x['local']}/${x['prefixlen']}'],
        'ipv6': [for (final x in ip) if (x['family'] == 'inet6') '${x['local']}'],
        'gateway': gw, 'dns': (dns[name] ?? const []).isNotEmpty ? dns[name]! : (gw.isEmpty ? const [] : (common.isNotEmpty ? common : global)),
        'dhcp': v4.isEmpty ? '' : (v4.any((x) => x['dynamic'] == true) ? 'Yes' : 'No'), 'mtu': a['mtu'],
        'network': nm[name]?[3] ?? (wifi['card'] == name ? wifi['SSID'] : ''), 'category': '',
        'internet': gw.isEmpty ? '' : switch ('${r[4]}'.trim()) { 'full' => 'Works', 'limited' => 'No internet behind it', 'portal' => 'Sign in on a web page first', 'none' => 'None', _ => '' },
        'rx': rx['bytes'], 'tx': tx['bytes'], 'rxErr': rx['errors'], 'txErr': tx['errors'], 'rxDrop': rx['dropped'], 'txDrop': tx['dropped'],
      });
    }
    int rank(Map m) => m['status'] == 'Up' ? ((m['gateway'] as List).isNotEmpty ? 0 : (m['hw'] == true ? 1 : 2)) : 3;
    adapters.sort((a, b) => rank(a).compareTo(rank(b)));
    String? err;
    if (around.isEmpty) {
      err = wifiCards().isEmpty ? 'This PC has no Wi-Fi card' : (has('nmcli') ? 'None found, or Wi-Fi is off' : 'This list comes from NetworkManager, which this Linux does not use');
    }
    final saved = <String>[];
    for (final l in (r[6] as String).split('\n')) {
      final f = nmFields(l);
      if (f.length > 1 && f[1].contains('wireless')) saved.add(f[0]);
    }
    return NetInfo(adapters, wifi, around, err, saved);
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// How many times to try and how to read `ping` of this Linux.
final pingTime = RegExp(r'time[=<]([\d.]+) ?ms', caseSensitive: false);

/// Route to a host, hop by hop: "3  10.0.0.1  4.2 ms".
Stream<String> traceRoute(String host) async* {
  final l = has('traceroute')
      ? ('traceroute', ['-n', '-w', '1', '-q', '3', '-m', '24', host])
      : (has('tracepath') ? ('tracepath', ['-n', '-m', '24', host]) : (has('mtr') ? ('mtr', ['-n', '-r', '-c', '3', '-m', '24', host]) : null));
  if (l == null) throw Exception('Install "traceroute" for this: ${installWord('traceroute')}');
  final p = await Process.start(l.$1, l.$2, environment: english);
  unawaited(p.stderr.drain<void>());
  final seen = <String>{};
  await for (final x in p.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    final m = RegExp(r'^\s*(\d+)[?.:]*(?:\|--)?\s+(.*)$').firstMatch(x);
    if (m == null || m[2]!.contains('[LOCALHOST]')) continue;
    if (l.$1 == 'tracepath' && !seen.add(m[1]!)) continue; // it asks some hops twice
    yield '${m[1]}   ${m[2]!.replaceAll('no reply', '*').replaceAll(RegExp(r'\s+(pmtu|asymm)\s+\d+'), '')}';
  }
}

/// How to install a small program by hand.
String installWord(String name) => 'look for "$name" in the store of your Linux';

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
        runText('ping', ['-n', '-c', '1', '-W', '1', '$base.$i'], timeout: const Duration(seconds: 4)).then((t) {
          final m = pingTime.firstMatch(t);
          if (m != null) found['$base.$i'] = LanDevice('$base.$i')..ms = double.parse(m.group(1)!);
        }).catchError((_) {}),
    ]);
    progress(((start + batch) / 255).clamp(0, 1));
  }
  // Linux also lists devices that ignore ping. Wait until it has given up on those that are gone.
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

/// The devices this PC has seen on its networks: (IP address, hardware address in capitals).
Future<List<(String, String)>> neighbours() async => [
      for (final m in RegExp(r'^(\d+\.\d+\.\d+\.\d+) .*lladdr ([0-9a-f:]{17})(.*)$', multiLine: true).allMatches(await runText('ip', ['-4', 'neigh'])))
        if (!m[3]!.contains('FAILED') && !m[3]!.contains('INCOMPLETE')) (m[1]!, m[2]!.toUpperCase()),
    ];

/// One line of `ss -tunapH`: protocol, state, own end, far end, process.
typedef Sock = ({String proto, String state, String local, int lport, String far, int fport, int? pid, String name});

List<Sock> parseSs(String t) {
  final out = <Sock>[];
  (String, int) end(String s) {
    final i = s.lastIndexOf(':');
    var a = i < 0 ? s : s.substring(0, i).replaceAll(RegExp(r'%[^\]]*|[\[\]]'), '');
    if (a.startsWith('::ffff:')) a = a.substring(7);
    return (a, i < 0 ? 0 : int.tryParse(s.substring(i + 1)) ?? 0);
  }

  for (final l in t.split('\n')) {
    final f = l.trim().split(RegExp(r'\s+'));
    if (f.length < 6) continue;
    final (la, lp) = end(f[4]);
    final (fa, fp) = end(f[5]);
    final m = RegExp(r'"([^"]*)",pid=(\d+)').firstMatch(l);
    out.add((proto: f[0], state: f[1], local: la, lport: lp, far: fa, fport: fp, pid: int.tryParse(m?[2] ?? ''), name: m?[1] ?? ''));
  }
  return out;
}

Map<int, String> _names() => {for (final p in readProcs()) p.id: procName(p)};

/// Which programs are talking to the internet right now. Linux names the programs of this account only.
Future<List<Map<String, dynamic>>> liveConnections() async {
  final names = _names(), by = <String, Map<String, dynamic>>{};
  for (final s in parseSs(await runText('ss', ['-tunapH']))) {
    if (s.state != 'ESTAB' || s.fport == 0 || s.far.startsWith('127.') || s.far == '::1') continue;
    final app = s.pid == null ? 'Programs of Linux itself or of other accounts' : (names[s.pid] ?? s.name);
    final m = by[app] ??= {'pid': s.pid, 'app': app, 'count': 0, 'remote': <String>[]};
    m['count'] = (m['count'] as int) + 1;
    final r = m['remote'] as List<String>, to = '${s.far}:${s.fport}';
    if (r.length < 6 && !r.contains(to)) r.add(to);
  }
  return by.values.toList()..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
}

/// Ports this PC is listening on (open to the network if the firewall allows).
Future<List<Map<String, dynamic>>> listeningPorts() async {
  final names = _names(), out = <int, Map<String, dynamic>>{};
  for (final s in parseSs(await runText('ss', ['-tunlpH']))) {
    if (s.proto != 'tcp' || s.local.startsWith('127.') || s.local == '::1') continue;
    out.putIfAbsent(s.lport, () => {'port': s.lport, 'addr': s.local, 'app': s.pid == null ? (wellKnown[s.lport] ?? 'a service of Linux') : (names[s.pid] ?? s.name)});
  }
  return out.values.toList()..sort((a, b) => (a['port'] as int).compareTo(b['port'] as int));
}

/// Services Linux does not name without administrator rights, by their usual port.
const wellKnown = {22: 'SSH (remote login)', 25: 'Mail', 53: 'DNS', 80: 'Web server', 111: 'RPC', 139: 'File sharing (Samba)', 443: 'Web server', 445: 'File sharing (Samba)', 631: 'Printing (CUPS)', 2049: 'File sharing (NFS)', 3306: 'MySQL', 3389: 'Remote desktop', 5355: 'Names on the network', 5432: 'PostgreSQL', 5900: 'Screen sharing (VNC)', 6379: 'Redis', 8080: 'Web server'};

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

/// Wi-Fi connects and disconnects from the diary of NetworkManager (last 30 days). Many Linux systems let only
/// administrators read it; the recorder keeps its own list as well (see WifiLog.tick).
Future<List<Map<String, dynamic>>> wifiHistory() async {
  final l = await journal(['-t', 'NetworkManager', '--since', '-30d', '-g', r"Activation: \(wifi\)|state change: activated|'key_mgmt' value"], timeout: const Duration(seconds: 60));
  return wifiEvents([for (final e in l) if (journalTime(e) != null) (journalTime(e)!, journalText(e))]);
}

/// Turns lines of NetworkManager into joins and leaves.
List<Map<String, dynamic>> wifiEvents(List<(DateTime, String)> lines) {
  final out = <Map<String, dynamic>>[], on = <String, String>{};
  var auth = '';
  for (final (t, m) in lines) {
    final key = RegExp(r"'key_mgmt' value '([^']*)'").firstMatch(m)?[1];
    if (key != null) {
      auth = key.contains('SAE') ? (key.contains('PSK') ? 'WPA2/WPA3-Personal' : 'WPA3-Personal') : (key.contains('EAP') ? 'WPA2-Enterprise' : (key.contains('PSK') ? 'WPA2-Personal' : (key.contains('OWE') ? 'OWE' : 'Open')));
      continue;
    }
    final card = RegExp(r'device \(([^)]+)\)').firstMatch(m)?[1] ?? '';
    final join = RegExp(r'Connected to wireless network "(.*)"').firstMatch(m)?[1];
    if (join != null) {
      out.add({'t': t.toIso8601String(), 'on': true, 'ssid': join, 'auth': auth, 'phy': ''});
      on[card] = join;
    } else if (m.contains('state change: activated') && on[card] != null) {
      final why = RegExp(r"reason '([^']*)'").firstMatch(m)?[1] ?? '';
      out.add({'t': t.toIso8601String(), 'on': false, 'ssid': on.remove(card), 'reason': const {'user-requested': 'you left it', 'new-activation': 'another network was chosen', 'supplicant-disconnect': 'the router let go', 'ssid-not-found': 'it was out of reach', 'sleeping': 'the PC went to sleep', 'none': 'left'}[why] ?? why.replaceAll('-', ' ')});
    }
  }
  return out;
}
