import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart' show glassInput;
import 'vpn_guide_page.dart';

/// WireGuard VPN that connects from Satas itself, for Proton VPN or any other WireGuard provider.
class VpnPage extends StatefulWidget {
  const VpnPage({super.key});
  @override
  State<VpnPage> createState() => _VpnPageState();
}

class _VpnPageState extends State<VpnPage> with WidgetsBindingObserver {
  Json st = {};
  String? pick; // chosen profile
  bool busy = false;
  Timer? _tick;
  (int, int, DateTime)? _last;
  double down = 0, up = 0;

  List<Json> get list => asJsonList(st['list']);
  bool get on => st['up'] == true;
  bool get alive => on && ((st['handshake'] as num?)?.toInt() ?? 0) > 0;
  Json? get sel => list.where((p) => p['id'] == (on ? st['id'] : pick)).firstOrNull ?? list.firstOrNull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _run();
    } else {
      _tick?.cancel();
    }
  }

  void _run() {
    _tick?.cancel();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  Future<void> _load() async {
    final s = asJson(await PhoneApi.call('vpnState'));
    if (!mounted) return;
    final now = DateTime.now(), rx = ((s['rx'] as num?) ?? 0).toInt(), tx = ((s['tx'] as num?) ?? 0).toInt();
    final l = _last;
    if (l != null && s['up'] == true && rx >= l.$1) {
      final sec = now.difference(l.$3).inMilliseconds / 1000;
      if (sec > 0.5) {
        down = (rx - l.$1) / sec;
        up = (tx - l.$2) / sec;
      }
    } else {
      down = up = 0;
    }
    _last = (rx, tx, now);
    setState(() {
      st = s;
      pick ??= s['last'] as String?;
    });
  }

  Future<void> _toggle() async {
    if (busy) return;
    if (!on && sel == null) return _addSheet();
    setState(() => busy = true);
    try {
      if (on) {
        await PhoneApi.call('vpnDown');
      } else {
        PhoneApi.onExternal?.call();
        final ok = await PhoneApi.call<bool>('vpnUp', {'id': '${sel!['id']}'});
        if (ok != true && mounted) toast(context, 'Android needs your OK to start a VPN');
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not connect: ${errText(e)}');
    }
    await _load();
    if (mounted) setState(() => busy = false);
  }

  Future<void> _switch(String id) async {
    setState(() => pick = id);
    if (!on || st['id'] == id) return;
    setState(() => busy = true);
    try {
      await PhoneApi.call('vpnUp', {'id': id});
    } catch (e) {
      if (mounted) toast(context, 'Could not connect: ${errText(e)}');
    }
    await _load();
    if (mounted) setState(() => busy = false);
  }

  Future<void> _file() async {
    PhoneApi.onExternal?.call();
    try {
      final r = await PhoneApi.call('vpnPick');
      if (r == null || !mounted) return;
      final j = asJson(r);
      setState(() => pick = '${j['id']}');
      toast(context, j['gone'] == true ? 'Added. The file was deleted from your phone because it holds a secret key' : 'Added. Delete the file from Downloads yourself: it holds a secret key');
    } catch (e) {
      if (mounted) toast(context, 'This is not a WireGuard file');
    }
    _load();
  }

  Future<void> _paste() async {
    final n = TextEditingController(), c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Paste WireGuard config'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: n, decoration: glassInput('Name, e.g. Proton Japan')),
          const SizedBox(height: 10),
          TextField(controller: c, maxLines: 7, autocorrect: false, enableSuggestions: false, style: T.small, decoration: glassInput('[Interface]\nPrivateKey = …')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final id = await PhoneApi.call<String>('vpnAdd', {'name': n.text, 'conf': c.text});
      if (mounted) setState(() => pick = id);
    } catch (e) {
      if (mounted) toast(context, 'This is not a WireGuard config');
    }
    _load();
  }

  void _addSheet() => glassSheet<void>(
        context,
        (c) => SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Add a VPN server', style: T.num),
            const SizedBox(height: 8),
            const Text(
              'Proton VPN, free account:\n'
              '1. Sign in at account.protonvpn.com in your browser\n'
              '2. Open Downloads › WireGuard configuration\n'
              '3. Platform: Android. Turn on the ad blocker if your plan has it\n'
              '4. Pick a server, tap Create, then Download\n'
              '5. Come back here and choose that file\n\n'
              'Make one file per country to switch between them. Any other WireGuard provider works too.',
              style: T.sub,
            ),
            const SizedBox(height: 16),
            GlassButton('Open Proton website', icon: Icons.open_in_new_rounded, primary: false, expand: true, onPressed: () => PhoneApi.openLink('https://account.protonvpn.com/downloads')),
            const SizedBox(height: 10),
            GlassButton('Choose the file', icon: Icons.upload_file_rounded, expand: true, onPressed: () {
              Navigator.pop(c);
              _file();
            }),
            const SizedBox(height: 10),
            GlassButton('Paste the text instead', icon: Icons.content_paste_rounded, primary: false, expand: true, onPressed: () {
              Navigator.pop(c);
              _paste();
            }),
          ]),
        ),
      );

  Future<void> _menu(Json p, String v) async {
    if (v == 'del') {
      await PhoneApi.call('vpnRemove', {'id': p['id']});
    } else if (v == 'apps') {
      await _apps(p);
    } else {
      final c = TextEditingController(text: _nm(p['name']));
      final n = await showDialog<String>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('Rename'),
          content: TextField(controller: c, autofocus: true),
          actions: [TextButton(onPressed: () => Navigator.pop(x), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, c.text.trim()), child: const Text('Save'))],
        ),
      );
      if (n != null && n.isNotEmpty) await PhoneApi.call('vpnRename', {'id': p['id'], 'name': n});
    }
    _load();
  }

  /// Split tunnelling: some bank and local apps refuse to work through a VPN.
  Future<void> _apps(Json p) async {
    final apps = asJsonList((await PhoneApi.appLockGet())['all']);
    if (!mounted) return;
    final skip = {...((p['skip'] as List?) ?? const []).map((e) => '$e')};
    await glassSheet<void>(
      context,
      (c) => StatefulBuilder(
        builder: (c, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text('Apps outside the VPN', style: T.num),
          const Text('Ticked apps use your normal internet, e.g. bKash or a bank app.', style: T.sub),
          const SizedBox(height: 10),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final a in apps)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: skip.contains(a['pkg']),
                  title: Text('${a['name']}', style: T.body),
                  onChanged: (v) => set(() => v == true ? skip.add('${a['pkg']}') : skip.remove('${a['pkg']}')),
                ),
            ]),
          ),
        ]),
      ),
    );
    await PhoneApi.call('vpnSkip', {'id': p['id'], 'pkgs': skip.toList()});
    if (on && st['id'] == p['id']) await PhoneApi.call('vpnUp', {'id': p['id']}).catchError((_) => null);
  }

  @override
  Widget build(BuildContext context) {
    final p = sel;
    final since = (st['since'] as num?)?.toInt() ?? 0;
    final color = alive ? AppColors.green : on || busy ? AppColors.amber : AppColors.faint;
    final wait = on && !alive;
    return GlassPage(
      title: 'VPN',
      subtitle: 'WireGuard, connected by Satas itself',
      back: true,
      onRefresh: _load,
      actions: [IconButton(icon: const Icon(Icons.add_rounded, color: AppColors.text), tooltip: 'Add a server', onPressed: _addSheet)],
      children: [
        if (st['other'] == true)
          const Glass(child: Text('Another VPN app is connected now. Connecting here turns that one off.', style: T.sub)),
        Glass(
          tint: alive ? AppColors.green : null,
          padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 18),
          child: Column(children: [
            Jelly(
              child: GestureDetector(
                onTap: _toggle,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOutCubic,
                  width: 148,
                  height: 148,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: 0.14),
                    border: Border.all(color: color.withValues(alpha: 0.75), width: 3),
                    boxShadow: [BoxShadow(color: color.withValues(alpha: alive ? 0.45 : 0.08), blurRadius: alive ? 44 : 14)],
                  ),
                  child: busy ? const Center(child: CircularProgressIndicator()) : Icon(Icons.power_settings_new_rounded, size: 62, color: on ? color : AppColors.text),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(busy ? 'Working…' : alive ? 'Connected' : wait ? 'Waiting for the server' : 'Not connected', style: T.big.copyWith(fontSize: 24)),
            const SizedBox(height: 4),
            Text(
              wait && since > 0 && DateTime.now().millisecondsSinceEpoch - since > 12000
                  ? 'No answer yet. The config may have expired, or this network blocks it. Try another server.'
                  : p == null ? 'Add a server file first' : '${_nm(p['name'])}${alive ? ' · ${fmtDuration(Duration(milliseconds: DateTime.now().millisecondsSinceEpoch - since))}' : ''}',
              style: T.sub,
              textAlign: TextAlign.center,
            ),
            if (on) ...[
              const SizedBox(height: 20),
              Row(children: [
                Expanded(child: Stat('Download', '${fmtBytes(down.round())}/s', color: AppColors.cyan, align: CrossAxisAlignment.center)),
                Expanded(child: Stat('Upload', '${fmtBytes(up.round())}/s', color: AppColors.violet, align: CrossAxisAlignment.center)),
                Expanded(child: Stat('Total', fmtBytes(((st['rx'] as num) + (st['tx'] as num)).toInt()), align: CrossAxisAlignment.center)),
              ]),
            ],
          ]),
        ),
        const SectionLabel('Servers'),
        if (list.isEmpty)
          EmptyHint(Icons.vpn_lock_rounded, 'No server yet', 'A VPN needs a server to connect to. Proton gives free ones: you make a small file on their website and add it here once.',
              action: GlassButton('Add a server', icon: Icons.add_rounded, onPressed: _addSheet)),
        for (final s in list)
          Glass(
            onTap: () => _switch('${s['id']}'),
            tint: p?['id'] == s['id'] ? AppColors.cyan : null,
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            child: Row(children: [
              IconBadge(p?['id'] == s['id'] ? Icons.check_rounded : Icons.public_rounded, p?['id'] == s['id'] ? AppColors.cyan : AppColors.violet),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_nm(s['name']), style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${s['server'] ?? ''}${(s['skip'] as List).isEmpty ? '' : ' · ${(s['skip'] as List).length} apps outside'}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, color: AppColors.sub),
                onSelected: (v) => _menu(s, v),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'apps', child: Text('Apps outside the VPN')),
                  PopupMenuItem(value: 'name', child: Text('Rename')),
                  PopupMenuItem(value: 'del', child: Text('Remove')),
                ],
              ),
            ]),
          ),
        Glass(
          tint: AppColors.violet,
          onTap: () => SubPage.open(context, const VpnGuidePage()),
          child: Row(children: [
            IconBadge(Icons.explore_rounded, AppColors.violet),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Free VPNs compared', style: T.title),
                Text('Which one is good for what, and how to add one here', style: T.small),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.sub),
          ]),
        ),
        if (list.isNotEmpty)
          Glass(
            onTap: () => PhoneApi.call('vpnSettings'),
            child: const Row(children: [
              IconBadge(Icons.gpp_good_rounded, AppColors.amber),
              SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Kill switch', style: T.title),
                  Text('In Android settings tap the gear next to Satas, then turn on "Always-on VPN" and "Block connections without VPN".', style: T.sub),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.faint),
            ]),
          ),
        const Text('Your keys stay encrypted on this phone. The VPN company can still see when you connect. There is also a Satas VPN button for the quick settings panel.', style: T.small, textAlign: TextAlign.center),
      ],
    );
  }
}

/// Old servers kept the file name: "wg-JP-FREE-33.conf.txt" → "wg-JP-FREE-33".
String _nm(Object? n) => '${n ?? ''}'.replaceAll(RegExp(r'(\.conf)?(\.txt)?$', caseSensitive: false), '');
