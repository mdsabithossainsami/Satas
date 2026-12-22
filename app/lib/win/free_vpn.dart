// Free VPNs: well-known companies with a free plan, and the volunteer servers of VPN Gate (University of Tsukuba, Japan).
import 'dart:convert';
import 'dart:io';

import '../core/keep.dart';
import 'fetchers.dart' show getText;

class FreeVpn {
  final String name, best, limit, note, site, host;
  final String? winget; // its id in the Windows store of apps, for one-click install
  final int stars; // privacy: 3 = independent audits or a non-profit
  const FreeVpn(this.name, this.best, this.limit, this.note, this.site, this.host, this.stars, {this.winget});
}

const freeVpns = [
  FreeVpn('Proton VPN', 'Everyday use and privacy', 'No data limit', 'No ads, open source. You cannot pick the country on the free plan, and one device at a time.', 'https://protonvpn.com/free-vpn', 'protonvpn.com', 3, winget: 'Proton.ProtonVPN'),
  FreeVpn('Cloudflare WARP', 'Speed on open Wi-Fi', 'No data limit', 'Encrypts the way to the internet and is quick. It does not change your country, so it does not open blocked sites.', 'https://one.one.one.one', '162.159.193.1', 2, winget: 'Cloudflare.Warp'),
  FreeVpn('hide.me', 'Long downloads', 'No data limit', 'No account and no ads. The server is chosen for you.', 'https://hide.me/en/free-vpn', 'hide.me', 2, winget: 'eVenture.HideMe'),
  FreeVpn('Windscribe', 'Choosing a country', '10 GB a month', 'About 10 countries, blocks ads, any number of devices. 2 GB without an e-mail address.', 'https://windscribe.com', 'windscribe.com', 3, winget: 'Windscribe.Windscribe'),
  FreeVpn('PrivadoVPN', 'Films in another country', '10 GB a month', 'About 10 countries, full speed until the 10 GB are used.', 'https://privadovpn.com/freevpn/', 'privadovpn.com', 2),
  FreeVpn('TunnelBear', 'The very first time', '2 GB a month', 'The easiest to use, but little data.', 'https://www.tunnelbear.com', 'tunnelbear.com', 3, winget: 'TunnelBear.TunnelBear'),
  FreeVpn('Riseup VPN', 'No account at all', 'No data limit', 'By a non-profit that lives on gifts. Few servers.', 'https://riseup.net/en/vpn', 'riseup.net', 3),
  FreeVpn('Psiphon', 'Where VPNs are blocked', 'No data limit', 'Made to get past blocking, not to hide you. Shows ads, and is slower.', 'https://psiphon.ca', 'psiphon.ca', 1),
  FreeVpn('Tor Browser', 'Hiding who you are', 'No data limit', 'Only for its own browser, and slow. The strongest at hiding you.', 'https://www.torproject.org/download/', 'torproject.org', 3, winget: 'TorProject.TorBrowser'),
];

/// A volunteer's server.
class GateServer {
  final String host, ip, country, code, config;
  final int sessions, port;
  final double mbps; // measured by VPN Gate
  final bool tcp;
  int? ping; // measured here
  GateServer(this.host, this.ip, this.country, this.code, this.sessions, this.mbps, this.config, this.port, this.tcp);

  String get best => (ping ?? 999) < 90 ? 'Calls and games' : (mbps > 150 ? 'Video and downloads' : 'Reading and chat');
}

/// Milliseconds to a server: a ping, or how long a connection takes when pings are not answered.
Future<int?> pingOf(String host, {int port = 443}) async {
  try {
    final r = await Process.run('ping', ['-n', '2', '-w', '900', host]).timeout(const Duration(seconds: 6));
    final m = [for (final x in RegExp(r'[=<](\d+) ?ms').allMatches('${r.stdout}'.split('\n').where((l) => l.contains('TTL')).join('\n'))) int.parse(x[1]!)];
    if (m.isNotEmpty) return m.reduce((a, b) => a < b ? a : b);
  } catch (_) {}
  try {
    final ip = (await InternetAddress.lookup(host).timeout(const Duration(seconds: 4))).first;
    final s = Stopwatch()..start();
    (await Socket.connect(ip, port, timeout: const Duration(seconds: 2))).destroy();
    return s.elapsedMilliseconds;
  } catch (_) {
    return null;
  }
}

