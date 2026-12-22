import '../core/keep.dart';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/elevate.dart' show psQuote;
import '../win/ps.dart';
import 'vpn_free.dart';

/// VPN: Windows' own VPN connections (connect / disconnect), VPN apps found on this PC, and WireGuard tunnels.
class VpnPage extends StatefulWidget {
  const VpnPage({super.key});
  @override
  State<VpnPage> createState() => _VpnPageState();
}

class _VpnPageState extends State<VpnPage> {
  Map<String, dynamic>? d = Keep.get('vpn');
  bool busy = true;
  String? err, msg;

  static const _ps = r'''
$apps = @()
foreach ($p in @(
  @{n='Proton VPN'; f="$env:ProgramFiles\Proton\VPN\ProtonVPN.Launcher.exe"},
  @{n='WireGuard'; f="$env:ProgramFiles\WireGuard\wireguard.exe"},
  @{n='Cloudflare WARP'; f="$env:ProgramFiles\Cloudflare\Cloudflare WARP\Cloudflare WARP.exe"},
  @{n='OpenVPN'; f="$env:ProgramFiles\OpenVPN\bin\openvpn-gui.exe"},
  @{n='OpenVPN Connect'; f="$env:ProgramFiles\OpenVPN Connect\OpenVPNConnect.exe"},
  @{n='Windscribe'; f="$env:ProgramFiles\Windscribe\Windscribe.exe"},
  @{n='Mullvad VPN'; f="$env:ProgramFiles\Mullvad VPN\Mullvad VPN.exe"},
  @{n='hide.me'; f="$env:ProgramFiles\hide.me VPN\Hide.me.exe"},
  @{n='TunnelBear'; f="${env:ProgramFiles(x86)}\TunnelBear\TunnelBear.exe"},
  @{n='PrivadoVPN'; f="$env:ProgramFiles\PrivadoVPN\PrivadoVPN.exe"},
  @{n='NordVPN'; f="$env:ProgramFiles\NordVPN\NordVPN.exe"})) { if (Test-Path $p.f) { $apps += [pscustomobject]@{ name = $p.n; path = $p.f } } }
$out = [pscustomobject]@{
  profiles = @(Get-VpnConnection | ForEach-Object { [pscustomobject]@{ name = $_.Name; server = $_.ServerAddress; type = "$($_.TunnelType)"; status = "$($_.ConnectionStatus)"; split = $_.SplitTunneling } })
  adapters = @(Get-NetAdapter | Where-Object { $_.InterfaceDescription -match 'TAP|TUN|Wintun|WireGuard|VPN|Proton|WARP|Mullvad|Nord|Windscribe' } | ForEach-Object {
    [pscustomobject]@{ name = $_.Name; desc = $_.InterfaceDescription; status = "$($_.Status)" } })
  apps = $apps
  wg = @(if (Test-Path "$env:ProgramFiles\WireGuard\wireguard.exe") { Get-Service -Name 'WireGuardTunnel$*' | ForEach-Object { [pscustomobject]@{ name = $_.Name.Substring(16); status = "$($_.Status)" } } })
}
''';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      final j = await psJson(_ps);
      d = (j as Map).cast<String, dynamic>();
      Keep.put('vpn', d, disk: true);
      err = null;
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _rasdial(String name, bool connect) async {
    setState(() => msg = connect ? 'Connecting to $name…' : 'Disconnecting…');
    final r = await Process.run('rasdial', connect ? [name] : [name, '/disconnect']);
    final out = '${r.stdout}'.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? '';
    setState(() => msg = r.exitCode == 0 ? (connect ? 'Connected to $name' : 'Disconnected') : 'Windows said: $out. If it needs a password, connect once from Windows VPN settings and save it.');
    _load();
  }

