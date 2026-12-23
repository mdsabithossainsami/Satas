// Sections of the Network tab: every Wi-Fi this Mac used (data, safety, people) and who can see what you do online.
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/keep.dart';
import '../services/speed_test.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/datalog.dart';
import '../win/dns.dart';
import '../win/net.dart';
import '../win/wifi_log.dart';
import 'system_widgets.dart';

Color safetyColor(int p) => p >= 75 ? AppColors.green : (p >= 45 ? AppColors.amber : AppColors.red);

class WifiView extends StatefulWidget {
  final String? current; // name of the Wi-Fi in use
  final NetInfo? info;
  final String? myIp, gateway;
  final VoidCallback openDevices;
  const WifiView({super.key, this.current, this.info, this.myIp, this.gateway, required this.openDevices});
  @override
  State<WifiView> createState() => _WifiViewState();
}

class _WifiViewState extends State<WifiView> {
  Map<String, (String, String)> saved = WifiLog.savedBefore();
  Map<String, WifiUse> uses = WifiLog.uses();
  Map<String, num> bytes = {};
  int range = 4;
  int shown = 12, events = 15;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    _data();
    _load();
  }

  Future<void> _load() async {
    await WifiLog.sync().catchError((_) {});
    if (mounted) setState(() => uses = WifiLog.uses());
    final s = await WifiLog.saved().catchError((_) => saved);
    if (mounted) {
      setState(() {
        if (s.isNotEmpty) saved = s;
        busy = false;
      });
    }
  }

  void _data() => bytes = {for (final n in DataLog.range(rangeDays[range]).nets) '${n['name']}': (n['bytes'] as num?) ?? 0};

  @override
  Widget build(BuildContext context) {
    final cur = widget.current;
    final names = {...uses.keys, ...bytes.keys.where((n) => saved.containsKey(n) || uses.containsKey(n)), ...saved.keys}.toList()
      ..sort((a, b) {
        if (a == cur) return -1;
        if (b == cur) return 1;
        final x = (bytes[b] ?? 0).compareTo(bytes[a] ?? 0);
        return x != 0 ? x : (uses[b]?.time ?? Duration.zero).compareTo(uses[a]?.time ?? Duration.zero);
      });
    final ev = WifiLog.events();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (cur != null) ...[_now(cur), const SizedBox(height: 14)],
      Section(Icons.wifi_rounded, AppColors.green, 'Every Wi-Fi', subtitle: '${names.length} known • the history is kept for ever${busy ? ' • reading…' : ''}', children: [
        RangePicker(
            range,
            (i) => setState(() {
                  range = i;
                  _data();
                })),
        const SizedBox(height: 12),
        _line('Wi-Fi', 'Safety', 'Data used', 'Time', 'Joined', 'Devices', head: true),
        for (final n in names.take(shown)) _row(n),
        if (names.length > shown) TextButton(onPressed: () => setState(() => shown += 50), child: Text('Show more (${names.length - shown})')),
        const SizedBox(height: 8),
        const Text('Safety = how well the Wi-Fi protects what goes through the air, from its kind of password and cipher. Data is for the chosen time; time, joins and devices are all there is.', style: T.small),
      ]),
      ..._nearby(),
      const SizedBox(height: 14),
      Section(Icons.timeline_rounded, AppColors.amber, 'Connects and drops', subtitle: '${ev.length} saved', children: [
        if (ev.isEmpty) const Text('Nothing in the log yet.', style: T.sub),
        for (final e in ev.reversed.take(events))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Icon(e['on'] == true ? Icons.link_rounded : Icons.link_off_rounded, size: 16, color: e['on'] == true ? AppColors.green : AppColors.red),
              const SizedBox(width: 10),
              SizedBox(width: 170, child: Text(_when(DateTime.tryParse('${e['t']}')?.toLocal()), style: T.small)),
              Expanded(child: Text('${e['ssid']}${e['on'] == true ? '' : ' • ${e['reason'] ?? 'left'}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub)),
            ]),
          ),
        if (ev.length > events) TextButton(onPressed: () => setState(() => events += 60), child: Text('Show more (${ev.length - events})')),
      ]),
    ]);
  }

  static String _when(DateTime? d) => d == null ? '' : '${dayName(d)}, ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${'${d.minute}'.padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';

  Widget _now(String cur) {
    final (pct, why) = saved[cur] == null ? (0, 'Reading…') : wifiSafety(saved[cur]!.$1, saved[cur]!.$2);
    final p = WifiLog.peopleOf(cur).lastOrNull;
    final today = {for (final n in DataLog.range(1).nets) '${n['name']}': (n['bytes'] as num?) ?? 0}[cur] ?? 0;
    final all = {for (final n in DataLog.range(0).nets) '${n['name']}': (n['bytes'] as num?) ?? 0}[cur] ?? 0;
    final u = uses[cur];
    return Glass(
      tint: pct == 0 ? null : safetyColor(pct),
      child: Row(children: [
        RingGauge(
          value: pct / 100,
          size: 116,
          colors: [safetyColor(pct), safetyColor(pct)],
          center: Column(mainAxisSize: MainAxisSize.min, children: [Text(pct == 0 ? '—' : '$pct%', style: T.big.copyWith(fontSize: 24)), const Text('safe', style: T.sub)]),
        ),
        const SizedBox(width: 22),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cur, style: T.big.copyWith(fontSize: 22)),
            const SizedBox(height: 4),
            Text(why, style: T.sub),
            const SizedBox(height: 12),
            InfoGrid([
              ('Data today', fmtBytes(today)),
              ('Data in all', fmtBytes(all)),
              ('Time on it', u == null ? '—' : spanText(u.time.inSeconds)),
              ('Devices on it', p == null ? 'Not counted yet' : '${p.$2} (${_when(p.$1).toLowerCase()})'),
            ], minWidth: 165),
            const SizedBox(height: 12),
            GlassButton(p == null ? 'Count the devices' : 'Count again', icon: Icons.radar_rounded, primary: p == null, onPressed: widget.openDevices),
          ]),
        ),
      ]),
    );
  }

  Widget _line(String a, String b, String c, String d, String e, String f, {bool head = false, Color? color, bool now = false, String tip = ''}) {
    final st = head ? T.small : T.sub;
    Widget cell(double w, String s, [TextStyle? x]) => SizedBox(width: w, child: Text(s, textAlign: TextAlign.right, style: x ?? st, maxLines: 1, overflow: TextOverflow.ellipsis));
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: head ? 2 : 7),
      child: Row(children: [
        Expanded(
          child: Row(children: [
            if (!head) ...[Icon(Icons.wifi_rounded, size: 17, color: now ? AppColors.green : AppColors.faint), const SizedBox(width: 10)],
            Flexible(child: Text(a, maxLines: 1, overflow: TextOverflow.ellipsis, style: head ? T.small : T.body.copyWith(fontWeight: FontWeight.w700))),
            if (now) ...[const SizedBox(width: 8), const Pill('Now', AppColors.green)],
          ]),
        ),
        SizedBox(
          width: 90,
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (color != null) ...[Icon(color == AppColors.green ? Icons.verified_user_rounded : Icons.gpp_maybe_rounded, size: 15, color: color), const SizedBox(width: 5)],
            Text(b, style: head ? T.small : T.body.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ),
        cell(96, c, head ? null : T.body.copyWith(fontWeight: FontWeight.w700)),
        cell(96, d),
        cell(64, e),
        cell(72, f),
      ]),
    );
    return tip.isEmpty ? row : Tooltip(message: tip, child: row);
  }

  Widget _row(String n) {
    final s = saved[n], u = uses[n];
    final (pct, why) = s == null ? (0, 'No longer saved on this Mac') : wifiSafety(s.$1, s.$2);
    final p = WifiLog.peopleOf(n).lastOrNull;
    return _line(n, pct == 0 ? '—' : '$pct%', bytes[n] == null ? '—' : fmtBytes(bytes[n]!), u == null ? '—' : spanText(u.time.inSeconds), u == null ? '—' : '${u.times}×', p == null ? '—' : '${p.$2}',
        color: pct == 0 ? null : safetyColor(pct), now: n == widget.current, tip: '$why${s == null || s.$1.isEmpty ? '' : '\n${s.$1}, ${s.$2}'}${u?.last == null ? '' : '\nLast used ${_when(u!.last).toLowerCase()}'}');
  }

  List<Widget> _nearby() {
    final info = widget.info;
    if (info == null) return [];
    final n = [...info.nearby]..sort((a, b) => _sig(b).compareTo(_sig(a)));
    if (n.isEmpty) {
      return [
        const SizedBox(height: 14),
        Glass(
          child: Row(children: [
            Expanded(
                child: CardHeader(Icons.wifi_find_rounded, AppColors.cyan, 'Wi-Fi around you',
                    subtitle: info.nearbyError ?? 'None found, or Wi-Fi is off')),
          ]),
        ),
      ];
    }
    final byCh = <String, int>{};
    for (final x in n) {
      byCh[x['Channel'] ?? '?'] = (byCh[x['Channel'] ?? '?'] ?? 0) + 1;
    }
    final mine = info.wifi['Channel'];
    return [
      const SizedBox(height: 14),
      Section(Icons.wifi_find_rounded, AppColors.cyan, 'Wi-Fi around you', subtitle: 'Fewer networks on your channel = less slowdown', children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in (byCh.entries.toList()..sort((a, b) => (int.tryParse(a.key) ?? 0).compareTo(int.tryParse(b.key) ?? 0))))
            Pill('Channel ${e.key}: ${e.value}', e.key == mine ? AppColors.amber : (e.value > 3 ? AppColors.red : AppColors.green)),
        ]),
        const SizedBox(height: 8),
        for (final x in n.take(20))
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(_sig(x) > 75 ? Icons.network_wifi_rounded : (_sig(x) > 50 ? Icons.network_wifi_3_bar_rounded : (_sig(x) > 25 ? Icons.network_wifi_2_bar_rounded : Icons.network_wifi_1_bar_rounded)), color: AppColors.cyan),
            title: Text(x['SSID'] ?? '', style: T.title),
            subtitle: Text('${x['Band'] ?? ''} • channel ${x['Channel'] ?? ''} • ${x['Radio type'] ?? ''}', style: T.sub),
            trailing: Text(x['Signal'] ?? '', style: T.num),
          ),
      ]),
    ];
  }

  static int _sig(Map<String, String> x) => int.tryParse('${x['Signal']}'.replaceAll('%', '')) ?? 0;
}

