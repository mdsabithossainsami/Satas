import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/guard.dart';
import '../core/store.dart';
import '../services/live.dart';
import '../services/localsend.dart';
import '../services/speed_test.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'dns_page.dart';
import 'vpn_page.dart';
import 'speed_test_page.dart';
import 'wifi_history_page.dart';

class NetworkPage extends StatefulWidget {
  final bool active;
  const NetworkPage({super.key, required this.active});
  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> with WidgetsBindingObserver {
  Json? wifi;
  List<Json> nearby = [];
  Json? lan;
  bool scanningLan = false;
  ServerInfo? publicInfo;
  bool loadingPublic = false;
  bool permsOk = true;
  bool locationOn = true;
  bool loaded = false;
  final live = LiveController();
  Json? browser;
  bool showBrowser = false;
  Map<String, dynamic> known = {}; // devices seen on this Wi-Fi before: "name|ip" -> first seen (0 = from the first scan)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) {
      _load(first: true);
      live.start();
    }
  }

  @override
  void didUpdateWidget(NetworkPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load(first: !loaded);
    widget.active ? live.start() : live.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    live.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && widget.active) {
      _load();
      live.start();
    } else if (s == AppLifecycleState.paused) {
      live.stop();
    }
  }

  Future<void> _load({bool first = false}) async {
    loaded = true;
    final perms = await PhoneApi.permissionStatus();
    final loc = await PhoneApi.locationEnabled();
    final w = await PhoneApi.wifiInfo();
    final n = await PhoneApi.wifiScan(trigger: true);
    if (!mounted) return;
    // VPN switched on/off or the network changed: the public address changed too.
    final changed = !first && (wifi?['vpn'] != w['vpn'] || wifi?['ip'] != w['ip']);
    if (changed && Guard.autoIp) _loadPublic();
    setState(() {
      permsOk = perms['android.permission.ACCESS_FINE_LOCATION'] ?? false;
      locationOn = loc;
      wifi = w;
      nearby = n;
    });
    if (first) {
      if (Guard.autoIp) _loadPublic();
      if (w['connected'] == true || w['hotspot'] == true) _scanLan();
    }
    // scan results arrive a few seconds after a scan starts
    Future.delayed(const Duration(seconds: 4), () async {
      final n2 = await PhoneApi.wifiScan(trigger: false);
      if (mounted && n2.isNotEmpty) setState(() => nearby = n2);
    });
  }

  Future<void> _loadPublic() async {
    setState(() => loadingPublic = true);
    final m = await SpeedTest.meta();
    if (mounted) {
      setState(() {
        publicInfo = m;
        loadingPublic = false;
      });
    }
  }

  Future<void> _scanLan() async {
    if (scanningLan) return;
    setState(() => scanningLan = true);
    try {
      final r = await PhoneApi.lanScan();
      final key = 'lan_known_${wifi?['ssid'] ?? wifi?['gateway'] ?? 'wifi'}';
      final saved = await Store.json(key);
      final k = saved is Map ? Map<String, dynamic>.from(saved) : <String, dynamic>{};
      final first = k.isEmpty; // first scan of this Wi-Fi: nothing is "new" yet
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final d in asJsonList(r['devices'])) {
        k.putIfAbsent('${d['name'] ?? ''}|${d['ip']}', () => first ? 0 : now);
      }
      await Store.setJson(key, k);
      if (mounted) {
        setState(() {
          lan = r;
          known = k;
        });
      }
    } finally {
      if (mounted) setState(() => scanningLan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = wifi;
    return GlassPage(
      title: 'Network',
      subtitle: w == null ? null : (w['connected'] == true ? 'Connected to ${w['ssid'] ?? 'Wi-Fi'}' : 'Using ${w['activeType']}${w['hotspot'] == true ? ' · hotspot on' : ''}'),
      onRefresh: () => _load(),
      children: [
        if (!permsOk || !locationOn) _permCard(),
        if (w != null) _wifiCard(w),
        _liveSpeedCard(),
        _ipCard(w),
        if (w?['connected'] == true || w?['hotspot'] == true) _devicesCard(w?['hotspot'] == true),
        if (w?['connected'] == true) _changeIpCard(w!),
        Row(children: [
          Expanded(child: _bigButton(Icons.speed_rounded, AppColors.cyan, 'Speed test', 'Test + history', () => SubPage.open(context, const SpeedTestPage()))),
          const SizedBox(width: 12),
          Expanded(child: _bigButton(Icons.manage_history_rounded, AppColors.violet, 'Wi-Fi log', 'Past networks', () => SubPage.open(context, const WifiHistoryPage()))),
        ]),
        Row(children: [
          Expanded(child: _bigButton(Icons.dns_rounded, AppColors.green, 'DNS', 'Safe and fast', () => SubPage.open(context, const DnsPage()))),
          const SizedBox(width: 12),
          Expanded(child: _bigButton(Icons.vpn_lock_rounded, AppColors.amber, 'VPN', 'Connect here', () => SubPage.open(context, const VpnPage()))),
        ]),
        _nearbyCard(),
      ],
    );
  }

  Widget _bigButton(IconData i, Color c, String title, String sub, VoidCallback onTap) => Glass(
        onTap: onTap,
        tint: c,
        padding: const EdgeInsets.fromLTRB(14, 16, 12, 16),
        child: Row(children: [
          IconBadge(i, c, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: T.title.copyWith(fontSize: 15)),
              Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      );

  /// Live download/upload speed (moved here from Home).
  Widget _liveSpeedCard() => ListenableBuilder(
        listenable: live,
        builder: (context, _) {
          final (dn, du) = splitSpeed(live.down);
          final (un, uu) = splitSpeed(live.up);
          Widget v(IconData icon, String label, String n, String u, Color c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Icon(icon, size: 14, color: c), const SizedBox(width: 4), Text(label, style: T.small.copyWith(color: c))]),
                const SizedBox(height: 2),
                Text.rich(TextSpan(children: [TextSpan(text: n, style: T.big.copyWith(fontSize: 26)), TextSpan(text: ' $u', style: T.unit)])),
              ]);
          return Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.swap_vert_rounded, AppColors.cyan, 'Network speed', subtitle: 'Live, updated every second'),
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(child: v(Icons.south_rounded, 'Download', dn, du, AppColors.cyan)),
                Expanded(child: v(Icons.north_rounded, 'Upload', un, uu, AppColors.pink)),
              ]),
              const SizedBox(height: 12),
              Sparkline(series: [live.downHist, live.upHist], colors: [AppColors.cyan, AppColors.pink], height: 64),
            ]),
          );
        },
      );

  Widget _permCard() => Glass(
        tint: AppColors.amber,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.location_on_rounded, AppColors.amber, 'Location needed for Wi-Fi details'),
          const SizedBox(height: 10),
          const Text(
            'Android only shows the Wi-Fi name and nearby networks to apps that have location permission, with location turned on. '
            'Phone Stats never tracks where you are.',
            style: T.sub,
          ),
          const SizedBox(height: 14),
          Row(children: [
            if (!permsOk)
              GlassButton('Allow', icon: Icons.check_rounded, onPressed: () async {
                final ok = await PhoneApi.requestPermissions();
                if (!ok) await PhoneApi.openAppSettings();
                _load();
              }),
            if (!permsOk && !locationOn) const SizedBox(width: 10),
            if (!locationOn)
              GlassButton('Turn on location', primary: permsOk, icon: Icons.my_location_rounded, onPressed: PhoneApi.openLocationSettings),
          ]),
        ]),
      );

  (String, Color, int) _signal(int? rssi) {
    if (rssi == null) return ('—', AppColors.faint, 0);
    if (rssi >= -55) return ('Excellent', AppColors.green, 4);
    if (rssi >= -67) return ('Good', AppColors.green, 3);
    if (rssi >= -75) return ('Fair', AppColors.amber, 2);
    return ('Weak', AppColors.red, 1);
  }

  Widget _bars(int level, Color c) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 1; i <= 4; i++)
          Container(
            width: 5,
            height: 5.0 + i * 4,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: i <= level ? c : Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ]);

  Widget _wifiCard(Json w) {
    if (w['enabled'] != true) {
      return EmptyHint(Icons.wifi_off_rounded, 'Wi-Fi is off', 'Turn on Wi-Fi to see its details.',
          action: GlassButton('Wi-Fi settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openWifiSettings));
    }
    if (w['connected'] != true) {
      return EmptyHint(Icons.wifi_find_rounded, 'Not connected', 'Wi-Fi is on but not connected to a network.',
          action: GlassButton('Wi-Fi settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openWifiSettings));
    }
    final (label, color, level) = _signal((w['rssi'] as num?)?.toInt());
    final dns = (w['dns'] as List?)?.join(', ') ?? '';
    Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.5),
          child: Row(children: [
            Expanded(flex: 4, child: Text(k, style: T.small.copyWith(fontSize: 12.5))),
            Expanded(
              flex: 6,
              child: Text(v, textAlign: TextAlign.right, style: T.body.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ]),
        );
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(Icons.wifi_rounded, AppColors.blue, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w['ssid'] as String? ?? 'Hidden name', style: T.num, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(w['validated'] == true ? 'Connected • Internet OK' : 'Connected • No internet',
                  style: T.small.copyWith(color: w['validated'] == true ? AppColors.green : AppColors.red)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _bars(level, color),
            const SizedBox(height: 4),
            Text('$label • ${w['rssi']} dBm', style: T.small),
          ]),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Stat('Link speed', '${w['linkMbps'] ?? '—'}', unit: 'Mbps')),
          Expanded(child: Stat('Band', '${w['band'] ?? '—'}')),
          Expanded(child: Stat('Channel', '${w['channel'] ?? '—'}')),
        ]),
        const SizedBox(height: 6),
        if (w['standard'] != null) kv('Standard', w['standard'] as String),
        if (w['security'] != null) kv('Security', w['security'] as String),
        if (w['txMbps'] != null) kv('Send / receive speed', '${w['txMbps']} / ${w['rxMbps']} Mbps'),
        kv('Frequency', '${w['frequency']} MHz'),
        if (w['bssid'] != null) kv('Router MAC (BSSID)', w['bssid'] as String),
        if (dns.isNotEmpty) kv('DNS', dns),
      ]),
    );
  }

  Widget _ipRow(String label, String? value, {String? sub}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: T.small),
              const SizedBox(height: 2),
              Text(value ?? '—', style: T.num.copyWith(fontSize: 17)),
              if (sub != null && sub.isNotEmpty) Text(sub, style: T.small),
            ]),
          ),
          if (value != null)
            IconButton(
              onPressed: () => copyText(context, value, label),
              icon: const Icon(Icons.copy_rounded, size: 18, color: AppColors.sub),
            ),
        ]),
      );

  Future<void> _loadBrowser() async {
    try {
      final b = await PhoneApi.browserInfo();
      if (mounted) setState(() => browser = b);
    } catch (_) {}
  }

  Widget _ipCard(Json? w) {
    final p = publicInfo;
    final vpn = w?['vpn'] == true;
    final hasPublic = (p?.ip ?? '').isNotEmpty;
    final v6 = (w?['ipv6'] as List?)?.cast<String>() ?? const [];
    return Glass(
      tint: vpn ? AppColors.green : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(vpn ? Icons.vpn_lock_rounded : Icons.lan_rounded, vpn ? AppColors.green : AppColors.violet, 'My IP address',
            subtitle: vpn ? 'VPN is on • websites see the VPN, not you' : 'Inside your Wi-Fi and on the internet',
            trailing: loadingPublic
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : IconButton(onPressed: _loadPublic, icon: const Icon(Icons.refresh_rounded, color: AppColors.sub))),
        const SizedBox(height: 4),
        _ipRow('Local IP (inside this Wi-Fi)', w?['ip'] as String?,
            sub: w?['ip'] == null ? null : '/${w!['prefix']} • gateway ${w['gateway'] ?? '—'}'),
        _ipRow(vpn ? 'Public IP (the VPN\'s address)' : 'Public IP (what websites see)', hasPublic ? p!.ip : null,
            sub: hasPublic
                ? null
                : (loadingPublic
                    ? 'Checking…'
                    : (!Guard.autoIp && publicInfo == null ? 'Automatic check is off (Privacy). Tap ↻ to check now.' : 'Could not check — no internet?'))),
        if (v6.isNotEmpty) _ipRow('IPv6 address', v6.first),
        _ipRow('MAC address', w?['mac'] as String?,
            sub: w?['mac'] == null
                ? 'Android hides it from apps. Your phone shows the router a random MAC for each Wi-Fi (Wi-Fi › ⚙ › MAC address type).'
                : null),
        if (hasPublic) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
            child: Column(children: [
              Row(children: [
                Icon(Icons.place_rounded, color: vpn ? AppColors.green : AppColors.cyan, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(p!.place.isEmpty ? 'Unknown location' : p.place, style: T.title.copyWith(fontSize: 15))),
              ]),
              const SizedBox(height: 4),
              if (p.isp.isNotEmpty) KV(vpn ? 'VPN network' : 'Internet provider', p.isp),
              if (p.timezone.isNotEmpty) KV('Time zone there', p.timezone),
              KV('Nearest Cloudflare server', p.colo),
            ]),
          ),
        ],
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            setState(() => showBrowser = !showBrowser);
            if (browser == null) _loadBrowser();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              const Icon(Icons.visibility_rounded, size: 18, color: AppColors.amber),
              const SizedBox(width: 8),
              const Expanded(child: Text('What websites can see about you', style: T.title)),
              AnimatedRotation(
                turns: showBrowser ? 0.5 : 0,
                duration: const Duration(milliseconds: 250),
                child: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.sub),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !showBrowser ? const SizedBox(width: double.infinity) : _browserInfo(),
        ),
      ]),
    );
  }

  Widget _browserInfo() {
    final b = browser;
    if (b == null) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    final p = publicInfo;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Any website you open in a browser can read all of this without asking:', style: T.small),
      const SizedBox(height: 6),
      if ((p?.ip ?? '').isNotEmpty) KV('IP address', p!.ip),
      if ((p?.place ?? '').isNotEmpty) KV('Rough location (from IP)', p!.place),
      if ((p?.isp ?? '').isNotEmpty) KV('Internet provider', p!.isp),
      KV('Phone model', '${b['maker']} ${b['model']}'),
      KV('Android version', '${b['android']}'),
      KV('Browser engine', '${b['browserEngine']}'),
      KV('Screen', '${b['screen']}'),
      KV('Screen in web pixels', '${b['cssScreen']} @ ${(b['pixelRatio'] as num).toStringAsFixed(2)}x'),
      KV('Graphics chip (WebGL)', '${b['gpu']}'.isEmpty ? '—' : '${b['gpu']}'),
      KV('Processor cores', '${b['cores']}'),
      KV('Memory (rounded)', '${b['deviceMemory']} GB'),
      KV('Language', '${b['language']}'),
      KV('Time zone', '${b['timezone']}'),
      KV('Battery', '${b['battery']}%${b['charging'] == true ? ' • charging' : ''}'),
      KV('Touch screen', 'Yes, up to ${b['touchPoints']} fingers'),
      const SizedBox(height: 8),
      const Text('Browser "user agent", sent with every page (long-press to copy):', style: T.small),
      const SizedBox(height: 4),
      GestureDetector(
        onLongPress: () => copyText(context, '${b['userAgent']}', 'User agent'),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(12)),
          child: Text('${b['userAgent']}', style: T.small.copyWith(fontFamily: 'monospace', fontSize: 11)),
        ),
      ),
      const SizedBox(height: 8),
      const Text('A VPN hides your IP and location. A privacy browser (Brave, or Firefox with fingerprint protection) hides most of the rest.',
          style: T.small),
    ]);
  }

  IconData _typeIcon(String t) => switch (t) {
        'Router' || 'Router / access point' => Icons.router_rounded,
        'This phone' => Icons.smartphone_rounded,
        'iPhone / iPad' => Icons.phone_iphone_rounded,
        'Android phone' => Icons.phone_android_rounded,
        'TV / media box' || 'Android TV / box' => Icons.tv_rounded,
        'Printer' => Icons.print_rounded,
        'Camera' => Icons.videocam_rounded,
        'Windows PC' => Icons.desktop_windows_rounded,
        'Mac / Apple device' => Icons.laptop_mac_rounded,
        'Linux / Raspberry Pi' => Icons.developer_board_rounded,
        'Smart device' => Icons.devices_other_rounded,
        _ => Icons.devices_rounded,
      };

  Color _typeColor(String t) => switch (t) {
        'Router' || 'Router / access point' => AppColors.amber,
        'This phone' => AppColors.cyan,
        'TV / media box' || 'Android TV / box' => AppColors.pink,
        'Windows PC' || 'Mac / Apple device' || 'Linux / Raspberry Pi' => AppColors.blue,
        'Printer' || 'Camera' || 'Smart device' => AppColors.violet,
        _ => AppColors.green,
      };

  Widget _devicesCard(bool hotspot) {
    final devices = asJsonList(lan?['devices']);
    final byType = <String, int>{};
    for (final d in devices) {
      final t = '${d['type'] ?? 'Phone or device'}';
      byType[t] = (byType[t] ?? 0) + 1;
    }
    final newOnes = devices.where((d) => ((known['${d['name'] ?? ''}|${d['ip']}'] as num?) ?? 0) > 0 && d['self'] != true).length;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(
          Icons.devices_other_rounded,
          AppColors.green,
          hotspot ? 'Devices on your hotspot' : 'Devices on this Wi-Fi',
          subtitle: scanningLan
              ? 'Checking every address, names and device types (about 20 s)…'
              : lan == null
                  ? 'Find every phone, laptop and TV here'
                  : '${devices.length} devices found${newOnes > 0 ? ' • $newOnes new' : ''}',
          trailing: GlassButton(scanningLan ? 'Scanning' : 'Scan', busy: scanningLan, primary: false, onPressed: _scanLan),
        ),
        if (lan?['error'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('${lan!['error']}', style: T.sub)),
        if (devices.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${devices.length}', style: T.hero),
            const SizedBox(width: 8),
            const Padding(padding: EdgeInsets.only(bottom: 6), child: Text('devices\nconnected', style: T.sub)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in byType.entries)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: _typeColor(e.key).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _typeColor(e.key).withValues(alpha: 0.3)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_typeIcon(e.key), size: 13, color: _typeColor(e.key)),
                  const SizedBox(width: 5),
                  Text('${e.key} ${e.value}', style: T.small.copyWith(color: AppColors.text, fontWeight: FontWeight.w700)),
                ]),
              ),
          ]),
          const SizedBox(height: 10),
          for (final d in devices) _deviceRow(d),
          const SizedBox(height: 6),
          const Text(
              'Names come from the router, Windows (NetBIOS), Apple/Bonjour (mDNS) and smart-TV (UPnP) replies; the type is guessed from '
              'which services a device offers. A phone in deep sleep may not answer. Tap a device for details.',
              style: T.small),
        ],
      ]),
    );
  }

  Widget _deviceRow(Json d) {
    final self = d['self'] == true;
    final type = '${d['type'] ?? (d['gateway'] == true ? 'Router' : self ? 'This phone' : 'Phone or device')}';
    final lsName = LocalSend.instance.peers.values.where((p) => p.ip == d['ip']).map((p) => p.alias).firstOrNull;
    final name = lsName ?? d['name'] as String?;
    final stealth = d['stealth'] == true;
    final firstSeen = (known['${d['name'] ?? ''}|${d['ip']}'] as num?)?.toInt() ?? 0;
    final isNew = firstSeen > 0 && !self && DateTime.now().millisecondsSinceEpoch - firstSeen < 86400000 * 3;
    final maker = [d['maker'], d['model']].whereType<String>().where((x) => x.isNotEmpty).join(' ');
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _deviceSheet(d, type, name),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          IconBadge(_typeIcon(type), _typeColor(type), size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(name ?? type, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (isNew) ...[const SizedBox(width: 6), Pill('New', AppColors.pink)],
              ]),
              Text(
                [d['ip'], if (name != null) type, if (maker.isNotEmpty) maker].join(' • '),
                style: T.small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          if (!self) Text(stealth ? 'Firewall on' : '${d['ms']} ms', style: T.small),
        ]),
      ),
    );
  }

  void _deviceSheet(Json d, String type, String? name) {
    final ports = (d['ports'] as List?)?.cast<num>() ?? const [];
    const portNames = {
      22: 'SSH', 53: 'DNS', 80: 'Web', 443: 'Web (secure)', 445: 'Windows file sharing', 548: 'Apple file sharing', 554: 'Camera stream',
      631: 'Printing', 3389: 'Remote desktop', 5555: 'Android debugging', 7000: 'AirPlay', 8008: 'Chromecast', 8009: 'Chromecast',
      8080: 'Web (alt)', 9100: 'Printer', 62078: 'Apple sync',
    };
    glassSheet(context, (ctx) => SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              IconBadge(_typeIcon(type), _typeColor(type), size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name ?? type, style: T.big.copyWith(fontSize: 22)),
                  Text(type, style: T.sub),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            KV('IP address', '${d['ip']}'),
            if (d['mac'] != null) KV('MAC address', '${d['mac']}'),
            if (d['maker'] != null) KV('Maker', '${d['maker']}'),
            if (d['model'] != null) KV('Model', '${d['model']}'),
            if (d['netbios'] != null) KV('Windows name', '${d['netbios']}'),
            if (d['mdns'] != null) KV('Bonjour name', '${d['mdns']}.local'),
            if (d['dns'] != null) KV('Router name', '${d['dns']}'),
            KV('Response', d['stealth'] == true ? 'Ignores requests (firewall)' : '${d['ms']} ms'),
            if (ports.isNotEmpty) KV('Open services', ports.map((p) => portNames[p.toInt()] ?? 'Port $p').toSet().join(', ')),
            const SizedBox(height: 12),
            GlassButton('Copy IP address', icon: Icons.copy_rounded, primary: false, expand: true, onPressed: () {
              Navigator.pop(ctx);
              copyText(context, '${d['ip']}', 'IP');
            }),
          ]),
        ));
  }

  String? _freeIp(Json w) {
    final ip = w['ip'] as String?;
    if (ip == null) return null;
    final parts = ip.split('.');
    final used = asJsonList(lan?['devices']).map((d) => d['ip'] as String).toSet()..add(w['gateway'] as String? ?? '');
    for (var i = 150; i < 250; i++) {
      final cand = '${parts[0]}.${parts[1]}.${parts[2]}.$i';
      if (!used.contains(cand)) return cand;
    }
    return null;
  }

  Widget _changeIpCard(Json w) {
    final free = lan == null ? null : _freeIp(w);
    final dns = (w['dns'] as List?)?.cast<String>() ?? const [];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.edit_location_alt_rounded, AppColors.pink, 'Change my IP on this Wi-Fi',
            subtitle: 'Use a fixed (static) IP address'),
        const SizedBox(height: 12),
        const Text(
          'Since Android 10, apps are not allowed to change the IP themselves. Copy the values below, then: '
          'Wi-Fi settings › tap the ⚙ next to your network › View more › IP settings › Static.',
          style: T.sub,
        ),
        const SizedBox(height: 12),
        if (free == null)
          Text(lan == null ? 'Scan the network first to find a free IP address.' : 'No free address found.', style: T.small)
        else ...[
          _copyRow('IP address', free, highlight: true),
          _copyRow('Gateway', '${w['gateway'] ?? ''}'),
          _copyRow('Network prefix length', '${w['prefix'] ?? 24}'),
          _copyRow('DNS 1', dns.isNotEmpty ? dns.first : '1.1.1.1'),
          _copyRow('DNS 2', '1.1.1.1'),
        ],
        const SizedBox(height: 12),
        GlassButton('Open Wi-Fi settings', icon: Icons.open_in_new_rounded, onPressed: PhoneApi.openWifiSettings, expand: true),
      ]),
    );
  }

  Widget _copyRow(String k, String v, {bool highlight = false}) => InkWell(
        onTap: () => copyText(context, v, k),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Row(children: [
            Expanded(child: Text(k, style: T.sub)),
            Text(v, style: T.body.copyWith(fontWeight: FontWeight.w800, color: highlight ? AppColors.cyan : null)),
            const SizedBox(width: 8),
            const Icon(Icons.copy_rounded, size: 15, color: AppColors.faint),
          ]),
        ),
      );

  Widget _nearbyCard() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.wifi_find_rounded, AppColors.cyan, 'Nearby Wi-Fi networks',
              subtitle: nearby.isEmpty ? 'Searching…' : '${nearby.length} networks around you',
              trailing: IconButton(onPressed: () => _load(), icon: const Icon(Icons.refresh_rounded, color: AppColors.sub))),
          const SizedBox(height: 8),
          for (final n in nearby) _nearbyRow(n),
        ]),
      );

  Widget _nearbyRow(Json n) {
    final (label, color, level) = _signal((n['level'] as num).toInt());
    final connected = n['connected'] == true;
    final locked = n['security'] != 'Open';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        _bars(level, color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(n['ssid'] as String, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (connected) ...[const SizedBox(width: 6), const Pill('Connected', AppColors.green)],
            ]),
            Text('${n['band']} • ch ${n['channel']} • ${n['security']}${(n['width'] as num) > 0 ? ' • ${n['width']} MHz' : ''}', style: T.small),
          ]),
        ),
        Icon(locked ? Icons.lock_rounded : Icons.lock_open_rounded, size: 14, color: AppColors.faint),
        const SizedBox(width: 6),
        SizedBox(width: 62, child: Text('${n['level']} dBm', style: T.small, textAlign: TextAlign.right)),
      ]),
    );
  }
}


