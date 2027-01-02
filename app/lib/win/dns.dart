import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'ps.dart';

class DnsServer {
  final String name, kind, doh, best, who;
  final List<String> ips;
  final bool plain; // answers normal (port 53) DNS too
  bool get secret => doh.isNotEmpty; // offers encrypted DNS
  const DnsServer(this.name, this.kind, this.ips, this.doh, this.best, this.who, {this.plain = true});
}

/// Public DNS servers. On Windows each is set by IP and upgraded to DNS-over-HTTPS (encrypted).
const dnsServers = [
  DnsServer('AdGuard', 'ads', ['94.140.14.14', '94.140.15.15'], 'https://dns.adguard-dns.com/dns-query', 'Blocks ads and trackers in every app and game', 'AdGuard, Cyprus'),
  DnsServer('Mullvad ad block', 'ads', ['194.242.2.3'], 'https://adblock.dns.mullvad.net/dns-query', 'Blocks ads and trackers, keeps no logs. Encrypted only', 'Mullvad, Sweden', plain: false),
  DnsServer('Control D ads + malware', 'ads', ['76.76.2.2', '76.76.10.2'], 'https://freedns.controld.com/p2', 'Blocks ads, trackers and harmful sites', 'Control D, Canada'),
  DnsServer('Control D ads + social', 'ads', ['76.76.2.3', '76.76.10.3'], 'https://freedns.controld.com/p3', 'Blocks ads, harmful sites and social networks. Good for studying', 'Control D, Canada'),
  DnsServer('LibreDNS no ads', 'ads', ['116.202.176.26'], 'https://doh.libredns.gr/noads', 'Small community server that blocks ads, no logs. Encrypted only', 'LibreOps, Greece', plain: false),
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

/// What this PC uses now: per adapter DNS servers and which of them are encrypted.
Future<Map<String, dynamic>> dnsNow() async {
  const ps = r'''
$doh = @{}; foreach ($d in Get-DnsClientDohServerAddress) { $doh[$d.ServerAddress] = @{ t = $d.DohTemplate; auto = $d.AutoUpgrade; fb = $d.AllowFallbackToUdp } }
$ad = @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | ForEach-Object {
  $a = $_; $set = (Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4).ServerAddresses
  $flags = @(Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\$($a.InterfaceGuid)\DohInterfaceSettings\Doh" -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName })
  $static = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)" -Name NameServer -ErrorAction SilentlyContinue).NameServer
  [pscustomobject]@{ name = $a.Name; servers = @($set); manual = [bool]$static; enc = @($set | Where-Object { $doh.ContainsKey($_) -and ($doh[$_].auto -or $flags -contains $_) }) } })
$out = @{ adapters = $ad }
''';
  final m = await psJson(ps);
  return m is Map<String, dynamic> ? m : {};
}

/// Sets (or resets) DNS on every real network adapter. Needs admin, so Windows asks (UAC).
/// Returns null when done, or the reason it failed.
Future<String?> dnsApply(DnsServer? s, {bool strict = false}) async {
  if (s != null && strict && !s.secret) return '${s.name} has no encryption. Turn off "Encrypted only" to use it.';
  final dir = Directory.systemTemp.createTempSync('satas_dns');
  final script = File('${dir.path}\\dns.ps1');
  final out = File('${dir.path}\\result.txt');
  script.writeAsStringSync(r'''
param([string]$ips, [string]$tpl, [int]$strict, [string]$out)
$ErrorActionPreference = 'Stop'
try {
  $ad = @(Get-NetAdapter -Physical)
  $base = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters'
  if (-not $ips) {
    foreach ($a in $ad) { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses; Remove-Item "$base\$($a.InterfaceGuid)\DohInterfaceSettings" -Recurse -Force -ErrorAction SilentlyContinue }
  } else {
    $list = $ips -split ','
    $fb = -not [bool]$strict
    if ($tpl) { foreach ($ip in $list) {
      if (Get-DnsClientDohServerAddress -ServerAddress $ip -ErrorAction SilentlyContinue) { Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $tpl -AllowFallbackToUdp $fb -AutoUpgrade $true | Out-Null }
      else { Add-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $tpl -AllowFallbackToUdp $fb -AutoUpgrade $true | Out-Null }
    } }
    foreach ($a in $ad) {
      Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $list
      $k = "$base\$($a.InterfaceGuid)\DohInterfaceSettings"
      Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
      if ($tpl) { foreach ($ip in $list) { New-Item "$k\Doh\$ip" -Force | Out-Null; New-ItemProperty "$k\Doh\$ip" -Name DohFlags -PropertyType QWord -Value 1 -Force | Out-Null } }
    }
  }
  Clear-DnsClientCache
  'ok' | Set-Content $out
} catch { ('error: ' + $_.Exception.Message) | Set-Content $out }
''');
  final args = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"${script.path}\" -ips \"${s?.ips.join(',') ?? ''}\" -tpl \"${s?.doh ?? ''}\" -strict ${strict ? 1 : 0} -out \"${out.path}\"";
  try {
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '${args.replaceAll("'", "''")}'",
    ]);
    if (r.exitCode != 0 || !out.existsSync()) return 'Windows did not allow it (the admin question was closed).';
    final t = out.readAsStringSync().trim();
    return t == 'ok' ? null : t.replaceFirst('error: ', '');
  } catch (e) {
    return '$e';
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}
