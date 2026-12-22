import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/edition.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String minsLabel(int m) => m >= 60 ? '${m ~/ 60}h${m % 60 > 0 ? ' ${m % 60}m' : ''}' : '${m}m';

/// Daily screen-time limit for one app ([pkg]) or the whole phone (pkg == null). Returns the new limits.
Future<Json?> editLimit(BuildContext context, Json limits, String? pkg, String name) async {
  final current = pkg == null ? ((limits['total'] as num?)?.toInt() ?? 0) : ((asJson(limits['apps'])[pkg] as num?)?.toInt() ?? 0);
  var minutes = current == 0 ? (pkg == null ? 240 : 60) : current;
  final res = await glassSheet<int>(context, (ctx) {
    return StatefulBuilder(builder: (ctx, setS) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(pkg == null ? 'Daily screen-time limit' : 'Daily limit for $name', style: T.big.copyWith(fontSize: 22)),
        const SizedBox(height: 6),
        const Text('When you pass it, Satas sends a "you are overusing your phone" notification.', style: T.sub),
        const SizedBox(height: 18),
        Center(child: Text(minsLabel(minutes), style: T.hero)),
        Slider(
          value: minutes.toDouble(),
          min: 5,
          max: pkg == null ? 720 : 360,
          divisions: pkg == null ? 143 : 71,
          activeColor: AppColors.cyan,
          onChanged: (v) => setS(() => minutes = v.round()),
        ),
        const SizedBox(height: 10),
        Row(children: [
          if (current > 0) ...[
            Expanded(child: GlassButton('Remove limit', primary: false, icon: Icons.close_rounded, onPressed: () => Navigator.pop(ctx, 0))),
            const SizedBox(width: 10),
          ],
          Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, minutes))),
        ]),
      ]);
    });
  });
  if (res == null) return null;
  final l = Map<String, dynamic>.from(limits);
  if (pkg == null) {
    l['total'] = res;
  } else {
    final apps = Map<String, dynamic>.from(asJson(l['apps']));
    res == 0 ? apps.remove(pkg) : apps[pkg] = res;
    l['apps'] = apps;
  }
  await Store.setJson('limits', l);
  await PhoneApi.setPref('limit_alerts', '');
  PhoneApi.ensureService();
  return l;
}

/// One app: two weeks of screen time, opens, notifications and data, plus its daily limit.
class AppDetailPage extends StatefulWidget {
  final String pkg;
  final String name;
  final Object? icon;
  const AppDetailPage({super.key, required this.pkg, required this.name, this.icon});

  static void open(BuildContext context, Json app) {
    final pkg = '${app['pkg'] ?? ''}';
    if (pkg.isEmpty) {
      toast(context, 'This is part of Android, not an app');
      return;
    }
    SubPage.open(context, AppDetailPage(pkg: pkg, name: '${app['name'] ?? pkg}', icon: app['icon']));
  }

  @override
  State<AppDetailPage> createState() => _AppDetailPageState();
}

