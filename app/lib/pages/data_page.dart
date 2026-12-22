import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/datalog.dart';
import '../win/datause.dart';
import '../win/hotspot.dart';
import '../win/tracker.dart';

/// All data use in one place: per app, per network, per day, and the shared hotspot.
class DataPage extends StatefulWidget {
  final bool embedded; // inside the Network tab
  const DataPage({super.key, this.embedded = false});
  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  static const ranges = [(1, 'Today'), (7, '7 days'), (30, '30 days'), (90, '90 days'), (365, '1 year'), (0, 'All')];
  int range = 2;
  static final cache = <int, DataUse>{}; // kept while Satas is open
  String? err;
  bool busy = false;
  String? busyText;
  final probes = <String, Map<String, String>>{};
  Map<String, dynamic>? hot;
  String q = '';
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    _load();
    hotspotState().then((h) => mounted ? setState(() => hot = h) : null).catchError((_) => null);
  }

  Future<void> _load({bool force = false}) async {
    final days = ranges[range].$1;
    if (cache.containsKey(days) && !force) return setState(() {});
    final first = DataLog.empty;
    final old = DataLog.lastSync == null || DateTime.now().difference(DataLog.lastSync!).inMinutes > 10;
    if (first || old || force) {
      if (!first) cache[days] ??= DataLog.range(days); // show the saved days at once, refresh behind
      setState(() {
        busy = true;
        busyText = first ? 'First time: saving everything Windows still remembers (about 30 seconds)…' : null;
      });
      try {
        await DataLog.sync(first ? 60 : 3);
        cache.clear();
        err = null;
      } catch (e) {
        err = errText(e);
      }
    }
    cache[days] = DataLog.range(days);
    if (mounted) {
      setState(() {
        busy = false;
        busyText = null;
      });
    }
  }

  num _b(Map m) => ((m['down'] as num?) ?? 0) + ((m['up'] as num?) ?? 0);

  @override
  Widget build(BuildContext context) {
    final d = cache[ranges[range].$1];
    final total = d?.nets.fold<num>(0, (a, b) => a + ((b['bytes'] as num?) ?? 0)) ?? 0;
    final down = d?.apps.fold<num>(0, (a, b) => a + ((b['down'] as num?) ?? 0)) ?? 0;
    final up = d?.apps.fold<num>(0, (a, b) => a + ((b['up'] as num?) ?? 0)) ?? 0;
    final shared = d?.apps.where((a) => a['name'] == 'Mobile hotspot').firstOrNull;
    final apps = (d?.apps ?? []).where((a) => a['name'] != 'Mobile hotspot' && DataUse.niceName('${a['name']}').toLowerCase().contains(q.toLowerCase())).toList();
    final top = apps.isEmpty ? 1 : _b(apps.first);
    final kids = _kids(d, total, down, up, shared, apps, top);
    if (widget.embedded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, k) in kids.indexed) ...[if (i > 0) const SizedBox(height: 14), k]]);
    }
    return GlassPage(
      loading: busy && d != null,
      title: 'Data',
      subtitle: 'Per app, per network, per day and shared internet',
      actions: [IconButton(onPressed: () => _load(force: true), icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again')],
      children: kids,
    );
  }

  List<Widget> _kids(DataUse? d, num total, num down, num up, Map<String, dynamic>? shared, List<Map<String, dynamic>> apps, num top) => [
        Segmented(options: [for (final r in ranges) r.$2], selected: range, onChanged: (i) {
          range = i;
          _load();
        }),
        if (busyText != null) Text(busyText!, style: T.sub),
        Loader(busy: busy && d == null, error: d == null ? err : null, retry: () => _load(force: true)),
        if (d != null && DataLog.firstDay != null) Text('Saved on this PC since ${DataLog.firstDay} • kept forever, even after Windows forgets', style: T.small),
        if (d != null) ...[
          BigStats([
            ('Total', fmtBytes(total), AppColors.cyan),
            ('Downloaded', fmtBytes(down), AppColors.green),
            ('Uploaded', fmtBytes(up), AppColors.violet),
            ('Shared (hotspot)', fmtBytes(shared == null ? 0 : _b(shared)), AppColors.amber),
          ]),
          if (d.days.length > 1)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.calendar_month_rounded, AppColors.cyan, 'Every day', subtitle: 'All networks together'),
                const SizedBox(height: 12),
                DayBars(
                  values: fillDays({for (final x in d.days) '${x['day']}': _b(x)}, ranges[range].$1),
                  color: AppColors.cyan,
                  label: (v) => fmtBytes(v),
                ),
              ]),
            ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.wifi_rounded, AppColors.green, 'By network', subtitle: '${d.nets.length} networks used'),
              const SizedBox(height: 10),
              for (final n in d.nets) _bar(n['wifi'] == true ? Icons.wifi_rounded : (n['mobile'] == true ? Icons.signal_cellular_alt_rounded : Icons.settings_ethernet_rounded), '${n['name']}', (n['bytes'] as num?) ?? 0, total, AppColors.green, null),
            ]),
          ),
          _hotspot(shared),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.apps_rounded, AppColors.violet, 'By app', subtitle: '${apps.length} apps used the internet'),
              const SizedBox(height: 10),
              TextField(
                decoration: const InputDecoration(hintText: 'Search apps', isDense: true, prefixIcon: Icon(Icons.search_rounded, size: 18)),
                onChanged: (v) => setState(() => q = v),
              ),
              const SizedBox(height: 8),
              for (final a in (showAll ? apps : apps.take(25)))
                _bar(Icons.apps_rounded, DataUse.niceName('${a['name']}'), _b(a), top, AppColors.violet,
                    '↓ ${fmtBytes((a['down'] as num?) ?? 0)}   ↑ ${fmtBytes((a['up'] as num?) ?? 0)}', tip: '${a['name']}'),
              if (apps.length > 25 && !showAll)
                Padding(padding: const EdgeInsets.only(top: 8), child: GlassButton('Show all ${apps.length}', primary: false, onPressed: () => setState(() => showAll = true))),
            ]),
          ),
        ],
      ];

  Widget _hotspot(Map? shared) {
    final h = hot;
    final on = h?['state'] == 'On';
    final live = {for (final c in (h?['list'] as List? ?? [])) '${c['mac']}'.toLowerCase().replaceAll('-', ':')};
    final log = HotLog.read();
    final devs = (log['devices'] as Map).entries.toList()..sort((a, b) => ((b.value['last'] as num?) ?? 0).compareTo((a.value['last'] as num?) ?? 0));
    final sessions = (log['sessions'] as List).reversed.take(15).toList();
    String when(num? ms) => ms == null ? '—' : DateTime.fromMillisecondsSinceEpoch(ms.toInt()).toString().substring(0, 16);
    String mins(num m) => m >= 60 ? '${m ~/ 60} h ${(m % 60).toInt()} m' : '${m.toInt()} m';
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.wifi_tethering_rounded, AppColors.amber, 'Shared internet (Mobile hotspot)',
            subtitle: h == null ? 'Reading…' : (on ? 'On • ${h['ssid']} • ${h['band']} • ${h['clients']} of ${h['max']} connected' : 'Off'),
            trailing: GlassButton('Hotspot settings', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openSettingsPage('network-mobilehotspot'))),
        if (shared != null) ...[
          const SizedBox(height: 10),
          Text('In this time other devices used ${fmtBytes(_b(shared))} through this PC (↓ ${fmtBytes((shared['down'] as num?) ?? 0)}, ↑ ${fmtBytes((shared['up'] as num?) ?? 0)}).', style: T.sub),
        ],
        if (!Tracker.on)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('Devices are logged by the background recorder. Turn on "Record screen time" in Activity to keep a device list.', style: T.sub.copyWith(color: AppColors.amber)),
          ),
        const SizedBox(height: 10),
        Text('Devices that used this hotspot', style: T.title),
        if (devs.isEmpty) Text('None logged yet. Turn the hotspot on and connect a phone.', style: T.sub),
        for (final e in devs) _device(e.key, (e.value as Map).cast<String, dynamic>(), live.contains(e.key), when, mins),
        if (sessions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Latest sessions', style: T.title),
          for (final x in sessions)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                const Icon(Icons.schedule_rounded, size: 16),
                const SizedBox(width: 8),
                Expanded(child: Text('${(log['devices'] as Map)[x['mac']]?['name'] ?? x['mac']}  •  ${when(x['start'] as num?)} → ${when(x['end'] as num?).substring(11)}', style: T.sub)),
                Text(fmtBytes(((x['down'] as num?) ?? 0) + ((x['up'] as num?) ?? 0)), style: T.small),
              ]),
            ),
        ],
      ]),
    );
  }

  Widget _device(String mac, Map<String, dynamic> d, bool now, String Function(num?) when, String Function(num) mins) {
    final ip = '${d['ip'] ?? ''}';
    final p = probes[mac];
    final total = ((d['down'] as num?) ?? 0) + ((d['up'] as num?) ?? 0);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Glass(
        tint: now ? AppColors.green : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.smartphone_rounded, color: now ? AppColors.green : AppColors.amber),
            const SizedBox(width: 10),
            Expanded(child: Text('${d['name'] ?? 'Device'}', style: T.title)),
            if (now) Pill('Connected now', AppColors.green, icon: Icons.circle),
            const SizedBox(width: 8),
            Text('${d['shared'] == true ? '≈ ' : ''}${fmtBytes(total)}', style: T.num.copyWith(fontSize: 17)),
          ]),
          const SizedBox(height: 8),
          InfoGrid([
            ('IP address', ip.isEmpty ? '—' : ip),
            ('MAC address', '$mac${HotLog.randomMac(mac) ? ' (private, random)' : ''}'),
            ('Downloaded', fmtBytes((d['down'] as num?) ?? 0)),
            ('Uploaded', fmtBytes((d['up'] as num?) ?? 0)),
            ('Time connected', mins((d['minutes'] as num?) ?? 0)),
            ('First seen', when(d['first'] as num?)),
            ('Last seen', when(d['last'] as num?)),
            ('Hotspot name', '${d['ssid'] ?? '—'}'),
            if (p != null) for (final e in p.entries) (e.key, e.value),
          ], minWidth: 190),
          if (d['shared'] == true) Text('≈ Some minutes were shared with other devices; Windows does not count per device, so Satas splits it evenly.', style: T.small),
          const SizedBox(height: 8),
          Wrap(spacing: 10, children: [
            if (now && ip.isNotEmpty)
              GlassButton('Look closer', icon: Icons.search_rounded, primary: false, onPressed: () async {
                final r = await HotLog.probe(ip);
                if (mounted) setState(() => probes[mac] = r);
              }),
            GlassButton('Forget', icon: Icons.delete_outline_rounded, primary: false, onPressed: () => setState(() => HotLog.forget(mac))),
          ]),
        ]),
      ),
    );
  }

  Widget _bar(IconData icon, String name, num v, num top, Color c, String? sub, {String? tip}) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        Icon(icon, size: 20, color: c),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
              Text(fmtBytes(v), style: T.num.copyWith(fontSize: 15)),
            ]),
            const SizedBox(height: 5),
            GlassBar(top <= 0 ? 0 : (v / top).clamp(0, 1).toDouble(), colors: [c, c.withValues(alpha: 0.5)], height: 6),
            if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(sub, style: T.small)),
          ]),
        ),
      ]),
    );
    return tip == null ? row : Tooltip(message: tip, child: row);
  }
}