  Future<void> _importWg() async {
    final f = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'WireGuard', extensions: ['conf'])]);
    if (f == null) return;
    // WireGuard needs admin to add a tunnel: Windows shows its UAC prompt.
    final wg = '${Platform.environment['ProgramFiles']}\\WireGuard\\wireguard.exe';
    await Process.run('powershell', ['-NoProfile', '-Command', "Start-Process -Verb RunAs -FilePath ${psQuote(wg)} -ArgumentList '/installtunnelservice',${psQuote('"${f.path}"')}"]);
    Future.delayed(const Duration(seconds: 3), _load);
  }

  @override
  Widget build(BuildContext context) {
    final profiles = listOf(d?['profiles']), adapters = listOf(d?['adapters']), apps = listOf(d?['apps']), wg = listOf(d?['wg']);
    final active = adapters.where((a) => a['status'] == 'Up').toList();
    final anyOn = active.isNotEmpty || profiles.any((p) => p['status'] == 'Connected');
    return GlassPage(
      loading: busy && d != null,
      title: 'VPN',
      subtitle: anyOn ? 'A VPN is on' : 'No VPN is on',
      back: true,
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      children: [
        Loader(busy: busy && d == null, error: d == null ? err : null, retry: _load),
        if (d != null) ...[
          Glass(
            tint: anyOn ? AppColors.green : null,
            child: CardHeader(anyOn ? Icons.vpn_lock_rounded : Icons.lock_open_rounded, anyOn ? AppColors.green : AppColors.amber, anyOn ? 'Protected' : 'Not protected',
                subtitle: anyOn ? 'Traffic goes through: ${[...active.map((a) => a['desc']), ...profiles.where((p) => p['status'] == 'Connected').map((p) => p['name'])].join(', ')}' : 'Websites see your real IP. Turn on a VPN below if you want to hide it.'),
          ),
          if (msg != null) Glass(child: Text(msg!)),
          if (apps.isNotEmpty)
            TileGrid([
              for (final a in apps)
                TileItem(Icons.shield_rounded, AppColors.cyan, '${a['name']}', 'Open the app', () => Process.start('${a['path']}', [], mode: ProcessStartMode.detached)),
            ]),
          FreeVpns({for (final a in apps) '${a['name']}'}, changed: _load),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.settings_rounded, AppColors.violet, 'Windows VPN connections', subtitle: profiles.isEmpty ? 'None saved yet' : '${profiles.length} saved',
                  trailing: GlassButton('Add VPN', icon: Icons.add_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('network-vpn'))),
              for (final p in profiles)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.vpn_key_rounded, color: p['status'] == 'Connected' ? AppColors.green : AppColors.faint),
                  title: Text('${p['name']}', style: T.title),
                  subtitle: Text('${p['server']} • ${p['type']} • ${p['status']}', style: T.sub),
                  trailing: GlassButton(p['status'] == 'Connected' ? 'Disconnect' : 'Connect', primary: p['status'] != 'Connected', onPressed: () => _rasdial('${p['name']}', p['status'] != 'Connected')),
                ),
            ]),
          ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bolt_rounded, AppColors.cyan, 'WireGuard tunnels',
                  subtitle: apps.any((a) => a['name'] == 'WireGuard') ? (wg.isEmpty ? 'No tunnels yet' : '${wg.length} tunnels') : 'WireGuard is not installed (free from wireguard.com)'),
              for (final t in wg) ListTile(contentPadding: EdgeInsets.zero, title: Text('${t['name']}'), trailing: Pill('${t['status']}', t['status'] == 'Running' ? AppColors.green : AppColors.faint)),
              const SizedBox(height: 10),
              apps.any((a) => a['name'] == 'WireGuard')
                  ? GlassButton('Import a .conf file', icon: Icons.file_open_rounded, primary: false, onPressed: _importWg)
                  : GlassButton('Get WireGuard', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink('https://www.wireguard.com/install/')),
            ]),
          ),
          if (adapters.isNotEmpty)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const CardHeader(Icons.lan_rounded, AppColors.amber, 'VPN network adapters'),
                for (final a in adapters)
                  ListTile(contentPadding: EdgeInsets.zero, title: Text('${a['name']}'), subtitle: Text('${a['desc']}', style: T.sub), trailing: Pill('${a['status']}', a['status'] == 'Up' ? AppColors.green : AppColors.faint)),
              ]),
            ),
        ],
      ],
    );
  }
}
