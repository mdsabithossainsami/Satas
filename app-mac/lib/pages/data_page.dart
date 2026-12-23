import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/datalog.dart';
import '../win/datause.dart';

/// All data use in one place: per app, per network, per day.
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
  String q = '';
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    _load();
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
        busyText = first ? 'Reading…' : null;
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
    final apps = (d?.apps ?? []).where((a) => a['name'] != 'Mobile hotspot' && DataUse.niceName('${a['name']}').toLowerCase().contains(q.toLowerCase())).toList();
    final top = apps.isEmpty ? 1 : _b(apps.first);
    final kids = _kids(d, total, down, up, apps, top);
    if (widget.embedded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, k) in kids.indexed) ...[if (i > 0) const SizedBox(height: 14), k]]);
    }
    return GlassPage(
      loading: busy && d != null,
      title: 'Data',
      subtitle: 'Per app, per network, per day',
      actions: [IconButton(onPressed: () => _load(force: true), icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again')],
      children: kids,
    );
  }

  List<Widget> _kids(DataUse? d, num total, num down, num up, List<Map<String, dynamic>> apps, num top) => [
        Segmented(options: [for (final r in ranges) r.$2], selected: range, onChanged: (i) {
          range = i;
          _load();
        }),
        if (busyText != null) Text(busyText!, style: T.sub),
        Loader(busy: busy && d == null, error: d == null ? err : null, retry: () => _load(force: true)),
        if (d != null && DataLog.firstDay != null) Text('Saved on this Mac since ${DataLog.firstDay} • kept forever', style: T.small),
        if (d != null) ...[
          BigStats([
            ('Total', fmtBytes(total), AppColors.cyan),
            ('Downloaded', fmtBytes(down), AppColors.green),
            ('Uploaded', fmtBytes(up), AppColors.violet),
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
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.apps_rounded, AppColors.violet, 'By app', subtitle: 'Only while the recorder runs: what macOS does not name stands under "${DataLog.notTold}"'),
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
