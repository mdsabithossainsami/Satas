import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/store.dart';
import 'ps.dart';

/// Everything about the network that Windows can tell without admin.
class NetInfo {
  final List<Map<String, dynamic>> adapters;
  final Map<String, String> wifi; // netsh wlan show interfaces
  final List<Map<String, String>> nearby; // netsh wlan show networks mode=bssid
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

  static const _ps = r'''
$cfg = @{}
foreach ($c in Get-NetIPConfiguration -All) { $cfg[[int]$c.InterfaceIndex] = $c }
$dhcp = @{}
foreach ($i in Get-NetIPInterface -AddressFamily IPv4) { $dhcp[[int]$i.InterfaceIndex] = "$($i.Dhcp)"; }
$mtu = @{}
foreach ($i in Get-NetIPInterface -AddressFamily IPv4) { $mtu[[int]$i.InterfaceIndex] = $i.NlMtu }
$prof = @{}
foreach ($p in Get-NetConnectionProfile) { $prof[[int]$p.InterfaceIndex] = $p }
$out = @(foreach ($a in Get-NetAdapter -IncludeHidden | Where-Object { $_.HardwareInterface -or $_.Status -eq 'Up' }) {
  $c = $cfg[[int]$a.ifIndex]; $p = $prof[[int]$a.ifIndex]
  $st = Get-NetAdapterStatistics -Name $a.Name
  [pscustomobject]@{
    name = $a.Name; desc = $a.InterfaceDescription; status = "$($a.Status)"; speed = $a.LinkSpeed; mac = $a.MacAddress
    media = "$($a.PhysicalMediaType)"; driver = $a.DriverVersion; driverDate = "$($a.DriverDate)"; driverBy = $a.DriverProvider
    hw = [bool]$a.HardwareInterface; virtual = [bool]$a.Virtual; index = $a.ifIndex
    ipv4 = @($c.IPv4Address | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" })
    ipv6 = @($c.IPv6Address | ForEach-Object { $_.IPAddress }) + @($c.IPv6LinkLocalAddress | ForEach-Object { $_.IPAddress })
    gateway = @($c.IPv4DefaultGateway | ForEach-Object { $_.NextHop })
    dns = @($c.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses })
    dhcp = $dhcp[[int]$a.ifIndex]; mtu = $mtu[[int]$a.ifIndex]
    network = $p.Name; category = "$($p.NetworkCategory)"; internet = "$($p.IPv4Connectivity)"
    rx = $st.ReceivedBytes; tx = $st.SentBytes; rxErr = $st.ReceivedPacketErrors; txErr = $st.OutboundPacketErrors
    rxDrop = $st.ReceivedDiscardedPackets; txDrop = $st.OutboundDiscardedPackets
  }
})
''';

  static Future<NetInfo> load() async {
    final results = await Future.wait([
      psJson(_ps),
      runText('netsh', ['wlan', 'show', 'interfaces']).catchError((_) => ''),
      runText('netsh', ['wlan', 'show', 'networks', 'mode=bssid']).catchError((_) => ''),
      runText('netsh', ['wlan', 'show', 'profiles']).catchError((_) => ''),
    ]);
    final adapters = listOf(results[0]);
    adapters.sort((a, b) {
      int rank(Map m) => m['status'] == 'Up' ? (m['hw'] == true ? 0 : 1) : 2;
      return rank(a).compareTo(rank(b));
    });
    final wifi = <String, String>{};
    for (final l in LineSplitter.split(results[1] as String)) {
      final i = l.indexOf(' : ');
      if (i > 0) wifi.putIfAbsent(l.substring(0, i).trim(), () => l.substring(i + 3).trim());
    }
    // Nearby networks (Windows 11 may ask for Location permission for this).
    final nearby = <Map<String, String>>[];
    String? nearErr;
    Map<String, String>? cur;
    String ssid = '';
    for (final l in LineSplitter.split(results[2] as String)) {
      final t = l.trim();
      final m = RegExp(r'^SSID \d+ : (.*)$').firstMatch(t);
      if (m != null) {
        ssid = m.group(1)!;
        continue;
      }
      if (RegExp(r'^BSSID \d+').hasMatch(t)) {
        cur = {'SSID': ssid.isEmpty ? '(hidden)' : ssid, 'BSSID': t.split(' : ').last};
        nearby.add(cur);
        continue;
      }
      final i = t.indexOf(' : ');
      if (i > 0 && cur != null) cur[t.substring(0, i).trim()] = t.substring(i + 3).trim();
      if (i > 0 && cur == null && nearby.isEmpty) {
        // network-wide lines (Authentication etc.) come before the first BSSID; keep them on the next one.
      }
    }
    final raw = results[2] as String;
    if (nearby.isEmpty && raw.toLowerCase().contains('location')) nearErr = 'Windows needs Location turned on to list nearby Wi-Fi.';
    final saved = <String>[];
    for (final l in LineSplitter.split(results[3] as String)) {
      final i = l.indexOf(' : ');
      if (l.contains('Profile') && i > 0) saved.add(l.substring(i + 3).trim());
    }
    return NetInfo(adapters, wifi, nearby, nearErr, saved);
  }
}

