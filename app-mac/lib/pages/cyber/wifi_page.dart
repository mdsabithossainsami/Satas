import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/paths.dart' show documentsDir, which;
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/lab.dart';
import '../../win/cyber/nmap_recipes.dart';
import '../../win/cyber/tools.dart';
import '../../win/cyber/watch.dart';
import '../../win/ps.dart' show startApart;

/// Wi-Fi watch: guard alerts + known devices, Nmap scans and live traffic (Wireshark / tshark).
class WifiWatchPage extends StatefulWidget {
  final int start;
  final String? ip; // look at this one device
  const WifiWatchPage({super.key, this.start = 0, this.ip});
  @override
  State<WifiWatchPage> createState() => _WifiWatchPageState();
}

// Nmap results stay while Satas is open.
List<NmapHost>? _lastScan;
String _lastCmd = '';
final _scanLog = <String>[];

class _WifiWatchPageState extends State<WifiWatchPage> {
  late int view = widget.start;
  bool busy = false;
  String? say;
  Map<String, dynamic> guard = guardData();

  // nmap
  int profile = 1;
  final target = TextEditingController();
  final custom = TextEditingController(text: '-T4 -sV --top-ports 200');
  Process? scanProc;
  bool scanning = false;
  bool needAdmin = false;
  NmapRecipe? recipe;
  String rGroup = nmapGroups.first, rq = '';

  // capture
  List<CapIface>? ifaces;
  String? iface;
  LiveCapture? cap;
  bool saveFile = false;
  final capFilter = TextEditingController();
  Timer? clock;

  @override
  void initState() {
    super.initState();
    final n = _net();
    target.text = n['me'] == null ? '192.168.0.0/24' : '${_subnet('${n['me']}', (n['prefix'] as num?)?.toInt() ?? 24)}';
    if (widget.ip != null) {
      target.text = widget.ip!;
      profile = 2;
    }
    _refreshGuard();
    captureInterfaces().then((l) {
      if (!mounted) return;
      setState(() {
        ifaces = l;
        iface = (l.where((i) => RegExp(r'wi-?fi|wlan|wireless', caseSensitive: false).hasMatch(i.name)).firstOrNull ?? l.where((i) => RegExp(r'ethernet', caseSensitive: false).hasMatch(i.name)).firstOrNull ?? l.firstOrNull)?.id;
      });
    });
  }

  @override
  void dispose() {
    scanProc?.kill();
    cap?.stop();
    clock?.cancel();
    super.dispose();
  }

  Map<String, dynamic> _net() => ((guard['nets'] as Map?)?[guard['current']] as Map?)?.cast<String, dynamic>() ?? {};

  String _subnet(String ip, int prefix) {
    final r = subnetInfo('$ip/$prefix');
    return r.first.$2;
  }

  Future<void> _refreshGuard() async {
    setState(() => busy = true);
    try {
      await guardTick(notify: false);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      guard = guardData();
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Wi-Fi watch',
      subtitle: 'Who is on your network, and what goes in and out',
      back: true,
      loading: busy || scanning,
      children: [
        Segmented(options: const ['Guard', 'Devices (Nmap)', 'Live traffic (Wireshark)', 'Tools'], selected: view, onChanged: (i) => setState(() => view = i)),
        ...switch (view) { 0 => _guard(), 1 => _nmap(), 2 => _traffic(), _ => _tools() },
      ],
    );
  }

