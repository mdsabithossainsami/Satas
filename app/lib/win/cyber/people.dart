// Who is on the Wi-Fi, what kind of device each one is, and who talks to which website. Only looks and listens:
// it never pretends to be the router, so other people's traffic is not touched.
import 'dart:async';
import 'dart:io';

import '../../core/store.dart';
import '../net.dart';
import '../ps.dart';
import 'tools.dart';
import 'watch.dart';

enum Kind { router, thisPc, phone, computer, tv, printer, camera, console, speaker, smart, unknown }

const kindName = {
  Kind.router: 'Router', Kind.thisPc: 'This PC', Kind.phone: 'Phone or tablet', Kind.computer: 'Computer', Kind.tv: 'TV', Kind.printer: 'Printer', //
  Kind.camera: 'Camera', Kind.console: 'Game console', Kind.speaker: 'Speaker', Kind.smart: 'Smart home device', Kind.unknown: 'Not sure',
};

/// The best guess from the maker, the name it gives itself, and whether its address is a private one.
Kind guessKind({required String mac, required String vendor, required String name, bool router = false, bool me = false}) {
  if (me) return Kind.thisPc;
  if (router) return Kind.router;
  final s = '$name $vendor'.toLowerCase();
  bool has(String r) => RegExp(r).hasMatch(s);
  if (has(r'camera|hikvision|dahua|ezviz|reolink|imou|wyze|\bcam\b|ipc')) return Kind.camera;
  if (has(r'printer|epson|canon|brother ind|\bhp[a-f0-9]{6}|kyocera|xerox|lexmark')) return Kind.printer;
  if (has(r'\btv\b|bravia|roku|chromecast|fire-?stick|firetv|webos|tizen|vizio|hisense|tcl|skyworth|walton')) return Kind.tv;
  if (has(r'playstation|\bps[45]\b|xbox|nintendo')) return Kind.console;
  if (has(r'echo|alexa|google-?home|nest|sonos|homepod|\bjbl\b|bose')) return Kind.speaker;
  if (has(r'espressif|tuya|shelly|sonoff|tasmota|smart|bulb|plug|broadlink|yeelight')) return Kind.smart;
  if (has(r'iphone|ipad|android|galaxy|redmi|\bpoco\b|pixel|phone|\bvivo\b|oppo|realme|oneplus|tecno|infinix|itel|transsion|motorola|xiaomi|huawei|honor|nokia|hmd global|samsung')) return Kind.phone;
  if (has(r'desktop-|laptop|macbook|\bpc\b|intel corp|dell|lenovo|asus|acer|micro-star|gigabyte|liteon|lite-on|azurewave|hon hai|realtek|vmware|raspberry')) return Kind.computer;
  if (has(r'tp-link|d-link|tenda|netgear|mikrotik|ubiquiti|zyxel|mercusys|router|repeater|extender')) return Kind.router;
  if (isRandomMac(mac)) return Kind.phone; // phones hide their real address; few other things do
  return Kind.unknown;
}

class Person {
  final String mac, ip, label, name, vendor;
  final Kind kind;
  final DateTime? first, last;
  final bool now, known; // here now; you gave it a name or said it is yours
  const Person(this.mac, this.ip, this.label, this.name, this.vendor, this.kind, this.first, this.last, this.now, this.known);

  String get title => label.isNotEmpty ? label : (name.isNotEmpty ? name.split('.').first : (kind == Kind.unknown ? (vendor.isEmpty ? 'Unknown device' : vendor) : '${kindName[kind]}${vendor.isEmpty || kind == Kind.thisPc ? '' : ' ($vendor)'}'));
}

