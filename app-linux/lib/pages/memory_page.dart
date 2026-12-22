import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/keep.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/daylog.dart';
import '../win/crashes.dart';
import '../win/live.dart';
import '../win/pcinfo.dart';
import 'system_widgets.dart';

/// Everything about memory (RAM): what fills it, which apps use it most, one-click clearing, crashes.
class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});
  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> with LiveState {
  bool more = false, clearing = false, deep = false;
  Map<String, dynamic>? pc = Keep.get('pc_details');
  List<Crash>? crashes;

  @override
  void initState() {
    super.initState();
    if (pc == null) {
      pcDetails().then((r) {
        Keep.put('pc_details', r, disk: true);
        if (mounted) setState(() => pc = r);
      }).catchError((_) {});
    }
    readCrashes().then((l) {
      if (mounted) setState(() => crashes = l);
    }).catchError((_) {
      if (mounted) setState(() => crashes = []);
    });
  }

  Future<void> _clear() async {
    setState(() => clearing = true);
    await clearRam(context);
    if (mounted) setState(() => clearing = false);
  }

  Future<void> _deep() async {
    setState(() => deep = true);
    final before = live.mem?.available ?? 0;
    final r = await clearStandby();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    setState(() => deep = false);
    final got = (live.mem?.available ?? 0) - before;
    toast(context, r.$1 ? 'File cache cleared${got > 0 ? ' • ${fmtBytes(got)} more available' : ''}' : r.$2.split('\n').first);
  }

  @override
  Widget build(BuildContext context) {
    final m = live.mem;
    final pct = m == null || m.total == 0 ? 0.0 : m.used / m.total;
    final c = pct > 0.9 ? AppColors.red : (pct > 0.75 ? AppColors.amber : AppColors.violet);
    final apps = [...live.apps]..sort((a, b) => b.memory.compareTo(a.memory));
    final top = apps.isEmpty ? 1 : apps.first.memory;
    final ram = (pc?['ram'] as List?)?.cast<Map>() ?? const [];
    final size = ram.fold<num>(0, (a, r) => a + ((r['size'] as num?) ?? 0));
    final bad = (crashes ?? []).where((x) => x.kind == CrashKind.memory || x.kind == CrashKind.pc).length;
    return GlassPage(
      title: 'Memory',
      subtitle: m == null ? 'Reading…' : '${fmtBytes(m.used)} of ${fmtBytes(m.total)} in use',
      back: true,
      children: [
        Glass(
          tint: c,
          child: Row(children: [
            RingGauge(
              value: pct,
              size: 150,
              colors: [AppColors.cyan, c],
              center: Column(mainAxisSize: MainAxisSize.min, children: [
                RollingText('${(pct * 100).round()}%', style: T.big),
                const Text('in use', style: T.sub),
              ]),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                LiveChart('Last minute', m == null ? '' : '${fmtBytes(m.available)} available', live.ramHist, c, maxY: 100),
                const SizedBox(height: 16),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  GlassButton('Clear memory', icon: Icons.bolt_rounded, busy: clearing, onPressed: clearing ? null : _clear),
                  GlassButton('Also clear file cache', icon: Icons.admin_panel_settings_outlined, primary: false, busy: deep, onPressed: deep ? null : _deep),
                ]),
                const SizedBox(height: 8),
                const Text('No app is closed and nothing is lost. Apps take back what they need, so the number goes up again as you use them.', style: T.small),
              ]),
            ),
          ]),
        ),
        Section(Icons.thermostat_rounded, AppColors.orange, 'Memory temperature', children: [
          if (Temps.ram != null)
            Row(children: [
              Text('${Temps.ram!.toStringAsFixed(0)}°C', style: T.hero.copyWith(color: tempColor(Temps.ram!))),
              const SizedBox(width: 14),
              Text(tempWord(Temps.ram!), style: T.sub),
            ])
          else
            const NoSensor(ram: true),
        ]),
        if (m != null)
          Section(Icons.stacked_bar_chart_rounded, AppColors.cyan, 'What fills it', children: [
            _bar(m.total.toDouble()),
            const SizedBox(height: 14),
            InfoGrid([
              ('In use', fmtBytes(m.used)),
              ('Available', fmtBytes(m.available)),
              ('File cache (given back when needed)', fmtBytes(live.standby)),
              ('Empty', fmtBytes(live.freeList)),
              ('Waiting to be saved to disk', fmtBytes(live.modified)),
              if (m.swapTotal > 0) ('Moved to swap', '${fmtBytes(m.swapTotal - m.swapFree)} of ${fmtBytes(m.swapTotal)}'),
              if (m.zram > 0) ('Compressed', fmtBytes(m.zram)),
              ('Promised to apps', fmtBytes(m.commit)),
              ('Linux itself, always in memory', fmtBytes(m.kernelNonpaged)),
              ('Linux itself, can be given back', fmtBytes(m.kernelPaged)),
              ('Moving to and from disk', '${live.pagesSec.round()} pages a second'),
              ('Open files and things', '${m.handles}'),
            ]),
          ]),
        Section(
          Icons.apps_rounded,
          AppColors.violet,
          'Uses the most memory',
          subtitle: 'Tap an app for more. The red button turns it off.',
          children: [
            for (final a in (more ? apps : apps.take(12)))
              AppRow(
                a,
                key: ValueKey(a.key),
                value: fmtBytes(a.memory),
                sub: '${a.procs.length} process${a.procs.length == 1 ? '' : 'es'}${m == null ? '' : ' • ${(a.memory / m.total * 100).toStringAsFixed(1)}% of all memory'}',
                part: top == 0 ? 0 : a.memory / top,
                color: a.memory > 1.5e9 ? AppColors.red : (a.memory > 6e8 ? AppColors.amber : AppColors.violet),
                onTap: () => AppSheet.open(context, a),
              ),
            if (apps.length > 12)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: GlassButton(more ? 'Show less' : 'Show all ${apps.length}', primary: false, onPressed: () => setState(() => more = !more)),
              ),
          ],
        ),
        Glass(
          onTap: () => SubPage.open(context, const CrashPage()),
          child: Row(children: [
            Expanded(
              child: CardHeader(
                Icons.report_gmailerrorred_rounded,
                AppColors.red,
                'Crash history',
                subtitle: crashes == null
                    ? 'Reading Linux\'s log…'
                    : (crashes!.isEmpty ? 'No crash in the last 90 days' : '${crashes!.length} in the last 90 days${bad > 0 ? ', $bad of the PC or memory' : ''} • last: ${crashes!.first.title}'),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.sub),
          ]),
        ),
        Section(Icons.developer_board_rounded, AppColors.blue, 'Memory chips', subtitle: pc == null ? 'Reading…' : null, children: [
          if (pc != null)
            InfoGrid([
              if (size > 0) ('Installed', fmtBytes(size)) else ('Linux sees', fmtBytes(m?.total ?? 0)),
              if (ram.isEmpty) ('More', 'This PC does not tell Linux which memory chips it has'),
              ('Type', ram.isEmpty ? '' : '${ram.first['type'] ?? ''}'),
              ('Speed', ram.isEmpty ? '' : '${'${ram.first['run']}'.isEmpty ? ram.first['speed'] : ram.first['run']} MT/s'),
              ('Made by', ram.isEmpty ? '' : '${ram.first['maker'] ?? ''}'),
              ('Part', ram.isEmpty ? '' : '${ram.first['part'] ?? ''}'),
              ('Chips / modules', ram.isEmpty ? '' : '${ram.length} × ${fmtBytes((ram.first['size'] as num?) ?? 0)}'),
              ('Can be upgraded', '${ram.isEmpty ? '' : ram.first['type']}'.startsWith('LP') ? 'No, it is soldered to the mainboard' : ''),
              ('Kept by hardware', m == null || size == 0 ? '' : fmtBytes(size - m.total)),
            ]),
        ]),
        _summary(),
      ],
    );
  }

  Widget _summary() {
    final l = DayLog.all().where((d) => d['ramAvg'] != null).toList();
    return SummaryCard(numbers: [
      if (l.isNotEmpty) ('Average today', '${l.last.v('ramAvg').round()}%'),
      if (l.isNotEmpty) ('Most today', '${l.last.v('ramMax').round()}%'),
      if (l.length > 1) ('Average of all days', '${(l.fold<double>(0, (a, d) => a + d.v('ramAvg')) / l.length).round()}%'),
      if (live.apps.isNotEmpty) ('Uses the most now', live.apps.reduce((a, b) => a.memory > b.memory ? a : b).name),
    ], chart: l.length > 1 ? DayBars(values: fillDays({for (final d in l) d.day: d.v('ramAvg')}, 30), color: AppColors.violet, label: (v) => '${v.round()}%', average: true, height: 110) : null);
  }

  Widget _bar(double total) {
    final m = live.mem!;
    final parts = [
      ('In use', (m.used - live.modified).clamp(0, total).toDouble(), AppColors.violet),
      ('To save', live.modified, AppColors.orange),
      ('File cache', live.standby, AppColors.cyan),
      ('Empty', live.freeList, Colors.white.withValues(alpha: 0.14)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          height: 22,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final p in parts) Expanded(flex: (p.$2 / total * 1000).round().clamp(1, 1000), child: ColoredBox(color: p.$3))]),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 6, children: [
        for (final p in parts)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 6),
            Text('${p.$1} ${fmtBytes(p.$2)}', style: T.small),
          ]),
      ]),
    ]);
  }
}
