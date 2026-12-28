import 'package:fl_chart/fl_chart.dart' show FlSpot;
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/keep.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/calm.dart';
import '../win/clicks.dart' show dayOf;
import '../win/daylog.dart';
import '../win/live.dart';
import '../win/power_log.dart';
import '../win/sysinfo.dart';
import '../win/windows.dart' show Windows;
import 'heavy_apps.dart';
import 'system_widgets.dart';

/// Everything about the processor, live: heat, load per thread, and every running app with its own off button.
class ProcessorPage extends StatefulWidget {
  const ProcessorPage({super.key});
  @override
  State<ProcessorPage> createState() => _ProcessorPageState();
}

class _ProcessorPageState extends State<ProcessorPage> with LiveState {
  int sort = 0; // processor, threads, disk, name
  int show = Windows.canSeeFront ? 0 : 3; // open apps, background, Linux, all
  int range = 0, histRange = 0; // 0 = today
  bool clearing = false;
  DateTime _read = DateTime.now();
  List<Minute> minutes = readMinutes(dayOf(DateTime.now()));
  bool more = false;
  String q = '';
  List<PowerDay> days = PowerDay.last(1);

  Future<void> _clear() async {
    setState(() => clearing = true);
    await calmCpu(context);
    if (mounted) setState(() => clearing = false);
  }