/// Everybody seen on the network this PC is on now. The ones here now first.
List<Person> peopleNow() {
  final g = guardData(), n = (((g['nets'] as Map?) ?? {})[g['current']] as Map?) ?? {};
  final devs = (n['devices'] as Map?) ?? {}, me = '${n['me'] ?? ''}', gw = '${n['gw'] ?? ''}', gwMac = '${n['gwMac'] ?? ''}';
  final out = <Person>[];
  for (final e in devs.entries) {
    final d = e.value as Map, ip = '${d['ip']}', mac = '${e.key}';
    if (ip == me) continue;
    final last = DateTime.tryParse('${d['last']}'), label = '${d['label'] ?? ''}', name = '${d['name'] ?? ''}', vendor = '${d['vendor'] ?? ''}';
    final router = ip == gw || mac == gwMac;
    out.add(Person(mac, ip, label, name, vendor, guessKind(mac: mac, vendor: vendor, name: '$label $name', router: router), DateTime.tryParse('${d['first']}'), last, last != null && DateTime.now().difference(last).inMinutes < 12, router || label.isNotEmpty || d['mine'] == true));
  }
  if (me.isNotEmpty) out.add(Person('', me, '', Platform.localHostname, '', Kind.thisPc, null, DateTime.now(), true, true));
  int rank(Person p) => (p.now ? 0 : 100) + (p.kind == Kind.router ? 0 : (p.kind == Kind.thisPc ? 1 : (p.known ? 3 : 2)));
  return out..sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : _ip(a.ip).compareTo(_ip(b.ip)));
}

int _ip(String ip) => ip.split('.').fold(0, (a, p) => a * 256 + (int.tryParse(p) ?? 0));

/// Knocks on every address of the network once, so quiet devices are found too.
Future<void> lookAround([void Function(double)? step]) async {
  await guardTick(notify: false);
  final g = guardData(), n = (((g['nets'] as Map?) ?? {})[g['current']] as Map?) ?? {};
  final me = '${n['me'] ?? ''}';
  if (!me.contains('.')) return;
  final l = await scanLan(me, step ?? (_) {});
  await guardTick(notify: false, extra: [for (final d in l) if (d.mac != null && d.ip != me) {'ip': d.ip, 'mac': d.mac!.replaceAll(':', '-'), 'name': d.name ?? ''}]);
}

/// Changes one device in the memory of the guard: a name, or "this one is mine".
void setPerson(String mac, {String? label, bool? mine}) {
  final d = guardData(), dev = ((((d['nets'] as Map?) ?? {})[d['current']] as Map?)?['devices'] as Map?)?[mac] as Map?;
  if (dev == null) return;
  if (label != null) label.trim().isEmpty ? dev.remove('label') : dev['label'] = label.trim();
  if (mine != null) dev['mine'] = mine;
  saveGuard(d);
}

// ---------------------------------------------------------------- who talks to whom

/// One line of the live table: this device (and program) talks to this website.
class Talk {
  final String from, app, site, ip;
  int bytes, packets;
  DateTime last;
  Talk(this.from, this.app, this.site, this.ip, this.bytes, this.packets, this.last);
}

/// The owner of a web address in words people know.
String siteOf(String host) {
  final h = host.toLowerCase().replaceAll(RegExp(r'\.$'), '');
  const known = {
    r'(^|\.)(googlevideo|ytimg|youtube|youtu)\.': 'YouTube', r'(^|\.)(fbcdn|facebook|fbsbx)\.': 'Facebook', r'(^|\.)(cdninstagram|instagram)\.': 'Instagram', r'(^|\.)whatsapp\.': 'WhatsApp', //
    r'(^|\.)(telegram|t)\.(org|me)$': 'Telegram', r'(^|\.)(tiktok|tiktokcdn|byteoversea|ibytedtos)': 'TikTok', r'(^|\.)(gstatic|googleapis|google|gvt1|googleusercontent|1e100)\.': 'Google', //
    r'(^|\.)(microsoft|windowsupdate|windows|msftconnecttest|office|live|msedge|azureedge|trafficmanager|azure)\.': 'Microsoft', r'(^|\.)(netflix|nflxvideo)\.': 'Netflix', //
    r'(^|\.)(github|githubusercontent)\.': 'GitHub', r'(^|\.)(spotify|scdn)\.': 'Spotify', r'(^|\.)(apple|icloud|mzstatic)\.': 'Apple', r'(^|\.)(anthropic|claude)\.': 'Claude', r'(^|\.)(amazonaws|cloudfront)\.': 'Amazon cloud', //
    r'(^|\.)cloudflare': 'Cloudflare', r'(^|\.)akamai': 'Akamai (serves many sites)', r'(^|\.)fastly': 'Fastly (serves many sites)', r'(^|\.)(discord|discordapp)\.': 'Discord', r'(^|\.)(steam|steampowered|steamcontent)': 'Steam',
  };
  for (final e in known.entries) {
    if (RegExp(e.key).hasMatch(h)) return e.value;
  }
  final p = h.split('.');
  if (p.length <= 2) return h;
  final two = p.length > 2 && p.last.length == 2 && p[p.length - 2].length <= 3; // co.uk, com.bd
  return p.sublist(p.length - (two ? 3 : 2)).join('.');
}

