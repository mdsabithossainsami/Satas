// The VPN connections of macOS, and VPN apps found on this Mac.
import 'desktop_files.dart';
import 'ps.dart';

/// name -> the ids or names of the apps that are it
const _apps = <(String, List<String>)>[
  ('Proton VPN', ['ch.protonvpn.mac', 'ProtonVPN', 'Proton VPN']), ('Cloudflare WARP', ['com.cloudflare.1dot1dot1dot1.macos', 'Cloudflare WARP']), ('Windscribe', ['com.windscribe.gui.macos', 'Windscribe']), //
  ('Mullvad VPN', ['net.mullvad.vpn', 'Mullvad VPN']), ('hide.me', ['me.hide.hideme', 'hide.me VPN']), ('NordVPN', ['com.nordvpn.macos', 'NordVPN']), ('Riseup VPN', ['RiseupVPN']), ('Tor Browser', ['org.torproject.torbrowser', 'Tor Browser']),
  ('ExpressVPN', ['com.expressvpn.ExpressVPN', 'ExpressVPN']), ('Surfshark', ['com.surfshark.vpnclient.macos', 'Surfshark']), ('Private Internet Access', ['com.privateinternetaccess.vpn', 'Private Internet Access']), ('IVPN', ['net.ivpn.client.IVPN', 'IVPN']),
  ('Tailscale', ['io.tailscale.ipn.macos', 'io.tailscale.ipn.macsys', 'Tailscale']), ('WireGuard', ['com.wireguard.macos', 'WireGuard']), ('Tunnelblick', ['net.tunnelblick.tunnelblick', 'Tunnelblick']), ('OpenVPN Connect', ['org.openvpn.client.app', 'OpenVPN Connect']),
];

/// Lines of "scutil --nc list": * (Connected)  UUID  VPN (com.wireguard.macos) "Home"  [VPN:com.wireguard.macos]
List<Map<String, dynamic>> parseNc(String t) => [
      for (final m in RegExp(r'^[* ]\s*\(([^)]+)\)\s+([0-9A-Fa-f-]{36})\s+(.*?)\s*"([^"]*)"\s*(?:\[(.*)\])?', multiLine: true).allMatches(t))
        {'name': m[4], 'id': m[2], 'server': '', 'type': (m[5] ?? m[3])!.split(RegExp(r'[:.]')).lastWhere((s) => s.isNotEmpty && s != 'macos', orElse: () => 'VPN'), 'status': m[1] == 'Connected' ? 'Connected' : (m[1] == 'Disconnected' ? 'Off' : m[1])},
    ];

Future<Map<String, dynamic>> vpnState() async {
  await readApps();
  final r = await Future.wait([runText('/usr/sbin/scutil', ['--nc', 'list'], timeout: const Duration(seconds: 8)), runText('/sbin/ifconfig', ['-a'], timeout: const Duration(seconds: 8))]);
  final adapters = <Map<String, dynamic>>[];
  for (final b in r[1].split(RegExp(r'^(?=\S)', multiLine: true))) {
    final n = RegExp(r'^((?:utun|ipsec|ppp)\d+):').firstMatch(b)?[1];
    if (n != null && RegExp(r'\binet \d').hasMatch(b)) adapters.add({'name': n, 'desc': 'VPN tunnel', 'status': 'Up'}); // macOS keeps empty ones for itself
  }
  final apps = <Map<String, dynamic>>[];
  for (final (name, ids) in _apps) {
    final app = ids.map((i) => appById(i) ?? appByProgram(i)).nonNulls.firstOrNull;
    if (app != null) apps.add({'name': name, 'app': app.id});
  }
  return {'profiles': parseNc(r[0]), 'adapters': adapters, 'apps': apps, 'wg': const <Map<String, dynamic>>[], 'nm': true};
}

/// Turns a saved connection on or off. Null when it worked.
Future<String?> vpnSwitch(String id, bool on) async {
  final (code, out, err) = await run('/usr/sbin/scutil', ['--nc', on ? 'start' : 'stop', id], timeout: const Duration(seconds: 20));
  if (code != 0) return (err.trim().isEmpty ? out.trim() : err.trim()).split('\n').last;
  for (var i = 0; i < 20; i++) {
    final s = (await runText('/usr/sbin/scutil', ['--nc', 'status', id], timeout: const Duration(seconds: 5))).split('\n').first.trim();
    if (s == (on ? 'Connected' : 'Disconnected')) return null;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  return on ? 'It did not connect. Look in System Settings, under VPN.' : 'It is still on.';
}

/// Hands a WireGuard .conf file to the WireGuard app. Null when it was opened.
Future<String?> addWireGuard(String file) async {
  await readApps();
  if (appById('com.wireguard.macos') == null) return 'This needs the free WireGuard app from the App Store. Install it, then add the file again.';
  return (await run('/usr/bin/open', ['-b', 'com.wireguard.macos', file])).$1 == 0 ? null : 'The WireGuard app did not open.';
}
