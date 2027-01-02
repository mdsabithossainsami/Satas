import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../core/paths.dart';
import 'datause.dart' show nmFields;
import 'elevate.dart';
import 'net.dart';
import 'ps.dart';

class DnsServer {
  final String name, kind, doh, best, who;
  final List<String> ips;
  final bool plain; // answers normal (port 53) DNS too
  bool get secret => doh.isNotEmpty; // offers encrypted DNS
  const DnsServer(this.name, this.kind, this.ips, this.doh, this.best, this.who, {this.plain = true});
}

/// Public DNS servers. Where Linux can, they are used encrypted (DNS-over-TLS).
const dnsServers = [
  DnsServer('AdGuard', 'ads', ['94.140.14.14', '94.140.15.15'], 'https://dns.adguard-dns.com/dns-query', 'Blocks ads and trackers in every app and game', 'AdGuard, Cyprus'),
  DnsServer('Mullvad ad block', 'ads', ['194.242.2.3'], 'https://adblock.dns.mullvad.net/dns-query', 'Blocks ads and trackers, keeps no logs. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('Control D ads + malware', 'ads', ['76.76.2.2', '76.76.10.2'], 'https://freedns.controld.com/p2', 'Blocks ads, trackers and harmful sites', 'Control D, Canada'),
  DnsServer('Control D ads + social', 'ads', ['76.76.2.3', '76.76.10.3'], 'https://freedns.controld.com/p3', 'Blocks ads, harmful sites and social networks. Good for studying', 'Control D, Canada'),
  DnsServer('Alternate DNS', 'ads', ['44.222.89.164'], '', 'Blocks many ads. One far server in the USA, not encrypted', 'Alternate DNS, USA'),
  DnsServer('DNS4EU no ads', 'ads', ['86.54.11.13', '86.54.11.213'], 'https://noads.joindns4.eu/dns-query', 'Blocks ads and harmful sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9', 'safe', ['9.9.9.9', '149.112.112.112'], 'https://dns.quad9.net/dns-query', 'Blocks virus and phishing sites. Good for banking and everyday use', 'Quad9, Switzerland (non-profit)'),
  DnsServer('Cloudflare security', 'safe', ['1.1.1.2', '1.0.0.2'], 'https://security.cloudflare-dns.com/dns-query', 'Fast, and blocks harmful sites', 'Cloudflare, USA'),
  DnsServer('Mullvad base', 'safe', ['194.242.2.4'], 'https://base.dns.mullvad.net/dns-query', 'Blocks ads, trackers and malware with strong privacy. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('CleanBrowsing security', 'safe', ['185.228.168.9', '185.228.169.9'], 'https://doh.cleanbrowsing.org/doh/security-filter/', 'Blocks malware and phishing only', 'CleanBrowsing, USA'),
  DnsServer('Control D malware', 'safe', ['76.76.2.1', '76.76.10.1'], 'https://freedns.controld.com/p1', 'Blocks harmful sites only', 'Control D, Canada'),
  DnsServer('DNS4EU protective', 'safe', ['86.54.11.1', '86.54.11.201'], 'https://protective.joindns4.eu/dns-query', 'Blocks scam and virus sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9 fast routes', 'safe', ['9.9.9.11', '149.112.112.11'], 'https://dns11.quad9.net/dns-query', 'Quad9 that finds nearer video servers, but shares part of your address', 'Quad9, Switzerland (non-profit)'),
  DnsServer('CIRA protected', 'safe', ['149.112.121.20', '149.112.122.20'], 'https://protected.canadianshield.cira.ca/dns-query', 'Blocks virus and phishing sites', 'CIRA, Canada (non-profit)'),
  DnsServer('Yandex safe', 'safe', ['77.88.8.88', '77.88.8.2'], 'https://safe.dot.dns.yandex.net/dns-query', 'Blocks harmful sites, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('Comodo Secure DNS', 'safe', ['8.26.56.26', '8.20.247.20'], '', 'Blocks harmful sites. Not encrypted', 'Comodo, USA'),
  DnsServer('Cloudflare', 'fast', ['1.1.1.1', '1.0.0.1'], 'https://cloudflare-dns.com/dns-query', 'Usually the fastest. Good for gaming and streaming, blocks nothing', 'Cloudflare, USA'),
  DnsServer('Google', 'fast', ['8.8.8.8', '8.8.4.4'], 'https://dns.google/dns-query', 'Very reliable on slow networks, but Google runs it', 'Google, USA'),
  DnsServer('Mullvad', 'fast', ['194.242.2.2'], 'https://dns.mullvad.net/dns-query', 'No filter, no logs. Best for privacy without blocking. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('AdGuard unfiltered', 'fast', ['94.140.14.140', '94.140.14.141'], 'https://unfiltered.adguard-dns.com/dns-query', 'AdGuard without blocking, when a site or app breaks', 'AdGuard, Cyprus'),
  DnsServer('DNS.SB', 'fast', ['185.222.222.222', '45.11.45.11'], 'https://doh.dns.sb/dns-query', 'No logs, servers in Asia too', 'DNS.SB, Germany'),
  DnsServer('OpenDNS', 'fast', ['208.67.222.222', '208.67.220.220'], 'https://doh.opendns.com/dns-query', 'Old and stable, run by Cisco', 'Cisco, USA'),
  DnsServer('NextDNS', 'fast', ['45.90.28.0', '45.90.30.0'], 'https://dns.nextdns.io', 'No filter here. Make a free account to build your own filter', 'NextDNS, USA'),
  DnsServer('Control D', 'fast', ['76.76.2.0', '76.76.10.0'], 'https://freedns.controld.com/p0', 'No filter, many servers', 'Control D, Canada'),
  DnsServer('Gcore', 'fast', ['95.85.95.85', '2.56.220.2'], 'https://gcoredns.com/dns-query', 'No filter, many servers around the world', 'Gcore, Luxembourg'),
  DnsServer('AliDNS', 'fast', ['223.5.5.5', '223.6.6.6'], 'https://dns.alidns.com/dns-query', 'Fast in Asia, but run by a Chinese company', 'Alibaba, China'),
  DnsServer('Yandex', 'fast', ['77.88.8.8', '77.88.8.1'], 'https://common.dot.dns.yandex.net/dns-query', 'No filter, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('Verisign Public DNS', 'fast', ['64.6.64.6', '64.6.65.6'], '', 'Stable, blocks nothing. Not encrypted', 'UltraDNS, USA (Verisign before)'),
  DnsServer('Quad9 unfiltered', 'fast', ['9.9.9.10', '149.112.112.10'], 'https://dns10.quad9.net/dns-query', 'Quad9 without blocking', 'Quad9, Switzerland (non-profit)'),
  DnsServer('DNS4EU unfiltered', 'fast', ['86.54.11.100', '86.54.11.200'], 'https://unfiltered.joindns4.eu/dns-query', 'No filter, EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Wikimedia', 'fast', ['185.71.138.138'], 'https://wikimedia-dns.org/dns-query', 'Made to open Wikipedia where it is blocked. Encrypted only', 'Wikimedia Foundation (non-profit)', plain: false),
  DnsServer('Digitale Gesellschaft', 'fast', ['185.95.218.42', '185.95.218.43'], 'https://dns.digitale-gesellschaft.ch/dns-query', 'Strong privacy, no logs, but far away', 'Digitale Gesellschaft, Switzerland (non-profit)'),
  DnsServer('UncensoredDNS', 'fast', ['91.239.100.100', '89.233.43.71'], 'https://anycast.uncensoreddns.org/dns-query', 'No blocking and no logs', 'UncensoredDNS, Denmark'),
  DnsServer('Tiarap', 'fast', ['174.138.29.175'], 'https://doh.tiar.app/dns-query', 'Small server in Singapore', 'Tiarap, Singapore'),
  DnsServer('Control D family', 'family', ['76.76.2.4', '76.76.10.4'], 'https://freedns.controld.com/family', 'Blocks ads, harmful and adult sites', 'Control D, Canada'),
  DnsServer('CleanBrowsing adult', 'family', ['185.228.168.10', '185.228.169.11'], 'https://doh.cleanbrowsing.org/doh/adult-filter/', 'Blocks adult sites, leaves the rest alone', 'CleanBrowsing, USA'),
  DnsServer('DNS4EU child', 'family', ['86.54.11.12', '86.54.11.212'], 'https://child.joindns4.eu/dns-query', 'Child protection filter under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('CIRA family', 'family', ['149.112.121.30', '149.112.122.30'], 'https://family.canadianshield.cira.ca/dns-query', 'Blocks harmful and adult sites', 'CIRA, Canada (non-profit)'),
  DnsServer('AdGuard family', 'family', ['94.140.14.15', '94.140.15.16'], 'https://family.adguard-dns.com/dns-query', 'Blocks ads and adult sites, safe search on', 'AdGuard, Cyprus'),
  DnsServer('Cloudflare family', 'family', ['1.1.1.3', '1.0.0.3'], 'https://family.cloudflare-dns.com/dns-query', 'Fast, blocks malware and adult sites', 'Cloudflare, USA'),
  DnsServer('CleanBrowsing family', 'family', ['185.228.168.168', '185.228.169.168'], 'https://doh.cleanbrowsing.org/doh/family-filter/', 'The strictest, good for a child\'s PC', 'CleanBrowsing, USA'),
  DnsServer('Yandex family', 'family', ['77.88.8.7', '77.88.8.3'], 'https://family.dot.dns.yandex.net/dns-query', 'Blocks harmful and adult sites, but run by a Russian company', 'Yandex, Russia'),
  DnsServer('OpenDNS FamilyShield', 'family', ['208.67.222.123', '208.67.220.123'], 'https://doh.familyshield.opendns.com/dns-query', 'Blocks adult sites, nothing to set up', 'Cisco, USA'),
];

const dnsKinds = {'all': 'All', 'ads': 'Block ads', 'safe': 'Safety', 'fast': 'Fast', 'family': 'Family'};

DnsServer? dnsByIp(String ip) {
  for (final s in dnsServers) {
    if (s.ips.contains(ip)) return s;
  }
  return null;
}

/// Time for one normal DNS question (UDP 53) in ms, or null when there is no answer.
Future<int?> dnsUdpMs(String ip, {Duration timeout = const Duration(seconds: 2)}) async {
  RawDatagramSocket? s;
  try {
    s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final id = Random().nextInt(65535);
    final q = <int>[id >> 8, id & 255, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for (final part in 'google.com'.split('.')) {
      q
        ..add(part.length)
        ..addAll(part.codeUnits);
    }
    q.addAll([0, 0, 1, 0, 1]);
    final done = Completer<int?>();
    final sw = Stopwatch()..start();
    final sub = s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s!.receive();
      if (d != null && d.data.length > 2 && d.data[0] == id >> 8 && d.data[1] == (id & 255) && !done.isCompleted) done.complete(sw.elapsedMilliseconds);
    });
    s.send(q, InternetAddress(ip), 53);
    final r = await done.future.timeout(timeout, onTimeout: () => null);
    await sub.cancel();
    return r;
  } catch (_) {
    return null;
  } finally {
    s?.close();
  }
}

/// Time to open the encrypted (HTTPS, port 443) connection in ms, or null.
Future<int?> dnsTcpMs(String ip) async {
  final sw = Stopwatch()..start();
  try {
    final so = await Socket.connect(ip, 443, timeout: const Duration(seconds: 3));
    final ms = sw.elapsedMilliseconds;
    so.destroy();
    return ms;
  } catch (_) {
    return null;
  }
}

/// Best of three tries. Returns (ms, how) where how is 'dns' or 'https'.
Future<(int?, String)> dnsPing(DnsServer s) async {
  final ip = s.ips.first;
  if (s.plain) {
    // the first answer also warms up the route, so it is not counted when later ones arrive
    final first = await dnsUdpMs(ip);
    int? best;
    if (first != null) {
      for (var i = 0; i < 3; i++) {
        final t = await dnsUdpMs(ip);
        if (t != null && (best == null || t < best)) best = t;
      }
    }
    best ??= first;
    if (best != null) return (best, 'dns');
  }
  int? best;
  for (var i = 0; i < 2; i++) {
    final t = await dnsTcpMs(ip);
    if (t != null && (best == null || t < best)) best = t;
  }
  return (best, 'https');
}

/// The name under which a server answers encrypted DNS-over-TLS, the kind Linux speaks itself.
const _tls = {
  'AdGuard': 'dns.adguard-dns.com', 'Mullvad ad block': 'adblock.dns.mullvad.net', 'Control D ads + malware': 'p2.freedns.controld.com', 'Control D ads + social': 'p3.freedns.controld.com', 'DNS4EU no ads': 'noads.joindns4.eu', //
  'Quad9': 'dns.quad9.net', 'Cloudflare security': 'security.cloudflare-dns.com', 'Cloudflare': 'one.one.one.one', 'Google': 'dns.google', 'Mullvad': 'dns.mullvad.net', 'AdGuard unfiltered': 'unfiltered.adguard-dns.com', //
  'DNS.SB': 'dot.sb', 'OpenDNS': 'dns.opendns.com', 'NextDNS': 'dns.nextdns.io', 'Control D': 'p0.freedns.controld.com', 'Quad9 unfiltered': 'dns10.quad9.net', 'DNS4EU unfiltered': 'unfiltered.joindns4.eu', //
  'Wikimedia': 'wikimedia-dns.org', 'Digitale Gesellschaft': 'dns.digitale-gesellschaft.ch', 'UncensoredDNS': 'anycast.uncensoreddns.org', 'Control D family': 'family.freedns.controld.com', //
  'CleanBrowsing adult': 'adult-filter-dns.cleanbrowsing.org', 'DNS4EU child': 'child.joindns4.eu', 'CIRA family': 'family.canadianshield.cira.ca', 'AdGuard family': 'family.adguard-dns.com', //
  'Cloudflare family': 'family.cloudflare-dns.com', 'CleanBrowsing family': 'family-filter-dns.cleanbrowsing.org', 'OpenDNS FamilyShield': 'familyshield.opendns.com', //
  'Mullvad base': 'base.dns.mullvad.net', 'CleanBrowsing security': 'security-filter-dns.cleanbrowsing.org', 'Control D malware': 'p1.freedns.controld.com', 'DNS4EU protective': 'protective.joindns4.eu', //
  'Quad9 fast routes': 'dns11.quad9.net', 'CIRA protected': 'protected.canadianshield.cira.ca', 'Tiarap': 'dot.tiar.app', 'Gcore': 'gcoredns.com', 'AliDNS': 'dns.alidns.com', //
  'Yandex': 'common.dot.dns.yandex.net', 'Yandex safe': 'safe.dot.dns.yandex.net', 'Yandex family': 'family.dot.dns.yandex.net',
};

String? dnsTlsName(DnsServer s) => s.secret ? _tls[s.name] : null;

const _ownFile = '/etc/systemd/resolved.conf.d/90-satas-dns.conf';

/// systemd-resolved answers the names on this PC, so DNS can be encrypted for every app.
bool get resolvedHere => Directory('/run/systemd/resolve').existsSync() && readText('/etc/resolv.conf').contains(RegExp(r'127\.0\.0\.5[34]|systemd-resolved'));

/// The real connections in use: (card, connection id).
Future<List<(String, String)>> _links() async => [
      for (final l in (await runText('nmcli', ['-t', '-f', 'DEVICE,TYPE,UUID', 'connection', 'show', '--active'])).split('\n'))
        if (nmFields(l) case final f when f.length > 2 && (f[1].contains('wireless') || f[1].contains('ethernet'))) (f[0], f[2]),
    ];

/// What this PC uses now: per network card the DNS servers and which of them are encrypted.
Future<Map<String, dynamic>> dnsNow() async {
  final own = readText(_ownFile), links = await _links();
  final set = [for (final m in RegExp(r'(?:^|\s)(\d+(?:\.\d+){3})').allMatches(RegExp(r'^DNS=(.*)$', multiLine: true).firstMatch(own)?[1] ?? '')) m[1]!];
  final cards = links.isNotEmpty ? [for (final l in links) l.$1] : [for (final a in (await NetInfo.load()).adapters) if (a['status'] == 'Up' && a['hw'] == true) '${a['name']}'];
  final out = <Map<String, dynamic>>[];
  final secret = resolvedHere ? await runText('resolvectl', ['dnsovertls']) : '';
  for (final c in cards) {
    if (set.isNotEmpty) {
      out.add({'name': c, 'servers': set, 'manual': true, 'enc': own.contains('DNSOverTLS=no') ? const [] : set});
      continue;
    }
    var l = [for (final x in (await runText('nmcli', ['-g', 'IP4.DNS', 'device', 'show', c])).split(RegExp(r'[|\n]'))) if (x.trim().isNotEmpty) x.trim()];
    if (l.isEmpty) l = [for (final m in RegExp(r'^nameserver\s+(\S+)', multiLine: true).allMatches(readText('/etc/resolv.conf'))) if (!m[1]!.startsWith('127.')) m[1]!];
    final id = links.where((x) => x.$1 == c).firstOrNull?.$2;
    final manual = id != null && (await runText('nmcli', ['-g', 'ipv4.ignore-auto-dns', 'connection', 'show', id])).trim() == 'yes';
    final tls = RegExp('\\(${RegExp.escape(c)}\\): (yes|opportunistic)').hasMatch(secret);
    out.add({'name': c, 'servers': l, 'manual': manual, 'enc': tls ? l : const []});
  }
  return {'adapters': out};
}

/// Sets (or resets) DNS for the whole PC. The desktop asks for the password.
/// Returns null when done, or the reason it failed.
Future<String?> dnsApply(DnsServer? s, {bool strict = false}) async {
  if (s != null && strict && !s.secret) return '${s.name} has no encryption. Turn off "Encrypted only" to use it.';
  final links = await _links();
  // the way back: this PC as it was before Satas touched it
  final reset = [
    'rm -f $_ownFile',
    for (final l in links) 'nmcli connection modify ${l.$2} ipv4.dns "" ipv4.ignore-auto-dns no ipv6.ignore-auto-dns no 2>/dev/null && nmcli device reapply ${quoted(l.$1)} >/dev/null 2>&1',
  ];
  if (s == null) {
    if (!File(_ownFile).existsSync() && links.isEmpty) return null;
    final (ok, text) = await runAdmin('${reset.join('\n')}\n[ -d /run/systemd/resolve ] && systemctl restart systemd-resolved\ntrue');
    return ok ? null : text;
  }
  if (resolvedHere) {
    final name = dnsTlsName(s);
    final conf = '# Written by Satas (Security > DNS). Delete this file to go back.\n[Resolve]\nDNS=${s.ips.map((i) => name == null ? i : '$i#$name').join(' ')}\nFallbackDNS=\nDomains=~.\nDNSOverTLS=${name == null ? 'no' : strict || !s.plain ? 'yes' : 'opportunistic'}\n';
    // when names do not work with it (a network that blocks port 853), everything goes back at once
    final (ok, text) = await runAdmin('''
mkdir -p /etc/systemd/resolved.conf.d
echo ${asBase64(conf)} | base64 -d > $_ownFile
chmod 644 $_ownFile
systemctl restart systemd-resolved || exit 1
sleep 1
resolvectl flush-caches 2>/dev/null
for i in 1 2 3; do resolvectl query --cache=no example.com >/dev/null 2>&1 && exit 0; sleep 1; done
rm -f $_ownFile
systemctl restart systemd-resolved
echo "This network does not let this DNS server through, so your old DNS is back."
exit 1''');
    return ok ? null : text;
  }
  if (!s.plain) return 'This server only speaks encrypted DNS. That needs "systemd-resolved", which this Linux does not use.';
  if (links.isEmpty) return 'Satas can set DNS through NetworkManager or systemd-resolved. This Linux uses neither.';
  final (ok, text) = await runAdmin([
    'set -e',
    for (final l in links) ...['nmcli connection modify ${l.$2} ipv4.dns "${s.ips.join(' ')}" ipv4.ignore-auto-dns yes ipv6.ignore-auto-dns yes', 'nmcli device reapply ${quoted(l.$1)} >/dev/null'],
  ].join('\n'));
  return ok ? null : text;
}