/// Whose address it is, for the big ones, when nobody said a name.
const _owners = {
  'Telegram': ['91.108.', '149.154.16', '149.154.17', '2001:67c:4e8', '2001:b28:f23'], 'Google': ['142.250.', '142.251.', '172.217.', '172.253.', '173.194.', '216.58.', '216.239.', '74.125.', '64.233.', '2a00:1450', '2404:6800', '2607:f8b0'], //
  'Google Cloud (used by many apps)': ['34.', '35.19', '35.2', '2600:1901'], 'Microsoft': ['13.107.', '20.', '40.', '52.96.', '52.98.', '52.123.', '4.2', '51.10', '51.13', '2603:10', '2620:1ec', '150.171.'], //
  'Cloudflare (serves many sites)': ['104.16.', '104.17.', '104.18.', '104.19.', '104.2', '172.64.', '172.65.', '172.66.', '172.67.', '162.159.', '1.1.1.1', '1.0.0.1', '2606:4700'], //
  'Facebook, Instagram or WhatsApp': ['157.240.', '31.13.', '163.70.', '57.144.', '129.134.', '2a03:2880'], 'Claude': ['160.79.104.', '2607:6bc0'], 'GitHub': ['140.82.11', '140.82.12', '185.199.10', '185.199.11'], //
  'Akamai (serves many sites)': ['23.', '2.16.', '2.17.', '2.18.', '2.19.', '2.20.', '2.21.', '2.22.', '96.16.', '96.17.', '104.7', '184.2', '184.5'], 'Fastly (serves many sites)': ['151.101.', '199.232.', '2a04:4e42'], 'Apple': ['17.', '2620:149'],
  'Amazon cloud (used by many apps)': ['3.', '18.', '52.', '54.', '44.', '99.8', '108.1'],
};
String ownerOf(String ip) {
  var best = '', n = 0;
  for (final e in _owners.entries) {
    for (final p in e.value) {
      if (p.length > n && ip.startsWith(p)) (best, n) = (e.key, p.length); // the closest match wins
    }
  }
  return best;
}

class TalkWatch {
  LiveCapture? _cap;
  Timer? _t;
  final _apps = <String, String>{}, _names = <String, String>{}; // remote address -> program / website
  final _plain = <String, Talk>{};
  bool get on => _t != null;
  bool get deep => _cap?.running == true; // with Wireshark's recorder: amounts, and devices on this PC's hotspot
  String? error;

  static const _ps = r'''
$n = @{}; foreach ($p in Get-Process) { $n[[int]$p.Id] = $p.ProcessName }
$out = [pscustomobject]@{
  c = @(Get-NetTCPConnection -State Established | Where-Object { $_.RemoteAddress -notmatch '^(127\.|::1|0\.0\.0\.0|fe80)' } | ForEach-Object { [pscustomobject]@{ r = $_.RemoteAddress; a = $n[[int]$_.OwningProcess] } })
  d = @(Get-DnsClientCache | Where-Object { $_.Data -match '^[\d.]+$|:' } | ForEach-Object { [pscustomobject]@{ n = $_.Entry; i = $_.Data } })
}
''';