  List<AppUse> _list() {
    final l = live.apps.where((a) {
      if (q.isNotEmpty && !'${a.name} ${a.exe}'.toLowerCase().contains(q.toLowerCase())) return false;
      return switch (show) {
        0 => a.windows > 0 && !a.partOfWindows,
        1 => a.windows == 0 && !a.partOfWindows,
        2 => a.partOfWindows,
        _ => true,
      };
    }).toList();
    l.sort(switch (sort) {
      1 => (a, b) => b.threads.compareTo(a.threads),
      2 => (a, b) => (b.diskRead + b.diskWrite).compareTo(a.diskRead + a.diskWrite),
      3 => (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      _ => (a, b) => b.cpu != a.cpu ? b.cpu.compareTo(a.cpu) : b.cpuTime.compareTo(a.cpuTime),
    });
    return l;
  }

  @override
  Widget build(BuildContext context) {
    if (DateTime.now().difference(_read).inSeconds >= 60) {
      _read = DateTime.now();
      minutes = readMinutes(dayOf(_read));
    }
    final pc = Keep.get<Map<String, dynamic>>('pc_info');
    final temp = Temps.cpu;
    final list = _list();
    final shown = more ? list : list.take(12).toList();
    final top = list.isEmpty ? 1.0 : switch (sort) { 1 => list.first.threads.toDouble(), 2 => list.first.diskRead + list.first.diskWrite, _ => list.map((a) => a.cpu).reduce((a, b) => a > b ? a : b) };
    final used = topApps(days);
    return GlassPage(
      title: 'Processor',
      subtitle: pc?['cpu'] as String? ?? 'Live, every second',
      back: true,
      actions: [IconButton(tooltip: 'Crash history', icon: const Icon(Icons.report_gmailerrorred_rounded), onPressed: () => SubPage.open(context, const CrashPage(start: 1)))],
      children: [
        // heat first
        Glass(
          tint: temp == null ? null : tempColor(temp),
          child: temp == null
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const CardHeader(Icons.thermostat_rounded, AppColors.orange, 'Temperature'),
                  const SizedBox(height: 14),
                  const NoSensor(),
                  if (Temps.board != null) ...[const SizedBox(height: 12), KV('Mainboard sensor (not the processor)', '${Temps.board!.toStringAsFixed(0)}°C')],
                ])
              : Row(children: [
                  RingGauge(
                    value: temp / 100,
                    size: 130,
                    colors: [AppColors.green, tempColor(temp)],
                    center: Column(mainAxisSize: MainAxisSize.min, children: [
                      RollingText('${temp.round()}°', style: T.big.copyWith(color: tempColor(temp))),
                      Text(tempWord(temp), style: T.sub),
                    ]),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(children: [
                      LiveChart('Last 5 minutes', '${temp.toStringAsFixed(0)}°C', Temps.cpuHist, tempColor(temp), maxY: 105),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final t in Temps.cpuParts.where((t) => t.name != 'CPU Package').take(16)) Pill('${t.name.replaceFirst('CPU ', '')} ${t.c.round()}°', tempColor(t.c)),
                      ]),
                    ]),
                  ),
                ]),
        ),
        BigStats([
          ('In use', '${live.cpu.round()}%', AppColors.cyan),
          ('Speed now', live.ghz <= 0 ? '—' : '${live.ghz.toStringAsFixed(2)} GHz', AppColors.violet),
          ('Processes', '${live.procCount}', AppColors.green),
          ('Threads', '${live.threadCount}', AppColors.amber),
          if (live.gpuKnown) ('Graphics', '${live.gpu.round()}%', AppColors.pink),
        ]),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: CardHeader(Icons.speed_rounded, AppColors.cyan, 'Clear the processor', subtitle: 'Busy background apps wait for the app you use. Nothing is closed, and you can put it back.'),
              ),
              const SizedBox(width: 12),
              GlassButton('Clear CPU', icon: Icons.bolt_rounded, busy: clearing, onPressed: clearing ? null : _clear),
            ]),
            const CalmNote(),
          ]),
        ),
        const HeavyApps(cpu: true),
        Section(Icons.show_chart_rounded, AppColors.cyan, 'Last minute', children: [
          LiveChart('Processor', '${live.cpu.round()}%', live.cpuHist, AppColors.cyan, maxY: 100, height: 90),
          if (live.gpuKnown) const SizedBox(height: 14),
          if (live.gpuKnown) LiveChart('Graphics (GPU)', '${live.gpu.round()}%', live.gpuHist, AppColors.pink, maxY: 100, height: 50),
        ]),
        Section(Icons.grid_view_rounded, AppColors.violet, 'Every thread', subtitle: '${pc?['cores'] ?? '—'} cores, $cpuCount threads', children: [_cores()]),
        Section(
          Icons.apps_rounded,
          AppColors.green,
          'Running now',
          subtitle: 'Tap an app for its threads, priority and more. The red button turns it off.',
          children: [
            Row(children: [
              Expanded(child: Segmented(options: const ['Open apps', 'Background', 'Linux', 'All'], selected: show, onChanged: (i) => setState(() => show = i))),
              SizedBox(
                width: 190,
                child: TextField(decoration: const InputDecoration(hintText: 'Search', isDense: true, prefixIcon: Icon(Icons.search_rounded, size: 18)), onChanged: (v) => setState(() => q = v)),
              ),
            ]),
            const SizedBox(height: 10),
            Segmented(options: const ['Most processor', 'Most threads', 'Most file use', 'A–Z'], selected: sort, onChanged: (i) => setState(() => sort = i)),
            const SizedBox(height: 10),
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nothing here right now.', style: T.sub)),
            for (final a in shown)
              AppRow(
                a,
                key: ValueKey(a.key),
                value: switch (sort) { 1 => '${a.threads}', 2 => fmtRate(a.diskRead + a.diskWrite), _ => '${a.cpu.toStringAsFixed(1)}%' },
                sub: '${a.procs.length} process${a.procs.length == 1 ? '' : 'es'} • ${a.threads} threads • ${fmtBytes(a.memory)}',
                part: top <= 0 ? 0 : (switch (sort) { 1 => a.threads.toDouble(), 2 => a.diskRead + a.diskWrite, _ => a.cpu }) / top,
                color: heavyCpu(a.busy) ? AppColors.red : (a.cpu > 8 ? AppColors.amber : AppColors.cyan),
                onTap: () => AppSheet.open(context, a),
              ),
            if (list.length > 12)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: GlassButton(more ? 'Show less' : 'Show all ${list.length}', primary: false, onPressed: () => setState(() => more = !more)),
              ),
          ],
        ),
        Section(
          Icons.leaderboard_rounded,
          AppColors.amber,
          'Used the processor most',
          subtitle: 'Counted by Satas in the background, once a minute',
          children: [
            Segmented(
              options: const ['Today', ...rangeNames],
              selected: range,
              onChanged: (i) async {
                setState(() => range = i);
                final l = await PowerDay.load(const [1, ...rangeDays][i]);
                if (mounted && range == i) setState(() => days = l);
              },
            ),
            const SizedBox(height: 12),
            if (used.isEmpty) const Text('Nothing counted yet. The first numbers come after a few minutes.', style: T.sub),
            for (final e in used.take(10))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  SizedBox(width: 220, child: Text(e.$1, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Expanded(child: GlassBar(e.$2 / used.first.$2, colors: const [AppColors.amber, AppColors.orange], height: 7)),
                  SizedBox(width: 90, child: Text(fmtDuration(Duration(seconds: e.$2.round())), textAlign: TextAlign.right, style: T.sub)),
                ]),
              ),
          ],
        ),
        _history(),
        const StartupCard(),
        Section(Icons.info_outline_rounded, AppColors.blue, 'Details', children: [
          InfoGrid([
            ('Name', '${pc?['cpu'] ?? ''}'),
            ('Cores', '${pc?['cores'] ?? ''}'),
            ('Threads it can run at once', '$cpuCount'),
            ('Normal speed', live.baseMhz == 0 ? '' : '${(live.baseMhz / 1000).toStringAsFixed(2)} GHz'),
            ('Speed now', live.ghz <= 0 ? '' : '${live.ghz.toStringAsFixed(2)} GHz (${live.perf.round()}% of normal)'),
            ('Waiting for a turn', '${live.queue.round()} threads'),
            ('Thread switches', '${live.switches.round()} a second'),
            ('Open files', '${live.handleCount}'),
          ]),
        ]),
        _summary(used),
      ],
    );
  }

  Widget _history() {
    final spots = [for (final x in minutes) if (x.cpu != null) FlSpot(x.at.millisecondsSinceEpoch.toDouble(), x.cpu!)];
    final l = DayLog.last(histRange == 0 ? 1 : rangeDays[histRange - 1]).where((d) => d['cpuAvg'] != null).toList();
    return Section(Icons.timeline_rounded, AppColors.cyan, 'History', subtitle: 'How busy the processor was', children: [
      Segmented(options: const ['Today', ...rangeNames], selected: histRange, onChanged: (i) => setState(() => histRange = i)),
      const SizedBox(height: 14),
      if (histRange == 0)
        TimeLine(spots: spots, color: AppColors.cyan, unit: '%', minY: 0, maxY: 100, hole: const Duration(minutes: 5))
      else
        DayBars(values: fillDays({for (final d in l) d.day: d.v('cpuAvg')}, rangeDays[histRange - 1]), color: AppColors.cyan, label: (v) => '${v.round()}%', average: true),
      if (l.isNotEmpty) ...[
        const SizedBox(height: 14),
        InfoGrid([
          ('Average', '${(l.fold<double>(0, (a, d) => a + d.v('cpuAvg')) / l.length).round()}%'),
          ('Most in one minute', '${l.map((d) => d.v('cpuMax')).reduce((a, b) => a > b ? a : b).round()}%'),
          ('Least', '${l.map((d) => d.v('cpuMin')).reduce((a, b) => a < b ? a : b).round()}%'),
        ]),
      ],
    ]);
  }

  Widget _summary(List<(String, double)> used) {
    final l = DayLog.all();
    final heat = l.where((d) => d['cpuTempMax'] != null).toList();
    final cpu = l.where((d) => d['cpuAvg'] != null).toList();
    return SummaryCard(numbers: [
      if (cpu.isNotEmpty) ('Average today', '${cpu.last.v('cpuAvg').round()}%'),
      if (cpu.length > 1) ('Average of all days', '${(cpu.fold<double>(0, (a, d) => a + d.v('cpuAvg')) / cpu.length).round()}%'),
      if (heat.isNotEmpty) ('Hottest ever recorded', '${heat.map((d) => d.v('cpuTempMax')).reduce((a, b) => a > b ? a : b).round()}°C'),
      if (used.isNotEmpty) ('Works it most', used.first.$1),
    ], chart: cpu.length > 1 ? DayBars(values: fillDays({for (final d in cpu) d.day: d.v('cpuAvg')}, 30), color: AppColors.cyan, label: (v) => '${v.round()}%', average: true, height: 110) : null);
  }

  Widget _cores() => LayoutBuilder(builder: (_, c) {
        final n = live.cores.length;
        if (n == 0) return const SizedBox(height: 110);
        final w = ((c.maxWidth - (n - 1) * 8) / n).clamp(10.0, 60.0);
        return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (var i = 0; i < n; i++)
            Column(children: [
              Container(
                width: w,
                height: 90,
                alignment: Alignment.bottomCenter,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(8)),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: w,
                  height: 90 * live.cores[i] / 100,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [AppColors.cyan, live.cores[i] > 80 ? AppColors.red : AppColors.violet]),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('${live.cores[i].round()}', style: T.small),
            ]),
        ]);
      });
}
