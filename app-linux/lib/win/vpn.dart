// The VPN connections of NetworkManager, WireGuard tunnels, and VPN apps found on this PC.
import '../core/paths.dart';
import 'datause.dart' show nmFields;
import 'desktop_files.dart';
import 'ps.dart';

/// name -> the programs or app ids that are it
const _apps = <(String, List<String>)>[
  ('Proton VPN', ['protonvpn-app', 'protonvpn', 'com.protonvpn.www', 'proton.vpn.app.gtk']), ('Cloudflare WARP', ['warp-taskbar', 'warp-cli', 'com.cloudflare.WarpTaskbar']), ('Windscribe', ['windscribe', 'Windscribe']), //
  ('Mullvad VPN', ['mullvad-vpn', 'mullvad']), ('hide.me', ['hideme', 'hide.me']), ('NordVPN', ['nordvpn-gui', 'nordvpn']), ('Riseup VPN', ['riseup-vpn']), ('Tor Browser', ['torbrowser-launcher', 'org.torproject.torbrowser-launcher', 'start-tor-browser', 'torbrowser']), //
  ('ExpressVPN', ['expressvpn']), ('Surfshark', ['surfshark']), ('Private Internet Access', ['pia-client', 'piactl']), ('IVPN', ['ivpn-ui', 'ivpn']), ('Tailscale', ['tailscale']),
];

Future<Map<String, dynamic>> vpnState() async {
  final r = await Future.wait([
    runText('nmcli', ['-t', '-f', 'NAME,UUID,TYPE,ACTIVE', 'connection', 'show']),
    runJson('ip', ['-j', '-d', 'link', 'show', 'up']),
  ]);
  final profiles = <Map<String, dynamic>>[], wg = <Map<String, dynamic>>[];
  for (final l in (r[0] as String).split('\n')) {
    final f = nmFields(l);
    if (f.length < 4) continue;
    final on = f[3] == 'yes';
    if (f[2] == 'wireguard') wg.add({'name': f[0], 'id': f[1], 'status': on ? 'Running' : 'Stopped'});
    if (f[2] != 'vpn') continue;
    final g = (await runText('nmcli', ['-g', 'vpn.service-type,vpn.data', 'connection', 'show', f[1]])).split('\n');
    final server = RegExp(r'(?:remote|gateway|address)\s*=\s*([^,]+)').firstMatch(g.length > 1 ? g[1] : '')?[1]?.trim();
    profiles.add({'name': f[0], 'id': f[1], 'server': server ?? '', 'type': g.first.split('.').last, 'status': on ? 'Connected' : 'Off'});
  }
  final adapters = <Map<String, dynamic>>[];
  for (final a in listOf(r[1])) {
    final kind = '${(a['linkinfo'] as Map?)?['info_kind'] ?? ''}', name = '${a['ifname']}';
    if (kind == 'wireguard' || kind == 'ppp' || (kind == 'tun' && !name.startsWith('vnet') && !name.startsWith('tap'))) {
      adapters.add({'name': name, 'desc': kind == 'wireguard' ? 'WireGuard' : 'VPN tunnel', 'status': 'Up'});
    }
  }
  final apps = <Map<String, dynamic>>[];
  for (final (name, ids) in _apps) {
    final app = ids.map((i) => appByProgram(i) ?? appById(i)).nonNulls.firstOrNull;
    if (app != null || ids.any(has)) apps.add({'name': name, 'app': app?.id});
  }
  return {'profiles': profiles, 'adapters': adapters, 'apps': apps, 'wg': wg, 'nm': has('nmcli')};
}

/// Turns a saved connection on or off. Null when it worked.
Future<String?> vpnSwitch(String id, bool on) async {
  final (code, out, err) = await run('nmcli', ['--wait', '40', 'connection', on ? 'up' : 'down', 'uuid', id], timeout: const Duration(seconds: 50));
  return code == 0 ? null : (err.trim().isEmpty ? out.trim() : err.trim()).split('\n').last;
}

/// Adds a tunnel from a WireGuard .conf file. Null when it worked.
Future<String?> addWireGuard(String file) async {
  if (!has('nmcli')) return 'This needs NetworkManager. Put the file in /etc/wireguard and use "wg-quick up" instead.';
  final (code, _, err) = await run('nmcli', ['connection', 'import', 'type', 'wireguard', 'file', file]);
  return code == 0 ? null : err.trim().split('\n').last;
}