// ---------------------------------------------------------------- who sees what

enum _See { yes, part, no }

class PrivacyView extends StatefulWidget {
  const PrivacyView({super.key});
  @override
  State<PrivacyView> createState() => _PrivacyViewState();
}

class _PrivacyViewState extends State<PrivacyView> {
  int how = 0; // normal https, http, vpn
  bool? dnsSecret = Keep.get('dns_secret');
  ServerInfo? pub;
  bool asking = false;

  @override
  void initState() {
    super.initState();
    dnsNow().then((m) {
      final ad = m['adapters'];
      final l = [for (final a in (ad is List ? ad : [?ad])) if (a is Map) a];
      final ok = l.isNotEmpty && l.every((a) => (a['enc'] is List ? (a['enc'] as List).isNotEmpty : a['enc'] != null));
      Keep.put('dns_secret', ok);
      if (mounted) setState(() => dnsSecret = ok);
    }).catchError((_) {});
  }

  List<(String, List<(_See, String)>)> get _table => switch (how) {
        0 => [
            ('Name of the site (youtube.com)', [(_See.yes, ''), (_See.yes, dnsSecret == true ? 'DNS is hidden, but the first hello still names the site' : 'From your DNS question and the first hello'), (_See.yes, 'Same')]),
            ('Which page, video or search', [(_See.yes, ''), (_See.no, 'Locked by https'), (_See.no, 'Locked by https')]),
            ('What you type, passwords, messages', [(_See.yes, 'Only on its own site'), (_See.no, 'Locked by https'), (_See.no, 'Locked by https')]),
            ('Your internet address (IP)', [(_See.yes, 'And the rough city from it'), (_See.yes, ''), (_See.yes, 'And your name on the bill')]),
            ('Your device (MAC, Mac name)', [(_See.part, 'Only browser and macOS version'), (_See.yes, ''), (_See.no, 'Sees the router, not the Mac')]),
            ('When and how much data', [(_See.part, 'Only for itself'), (_See.yes, ''), (_See.yes, '')]),
          ],
        1 => [
            ('Name of the site', [(_See.yes, ''), (_See.yes, ''), (_See.yes, '')]),
            ('Which page, video or search', [(_See.yes, ''), (_See.yes, 'Nothing is locked'), (_See.yes, 'Nothing is locked')]),
            ('What you type, passwords, messages', [(_See.yes, ''), (_See.yes, 'In plain text. Never type a password here'), (_See.yes, 'In plain text')]),
            ('Your internet address (IP)', [(_See.yes, ''), (_See.yes, ''), (_See.yes, '')]),
            ('Your device (MAC, Mac name)', [(_See.part, 'Browser and macOS version'), (_See.yes, ''), (_See.no, '')]),
            ('When and how much data', [(_See.part, 'Only for itself'), (_See.yes, ''), (_See.yes, '')]),
          ],
        _ => [
            ('Name of the site', [(_See.yes, ''), (_See.no, 'Sees only that a VPN is used'), (_See.no, 'Sees only that a VPN is used')]),
            ('Which page, video or search', [(_See.yes, ''), (_See.no, ''), (_See.no, '')]),
            ('What you type, passwords, messages', [(_See.yes, 'Only on its own site'), (_See.no, ''), (_See.no, '')]),
            ('Your internet address (IP)', [(_See.no, 'Sees the VPN\'s address'), (_See.yes, ''), (_See.yes, '')]),
            ('Your device (MAC, Mac name)', [(_See.part, 'Browser and macOS version'), (_See.yes, ''), (_See.no, '')]),
            ('When and how much data', [(_See.part, 'Only for itself'), (_See.yes, ''), (_See.yes, '')]),
          ],
      };

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    final px = view.display.size;
    final z = DateTime.now().timeZoneOffset;
    final learns = <(IconData, String, String, String)>[
      (Icons.public_rounded, 'Internet address (IP)', pub == null ? 'Press the button to see yours' : pub!.ip, 'Every answer has to be sent to it'),
      (Icons.place_rounded, 'City and internet company', pub == null ? '—' : [pub!.place, pub!.isp].where((x) => x.isNotEmpty).join(' • '), 'Looked up from the IP. Not your exact home'),
      (Icons.web_asset_rounded, 'Browser and system', 'macOS and your browser\'s version', 'The browser introduces itself'),
      (Icons.monitor_rounded, 'Screen', '${px.width.round()} × ${px.height.round()}, ${(view.devicePixelRatio * 100).round()}% size', 'Any page can ask with a script'),
      (Icons.translate_rounded, 'Language and time zone', '${Platform.localeName}, UTC${z.isNegative ? '-' : '+'}${z.inHours.abs()}${z.inMinutes % 60 == 0 ? '' : ':${z.inMinutes.abs() % 60}'}', 'Sent with every page'),
      (Icons.memory_rounded, 'Processor threads and graphics', '${Platform.numberOfProcessors} threads, name of the graphics chip', 'Together with the rest this can recognise your Mac again without cookies'),
      (Icons.cookie_rounded, 'That you came back', 'Cookies and your login', 'Saved by the site in your browser. A private window starts without them'),
      (Icons.alt_route_rounded, 'Where you came from', 'The site whose link you clicked', 'The browser passes it on'),
    ];
    const never = ['Exact location', 'Camera and microphone', 'Your files', 'Your Wi-Fi name and password', 'Other open tabs', 'Your history'];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Section(Icons.visibility_rounded, AppColors.cyan, 'Who sees what when you open a website', children: [
        Segmented(options: const ['Normal site (https)', 'Old site (http)', 'With a VPN'], selected: how, onChanged: (i) => setState(() => how = i)),
        const SizedBox(height: 14),
        Row(children: [
          const Expanded(flex: 4, child: SizedBox()),
          for (final h in const [(Icons.language_rounded, 'The website'), (Icons.router_rounded, 'Owner of the Wi-Fi'), (Icons.business_rounded, 'Internet company')])
            Expanded(flex: 3, child: Row(children: [Icon(h.$1, size: 16, color: AppColors.sub), const SizedBox(width: 6), Flexible(child: Text(h.$2, style: T.sub.copyWith(fontWeight: FontWeight.w700)))])),
        ]),
        for (final r in _table)
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 4, child: Text(r.$1, style: T.body)),
              for (final c in r.$2) Expanded(flex: 3, child: _cell(c)),
            ]),
          ),
        const SizedBox(height: 10),
        Text(
            how == 2
                ? 'The VPN company now sees what the internet company saw before, so use one you trust.'
                : dnsSecret == null
                    ? ''
                    : dnsSecret!
                        ? 'Your DNS is encrypted: good.'
                        : 'Your DNS questions are not encrypted now. Ping & speed > Change DNS turns that on.',
            style: T.sub),
      ]),
      const SizedBox(height: 14),
      Section(Icons.fingerprint_rounded, AppColors.violet, 'What a website learns about you', subtitle: 'As soon as the page opens, without asking', trailing: GlassButton('Show my IP', icon: Icons.public_rounded, primary: false, busy: asking, onPressed: asking ? null : _ask), children: [
        for (final l in learns)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(l.$1, size: 19, color: AppColors.violet),
              const SizedBox(width: 12),
              Expanded(flex: 3, child: Text(l.$2, style: T.body)),
              Expanded(flex: 4, child: SelectableText(l.$3, style: T.body.copyWith(fontWeight: FontWeight.w700))),
              Expanded(flex: 4, child: Text(l.$4, style: T.sub)),
            ]),
          ),
        const SizedBox(height: 12),
        const Text('Not without your yes', style: T.title),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final n in never) Pill(n, AppColors.green, icon: Icons.lock_rounded)]),
        const SizedBox(height: 10),
        const Text('"Show my IP" asks Cloudflare once. Everything else here is read on this Mac.', style: T.small),
      ]),
    ]);
  }

  Future<void> _ask() async {
    setState(() => asking = true);
    final s = await SpeedTest.meta();
    if (mounted) {
      setState(() {
        pub = s;
        asking = false;
      });
    }
  }

  Widget _cell((_See, String) c) {
    final (icon, color, word) = switch (c.$1) {
      _See.yes => (Icons.visibility_rounded, AppColors.orange, 'Sees it'),
      _See.part => (Icons.remove_red_eye_outlined, AppColors.amber, 'Partly'),
      _See.no => (Icons.visibility_off_rounded, AppColors.green, 'No'),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 17, color: color), const SizedBox(width: 6), Text(word, style: T.body.copyWith(fontWeight: FontWeight.w700))]),
        if (c.$2.isNotEmpty) Text(c.$2, style: T.small),
      ]),
    );
  }
}