/// Live speed of every adapter, read once a second by a small PowerShell loop.
class LiveNet extends ChangeNotifier {
  Process? _p;
  final Map<String, (int, int)> _last = {};
  DateTime? _lastAt;
  double down = 0, up = 0; // bytes per second, all adapters
  final downHist = <double>[], upHist = <double>[];
  final perAdapter = <String, (double, double)>{};
  int sessionDown = 0, sessionUp = 0;

  Future<void> start() async {
    if (_p != null) return;
    const loop = r'''
[Console]::OutputEncoding=[Text.Encoding]::UTF8
while ($true) {
  $l = foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($n.OperationalStatus -eq 'Up' -and $n.NetworkInterfaceType -ne 'Loopback') { $s = $n.GetIPStatistics(); "$($n.Name)|$($s.BytesReceived)|$($s.BytesSent)" }
  }
  [Console]::Out.WriteLine(($l -join "`t")); [Console]::Out.Flush(); Start-Sleep -Milliseconds 1000
}''';
    try {
      _p = await Process.start('powershell', ['-NoProfile', '-NonInteractive', '-Command', loop]);
      _p!.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_line);
      unawaited(_p!.stderr.drain<void>());
    } catch (_) {}
  }

  void _line(String l) {
    final now = DateTime.now();
    final dt = _lastAt == null ? 1.0 : now.difference(_lastAt!).inMilliseconds / 1000;
    _lastAt = now;
    double d = 0, u = 0;
    for (final part in l.split('\t')) {
      final f = part.split('|');
      if (f.length != 3) continue;
      final rx = int.tryParse(f[1]) ?? 0, tx = int.tryParse(f[2]) ?? 0;
      final prev = _last[f[0]];
      _last[f[0]] = (rx, tx);
      if (prev == null || dt <= 0) continue;
      final dd = (rx - prev.$1).clamp(0, 1 << 40) / dt, uu = (tx - prev.$2).clamp(0, 1 << 40) / dt;
      perAdapter[f[0]] = (dd, uu);
      // Skip virtual switches that mirror real traffic.
      if (!f[0].toLowerCase().startsWith('vethernet')) {
        d += dd;
        u += uu;
      }
    }
    down = d;
    up = u;
    sessionDown += (d * dt).round();
    sessionUp += (u * dt).round();
    downHist.add(d);
    upHist.add(u);
    if (downHist.length > 120) {
      downHist.removeAt(0);
      upHist.removeAt(0);
    }
    notifyListeners();
  }

  void stop() {
    _p?.kill();
    _p = null;
    _last.clear();
    _lastAt = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// Continuous ping (like `ping -t`), with loss and jitter.
class PingRun extends ChangeNotifier {
  final String host;
  PingRun(this.host);
  Process? _p;
  final times = <double?>[]; // null = lost
  int sent = 0, lost = 0;

  bool get running => _p != null;
  double? get last => times.isEmpty ? null : times.last;
  Iterable<double> get ok => times.whereType<double>();
  double? get avg => ok.isEmpty ? null : ok.reduce((a, b) => a + b) / ok.length;
  double? get min => ok.isEmpty ? null : ok.reduce((a, b) => a < b ? a : b);
  double? get max => ok.isEmpty ? null : ok.reduce((a, b) => a > b ? a : b);
  double? get jitter {
    final l = ok.toList();
    if (l.length < 2) return null;
    var s = 0.0;
    for (var i = 1; i < l.length; i++) {
      s += (l[i] - l[i - 1]).abs();
    }
    return s / (l.length - 1);
  }

  Future<void> start() async {
    if (_p != null) return;
    _p = await Process.start('ping', ['-t', '-w', '2000', host]);
    _p!.stdout.transform(systemEncoding.decoder).transform(const LineSplitter()).listen((l) {
      final m = RegExp(r'time[=<](\d+)ms', caseSensitive: false).firstMatch(l);
      if (m != null) {
        sent++;
        times.add(double.parse(m.group(1)!));
      } else if (l.contains('timed out') || l.contains('unreachable') || l.contains('General failure')) {
        sent++;
        lost++;
        times.add(null);
      } else {
        return;
      }
      if (times.length > 300) times.removeAt(0);
      notifyListeners();
    });
    _p!.exitCode.then((_) {
      _p = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void stop() {
    _p?.kill();
    _p = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _p?.kill();
    super.dispose();
  }
}

/// Route to a host, hop by hop.
Stream<String> traceRoute(String host) async* {
  final p = await Process.start('tracert', ['-d', '-w', '900', '-h', '24', host]);
  yield* p.stdout.transform(systemEncoding.decoder).transform(const LineSplitter()).where((l) => RegExp(r'^\s*\d+\s').hasMatch(l));
}

/// One device on the home network.
class LanDevice {
  final String ip;
  String? mac, name;
  double? ms;
  bool isNew = false;
  LanDevice(this.ip);
}

/// Finds devices on the same /24 network: ping every address, then read the ARP table.
Future<List<LanDevice>> scanLan(String myIp, void Function(double) progress) async {
  final base = myIp.substring(0, myIp.lastIndexOf('.'));
  final found = <String, LanDevice>{};
  const batch = 48;
  for (var start = 1; start < 255; start += batch) {
    await Future.wait([
      for (var i = start; i < start + batch && i < 255; i++)
        Process.run('ping', ['-n', '1', '-w', '600', '$base.$i']).then((r) {
          final m = RegExp(r'time[=<](\d+)ms').firstMatch('${r.stdout}');
          if (m != null) found['$base.$i'] = LanDevice('$base.$i')..ms = double.parse(m.group(1)!);
        }).catchError((_) {}),
    ]);
    progress(((start + batch) / 255).clamp(0, 1));
  }
  // ARP also lists devices that ignore ping. Wait until Windows has given up on those that are gone.
  await Future<void>.delayed(const Duration(seconds: 3));
  final arp = await runText('arp', ['-a']);
  for (final l in LineSplitter.split(arp)) {
    final m = RegExp(r'^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-f-]{17})\s+(\w+)', caseSensitive: false).firstMatch(l);
    if (m == null || !m.group(1)!.startsWith('$base.')) continue;
    final ip = m.group(1)!;
    if (ip.endsWith('.255') || m.group(2) == 'ff-ff-ff-ff-ff-ff') continue;
    (found[ip] ??= LanDevice(ip)).mac = m.group(2)!.toUpperCase().replaceAll('-', ':');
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

/// Which programs are talking to the internet right now.
Future<List<Map<String, dynamic>>> liveConnections() async {
  const ps = r'''
$names = @{}
foreach ($p in Get-Process) { $names[[int]$p.Id] = $p.ProcessName }
$out = @(Get-NetTCPConnection -State Established | Where-Object { $_.RemoteAddress -notmatch '^(127\.|::1|0\.0\.0\.0)' } | Group-Object OwningProcess | ForEach-Object {
  [pscustomobject]@{ pid = [int]$_.Name; app = $names[[int]$_.Name]; count = $_.Count
    remote = @($_.Group | ForEach-Object { "$($_.RemoteAddress):$($_.RemotePort)" } | Select-Object -Unique -First 6) }
} | Sort-Object count -Descending)
''';
  return listOf(await psJson(ps));
}

/// Ports this PC is listening on (open to the network if the firewall allows).
Future<List<Map<String, dynamic>>> listeningPorts() async {
  const ps = r'''
$names = @{}
foreach ($p in Get-Process) { $names[[int]$p.Id] = $p.ProcessName }
$out = @(Get-NetTCPConnection -State Listen | Where-Object { $_.LocalAddress -notmatch '^(127\.|::1)' } | Sort-Object LocalPort -Unique | ForEach-Object {
  [pscustomobject]@{ port = $_.LocalPort; addr = $_.LocalAddress; app = $names[[int]$_.OwningProcess] } })
''';
  return listOf(await psJson(ps));
}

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

/// Wi-Fi connects / disconnects from Windows' own log (last 30 days, no admin).
Future<List<Map<String, dynamic>>> wifiHistory() async {
  const ps = r'''
$out = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; Id = 8001, 8003; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 1500 | ForEach-Object {
  $d = @{}; foreach ($x in ([xml]$_.ToXml()).Event.EventData.Data) { $d[$x.Name] = $x.'#text' }
  [pscustomobject]@{ t = $_.TimeCreated.ToString('o'); on = ($_.Id -eq 8001); ssid = $d['SSID']; auth = $d['AuthenticationAlgorithm']; phy = $d['PHYType']; reason = $d['Reason'] } })
''';
  final l = listOf(await psJson(ps, timeout: const Duration(seconds: 60)));
  l.sort((a, b) => '${a['t']}'.compareTo('${b['t']}'));
  return l;
}
