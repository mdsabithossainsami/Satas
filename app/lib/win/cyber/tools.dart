import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../elevate.dart';

// Nmap, Wireshark (tshark/dumpcap) and Windows' own pktmon. Everything runs on this PC;
// scans and captures only touch the network you are on.

String? _first(List<String> l) {
  for (final p in l) {
    if (File(p).existsSync()) return p;
  }
  return null;
}

String get _pf => Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
String get _pf86 => Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';

String? nmapExe() => _first(['$_pf86\\Nmap\\nmap.exe', '$_pf\\Nmap\\nmap.exe']);
String? tsharkExe() => _first(['$_pf\\Wireshark\\tshark.exe', '$_pf86\\Wireshark\\tshark.exe']);
String? dumpcapExe() => _first(['$_pf\\Wireshark\\dumpcap.exe', '$_pf86\\Wireshark\\dumpcap.exe']);
String? wiresharkExe() => _first(['$_pf\\Wireshark\\Wireshark.exe', '$_pf86\\Wireshark\\Wireshark.exe']);
bool npcapOk() => File('${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\Npcap\\wpcap.dll').existsSync();

// ---------------------------------------------------------------- MAC vendors (from Nmap's own list, offline)

Map<String, String>? _vendors;
Future<Map<String, String>> macVendors() async {
  if (_vendors != null) return _vendors!;
  final m = <String, String>{};
  final exe = nmapExe();
  if (exe != null) {
    try {
      for (final l in await File('${File(exe).parent.path}\\nmap-mac-prefixes').readAsLines()) {
        if (l.length > 7 && !l.startsWith('#')) m[l.substring(0, 6).toUpperCase()] = l.substring(7).trim();
      }
    } catch (_) {}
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
/// If Nmap says it needs admin (OS detection), [asAdmin] runs it through the Windows admin question.
Future<List<NmapHost>> nmapScan(List<String> args, {void Function(String)? onLine, Duration timeout = const Duration(minutes: 30), bool asAdmin = false, void Function(Process)? started}) async {
  final exe = nmapExe();
  if (exe == null) throw Exception('Nmap is not installed.');
  final dir = Directory.systemTemp.createTempSync('satas_nmap');
  final xml = File('${dir.path}\\scan.xml');
  try {
    if (asAdmin) {
      final q = args.map(psQuote).join(',');
      onLine?.call('Waiting for the Windows admin question…');
      final r = await runAdmin('& ${psQuote(exe)} @($q) -oX ${psQuote(xml.path)}', timeout: timeout);
      for (final l in r.$2.split('\n')) {
        onLine?.call(l.trimRight());
      }
    } else {
      final p = await Process.start(exe, [...args, '-oX', xml.path]);
      started?.call(p);
      final done = Completer<void>();
      var pending = 2;
      void end() {
        if (--pending == 0 && !done.isCompleted) done.complete();
      }

      p.stdout.transform(const SystemEncoding().decoder).transform(const LineSplitter()).listen((l) => onLine?.call(l), onDone: end);
      p.stderr.transform(const SystemEncoding().decoder).transform(const LineSplitter()).listen((l) => onLine?.call(l), onDone: end);
      await p.exitCode.timeout(timeout, onTimeout: () {
        p.kill();
        return -1;
      });
      await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    if (!xml.existsSync()) return [];
    return parseNmapXml(await xml.readAsString());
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

Future<List<CapIface>> captureInterfaces() async {
  final exe = tsharkExe();
  if (exe == null) return [];
  final r = await Process.run(exe, ['-D']);
  final out = <CapIface>[];
  for (final l in '${r.stdout}'.split('\n')) {
    final m = RegExp(r'^\d+\.\s+(\S+)\s*(?:\((.*)\))?').firstMatch(l.trim());
    if (m != null) out.add(CapIface(m.group(1)!, m.group(2) ?? m.group(1)!));
  }
  return out;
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

  static const _fields = [
    'ip.src', 'ip.dst', 'ipv6.src', 'ipv6.dst', '_ws.col.protocol', 'frame.len', 'dns.qry.name', 'dns.a', //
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
    _p = await Process.start(exe, args);
    if (saveTo != null && dumpcapExe() != null) {
      file = saveTo;
      _dump = await Process.start(dumpcapExe()!, ['-i', iface, '-q', '-w', saveTo]);
    }
    stats.started = DateTime.now();
    Timer? tick;
    _p!.stderr.transform(const SystemEncoding().decoder).listen((e) {
      if (e.toLowerCase().contains('error') || e.toLowerCase().contains('permission')) error = e.trim();
    });
    _p!.stdout.transform(const SystemEncoding().decoder).transform(const LineSplitter()).listen((l) {
      _add(l);
      tick ??= Timer(const Duration(milliseconds: 500), () {
        tick = null;
        onChange();
      });
    }, onDone: () {
      _p = null;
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
    _p?.kill();
    _dump?.kill();
    _p = null;
    _dump = null;
  }
}

// ---------------------------------------------------------------- Windows pktmon (no Wireshark needed, needs admin)

/// Records [seconds] of traffic with Windows' built-in pktmon and saves a .pcapng file that Wireshark opens.
Future<(bool, String)> pktmonCapture(String outFile, int seconds) async {
  final etl = outFile.replaceAll(RegExp(r'\.pcapng$'), '.etl');
  final body = '''
\$etl = ${psQuote(etl)}
\$pcap = ${psQuote(outFile)}
pktmon stop | Out-Null
pktmon filter remove | Out-Null
pktmon start --capture --pkt-size 0 --file-name "\$etl" | Out-Null
Start-Sleep -Seconds $seconds
pktmon stop | Out-Null
pktmon etl2pcap "\$etl" --out "\$pcap" | Out-Null
Remove-Item -LiteralPath \$etl -ErrorAction SilentlyContinue
if (Test-Path -LiteralPath \$pcap) { Write-Output 'saved' } else { Write-Output 'pktmon could not save the file' }
''';
  final r = await runAdmin(body, timeout: Duration(seconds: seconds + 120));
  return (r.$1 && r.$2.contains('saved'), r.$2);
}

// ---------------------------------------------------------------- installing the tools

/// Checks who signed the installer and runs it, as admin. Both happen in a new folder under Program Files, where no normal
/// program can swap the file between the check and the start.
String nmapSetupScript(String setup) => '''
\$ErrorActionPreference = 'Stop'
\$dir = Join-Path \$env:ProgramFiles ('Satas setup ' + [Guid]::NewGuid())
New-Item -ItemType Directory \$dir | Out-Null
try {
  \$exe = Join-Path \$dir 'nmap-setup.exe'
  Copy-Item -LiteralPath ${psQuote(setup)} -Destination \$exe
  \$sig = Get-AuthenticodeSignature -LiteralPath \$exe
  if (\$sig.Status -ne 'Valid' -or \$sig.SignerCertificate.Subject -notlike '*Nmap Software*') { throw 'The download is not signed by Nmap. Stopped for safety.' }
  Start-Process -FilePath \$exe -Wait
} finally { Remove-Item -LiteralPath \$dir -Recurse -Force -ErrorAction SilentlyContinue }
''';

/// Downloads the newest Nmap from nmap.org, checks its digital signature, and installs it
/// (Windows asks "Yes / No"; the Npcap part shows its own small installer).
Future<String> installNmap(void Function(String) say) async {
  final c = HttpClient()..userAgent = 'Satas';
  try {
    say('Finding the newest Nmap on nmap.org…');
    final page = await (await (await c.getUrl(Uri.parse('https://nmap.org/download.html'))).close()).transform(utf8.decoder).join();
    final name = RegExp(r'nmap-[\d.]+-setup\.exe').firstMatch(page)?.group(0);
    if (name == null) return 'Could not find the installer on nmap.org.';
    final dir = Directory('${Directory.systemTemp.path}\\satas_nmap_setup')..createSync(recursive: true);
    final f = File('${dir.path}\\$name');
    say('Downloading $name…');
    final res = await (await c.getUrl(Uri.parse('https://nmap.org/dist/$name'))).close();
    await res.pipe(f.openWrite());
    // The free Nmap installer has no silent mode, so its normal window opens: click Next / Install.
    say('Click Yes. Satas checks the digital signature, then the installer opens: Next → Install (keep Npcap ticked)…');
    final (ok, text) = await runAdmin(nmapSetupScript(f.path), timeout: const Duration(hours: 1));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
    if (!ok) return text.isEmpty ? 'Install did not finish.' : text.replaceFirst('error: ', '');
    return nmapExe() != null ? 'ok' : 'Install did not finish.';
  } catch (e) {
    return 'Could not install: $e';
  } finally {
    c.close();
  }
}

/// Installs Wireshark from the official winget package (Windows asks "Yes / No").
Future<String> installWireshark(void Function(String) say) async {
  say('Installing Wireshark with winget (click Yes when Windows asks)…');
  try {
    final r = await Process.run('winget', ['install', '--id', 'WiresharkFoundation.Wireshark', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements']);
    return tsharkExe() != null ? 'ok' : 'Install did not finish: ${'${r.stdout}'.trim().split('\n').last}';
  } catch (e) {
    return 'Could not install: $e';
  }
}
