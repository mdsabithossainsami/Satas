import '../core/keep.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/speed_test.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import 'dns_page.dart';
import '../ui/theme.dart';
import '../ui/summary.dart';
import '../win/datalog.dart';
import '../win/net.dart';
import '../win/net_live.dart';
import 'cyber/people_page.dart';
import '../win/wifi_log.dart';
import 'data_page.dart';
import 'network_parts.dart';

/// Network in detail: live speed, Wi-Fi, adapters, ping, trace, speed test, devices, apps online.
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key});
  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> with PartsAware {
  final live = LiveNet();
  NetInfo? info = Keep.get<NetInfo>('net_info') ?? NetInfo.fromJson(Keep.get<Map<String, dynamic>>('net_info_disk'));
  String? err;
  bool busy = true;
  int view = 0; // one of [_views]
  static const _views = ['Data used', 'Wi-Fi', 'Devices', 'Who sees what', 'Ping & speed', 'Apps online', 'Details'];
  bool _appsFresh = false;
  String? wifiName = Keep.get('wifi_name');
  num today = 0, month = 0;
  Timer? wifiTimer;

  // ping
  PingRun? ping;
  final pingHost = TextEditingController();
  final trace = <String>[];
  bool tracing = false;
  // speed
  final speed = SpeedTest();
  ServerInfo? pub;
  bool pubBusy = false;
  // devices
  List<LanDevice>? lan;
  double lanProgress = -1;
  // apps
  List<Map<String, dynamic>>? conns = Keep.get('net_conns'), ports = Keep.get('net_ports');
  bool appsBusy = false;
  final dns = <String, int?>{};

  @override
  void initState() {
    super.initState();
    live.start();
    live.addListener(_redraw);
    speed.addListener(_redraw);
    _load();
    wifiTimer = Timer.periodic(const Duration(seconds: 20), (_) => _load(quiet: true));
    _used();
  }

  /// Data used today and in 30 days, from the saved days.
  Future<void> _used() async {
    num sum(int d) => DataLog.range(d).nets.fold<num>(0, (a, b) => a + ((b['bytes'] as num?) ?? 0));
    today = sum(1);
    month = sum(30);
    final old = DataLog.lastSync == null || DateTime.now().difference(DataLog.lastSync!).inMinutes > 10;
    if (old && !DataLog.empty) {
      await DataLog.sync(3).catchError((_) => 0);
      today = sum(1);
      month = sum(30);
    }
    if (mounted) setState(() {});
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    wifiTimer?.cancel();
    live.dispose();
    ping?.dispose();
    speed.cancel();
    speed.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => busy = true);
    try {
      final i = await NetInfo.load();
      Keep.put('net_info', i);
      Keep.put('net_info_disk', i.toJson(), disk: true);
      final onWifi = i.adapters.any((a) => a['status'] == 'Up' && '${a['media']}'.contains('802.11'));
      final name = i.wifi['SSID'] ?? (onWifi ? await WifiLog.current() : null);
      Keep.put('wifi_name', name);
      if (mounted) setState(() { info = i; err = null; wifiName = name; });
    } catch (e) {
      if (mounted && !quiet) setState(() => err = errText(e));
    }
    if (mounted && !quiet) setState(() => busy = false);
  }

  Map<String, dynamic>? get main => info?.adapters.where((a) => a['status'] == 'Up' && (a['gateway'] as List?)?.isNotEmpty == true).firstOrNull;
  String? get gateway => (main?['gateway'] as List?)?.firstOrNull as String?;
  String? get myIp => ((main?['ipv4'] as List?)?.firstOrNull as String?)?.split('/').first;

  @override
  Widget build(BuildContext context) {
    final w = info?.wifi ?? {};
    final connected = w['State'] == 'connected';
    final view = Parts.view('Network', _views, this.view);
    return GlassPage(
      parts: 'Network',
      loading: (busy && info != null) || appsBusy,
      title: 'Network',
      subtitle: wifiName != null ? 'Wi-Fi • $wifiName${connected ? ' • ${w['Signal']}' : ''}' : (main != null ? '${main!['name']} • ${main!['speed']}' : 'Speed, Wi-Fi, ping, devices and apps'),
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again')],
      children: [
        Part('Speed and data now', BigStats([
          ('Download now', fmtSpeed(live.down), AppColors.cyan),
          ('Upload now', fmtSpeed(live.up), AppColors.violet),
          ('Used today', fmtBytes(today), AppColors.green),
          ('Used in 30 days', fmtBytes(month), AppColors.amber),
        ])),
        Part('Last 2 minutes', Glass(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(children: [
            const Text('Last 2 minutes', style: T.small),
            const SizedBox(width: 16),
            Expanded(child: Sparkline(series: [live.downHist, live.upHist], colors: [AppColors.cyan, AppColors.violet], height: 40, capacity: 120)),
            const SizedBox(width: 16),
            _key(AppColors.cyan, 'down'),
            const SizedBox(width: 10),
            _key(AppColors.violet, 'up'),
          ]),
        )),
        Part('Who is on my Wi-Fi', PeopleBar(back: () => setState(() {}))),
        PartTabs(
          'Network',
          options: _views,
          selected: view,
          onChanged: (i) => setState(() => this.view = i),
        ),
        Loader(busy: busy && info == null, error: info == null ? err : null, retry: _load),
        ...switch (view) {
          0 => [const DataPage(embedded: true)],
          1 => [WifiView(key: ValueKey(wifiName), current: wifiName, info: info, myIp: myIp, gateway: gateway, openDevices: () => setState(() => this.view = 2))],
          3 => [const PrivacyView()],
          2 => info == null ? <Widget>[] : _devices(),
          4 => _pingSpeed(),
          5 => _apps(),
          _ => info == null ? <Widget>[] : _connection(),
        },
        Part('Summary', _summary()),
      ],
    );
  }

  Widget _key(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 10, height: 3, color: c), const SizedBox(width: 5), Text(t, style: T.small)]);

  Widget _summary() {
    final s = wifiName == null ? null : WifiLog.savedBefore()[wifiName];
    final safe = s == null ? 0 : wifiSafety(s.$1, s.$2).$1;
    final people = wifiName == null ? null : WifiLog.peopleOf(wifiName!).lastOrNull;
    final nets = DataLog.range(30).nets.where((n) => n['name'] != null).toList();
    final days = DataLog.range(30).days.length;
    return SummaryCard(numbers: [
      if (wifiName != null) ('Connected to', wifiName!),
      if (safe > 0) ('Wi-Fi safety', '$safe%'),
      if (people != null) ('Devices on it', '${people.$2}'),
      ('Data today', fmtBytes(today)),
      ('Data in 30 days', fmtBytes(month)),
    ], lines: [
      if (days > 1) 'On average ${fmtBytes(month / days)} a day.',
      if (nets.length > 1) 'Most data went through ${nets.first['name']} (${fmtBytes((nets.first['bytes'] as num?) ?? 0)} in 30 days).',
      if (safe > 0 && safe < 45) 'This Wi-Fi protects badly. Use a VPN for anything private.',
    ]);
  }

  // ---------- Connection ----------
  List<Widget> _connection() {
    final w = info!.wifi;
    return [
      if (w['State'] == 'connected')
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.wifi_rounded, AppColors.green, w['SSID'] ?? 'Wi-Fi', subtitle: '${w['Radio type'] ?? ''} • ${w['Band'] ?? ''}'),
            const SizedBox(height: 14),
            InfoGrid([
              ('Signal', w['Signal'] ?? ''),
              ('Strength (dBm)', w['Rssi'] ?? ''),
              ('Channel', w['Channel'] ?? ''),
              ('Band', w['Band'] ?? ''),
              ('Wi-Fi standard', w['Radio type'] ?? ''),
              ('Receive rate', '${w['Receive rate (Mbps)'] ?? ''} Mbps'),
              ('Send rate', '${w['Transmit rate (Mbps)'] ?? ''} Mbps'),
              ('Security', w['Authentication'] ?? ''),
              ('Encryption', w['Cipher'] ?? ''),
              ('Router (BSSID)', w['AP BSSID'] ?? w['BSSID'] ?? ''),
              ('Wi-Fi card', w['Description'] ?? ''),
              ('Profile', w['Profile'] ?? ''),
            ]),
          ]),
        ),
      for (final a in info!.adapters)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(
              '${a['media']}'.contains('802.11') || '${a['name']}'.toLowerCase().contains('wi-fi') ? Icons.wifi_rounded : (a['virtual'] == true ? Icons.hub_rounded : Icons.settings_ethernet_rounded),
              a['status'] == 'Up' ? AppColors.cyan : AppColors.faint,
              '${a['name']}',
              subtitle: '${a['desc']}',
              trailing: Pill(a['status'] == 'Up' ? 'Connected' : '${a['status']}', a['status'] == 'Up' ? AppColors.green : AppColors.faint),
            ),
            if (a['status'] == 'Up') ...[
              const SizedBox(height: 14),
              InfoGrid([
                ('Network', '${a['network'] ?? ''}'),
                ('Internet', '${a['internet'] ?? ''}'),
                ('Network type', '${a['category'] ?? ''}'),
                ('Link speed', '${a['speed'] ?? ''}'),
                ('IPv4', ((a['ipv4'] as List?) ?? []).join('\n')),
                ('Router', ((a['gateway'] as List?) ?? []).join('\n')),
                ('DNS', ((a['dns'] as List?) ?? []).join('\n')),
                ('Address from router (DHCP)', '${a['dhcp'] ?? ''}'),
                ('IPv6', ((a['ipv6'] as List?) ?? []).take(3).join('\n')),
                ('MAC', '${a['mac'] ?? ''}'),
                ('MTU', '${a['mtu'] ?? ''}'),
                ('Received (since start)', fmtBytes(numOr(a['rx']))),
                ('Sent (since start)', fmtBytes(numOr(a['tx']))),
                ('Errors / dropped', '${numOr(a['rxErr']) + numOr(a['txErr'])} / ${numOr(a['rxDrop']) + numOr(a['txDrop'])}'),
                ('Driver', '${a['driverBy'] ?? ''} ${a['driver'] ?? ''}'),
              ]),
            ],
          ]),
        ),
      if (info!.saved.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.bookmark_rounded, AppColors.amber, 'Saved Wi-Fi networks', subtitle: '${info!.saved.length} this Mac remembers'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final s in info!.saved) Pill(s, AppColors.cyan, icon: Icons.wifi_rounded)]),
          ]),
        ),
    ];
  }

  static num numOr(dynamic v) => v is num ? v : 0;

  // ---------- Ping & speed ----------
  void _ping(String host) {
    ping?.dispose();
    ping = PingRun(host)..addListener(_redraw);
    ping!.start();
    setState(() {});
  }

  Future<void> _trace(String host) async {
    setState(() {
      trace.clear();
      tracing = true;
    });
    try {
      await for (final l in traceRoute(host)) {
        if (!mounted) return;
        setState(() => trace.add(l.trim().replaceAll(RegExp(r'\s{2,}'), '   ')));
      }
    } catch (_) {}
    if (mounted) setState(() => tracing = false);
  }

  List<Widget> _pingSpeed() {
    final p = ping;
    final targets = [if (gateway != null) ('Router', gateway!), ('Cloudflare', '1.1.1.1'), ('Google', '8.8.8.8'), ('Facebook', 'facebook.com')];
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.network_ping_rounded, AppColors.green, 'Ping test', subtitle: p == null ? 'Pick a target. Router ping shows Wi-Fi quality, internet ping shows the line.' : 'Pinging ${p.host}'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in targets) GlassButton(t.$1, icon: Icons.play_arrow_rounded, primary: p?.host == t.$2 && p!.running, onPressed: () => _ping(t.$2)),
            SizedBox(
              width: 220,
              height: 44,
              child: TextField(
                controller: pingHost,
                decoration: const InputDecoration(hintText: 'Any site or IP', isDense: true, prefixIcon: Icon(Icons.edit_rounded, size: 18)),
                onSubmitted: (v) => v.trim().isEmpty ? null : _ping(v.trim()),
              ),
            ),
            if (p != null && p.running) GlassButton('Stop', icon: Icons.stop_rounded, primary: false, onPressed: () => setState(() => p.stop())),
          ]),
          if (p != null) ...[
            const SizedBox(height: 14),
            InfoGrid([
              ('Now', p.last == null ? (p.times.isEmpty ? '…' : 'lost') : '${p.last!.round()} ms'),
              ('Average', p.avg == null ? '—' : '${p.avg!.toStringAsFixed(1)} ms'),
              ('Best / worst', p.min == null ? '—' : '${p.min!.round()} / ${p.max!.round()} ms'),
              ('Jitter', p.jitter == null ? '—' : '${p.jitter!.toStringAsFixed(1)} ms'),
              ('Lost', '${p.lost} of ${p.sent} (${p.sent == 0 ? 0 : (p.lost * 100 / p.sent).toStringAsFixed(1)}%)'),
              ('Quality', _quality(p)),
            ], minWidth: 170),
            const SizedBox(height: 12),
            Sparkline(series: [p.times.map((e) => e ?? 0).toList()], colors: [AppColors.green], height: 90, capacity: 120),
            const SizedBox(height: 10),
            GlassButton(tracing ? 'Tracing…' : 'Trace the route', icon: Icons.route_rounded, primary: false, busy: tracing, onPressed: () => _trace(p.host)),
            if (trace.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final l in trace) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: SelectableText(l, style: T.sub.copyWith(fontFamily: 'monospace'))),
            ],
          ],
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.speed_rounded, AppColors.cyan, 'Internet speed test', subtitle: 'Uses Cloudflare\'s speed test. Uses about 100–300 MB of data.'),
          const SizedBox(height: 12),
          if (speed.running || speed.downMbps != null)
            InfoGrid([
              ('Download', speed.downMbps == null ? (speed.phase == SpeedPhase.download ? '${fmtMbps(speed.liveMbps)} Mbps…' : '—') : '${fmtMbps(speed.downMbps!)} Mbps'),
              ('Upload', speed.upMbps == null ? (speed.phase == SpeedPhase.upload ? '${fmtMbps(speed.liveMbps)} Mbps…' : '—') : '${fmtMbps(speed.upMbps!)} Mbps'),
              ('Ping', speed.pingMs == null ? '—' : '${speed.pingMs!.toStringAsFixed(0)} ms'),
              ('Jitter', speed.jitterMs == null ? '—' : '${speed.jitterMs!.toStringAsFixed(1)} ms'),
              ('Data used', fmtBytes(speed.downBytes + speed.upBytes)),
            ], minWidth: 170),
          if (speed.error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(speed.error!, style: TextStyle(color: AppColors.red))),
          const SizedBox(height: 12),
          Row(children: [
            GlassButton(speed.running ? 'Stop' : 'Start test', icon: speed.running ? Icons.stop_rounded : Icons.play_arrow_rounded, onPressed: () => speed.running ? speed.cancel() : speed.run()),
            const SizedBox(width: 10),
            GlassButton('My public IP', icon: Icons.public_rounded, primary: false, busy: pubBusy, onPressed: () async {
              setState(() => pubBusy = true);
              final s = await SpeedTest.meta();
              if (mounted) setState(() { pub = s; pubBusy = false; });
            }),
          ]),
          if (pub != null) ...[
            const SizedBox(height: 12),
            InfoGrid([
              ('Public IP', pub!.ip),
              ('Provider', pub!.isp.isEmpty ? (Store.flagOf('isp_lookup') ? '—' : 'Off (switch below)') : pub!.isp),
              ('Place', pub!.place),
              ('Cloudflare server', pub!.colo),
            ]),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: Store.flagOf('isp_lookup'),
            onChanged: (v) => setState(() => Store.setFlag('isp_lookup', v)),
            title: const Text('Look up my internet provider'),
            subtitle: Text('Asks ipinfo.io about your public IP. Off = only Cloudflare is asked.', style: T.sub),
          ),
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.dns_rounded, AppColors.violet, 'Name lookup (DNS) speed', subtitle: 'How fast your DNS turns names into addresses'),
          const SizedBox(height: 12),
          if (dns.isNotEmpty) InfoGrid([for (final e in dns.entries) (e.key, e.value == null ? 'failed' : '${e.value} ms')], minWidth: 170),
          const SizedBox(height: 10),
          Wrap(spacing: 10, children: [
          GlassButton('Change DNS', icon: Icons.dns_rounded, onPressed: () => SubPage.open(context, const DnsPage())),
          GlassButton('Test DNS', icon: Icons.timer_rounded, primary: false, onPressed: () async {
            for (final h in ['google.com', 'youtube.com', 'facebook.com', 'github.com', 'wikipedia.org']) {
              final t = await dnsTime(h);
              if (mounted) setState(() => dns[h] = t);
            }
          }),
          ]),
        ]),
      ),
    ];
  }

  String _quality(PingRun p) {
    final a = p.avg, j = p.jitter ?? 0, loss = p.sent == 0 ? 0 : p.lost / p.sent;
    if (a == null) return '—';
    if (loss > 0.05 || a > 150) return 'Poor';
    if (a > 80 || j > 30) return 'OK for browsing';
    if (a > 40 || j > 10) return 'Good';
    return 'Great for games and calls';
  }

  // ---------- Devices ----------
  List<Widget> _devices() {
    final ip = myIp;
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.devices_other_rounded, AppColors.cyan, 'Devices on this network',
              subtitle: lan == null ? 'Finds phones, TVs, routers… on the same Wi-Fi. Stays on this Mac.' : '${lan!.length} on it now: this Mac${lan!.any((d) => d.ip == gateway) ? ', the router' : ''} and ${lan!.where((d) => d.ip != ip && d.ip != gateway).length} others. New ones are marked'),
          const SizedBox(height: 12),
          if (lanProgress >= 0) ...[GlassBar(lanProgress), const SizedBox(height: 12)],
          GlassButton(lanProgress >= 0 ? 'Scanning…' : 'Scan now', icon: Icons.radar_rounded, busy: lanProgress >= 0, onPressed: ip == null
              ? null
              : () async {
                  setState(() => lanProgress = 0);
                  final l = await scanLan(ip, (v) => mounted ? setState(() => lanProgress = v) : null);
                  if (wifiName != null) WifiLog.people(wifiName!, l);
                  if (mounted) setState(() { lan = l; lanProgress = -1; });
                }),
        ]),
      ),
      const Text('One person can have several devices. A phone that sleeps may be missed, and some public Wi-Fi hides its guests from each other.', style: T.small),
      if (lan != null)
        Glass(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(children: [
            for (final d in lan!)
              ListTile(
                leading: Icon(d.ip == ip ? Icons.laptop_windows_rounded : (d.ip == gateway ? Icons.router_rounded : Icons.devices_rounded), color: d.isNew ? AppColors.amber : AppColors.cyan),
                title: Text(d.ip == ip ? 'This Mac' : (d.ip == gateway ? 'Router' : (d.name ?? 'Device')), style: T.title),
                subtitle: Text('${d.ip}${d.mac != null ? ' • ${d.mac}' : ''}${d.name != null && d.ip != ip ? ' • ${d.name}' : ''}', style: T.sub),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (d.isNew) const Padding(padding: EdgeInsets.only(right: 8), child: Pill('NEW', AppColors.amber)),
                  Text(d.ms == null ? 'no reply' : '${d.ms!.round()} ms', style: T.sub),
                ]),
              ),
          ]),
        ),
    ];
  }

  // ---------- Apps online ----------
  List<Widget> _apps() {
    if (!appsBusy && (conns == null || !_appsFresh)) {
      appsBusy = true;
      _appsFresh = true;
      Future.microtask(() async {
        final r = await Future.wait([liveConnections(), listeningPorts()]);
        Keep.put('net_conns', r[0]);
        Keep.put('net_ports', r[1]);
        if (mounted) setState(() { conns = r[0]; ports = r[1]; appsBusy = false; });
      });
    }
    if (conns == null) return [const Loader(busy: true)];
    return [
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          ListTile(
            title: Text('Apps connected to the internet now', style: T.title),
            subtitle: Text('${conns!.length} apps • ${conns!.fold<int>(0, (a, b) => a + ((b['count'] as num?)?.toInt() ?? 0))} connections', style: T.sub),
            trailing: IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: () => setState(() => _appsFresh = false)),
          ),
          for (final c in conns!)
            ExpansionTile(
              leading: IconBadge(Icons.apps_rounded, AppColors.cyan, size: 34),
              title: Text('${c['app'] ?? 'pid ${c['pid']}'}', style: T.title),
              subtitle: Text('${c['count']} connection${c['count'] == 1 ? '' : 's'}', style: T.sub),
              children: [for (final r in (c['remote'] as List? ?? [])) ListTile(dense: true, title: SelectableText('$r', style: T.sub))],
            ),
        ]),
      ),
      if (ports != null && ports!.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.lock_open_rounded, AppColors.amber, 'Open ports', subtitle: 'Programs waiting for connections from other devices'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final p in ports!) Pill('${p['port']} • ${p['app'] ?? '?'}', AppColors.amber)]),
          ]),
        ),
    ];
  }

}