/// [work] for all of [l], at most [n] at once.
Future<void> several<T>(List<T> l, int n, Future<void> Function(T) work) async {
  final q = [...l];
  Future<void> one() async {
    while (q.isNotEmpty) {
      await work(q.removeAt(0));
    }
  }

  await Future.wait([for (var i = 0; i < n; i++) one()]);
}

List<GateServer> parseGate(String csv) {
  final out = <GateServer>[];
  for (final l in const LineSplitter().convert(csv)) {
    final p = l.split(',');
    if (l.startsWith('*') || l.startsWith('#') || p.length < 15) continue;
    try {
      final conf = utf8.decode(base64.decode(p.last.trim()), allowMalformed: true);
      final r = RegExp(r'^remote (\S+) (\d+)', multiLine: true).firstMatch(conf);
      if (r == null || InternetAddress.tryParse(p[1]) == null) continue;
      out.add(GateServer(p[0], p[1], p[5], p[6], int.tryParse(p[7]) ?? 0, (int.tryParse(p[4]) ?? 0) / 1e6, conf, int.parse(r[2]!), RegExp(r'^proto tcp', multiLine: true).hasMatch(conf)));
    } catch (_) {}
  }
  return out;
}

/// The volunteer servers of this moment. They come and go, so an old list is of little use.
Future<List<GateServer>> gateServers({bool again = false}) async {
  final old = Keep.get<String>('vpngate');
  if (old != null && !again) return parseGate(old);
  final t = await getText('https://www.vpngate.net/api/iphone/');
  final l = parseGate(t);
  if (l.isEmpty) throw Exception('VPN Gate gave no list just now');
  Keep.put('vpngate', t, disk: true);
  return l;
}

/// The settings file for the OpenVPN app. Lines that could run a program on this PC are left out.
String safeConfig(String conf) => const LineSplitter()
    .convert(conf)
    .where((l) => !RegExp(r'^\s*(up|down|script-security|plugin|route-up|route-pre-down|ipchange|tls-verify|auth-user-pass-verify|client-connect|client-disconnect|learn-address|iproute|management|config|log|log-append|writepid|status)\b').hasMatch(l))
    .join('\r\n');

File? get openVpnApp {
  final f = File('${Platform.environment['ProgramFiles']}\\OpenVPN\\bin\\openvpn-gui.exe');
  return f.existsSync() ? f : null;
}

/// Gives the server to the OpenVPN app and asks it to connect.
Future<void> openVpnConnect(GateServer s) async {
  final d = Directory('${Platform.environment['USERPROFILE']}\\OpenVPN\\config')..createSync(recursive: true);
  final name = 'Satas-${s.code}-${s.host}';
  File('${d.path}\\$name.ovpn').writeAsStringSync(safeConfig(s.config));
  await Process.start(openVpnApp!.path, ['--connect', '$name.ovpn'], mode: ProcessStartMode.detached);
}

const winVpn = 'Satas free VPN';

/// Windows' own VPN can use the servers VPN Gate runs itself: no app needed. Name, password and key are "vpn" for
/// everyone (they say so on vpngate.net). Null = connected, else what went wrong.
bool windowsCan(GateServer s) => s.host.startsWith('public-vpn-');
Future<String?> windowsConnect(GateServer s) async {
  if (!windowsCan(s)) return 'Windows cannot use this one.';
  await Process.run('rasdial', [winVpn, '/disconnect']);
  final r = await Process.run('powershell', [
    '-NoProfile', '-NonInteractive', '-Command', //
    "\$ErrorActionPreference='Stop'; Remove-VpnConnection -Name '$winVpn' -Force -ErrorAction SilentlyContinue; "
        "Add-VpnConnection -Name '$winVpn' -ServerAddress '${s.ip}' -TunnelType L2tp -L2tpPsk 'vpn' -AuthenticationMethod MSChapv2 -EncryptionLevel Optional -Force -WarningAction SilentlyContinue",
  ]);
  if (r.exitCode != 0) return 'Windows could not add the connection. ${'${r.stderr}'.split('\n').first.trim()}';
  final d = await Process.run('rasdial', [winVpn, 'vpn', 'vpn']).timeout(const Duration(seconds: 45), onTimeout: () => ProcessResult(0, 1, 'no answer', ''));
  if (d.exitCode == 0) return null;
  return 'The server did not let us in. Try another one. (${'${d.stdout}'.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull?.trim() ?? d.exitCode})';
}
