import '../core/keep.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/desktop_files.dart';
import '../win/ps.dart';
import '../win/vpn.dart';
import 'vpn_free.dart';

/// VPN: the VPN connections of this PC (connect / disconnect), VPN apps found on this PC, and WireGuard tunnels.
class VpnPage extends StatefulWidget {
  const VpnPage({super.key});
  @override
  State<VpnPage> createState() => _VpnPageState();
}

class _VpnPageState extends State<VpnPage> {
  Map<String, dynamic>? d = Keep.get('vpn');
  bool busy = true;
  String? err, msg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      d = await vpnState();
      Keep.put('vpn', d, disk: true);
      err = null;
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _switch(Map p, bool connect) async {
    setState(() => msg = connect ? 'Connecting to ${p['name']}…' : 'Disconnecting…');
    final e = await vpnSwitch('${p['id']}', connect);
    if (!mounted) return;
    setState(() => msg = e == null ? (connect ? 'Connected to ${p['name']}' : 'Disconnected') : 'It did not work: $e. If it needs a password, connect once from the settings of your desktop and save it there.');
    _load();
  }

  Future<void> _importWg() async {
    final f = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'WireGuard', extensions: ['conf'])]);
    if (f == null) return;
    final e = await addWireGuard(f.path);
    if (!mounted) return;
    setState(() => msg = e ?? 'The tunnel is added and on.');
    _load();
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
                TileItem(Icons.shield_rounded, AppColors.cyan, '${a['name']}', 'Open the app', () {
                  final app = appById('${a['app']}');
                  if (app != null) openApp(app);
                }),
            ]),
          FreeVpns({for (final a in apps) '${a['name']}'}, changed: _load),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.settings_rounded, AppColors.violet, 'VPN connections of this PC', subtitle: profiles.isEmpty ? 'None saved yet' : '${profiles.length} saved',
                  trailing: GlassButton('Add VPN', icon: Icons.add_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('network'))),
              for (final p in profiles)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.vpn_key_rounded, color: p['status'] == 'Connected' ? AppColors.green : AppColors.faint),
                  title: Text('${p['name']}', style: T.title),
                  subtitle: Text('${p['server']} • ${p['type']} • ${p['status']}', style: T.sub),
                  trailing: GlassButton(p['status'] == 'Connected' ? 'Disconnect' : 'Connect', primary: p['status'] != 'Connected', onPressed: () => _switch(p, p['status'] != 'Connected')),
                ),
            ]),
          ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bolt_rounded, AppColors.cyan, 'WireGuard tunnels',
                  subtitle: d!['nm'] == true ? (wg.isEmpty ? 'No tunnels yet. Linux has WireGuard built in' : '${wg.length} tunnels') : 'This needs NetworkManager. Without it, use "wg-quick up" in a terminal'),
              for (final t in wg) ListTile(contentPadding: EdgeInsets.zero, title: Text('${t['name']}'), trailing: GlassButton(t['status'] == 'Running' ? 'Turn off' : 'Turn on', primary: false, onPressed: () => _switch(t, t['status'] != 'Running'))),
              const SizedBox(height: 10),
              if (d!['nm'] == true) GlassButton('Import a .conf file', icon: Icons.file_open_rounded, primary: false, onPressed: _importWg),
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
