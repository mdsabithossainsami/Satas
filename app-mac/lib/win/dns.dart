import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'dns_profile.dart';
import 'elevate.dart';
import 'net.dart' show dnsFrom;
import 'ps.dart';

class DnsServer {
  final String name, kind, doh, best, who;
  final List<String> ips;
  final bool plain; // answers normal (port 53) DNS too
  const DnsServer(this.name, this.kind, this.ips, this.doh, this.best, this.who, {this.plain = true});
}

/// Public DNS servers. They can also be used encrypted, with a small profile that macOS asks about.
const dnsServers = [
  DnsServer('AdGuard', 'ads', ['94.140.14.14', '94.140.15.15'], 'https://dns.adguard-dns.com/dns-query', 'Blocks ads and trackers in every app and game', 'AdGuard, Cyprus'),
  DnsServer('Mullvad ad block', 'ads', ['194.242.2.3'], 'https://adblock.dns.mullvad.net/dns-query', 'Blocks ads and trackers, keeps no logs. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('Control D ads + malware', 'ads', ['76.76.2.2', '76.76.10.2'], 'https://freedns.controld.com/p2', 'Blocks ads, trackers and harmful sites', 'Control D, Canada'),
  DnsServer('Control D ads + social', 'ads', ['76.76.2.3', '76.76.10.3'], 'https://freedns.controld.com/p3', 'Blocks ads, harmful sites and social networks. Good for studying', 'Control D, Canada'),
  DnsServer('DNS4EU no ads', 'ads', ['86.54.11.13', '86.54.11.213'], 'https://noads.joindns4.eu/dns-query', 'Blocks ads and harmful sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9', 'safe', ['9.9.9.9', '149.112.112.112'], 'https://dns.quad9.net/dns-query', 'Blocks virus and phishing sites. Good for banking and everyday use', 'Quad9, Switzerland (non-profit)'),
  DnsServer('Cloudflare security', 'safe', ['1.1.1.2', '1.0.0.2'], 'https://security.cloudflare-dns.com/dns-query', 'Fast, and blocks harmful sites', 'Cloudflare, USA'),
  DnsServer('Mullvad base', 'safe', ['194.242.2.4'], 'https://base.dns.mullvad.net/dns-query', 'Blocks ads, trackers and malware with strong privacy. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('CleanBrowsing security', 'safe', ['185.228.168.9', '185.228.169.9'], 'https://doh.cleanbrowsing.org/doh/security-filter/', 'Blocks malware and phishing only', 'CleanBrowsing, USA'),
  DnsServer('Control D malware', 'safe', ['76.76.2.1', '76.76.10.1'], 'https://freedns.controld.com/p1', 'Blocks harmful sites only', 'Control D, Canada'),
  DnsServer('DNS4EU protective', 'safe', ['86.54.11.1', '86.54.11.201'], 'https://protective.joindns4.eu/dns-query', 'Blocks scam and virus sites under EU privacy rules', 'DNS4EU, Europe'),
  DnsServer('Quad9 fast routes', 'safe', ['9.9.9.11', '149.112.112.11'], 'https://dns11.quad9.net/dns-query', 'Quad9 that finds nearer video servers, but shares part of your address', 'Quad9, Switzerland (non-profit)'),
  DnsServer('CIRA protected', 'safe', ['149.112.121.20', '149.112.122.20'], 'https://protected.canadianshield.cira.ca/dns-query', 'Blocks virus and phishing sites', 'CIRA, Canada (non-profit)'),
  DnsServer('Cloudflare', 'fast', ['1.1.1.1', '1.0.0.1'], 'https://cloudflare-dns.com/dns-query', 'Usually the fastest. Good for gaming and streaming, blocks nothing', 'Cloudflare, USA'),
  DnsServer('Google', 'fast', ['8.8.8.8', '8.8.4.4'], 'https://dns.google/dns-query', 'Very reliable on slow networks, but Google runs it', 'Google, USA'),
  DnsServer('Mullvad', 'fast', ['194.242.2.2'], 'https://dns.mullvad.net/dns-query', 'No filter, no logs. Best for privacy without blocking. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('AdGuard unfiltered', 'fast', ['94.140.14.140', '94.140.14.141'], 'https://unfiltered.adguard-dns.com/dns-query', 'AdGuard without blocking, when a site or app breaks', 'AdGuard, Cyprus'),
  DnsServer('DNS.SB', 'fast', ['185.222.222.222', '45.11.45.11'], 'https://doh.dns.sb/dns-query', 'No logs, servers in Asia too', 'DNS.SB, Germany'),
  DnsServer('OpenDNS', 'fast', ['208.67.222.222', '208.67.220.220'], 'https://doh.opendns.com/dns-query', 'Old and stable, run by Cisco', 'Cisco, USA'),
  DnsServer('NextDNS', 'fast', ['45.90.28.0', '45.90.30.0'], 'https://dns.nextdns.io', 'No filter here. Make a free account to build your own filter', 'NextDNS, USA'),
  DnsServer('Control D', 'fast', ['76.76.2.0', '76.76.10.0'], 'https://freedns.controld.com/p0', 'No filter, many servers', 'Control D, Canada'),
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

/// The network services that are in use: (name in System Settings, card).
Future<List<(String, String)>> _links() async => servicesFrom(await runText('/usr/sbin/networksetup', ['-listnetworkserviceorder'], timeout: const Duration(seconds: 8)), await runText('/sbin/ifconfig', ['-a'], timeout: const Duration(seconds: 8)));

List<(String, String)> servicesFrom(String order, String ifconfig) {
  final up = {for (final b in ifconfig.split(RegExp(r'^(?=\S)', multiLine: true))) if (b.contains(RegExp(r'\binet \d'))) b.split(':').first};
  return [for (final m in RegExp(r'^\(\d+\) (.+)\n\(Hardware Port: .*?, Device: (\S+)\)', multiLine: true).allMatches(order)) if (up.contains(m[2])) (m[1]!, m[2]!)];
}

/// What this Mac uses now: per network card the DNS servers and which of them are encrypted.
Future<Map<String, dynamic>> dnsNow() async {
  final real = dnsFrom(await runText('/usr/sbin/scutil', ['--dns'], timeout: const Duration(seconds: 8)));
  final out = <Map<String, dynamic>>[];
  for (final (name, card) in await _links()) {
    final own = [for (final m in RegExp(r'^[0-9a-fA-F:.]+$', multiLine: true).allMatches(await runText('/usr/sbin/networksetup', ['-getdnsservers', name], timeout: const Duration(seconds: 8)))) m[0]!];
    out.add({'name': name, 'servers': own.isNotEmpty ? own : (real[card] ?? real[''] ?? const <String>[]), 'manual': own.isNotEmpty, 'enc': const <String>[]});
  }
  return {'adapters': out};
}

/// Sets (or resets) DNS for the whole Mac. macOS asks for the password.
/// Returns null when done, or what is left to do or went wrong.
Future<String?> dnsApply(DnsServer? s, {bool strict = false}) async {
  final links = await _links();
  if (links.isEmpty) return 'This Mac is not on a network just now.';
  if (s != null && (strict || !s.plain)) return await openDnsProfile(s.name, s.doh, s.ips) ?? 'One step is left: macOS opened the profile "Satas DNS: ${s.name}". Allow it in System Settings, under General > Device Management. Remove it there to go back.';
  final to = s == null ? 'empty' : s.ips.join(' ');
  final (ok, text) = await runAdmin([for (final l in links) '/usr/sbin/networksetup -setdnsservers ${quoted(l.$1)} $to', '/usr/bin/dscacheutil -flushcache', '/usr/bin/killall -HUP mDNSResponder', 'true'].join('\n'));
  return ok ? null : text;
}