  Future<void> start(void Function() draw) async {
    stop();
    error = null;
    Future<void> look() async {
      try {
        final j = await psJson(_ps, timeout: const Duration(seconds: 25));
        if (j is! Map) return;
        for (final d in listOf(j['d'])) {
          _names['${d['i']}'] = '${d['n']}';
        }
        for (final c in listOf(j['c'])) {
          final ip = '${c['r']}', app = '${c['a'] ?? 'Windows'}';
          _apps[ip] = app;
          (_plain['$app|$ip'] ??= Talk('', app, '', ip, 0, 0, DateTime.now())).last = DateTime.now();
        }
        draw();
      } catch (_) {}
    }

    _t = Timer.periodic(const Duration(seconds: 6), (_) => look());
    look();
    if (tsharkExe() == null || !npcapOk()) return;
    try {
      final all = await captureInterfaces();
      // the Wi-Fi (or cable) in use, and this PC's hotspot when somebody is on it
      final names = <String>{};
      for (final n in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        if (!RegExp(r'vethernet|virtualbox|vmware|loopback|bluetooth', caseSensitive: false).hasMatch(n.name)) names.add(n.name);
      }
      final use = all.where((i) => names.contains(i.name)).map((i) => i.id).toList();
      if (use.isEmpty || _t == null) return;
      final c = _cap = LiveCapture();
      await c.start(use.join(','), onChange: draw);
      if (_t == null) await c.stop();
    } catch (e) {
      error = '$e';
    }
  }

  void stop() {
    _t?.cancel();
    _t = null;
    _cap?.stop();
  }

  void clear() {
    _plain.clear();
    _cap?.stats.flows.clear();
  }

  // No name was heard (the connection is older than this page): ask the phone book who owns the number.
  final _asked = <String>{};
  void _askOwner(String ip) {
    if (_asked.length > 150 || isHome(ip) || !_asked.add(ip)) return;
    InternetAddress(ip).reverse().timeout(const Duration(seconds: 6)).then((a) {
      if (a.host != ip && a.host.contains('.')) _names.putIfAbsent(ip, () => a.host);
    }).catchError((_) {});
  }

  String _name(String ip) {
    final n = _cap?.stats.ipName[ip] ?? _names[ip];
    if (n == null) _askOwner(ip);
    return n ?? '';
  }

  /// The table, the busiest first. [people] gives the addresses at home their names.
  List<Talk> talks(List<Person> people) {
    final home = {for (final p in people) p.ip: p.title}, me = people.where((p) => p.kind == Kind.thisPc).firstOrNull?.ip ?? '';
    final out = <String, Talk>{};
    void add(String from, String app, String ip, int b, int n, DateTime at) {
      final host = _name(ip), site = host.isEmpty ? ownerOf(ip) : siteOf(host);
      final t = out['$from|$app|${site.isEmpty ? ip : site}'] ??= Talk(from, app, site, ip, 0, 0, at);
      t.bytes += b;
      t.packets += n;
      if (at.isAfter(t.last)) t.last = at;
    }

    final flows = _cap?.stats.flows ?? const {};
    for (final e in flows.entries) {
      final p = e.key.split('|');
      final a = isHome(p[0]) || p[0] == me, b = isHome(p[1]) || p[1] == me;
      if (a == b) continue; // inside the house, or not ours
      final h = a ? p[0] : p[1], far = a ? p[1] : p[0];
      if (RegExp(r'^(2[2-5]\d\.|0\.|ff)').hasMatch(far)) continue; // a call to everybody nearby, not a website
      add(h == me || h.contains(':') ? 'This PC' : (home[h] ?? h), h == me || h.contains(':') ? (_apps[far] ?? '') : '', far, e.value[1], e.value[0], DateTime.fromMillisecondsSinceEpoch(e.value[2]));
    }
    for (final t in _plain.values) {
      if (!flows.keys.any((k) => k.contains(t.ip))) add('This PC', t.app, t.ip, 0, 0, t.last);
    }
    return out.values.toList()..sort((a, b) => a.bytes != b.bytes ? b.bytes.compareTo(a.bytes) : b.last.compareTo(a.last));
  }
}

