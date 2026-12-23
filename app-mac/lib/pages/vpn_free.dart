import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/free_vpn.dart';
import '../win/pkg.dart';

Color pingColor(int? p) => p == null ? AppColors.faint : (p < 80 ? AppColors.green : (p < 180 ? AppColors.amber : AppColors.red));

/// The free VPNs with their ping and what each is good for, and VPN Gate's servers.
class FreeVpns extends StatefulWidget {
  final Set<String> installed;
  final VoidCallback? changed; // the VPN went on or off
  const FreeVpns(this.installed, {super.key, this.changed});
  @override
  State<FreeVpns> createState() => _FreeVpnsState();
}

class _FreeVpnsState extends State<FreeVpns> {
  static final _ping = <String, int?>{};
  static List<GateServer> _gate = [];
  bool testing = false, loading = false;
  String? err, country;
  int rows = 10;

  @override
  void initState() {
    super.initState();
    if (_ping.isEmpty) _test();
    if (_gate.isEmpty) _load();
  }

  Future<void> _test() async {
    setState(() => testing = true);
    await several(freeVpns, 4, (v) async {
      _ping[v.name] = await pingOf(v.host);
      if (mounted) setState(() {});
    });
    if (mounted) setState(() => testing = false);
  }

  Future<void> _load({bool again = true}) async {
    setState(() {
      loading = true;
      err = null;
    });
    try {
      final l = await gateServers(again: again);
      _gate = l;
      if (mounted) setState(() {});
      await several(l, 10, (s) async {
        s.ping = await pingOf(s.ip, port: s.tcp ? s.port : 443);
        if (mounted) setState(() {});
      });
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => loading = false);
  }

  bool adding = false;
  Future<void> _add() async {
    setState(() => adding = true);
    final e = brew ? await installPackages(const ['--cask', 'tunnelblick']) : null;
    if (!mounted) return;
    setState(() => adding = false);
    if (!brew) {
      await PhoneApi.openLink('https://tunnelblick.net/downloads.html');
      return;
    }
    toast(context, e ?? 'Done. Pick a server below');
  }

  String? going; // the server that is being tried

  Future<void> _use(GateServer s) async {
    if (openVpnReady) {
      setState(() => going = s.host);
      final e = await openVpnConnect(s);
      if (!mounted) return;
      setState(() => going = null);
      widget.changed?.call();
      return toast(context, e ?? 'Connected to ${s.country}. Turn it off under "VPN connections of this Mac".');
    }
    final to = await getSaveLocation(suggestedName: '${s.code}-${s.host}.ovpn');
    if (to == null) return;
    await File(to.path).writeAsString(safeConfig(s.config));
    if (mounted) toast(context, 'Saved. Open it with the free OpenVPN app.');
  }

  Widget _pingPill(int? p, bool known) => SizedBox(width: 86, child: Align(alignment: Alignment.centerRight, child: Pill(known ? (p == null ? 'No answer' : '$p ms') : '…', pingColor(p))));

  @override
  Widget build(BuildContext context) {
    final has = widget.installed;
    final countries = {for (final s in _gate) s.country}.toList()..sort();
    final l = _gate.where((s) => country == null || s.country == country).toList()..sort((a, b) => (a.ping ?? 9999).compareTo(b.ping ?? 9999));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.workspace_premium_rounded, AppColors.green, 'Free VPNs worth using', subtitle: 'Ping: how quickly the company answers from here. Its own servers can be nearer or farther.',
              trailing: GlassButton('Test again', icon: Icons.network_ping_rounded, primary: false, busy: testing, onPressed: testing ? null : _test)),
          const SizedBox(height: 8),
          for (final v in freeVpns)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(children: [
                IconBadge(Icons.vpn_lock_rounded, has.contains(v.name) ? AppColors.green : AppColors.cyan),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text.rich(TextSpan(children: [TextSpan(text: v.name, style: T.title), TextSpan(text: '   Best for: ${v.best}', style: T.small.copyWith(color: AppColors.cyan))])),
                    Text('${v.limit}. ${v.note}', style: T.small),
                  ]),
                ),
                const SizedBox(width: 10),
                _pingPill(_ping[v.name], _ping.containsKey(v.name)),
                const SizedBox(width: 10),
                SizedBox(width: 132, child: has.contains(v.name) ? const Center(child: Text('Installed', style: T.sub)) : GlassButton('Get it', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink(v.site))),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 14),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.volunteer_activism_rounded, AppColors.amber, 'Volunteer servers (VPN Gate)', subtitle: _gate.isEmpty ? (err ?? 'Getting the list…') : '${_gate.length} online now in ${countries.length} countries • no account, no limit',
              trailing: GlassButton('Refresh', icon: Icons.refresh_rounded, primary: false, busy: loading, onPressed: loading ? null : _load)),
          const SizedBox(height: 10),
          Text('Run by volunteers around the world for a university in Japan. Good for opening a blocked site. The volunteer can see which sites you visit, and VPN Gate keeps a log, so do not use it for banking or passwords.', style: T.sub.copyWith(height: 1.45)),
          if (!openVpnReady) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: Text('To connect from here, Satas needs $openVpnPackage, a free OpenVPN app. Without it you can save a server as a file for any OpenVPN app.', style: T.body)),
              const SizedBox(width: 12),
              GlassButton('Get it', icon: Icons.download_rounded, primary: false, busy: adding, onPressed: adding ? null : _add),
            ]),
          ],
          if (countries.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in [null, ...countries])
                ChoiceChip(label: Text(c ?? 'All'), selected: country == c, showCheckmark: false, onSelected: (_) => setState(() => country = c)),
            ]),
            const SizedBox(height: 8),
          ],
          for (final s in l.take(rows))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(flex: 3, child: Text(s.country, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Expanded(flex: 3, child: Text(s.ping == null ? 'Not tested yet' : s.best, style: T.small.copyWith(color: AppColors.cyan))),
                SizedBox(width: 90, child: Text('${s.mbps.round()} Mbps', style: T.sub, textAlign: TextAlign.right)),
                SizedBox(width: 90, child: Text('${s.sessions} people', style: T.sub, textAlign: TextAlign.right)),
                _pingPill(s.ping, s.ping != null || !loading),
                const SizedBox(width: 10),
                SizedBox(width: 118, child: GlassButton(!openVpnReady ? 'Save' : 'Connect', icon: !openVpnReady ? Icons.save_alt_rounded : Icons.power_settings_new_rounded, primary: false, busy: going == s.host, onPressed: going != null ? null : () => _use(s))),
              ]),
            ),
          if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 30), child: Text('Show more (${l.length - rows})')),
        ]),
      ),
    ]);
  }
}
