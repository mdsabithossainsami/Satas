import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// What is using the phone right now (RAM, CPU, recent apps) and how much storage each app takes.
class AppsPage extends StatefulWidget {
  const AppsPage({super.key});
  @override
  State<AppsPage> createState() => _AppsPageState();
}

class _AppsPageState extends State<AppsPage> {
  Json? live;
  Json? recent;
  List<Json>? sizes;
  int sort = 0; // 0 total, 1 data, 2 cache, 3 app
  bool showSystem = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _load();
    timer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final l = await PhoneApi.live();
      if (mounted) setState(() => live = l);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await Future.wait<Object>([PhoneApi.live(), PhoneApi.recentApps(60)]);
    if (mounted) {
      setState(() {
        live = r[0] as Json;
        recent = r[1] as Json;
      });
    }
    final s = await PhoneApi.appSizes();
    if (mounted) setState(() => sizes = s);
  }

  int _k(Json a) => ((a[const ['total', 'data', 'cache', 'app'][sort]] as num?) ?? 0).toInt();

  @override
  Widget build(BuildContext context) {
    final l = live;
    return GlassPage(
      title: 'Apps',
      subtitle: 'What runs now and how much space apps take',
      back: true,
      onRefresh: _load,
      children: [
        if (l != null && l['memory'] != null) _nowCard(l),
        if (recent != null) _recentCard(recent!),
        _sizesCard(),
      ],
    );
  }

  Widget _nowCard(Json l) {
    final mem = asJson(l['memory']);
    final total = (mem['total'] as num).toDouble();
    final avail = (mem['avail'] as num).toDouble();
    final cpu = ((l['cpuLoad'] as num?) ?? -1).toDouble();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.memory_rounded, AppColors.violet, 'Right now'),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Column(children: [
              RingGauge(
                value: cpu < 0 ? 0 : cpu / 100,
                size: 100,
                stroke: 9,
                colors: const [AppColors.green, AppColors.amber, AppColors.red],
                center: Text('${cpu < 0 ? '—' : cpu.toStringAsFixed(0)}%', style: T.num),
              ),
              const SizedBox(height: 6),
              const Text('CPU load', style: T.small),
            ]),
          ),
          Expanded(
            child: Column(children: [
              RingGauge(
                value: total > 0 ? (total - avail) / total : 0,
                size: 100,
                stroke: 9,
                center: Text('${total > 0 ? ((total - avail) * 100 / total).toStringAsFixed(0) : '—'}%', style: T.num),
              ),
              const SizedBox(height: 6),
              Text('RAM ${fmtBytes(total - avail)} / ${fmtBytes(total)}', style: T.small),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        const Text(
          'Android does not let apps see how much RAM or CPU other apps use (only the system can). '
          'Satas shows the whole phone here, the apps you used recently below, and every app\'s storage.',
          style: T.small,
        ),
      ]),
    );
  }

  Widget _recentCard(Json r) {
    final apps = asJsonList(r['apps']);
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.history_toggle_off_rounded, AppColors.cyan, 'Used in the last hour', subtitle: '${apps.length} apps'),
        const SizedBox(height: 8),
        if (apps.isEmpty) const Text('No apps used in the last hour.', style: T.small),
        for (final a in apps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              AppIcon(a['icon'], a['name'] as String, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a['name'] as String, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('Last used ${fmtTime(DateTime.fromMillisecondsSinceEpoch((a['last'] as num).toInt()))}', style: T.small),
                ]),
              ),
              Text(fmtDuration(Duration(milliseconds: (a['ms'] as num).toInt())), style: T.sub),
            ]),
          ),
      ]),
    );
  }

  Widget _sizesCard() {
    final all = sizes;
    if (all == null) {
      return const Glass(
        child: Row(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 14),
          Expanded(child: Text('Measuring every app…', style: T.sub)),
        ]),
      );
    }
    final list = all.where((a) => showSystem || a['system'] != true).toList()..sort((a, b) => _k(b).compareTo(_k(a)));
    final top = list.isEmpty ? 1 : _k(list.first).clamp(1, 1 << 62);
    final totalAll = list.fold<int>(0, (s, a) => s + _k(a));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.sd_storage_rounded, AppColors.amber, 'App storage',
            subtitle: '${list.length} apps • ${fmtBytes(totalAll)} • tap one to clear cache or uninstall'),
        const SizedBox(height: 12),
        Segmented(options: const ['Total', 'Data', 'Cache', 'App'], selected: sort, onChanged: (i) => setState(() => sort = i)),
        Row(children: [
          const Expanded(child: Text('Include system apps', style: T.small)),
          Switch(value: showSystem, onChanged: (v) => setState(() => showSystem = v)),
        ]),
        for (final a in list.take(80))
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => PhoneApi.openAppInfo(a['pkg'] as String),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                AppIcon(a['icon'], a['name'] as String, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(a['name'] as String, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(fmtBytes(_k(a)), style: T.num.copyWith(fontSize: 15)),
                    ]),
                    const SizedBox(height: 5),
                    GlassBar(_k(a) / top, height: 5, colors: [AppColors.amber, AppColors.orange]),
                    const SizedBox(height: 4),
                    Text('App ${fmtBytes((a['app'] as num).toInt())} • Data ${fmtBytes((a['data'] as num).toInt())} (of which cache ${fmtBytes((a['cache'] as num).toInt())})',
                        style: T.small.copyWith(fontSize: 10.5)),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