  // ---------------------------------------------------------------- guard
  List<Widget> _guard() {
    final n = _net();
    final devs = ((n['devices'] as Map?) ?? {}).cast<String, dynamic>();
    final alerts = (guard['alerts'] as List? ?? []).whereType<Map>().toList();
    final on = Store.flagOf('guard_on', def: true);
    final list = devs.entries.toList()..sort((a, b) => '${(b.value as Map)['last']}'.compareTo('${(a.value as Map)['last']}'));
    final recent = list.where((e) => DateTime.now().difference(DateTime.tryParse('${(e.value as Map)['last']}') ?? DateTime(2000)).inMinutes < 15).length;
    return [
      Glass(
        tint: on ? AppColors.green : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.wifi_tethering_error_rounded, on ? AppColors.green : AppColors.sub, 'Wi-Fi guard is ${on ? 'on' : 'off'}',
              subtitle: '${guard['current'] ?? 'Not connected'}${n['auth'] != null ? ' • ${n['auth']}' : ''}${n['gw'] != null ? ' • router ${n['gw']} (${n['gwMac'] ?? '?'})' : ''}'),
          const SizedBox(height: 6),
          Text('Every 2 minutes (in the background recorder) it checks: the router\'s hardware address did not change (ARP spoofing), '
              'no fake copy of your Wi-Fi with weaker security is nearby (evil twin), and which new devices joined. Only reads; works offline.', style: T.sub),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: on,
            onChanged: (v) => setState(() => Store.setFlag('guard_on', v)),
            title: const Text('Watch my network in the background'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: Store.flagOf('guard_alerts', def: true),
            onChanged: (v) => setState(() => Store.setFlag('guard_alerts', v)),
            title: const Text('Show a notification when something changes'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: Store.flagOf('guard_nmap'),
            onChanged: nmapExe() == null ? null : (v) => setState(() => Store.setFlag('guard_nmap', v)),
            title: const Text('Also sweep with Nmap every 20 minutes'),
            subtitle: Text(nmapExe() == null ? 'Install Nmap first (Tools tab)' : 'Finds quiet devices the Mac has not talked to (sends a quick ARP ping to each address)', style: T.small),
          ),
          Wrap(spacing: 10, children: [GlassButton('Check now', icon: Icons.radar_rounded, busy: busy, onPressed: busy ? null : _refreshGuard)]),
        ]),
      ),
      BigStats([('Known devices', '${devs.length}', AppColors.cyan), ('Seen last 15 min', '$recent', AppColors.green), ('Alerts', '${alerts.length}', alerts.isEmpty ? AppColors.green : AppColors.amber)]),
      if (alerts.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.notifications_active_rounded, AppColors.amber, 'Alerts',
                trailing: TextButton(
                    onPressed: () {
                      guard['alerts'] = [];
                      saveGuard(guard);
                      setState(() {});
                    },
                    child: const Text('Clear'))),
            for (final a in alerts.take(60))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.circle, size: 10, color: '${a['text']}'.startsWith('New device') ? AppColors.cyan : AppColors.red),
                title: Text('${a['text']}', style: T.body),
                subtitle: Text('${DateTime.tryParse('${a['t']}')?.toLocal().toString().substring(0, 16)} • ${a['net']}', style: T.small),
              ),
          ]),
        ),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          ListTile(title: Text('Devices seen on ${guard['current'] ?? 'this network'}', style: T.title), subtitle: Text('Name them so strangers stand out', style: T.sub)),
          for (final e in list)
            ListTile(
              leading: Icon(isRandomMac(e.key) ? Icons.smartphone_rounded : (e.key == n['gwMac'] ? Icons.router_rounded : Icons.devices_other_rounded), color: AppColors.cyan),
              title: Text(
                  '${(e.value as Map)['label'] ?? ((e.value as Map)['name'] ?? '').toString().ifBlank((e.value as Map)['vendor'] ?? '').ifBlank(e.key == n['gwMac'] ? 'Your router' : isRandomMac(e.key) ? 'Phone or laptop (private MAC)' : 'Unknown device')}',
                  style: T.title),
              subtitle: Text(
                  '${(e.value as Map)['ip']} • ${e.key}${(e.value as Map)['vendor'].toString().isNotEmpty ? ' • ${(e.value as Map)['vendor']}' : ''}\nFirst seen ${_d((e.value as Map)['first'])} • last ${_d((e.value as Map)['last'])}',
                  style: T.small),
              isThreeLine: true,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: 'Name it', icon: const Icon(Icons.edit_rounded, size: 18), onPressed: () => _label(e.key)),
                IconButton(
                    tooltip: 'Scan this device with Nmap',
                    icon: const Icon(Icons.radar_rounded, size: 18),
                    onPressed: nmapExe() == null
                        ? null
                        : () {
                            setState(() {
                              view = 1;
                              profile = 2;
                              target.text = '${(e.value as Map)['ip']}';
                            });
                          }),
              ]),
            ),
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Nothing yet. Press "Check now".')),
        ]),
      ),
    ];
  }

  String _d(Object? v) => DateTime.tryParse('$v')?.toLocal().toString().substring(0, 16) ?? '—';

  Future<void> _label(String mac) async {
    final c = TextEditingController(text: '${(((_net()['devices'] as Map?) ?? {})[mac] as Map?)?['label'] ?? ''}');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name this device'),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. My phone, TV, Mum\'s laptop')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save'))],
      ),
    );
    if (v == null) return;
    final d = guardData();
    final dev = (((d['nets'] as Map)[d['current']] as Map)['devices'] as Map)[mac] as Map;
    v.isEmpty ? dev.remove('label') : dev['label'] = v;
    saveGuard(d);
    setState(() => guard = d);
  }

  // ---------------------------------------------------------------- nmap
  static const _profiles = [
    ('Who is online', 'Lists every device that answers (ARP ping, a few seconds)', ['-sn', '-T4']),
    ('Devices + open doors', 'Every device and its 100 most common open ports', ['-T4', '-F', '--open']),
    ('One device, deep look', 'Software versions on the top 1000 ports + OS guess', ['-T4', '-sV', '-O', '--osscan-guess', '--top-ports', '1000']),
    ('Known weak spots (safe scripts)', 'Runs Nmap\'s "vuln" checks that are marked safe', ['-T4', '-sV', '--script', 'vuln and safe']),
    ('My own options', 'Type any Nmap options below', <String>[]),
  ];

  Future<void> _scan({bool admin = false}) async {
    final t = recipe?.target == 'none' ? '' : target.text.trim();
    if ((t.isEmpty && recipe?.target != 'none') || RegExp(r'[;&|`$<>]').hasMatch(t)) return;
    admin = admin || (profile == 4 && recipe?.admin == true);
    final args = [
      ...(profile == 4 ? splitArgs(custom.text.trim()).where((a) => !RegExp(r'[;&|`$<>]').hasMatch(a) && !a.startsWith('-o') && !a.startsWith('--script-args-file')) : _profiles[profile].$3),
      ...t.split(RegExp(r'\s+')).where((x) => x.isNotEmpty),
    ];
    setState(() {
      scanning = true;
      needAdmin = false;
      _scanLog.clear();
      _lastCmd = 'nmap ${joinArgs(args)}${admin ? '   (as admin)' : ''}';
    });
    try {
      final r = await nmapScan(args, asAdmin: admin, started: (p) => scanProc = p, onLine: (l) {
        if (l.trim().isEmpty) return;
        _scanLog.add(l);
        if (l.contains('requires root') || l.contains('privileged') || l.contains('dnet: Failed')) needAdmin = true;
        if (mounted) setState(() {});
      });
      _lastScan = r;
      if (profile <= 1) {
        // Feed the guard so these devices are remembered.
        await guardTick(notify: false, extra: [for (final h in r) if (h.mac.isNotEmpty) {'ip': h.ip, 'mac': h.mac, 'name': h.name}]);
        guard = guardData();
      }
    } catch (e) {
      _scanLog.add('$e');
    }
    if (mounted) setState(() => scanning = false);
  }

  List<Widget> _nmap() {
    if (nmapExe() == null) return [_installCard('Nmap', 'The classic network scanner. Shows every device, open port, software version and OS.', installNmap)];
    final hosts = _lastScan;
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.radar_rounded, AppColors.cyan, 'Scan with Nmap', subtitle: 'Only scan your own network and devices. Scanning other people\'s networks can be illegal.'),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < _profiles.length; i++)
              ChoiceChip(label: Text(_profiles[i].$1), selected: profile == i && (i < 4 || recipe == null), onSelected: (_) => setState(() {
                      profile = i;
                      recipe = null;
                    })),
          ]),
          const SizedBox(height: 6),
          Text(recipe != null && profile == 4 ? '${recipe!.name}: ${recipe!.what}' : _profiles[profile].$2, style: T.sub),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: target, decoration: const InputDecoration(labelText: 'Target (address, range like 192.168.0.0/24, or name)'))),
            const SizedBox(width: 12),
            scanning
                ? GlassButton('Stop', icon: Icons.stop_rounded, primary: false, onPressed: () {
                    scanProc?.kill();
                    setState(() => scanning = false);
                  })
                : GlassButton(profile == 4 && recipe?.admin == true ? 'Scan (admin)' : 'Scan', icon: Icons.play_arrow_rounded, onPressed: _scan),
          ]),
          if (profile == 4) ...[const SizedBox(height: 8), TextField(controller: custom, style: const TextStyle(fontFamily: 'monospace'), decoration: const InputDecoration(labelText: 'Nmap options'))],
          if (_lastCmd.isNotEmpty) ...[const SizedBox(height: 10), SelectableText(_lastCmd, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5))],
          if (needAdmin && !scanning)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(child: Text('This scan needs administrator rights (raw packets for OS detection).', style: T.sub.copyWith(color: AppColors.amber))),
                GlassButton('Run as admin', icon: Icons.admin_panel_settings_rounded, primary: false, onPressed: () => _scan(admin: true)),
              ]),
            ),
        ]),
      ),
      _library(),
      if (scanning || _scanLog.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(scanning ? 'Nmap is working…' : 'Nmap said', style: T.title),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(_scanLog.takeLast(80).join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
              ),
            ),
          ]),
        ),
      if (hosts != null && !scanning) ...[
        BigStats([('Devices found', '${hosts.where((h) => h.state != 'down').length}', AppColors.cyan), ('Open ports', '${hosts.fold<int>(0, (a, h) => a + h.ports.where((p) => p.state == 'open').length)}', AppColors.amber)]),
        for (final h in hosts.where((h) => h.state != 'down')) _hostCard(h),
      ],
    ];
  }


  void _useRecipe(NmapRecipe r) {
    setState(() {
      recipe = r;
      profile = 4;
      custom.text = joinArgs(r.args);
      final n = _net();
      final net = n['me'] == null ? null : _subnet('${n['me']}', (n['prefix'] as num?)?.toInt() ?? 24);
      if (r.target == 'net' && net != null && !target.text.contains('/')) target.text = net;
      if (r.target == 'host' && target.text.contains('/')) target.text = '${n['gw'] ?? ''}';
      if (r.target == 'site' && RegExp(r'^[\d./]+$').hasMatch(target.text)) target.text = 'example.com';
    });
  }

  Widget _library() {
    final q = rq.toLowerCase();
    final list = nmapRecipes.where((r) => q.isEmpty ? r.group == rGroup : '${r.name} ${r.what} ${r.learn} ${r.args.join(' ')}'.toLowerCase().contains(q)).toList();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.auto_awesome_motion_rounded, AppColors.violet, 'Nmap shortcuts (${nmapRecipes.length})',
            subtitle: 'Pick one: Satas fills in the command, you press Scan. Each says what it does and what you learn.'),
        const SizedBox(height: 10),
        TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search (e.g. camera, smb, ssl, udp, firewall)', isDense: true),
          onChanged: (v) => setState(() => rq = v),
        ),
        const SizedBox(height: 10),
        if (q.isEmpty)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final g in nmapGroups) ChoiceChip(label: Text(g), selected: rGroup == g, onSelected: (_) => setState(() => rGroup = g)),
          ]),
        const SizedBox(height: 8),
        AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(children: [
            for (final r in list)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _useRecipe(r),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: Colors.white.withValues(alpha: recipe == r ? 0.12 : 0.04),
                        border: Border.all(color: recipe == r ? AppColors.cyan.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(r.name, style: T.title)),
                          if (r.admin) Pill('admin', AppColors.amber),
                          if (r.slow) ...[const SizedBox(width: 6), Pill('slow', AppColors.violet)],
                          const SizedBox(width: 6),
                          Pill(switch (r.target) { 'net' => 'whole network', 'site' => 'website', 'none' => 'no target', _ => 'one device' }, AppColors.cyan),
                        ]),
                        const SizedBox(height: 4),
                        SelectableText('nmap ${joinArgs(r.args)}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: AppColors.green)),
                        const SizedBox(height: 4),
                        Text(r.what, style: T.body),
                        Text('You learn: ${r.learn}', style: T.small),
                      ]),
                    ),
                  ),
                ),
              ),
            if (list.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('Nothing matches.', style: T.sub)),
          ]),
        ),
      ]),
    );
  }

  Widget _hostCard(NmapHost h) {
    final open = h.ports.where((p) => p.state == 'open').toList();
    final risky = open.where((p) => {21, 23, 445, 3389, 5900, 2375, 6379, 27017, 9200, 11211, 7547, 5555, 1433, 3306}.contains(p.port)).toList();
    return Glass(
      tint: risky.isNotEmpty ? AppColors.amber : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(Icons.devices_rounded, risky.isNotEmpty ? AppColors.amber : AppColors.cyan, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${h.ip}${h.name.isNotEmpty ? '  •  ${h.name}' : ''}', style: T.title),
              Text([if (h.mac.isNotEmpty) h.mac, if (h.vendor.isNotEmpty) h.vendor, if (h.os.isNotEmpty) '${h.os} (${h.osAcc}% sure)', if (h.latency != null) '${h.latency!.toStringAsFixed(1)} ms'].join('  •  '),
                  style: T.sub),
            ]),
          ),
          IconButton(
              tooltip: 'Deep scan this one',
              icon: const Icon(Icons.manage_search_rounded),
              onPressed: () => setState(() {
                    profile = 2;
                    target.text = h.ip;
                  })),
        ]),
        if (open.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final p in open)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  SizedBox(width: 90, child: Text('${p.port}/${p.proto}', style: T.num.copyWith(fontSize: 15, color: risky.contains(p) ? AppColors.amber : null))),
                  Expanded(child: Text(p.what.isEmpty ? (commonPorts[p.port] ?? '?') : '${p.what}${commonPorts[p.port] != null ? '  (${commonPorts[p.port]})' : ''}', style: T.body)),
                ]),
                for (final s in p.scripts) Padding(padding: const EdgeInsets.only(left: 90), child: SelectableText(s, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5))),
              ]),
            ),
          if (risky.isNotEmpty) Text('Amber ports are often attacked when open. Close them in the device settings if you do not use them.', style: T.small),
        ],
      ]),
    );
  }

  // ---------------------------------------------------------------- live traffic
  Future<void> _startCap() async {
    if (iface == null) return;
    String? file;
    if (saveFile) {
      final dir = Directory('$documentsDir/Satas captures')..createSync(recursive: true);
      file = '${dir.path}/capture_${DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first}.pcapng';
    }
    final c = LiveCapture();
    try {
      await c.start(iface!, saveTo: file, filter: capFilter.text, onChange: () => mounted ? setState(() {}) : null);
      setState(() => cap = c);
      clock = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _stopCap() async {
    await cap?.stop();
    clock?.cancel();
    setState(() {});
  }

  List<Widget> _traffic() {
    if (tsharkExe() == null) {
      return [
        _installCard('Wireshark', 'Records network traffic so you can see which sites and devices are talking.', installWireshark),
        _pktmonCard(),
      ];
    }
    final s = cap?.stats;
    final running = cap?.running == true;
    final secs = s == null ? 0 : DateTime.now().difference(s.started).inSeconds;
    List<MapEntry<String, int>> top(Map<String, int> m, [int n = 25]) => (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(n).toList();
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.graphic_eq_rounded, running ? AppColors.green : AppColors.cyan, running ? 'Recording… ${fmtDuration(Duration(seconds: secs))}' : 'Live traffic',
              subtitle: 'Uses Wireshark\'s tshark. On Wi-Fi you see this Mac\'s own traffic plus what other devices shout to everyone (names, discovery). '
                  'Other devices\' private traffic is not visible; that needs a router-side capture.'),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: iface,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Network adapter'),
                items: [for (final i in ifaces ?? <CapIface>[]) DropdownMenuItem(value: i.id, child: Text(i.name, overflow: TextOverflow.ellipsis))],
                onChanged: running ? null : (v) => setState(() => iface = v),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(width: 240, child: TextField(controller: capFilter, enabled: !running, decoration: const InputDecoration(labelText: 'Capture filter (optional)', hintText: 'e.g. port 53'))),
          ]),
          Row(children: [
            Checkbox(value: saveFile, onChanged: running ? null : (v) => setState(() => saveFile = v ?? false)),
            Expanded(child: Text('Also save a .pcapng file (Documents › Satas captures) to open in Wireshark', style: T.sub)),
          ]),
          Wrap(spacing: 10, runSpacing: 10, children: [
            running
                ? GlassButton('Stop', icon: Icons.stop_rounded, onPressed: _stopCap)
                : GlassButton('Start recording', icon: Icons.fiber_manual_record_rounded, onPressed: ifaces == null || iface == null ? null : _startCap),
            if (cap?.file != null && !running && wiresharkExe() != null) GlassButton('Open in Wireshark', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => startApart(wiresharkExe()!, [cap!.file!])),
            if (wiresharkExe() != null) GlassButton('Open Wireshark', icon: Icons.launch_rounded, primary: false, onPressed: () => startApart(wiresharkExe()!)),
          ]),
          if (cap?.error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(cap!.error!, style: T.sub.copyWith(color: AppColors.red))),
          if (!npcapOk()) _allowCard(),
        ]),
      ),
      if (s != null) ...[
        BigStats([
          ('Packets', '${s.packets}', AppColors.cyan),
          ('Data', fmtBytes(s.bytes), AppColors.blue),
          ('Speed', secs > 0 ? fmtSpeed(s.bytes / secs) : '—', AppColors.green),
          ('Sites looked up', '${s.dns.length}', AppColors.violet),
        ]),
        if (s.http.isNotEmpty)
          Glass(
            tint: AppColors.red,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.no_encryption_rounded, AppColors.red, 'Not encrypted (plain HTTP)', subtitle: 'Anyone on this Wi-Fi could read these. Never type passwords on them.'),
              for (final e in top(s.http)) Text('${e.key}  ×${e.value}', style: T.body),
            ]),
          ),
        _topCard(Icons.lock_rounded, AppColors.green, 'HTTPS sites (name from the TLS hello)', top(s.sni)),
        _topCard(Icons.dns_rounded, AppColors.violet, 'Names looked up (DNS)', top(s.dns)),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.swap_vert_rounded, AppColors.cyan, 'Busiest addresses'),
            const SizedBox(height: 6),
            for (final e in (s.talkers.entries.toList()..sort((a, b) => b.value[1].compareTo(a.value[1]))).take(20))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(child: Text('${e.key}${s.ipName[e.key] != null ? '  (${s.ipName[e.key]})' : ''}${s.names[e.key] != null ? '  • ${s.names[e.key]}' : ''}', style: T.body)),
                  Text('${fmtBytes(e.value[1])} • ${e.value[0]} pkts', style: T.sub),
                ]),
              ),
          ]),
        ),
        if (s.names.isNotEmpty)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.campaign_rounded, AppColors.amber, 'Devices announcing their names', subtitle: 'Heard from DHCP, NetBIOS and mDNS broadcasts'),
              for (final e in s.names.entries) Text('${e.key}  →  ${e.value}', style: T.body),
            ]),
          ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.pie_chart_rounded, AppColors.blue, 'Protocols'),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final e in top(s.protos, 30)) Pill('${e.key} ${e.value}', AppColors.blue)]),
          ]),
        ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Last packets', style: T.title),
            const SizedBox(height: 6),
            SelectableText(s.recent.takeLast(40).join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
          ]),
        ),
      ],
    ];
  }

  Widget _topCard(IconData i, Color c, String title, List<MapEntry<String, int>> l) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(i, c, title),
          const SizedBox(height: 6),
          if (l.isEmpty) Text('Nothing yet', style: T.sub),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final e in l) Pill('${e.key}  ×${e.value}', c)]),
        ]),
      );

  /// Wireshark is there, but macOS does not let this account record yet.
  Widget _allowCard() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          Expanded(child: Text(say ?? 'macOS does not let your account record traffic yet. Satas can allow it for Wireshark\'s small recorder only.', style: T.sub.copyWith(color: AppColors.amber))),
          const SizedBox(width: 12),
          GlassButton('Allow recording', icon: Icons.lock_open_rounded, primary: false, busy: busy, onPressed: busy
              ? null
              : () async {
                  setState(() => busy = true);
                  final r = await allowCapture();
                  if (!mounted) return;
                  setState(() {
                    busy = false;
                    say = r == 'ok' ? null : r;
                  });
                }),
        ]),
      );

  Widget _pktmonCard() {
    var secs = 30;
    return StatefulBuilder(
      builder: (ctx, set) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.fiber_smart_record_rounded, AppColors.violet, 'No Wireshark? Record with tcpdump', subtitle: 'Saves a .pcap file you can open later in any packet viewer. Asks for your password.'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [for (final s in [15, 30, 60, 120]) ChoiceChip(label: Text('$s s'), selected: secs == s, onSelected: (_) => set(() => secs = s))]),
          const SizedBox(height: 8),
          GlassButton('Record $secs seconds', icon: Icons.fiber_manual_record_rounded, busy: busy, onPressed: () async {
            final dir = Directory('$documentsDir/Satas captures')..createSync(recursive: true);
            final f = '${dir.path}/traffic_${DateTime.now().millisecondsSinceEpoch}.pcap';
            setState(() => busy = true);
            final r = await rootCapture(f, secs);
            if (!mounted) return;
            setState(() => busy = false);
            toast(context, r.$1 ? 'Saved to $f' : 'Not saved: ${r.$2}');
          }),
        ]),
      ),
    );
  }

  // ---------------------------------------------------------------- tools
  Widget _installCard(String name, String what, Future<String> Function(void Function(String)) install) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.download_for_offline_rounded, AppColors.amber, '$name is not installed', subtitle: what),
          const SizedBox(height: 10),
          if (say != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(say!, style: T.sub)),
          GlassButton('Install $name', icon: Icons.download_rounded, busy: busy, onPressed: busy
              ? null
              : () async {
                  setState(() => busy = true);
                  final r = await install((m) => mounted ? setState(() => say = m) : null);
                  if (!mounted) return;
                  setState(() {
                    busy = false;
                    say = r == 'ok' ? '$name installed.' : r;
                  });
                }),
        ]),
      );

  List<Widget> _tools() {
    Widget row(String name, String? path, String what) => ListTile(
          leading: Icon(path != null ? Icons.check_circle_rounded : Icons.cancel_rounded, color: path != null ? AppColors.green : AppColors.red),
          title: Text(name, style: T.title),
          subtitle: Text(path ?? what, style: T.sub),
        );
    return [
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          row('Nmap', nmapExe(), 'Not installed • nmap.org'),
          row('Wireshark (tshark, dumpcap)', tsharkExe(), 'Not installed • wireshark.org'),
          row('Right to record traffic', npcapOk() ? 'Yes' : null, 'Not yet (Live traffic tab, "Allow recording")'),
          row('tcpdump', which('tcpdump'), 'Not installed • only needed without Wireshark'),
        ]),
      ),
      if (nmapExe() == null) _installCard('Nmap', 'Network scanner. It comes from Homebrew, the free store for such programs.', installNmap),
      if (tsharkExe() == null) _installCard('Wireshark', 'Traffic recorder and viewer.', installWireshark),
      Text('Both come from Homebrew, which checks every package before it is installed. Or get them from nmap.org and wireshark.org.', style: T.small),
    ];
  }
}

extension _S on String {
  String ifBlank(Object d) => trim().isEmpty ? '$d' : this;
}

extension _L<T> on List<T> {
  Iterable<T> takeLast(int n) => length <= n ? this : sublist(length - n);
}