bool isHome(String ip) =>
    ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip) || ip.startsWith('fe80') || ip.startsWith('fd') || _mine6.contains(ip);
final _mine6 = <String>{}; // this PC's own public IPv6 addresses
Future<void> readOwnAddresses() async {
  for (final n in await NetworkInterface.list(type: InternetAddressType.IPv6, includeLinkLocal: true)) {
    _mine6.addAll(n.addresses.map((a) => a.address.split('%').first));
  }
}

// ---------------------------------------------------------------- alerts in plain words

class Alert {
  final String id, text, net, title, means, todo;
  final DateTime at;
  final int level; // 0 good to know, 1 look at it, 2 serious
  final bool read;
  const Alert(this.id, this.text, this.net, this.title, this.means, this.todo, this.at, this.level, this.read);
}

Set<String> _readIds() => {...((Store.jsonOf('alerts_read') as List?) ?? const []).cast<String>()};
void markRead(Iterable<String> ids) => Store.setJson('alerts_read', ({..._readIds(), ...ids}.toList().reversed.take(400).toList().reversed.toList()));

(String, String, String, int) explainAlert(String t) {
  if (t.startsWith('New device')) {
    final ip = RegExp(r'(\d+\.\d+\.\d+\.\d+)').firstMatch(t)?[1] ?? '';
    return ('A new device joined your Wi-Fi', 'Something that was not here before got the address $ip. Often it is a guest, a new phone, or a phone that changed its hidden address.',
        'Ask at home whose it is. If it is yours, press "It is mine". If nobody knows it, change the Wi-Fi password.', 0);
  }
  if (t.startsWith('Router address')) {
    final m = RegExp(r'([0-9a-fA-F]{2}([-:][0-9a-fA-F]{2}){5})').allMatches(t).map((m) => m[1]!).toList();
    if (m.length > 1 && m.every(isRandomMac)) {
      return ('A phone hotspot was turned on again', 'This Wi-Fi comes from a phone. Phones take a new hidden address each time their hotspot starts, so the "router" looks different.', 'Nothing. Satas does not warn about this any more.', 0);
    }
    return ('The router looks different', 'The router now shows another hardware address. This happens after a new router or a restart of some models. It is also what it looks like when someone puts their device between you and the internet.',
        'Did you change or restart the router? Then it is fine. If not: leave this Wi-Fi, restart the router, and do no banking until this stops.', 2);
  }
  if (t.contains('hardware address')) {
    return ('A device pretends to be the router', 'Two addresses use the router\'s identity. That is how someone on the same Wi-Fi reads along ("ARP spoofing"). Some repeaters do it too, harmlessly.',
        'If you have a repeater or a second router, it is most likely that. If not: disconnect, restart the router and change the Wi-Fi password.', 2);
  }
  if (t.contains('is also on the air')) {
    return ('A Wi-Fi with the same name but other security', 'There may be a fake copy of your Wi-Fi nearby to catch your password ("evil twin"). Routers with two networks can look like this as well.',
        'Do not type the Wi-Fi password again if Windows suddenly asks. Turn off "connect automatically" for the one you do not know.', 1);
  }
  if (t.startsWith('Bait file touched')) {
    return ('Something touched a bait file', 'Satas put out fake "password" files that nobody should open. One was changed, renamed or deleted. Ransomware does this when it goes through your files.',
        'If it was not you: disconnect from the internet now, then run a full scan in Windows Security.', 2);
  }
  return ('Something changed', t, 'Look at the details below.', 1);
}

List<Alert> alertsNow() {
  final read = _readIds();
  return [
    for (final a in ((guardData()['alerts'] as List?) ?? const []).whereType<Map>())
      () {
        final t = '${a['text']}', id = '${a['t']}|${t.hashCode}', x = explainAlert(t);
        return Alert(id, t, '${a['net'] ?? ''}', x.$1, x.$2, x.$3, DateTime.tryParse('${a['t']}') ?? DateTime(2000), x.$4, read.contains(id));
      }()
  ];
}