class _AppDetailPageState extends State<AppDetailPage> {
  Json? d;
  Json limits = {};
  int metric = 0; // chart: 0 time, 1 opens, 2 notifications, 3 data

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Future.wait<Object?>([PhoneApi.appDetail(widget.pkg, 14), Store.json('limits')]);
    if (!mounted) return;
    setState(() {
      d = r[0] as Json;
      limits = r[1] is Map ? asJson(r[1]) : {};
    });
  }

  int _v(Json day, int m) => switch (m) {
        0 => (day['ms'] as num).toInt(),
        1 => (day['opens'] as num).toInt(),
        2 => (day['notifications'] as num).toInt(),
        _ => (day['wifi'] as num).toInt() + (day['mobile'] as num).toInt(),
      };

  String _fmt(int v, int m) => switch (m) {
        0 => fmtDuration(Duration(milliseconds: v)),
        3 => fmtBytes(v),
        _ => '$v',
      };

  @override
  Widget build(BuildContext context) {
    final data = d;
    final days = asJsonList(data?['days']);
    final today = days.isEmpty ? null : days.first;
    int sum(int m) => days.fold(0, (a, x) => a + _v(x, m));
    final limit = (asJson(limits['apps'])[widget.pkg] as num?)?.toInt() ?? 0;
    final todayMs = today == null ? 0 : (today['ms'] as num).toInt();
    final over = limit > 0 && todayMs ~/ 60000 >= limit;
    return GlassPage(
      title: widget.name,
      subtitle: data == null ? null : [if (data['version'] != null) 'Version ${data['version']}', widget.pkg].join(' • '),
      back: true,
      onRefresh: _load,
      children: [
        Glass(
          child: Row(children: [
            AppIcon(data?['icon'] ?? widget.icon, widget.name, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Today', style: T.small),
                Text(fmtDuration(Duration(milliseconds: todayMs)), style: T.big.copyWith(color: over ? AppColors.red : null)),
                Text('on screen', style: T.small),
              ]),
            ),
            GlassButton('App info', icon: Icons.info_outline_rounded, primary: false, onPressed: () => PhoneApi.openAppInfo(widget.pkg)),
          ]),
        ),
        if (data == null)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else ...[
          Glass(
            child: Column(children: [
              Row(children: [
                Expanded(child: _stat(Icons.touch_app_rounded, AppColors.cyan, 'Opened', '${today?['opens'] ?? 0}', 'times')),
                if (!kFamily) Expanded(child: _stat(Icons.notifications_rounded, AppColors.amber, 'Notifications', '${today?['notifications'] ?? 0}', '')),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: _stat(Icons.wifi_rounded, AppColors.blue, 'Wi-Fi data', fmtBytes((today?['wifi'] as num?) ?? 0), '')),
                Expanded(child: _stat(Icons.signal_cellular_alt_rounded, AppColors.amber, 'Mobile data', fmtBytes((today?['mobile'] as num?) ?? 0), '')),
              ]),
            ]),
          ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bar_chart_rounded, AppColors.violet, 'Last 14 days', subtitle: 'Total ${_fmt(sum(metric), metric)}'),
              const SizedBox(height: 12),
              if (kFamily)
                Segmented(options: const ['Screen time', 'Opens', 'Data'], selected: metric == 3 ? 2 : metric, onChanged: (i) => setState(() => metric = i == 2 ? 3 : i))
              else
                Segmented(options: const ['Screen time', 'Opens', 'Notifications', 'Data'], selected: metric, onChanged: (i) => setState(() => metric = i)),
              const SizedBox(height: 14),
              _chart(days.reversed.toList()),
            ]),
          ),
          Glass(
            onTap: () async {
              final l = await editLimit(context, limits, widget.pkg, widget.name);
              if (l != null && mounted) setState(() => limits = l);
            },
            child: Row(children: [
              IconBadge(Icons.hourglass_bottom_rounded, over ? AppColors.red : AppColors.amber, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Daily limit', style: T.title),
                  Text(limit == 0 ? 'No limit • tap to set one' : (over ? 'Over the limit of ${minsLabel(limit)} today' : '${minsLabel(limit)} a day'),
                      style: T.small.copyWith(color: over ? AppColors.red : null)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.sub),
            ]),
          ),
          Glass(
            child: Column(children: [
              KV('Screen time (14 days)', _fmt(sum(0), 0)),
              KV('Opened (14 days)', '${sum(1)} times'),
              if (!kFamily) KV('Notifications (14 days)', '${sum(2)}'),
              KV('Data (14 days)', fmtBytes(sum(3))),
              if (data['installed'] != null) KV('Installed', _day(data['installed'] as num)),
              if (data['updated'] != null) KV('Last updated', _day(data['updated'] as num)),
            ]),
          ),
        ],
      ],
    );
  }

  String _day(num ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${m[t.month - 1]} ${t.day}, ${t.year}';
  }

  Widget _stat(IconData i, Color c, String k, String v, String unit) => Row(children: [
        IconBadge(i, c, size: 34),
        const SizedBox(width: 10),
        Expanded(child: Stat(k, v, unit: unit.isEmpty ? null : unit)),
      ]);

  Widget _chart(List<Json> list) {
    final maxV = list.fold<int>(1, (a, x) => math.max(a, _v(x, metric)));
    final colors = [
      [AppColors.violet, AppColors.pink],
      [AppColors.cyan, AppColors.blue],
      [AppColors.amber, AppColors.orange],
      [AppColors.blue, AppColors.cyan],
    ][metric];
    return SizedBox(
      height: 140,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final x in list)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(end: _v(x, metric) / maxV),
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOutBack,
                  builder: (_, v, __) => Container(
                    height: math.max(3, v.clamp(0, 1.15) * 100),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: colors),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(_wd[DateTime.parse('${x['day']}').weekday - 1].substring(0, 1), style: T.small.copyWith(fontSize: 10)),
              ]),
            ),
          ),
      ]),
    );
  }
}
