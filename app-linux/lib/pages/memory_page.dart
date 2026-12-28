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
import '../win/clicks.dart' show dayOf;
import '../win/crashes.dart';
import '../win/daylog.dart';
import '../win/live.dart';
import '../win/mem_log.dart';
import '../win/pcinfo.dart';
import '../win/sysinfo.dart';
import 'heavy_apps.dart';
import 'system_widgets.dart';

/// The RAM tab: how full it is, a boost button, heavy apps in red, what each app used over time, history,
/// what was read and written, and the chips themselves.
class MemoryPage extends StatefulWidget {
  /// Opened over another page (with a back arrow) instead of as its own tab.
  final bool back;
  const MemoryPage({super.key, this.back = true});
  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> with LiveState {
  bool more = false, clearing = false, deep = false;
  int range = 0, histRange = 0; // 0 = today
  List<RamDay> days = [RamDay.read(DateTime.now())];
  List<RamDay>? allDays;
  List<RamBoost> boosts = RamBoosts.all();
  List<Minute> minutes = readMinutes(dayOf(DateTime.now()));
  IoTotals? io = IoTotals.read();
  DateTime _read = DateTime.now();
  Map<String, dynamic>? pc = Keep.get('pc_details');
  List<Crash>? crashes;

  /// The recorder adds a line a minute; read it again when a new one can be there.
  void _again() {
    io = IoTotals.read();
    if (DateTime.now().difference(_read).inSeconds < 60) return;
    _read = DateTime.now();
    minutes = readMinutes(dayOf(_read));
    boosts = RamBoosts.all();
    _load(range);
    _loadAll();
  }

  Future<void> _load(int i) async {
    final l = await RamDay.load(const [1, ...rangeDays][i]);
    if (mounted && range == i) setState(() => days = l);
  }

  Future<void> _loadAll() async {
    final l = await RamDay.load(0);
    if (mounted) setState(() => allDays = l);
  }

  @override
  void dispose() {
    live.removeListener(_again);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    live.addListener(_again);
    _loadAll();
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
    boosts = RamBoosts.all();
    if (mounted) setState(() => clearing = false);
  }

  Future<void> _deep() async {
    setState(() => deep = true);
    final before = live.mem?.available ?? 0;
    final r = await clearStandby();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    setState(() => deep = false);
    // the cache already counted as available, so what grows is the empty part
    final got = (live.mem?.available ?? 0) - before;
    if (r.$1) {
      RamBoosts.add(got > 0 ? got : 0, 0, 'cache');
      setState(() => boosts = RamBoosts.all());
    }
    toast(context, r.$1 ? 'File cache cleared${got > 0 ? ' • ${fmtBytes(got)} more available' : ''}' : r.$2.split('\n').first);
  }

  @override
  Widget build(BuildContext context) {
    final m = live.mem;
    final pct = m == null || m.total == 0 ? 0.0 : m.used / m.total;
    final c = ramColor(m);
    final apps = [...live.apps]..sort((a, b) => b.memory.compareTo(a.memory));
    final top = apps.isEmpty ? 1 : apps.first.memory;
    final ram = (pc?['ram'] as List?)?.cast<Map>() ?? const [];
    final size = ram.fold<num>(0, (a, r) => a + ((r['size'] as num?) ?? 0));
    final bad = (crashes ?? []).where((x) => x.kind == CrashKind.memory || x.kind == CrashKind.pc).length;
    final mine = apps.where((a) => !a.critical).toList();
    return GlassPage(
      title: 'RAM',
      subtitle: m == null ? 'Reading…' : '${fmtBytes(m.used)} of ${fmtBytes(m.total)} in use',
      back: widget.back,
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
                  GlassButton('Boost RAM', icon: Icons.bolt_rounded, busy: clearing, onPressed: clearing ? null : _clear),
                  GlassButton('Also clear file cache', icon: Icons.admin_panel_settings_outlined, primary: false, busy: deep, onPressed: deep ? null : _deep),
                ]),
                const SizedBox(height: 8),
                const Text('No app is closed and nothing is lost. Apps take back what they need, so the number goes up again as you use them.', style: T.small),
              ]),
            ),
          ]),
        ),
        BigStats([
          ('In use', m == null ? '—' : fmtBytes(m.used), c),
          ('Available', m == null ? '—' : fmtBytes(m.available), AppColors.green),
          ('Most used by', mine.isEmpty ? '—' : mine.first.name, AppColors.pink),
          ('Running apps', '${live.apps.length}', AppColors.cyan),
        ]),
        const HeavyApps(ram: true),
        _autoCard(),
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
          'Uses the most now',
          subtitle: 'Tap an app for more. The red button turns it off.',
          children: [
            for (final a in (more ? apps : apps.take(12)))
              AppRow(
                a,
                key: ValueKey(a.key),
                value: fmtBytes(a.memory),
                sub: '${a.procs.length} process${a.procs.length == 1 ? '' : 'es'}${m == null ? '' : ' • ${(a.memory / m.total * 100).toStringAsFixed(1)}% of all memory'}',
                part: top == 0 ? 0 : a.memory / top,
                color: heavyRam(a.memory, m?.total ?? 0) ? AppColors.red : (a.memory > 6e8 ? AppColors.amber : AppColors.violet),
                onTap: () => AppSheet.open(context, a),
              ),
            if (apps.length > 12)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: GlassButton(more ? 'Show less' : 'Show all ${apps.length}', primary: false, onPressed: () => setState(() => more = !more)),
              ),
          ],
        ),
        _most(),
        _history(),
        _readWrite(),
        _boosts(),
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

  Widget _autoCard() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
              child: CardHeader(Icons.auto_mode_rounded, AppColors.green, 'Boost by itself', subtitle: 'When RAM gets this full, Satas clears it in the background, at most every 15 minutes. Works where the desktop lets apps hand memory back (GNOME and KDE do).'),
            ),
            const SizedBox(width: 12),
            Switch(value: RamBoosts.auto, onChanged: (v) => setState(() => RamBoosts.auto = v)),
          ]),
          if (RamBoosts.auto) ...[
            const SizedBox(height: 12),
            Segmented(
              options: [for (final l in RamBoosts.limits) 'At $l%'],
              selected: RamBoosts.limits.indexOf(RamBoosts.limit).clamp(0, 2),
              onChanged: (i) => setState(() => RamBoosts.limit = RamBoosts.limits[i]),
            ),
          ],
        ]),
      );

  /// Which apps held the most memory, today or over months.
  Widget _most() {
    final l = topRam(days).take(10).toList();
    final total = live.mem?.total ?? 0;
    return Section(Icons.leaderboard_rounded, AppColors.amber, 'Used the most over time', subtitle: 'Average while the app was open, counted once a minute. Red = heavy.', children: [
      Segmented(
        options: const ['Today', ...rangeNames],
        selected: range,
        onChanged: (i) {
          setState(() => range = i);
          _load(i);
        },
      ),
      const SizedBox(height: 12),
      if (l.isEmpty)
        const Text('Nothing counted yet. The first numbers come after a few minutes.', style: T.sub)
      else
        NameBars([
          for (final e in l)
            (
              e.name,
              e.average,
              '${fmtBytes(e.average)}  •  top ${fmtBytes(e.most)}  •  ${spanText(e.minutes * 60)}',
              heavyRam(e.average.round(), total) ? AppColors.red : AppColors.amber,
            ),
        ]),
    ]);
  }

  Widget _history() {
    final spots = [for (final x in minutes) if (x.ram != null) FlSpot(x.at.millisecondsSinceEpoch.toDouble(), x.ram!)];
    final l = DayLog.last(histRange == 0 ? 1 : rangeDays[histRange - 1]).where((d) => d['ramAvg'] != null).toList();
    double avg(String k) => l.fold<double>(0, (a, d) => a + d.v(k)) / l.length;
    return Section(Icons.timeline_rounded, AppColors.violet, 'History', subtitle: 'How full the memory was', children: [
      Segmented(options: const ['Today', ...rangeNames], selected: histRange, onChanged: (i) => setState(() => histRange = i)),
      const SizedBox(height: 14),
      if (histRange == 0)
        TimeLine(spots: spots, color: AppColors.violet, unit: '%', minY: 0, maxY: 100, hole: const Duration(minutes: 5))
      else
        DayBars(values: fillDays({for (final d in l) d.day: d.v('ramAvg')}, rangeDays[histRange - 1]), color: AppColors.violet, label: (v) => '${v.round()}%', average: true),
      if (l.isNotEmpty) ...[
        const SizedBox(height: 14),
        InfoGrid([
          ('Average', '${avg('ramAvg').round()}%'),
          ('Most', '${l.map((d) => d.v('ramMax')).reduce((a, b) => a > b ? a : b).round()}%'),
          ('Least', '${l.map((d) => d.v('ramMin')).reduce((a, b) => a < b ? a : b).round()}%'),
        ]),
      ],
    ]);
  }

  Widget _readWrite() {
    final all = allDays ?? const <RamDay>[], today = all.where((d) => dayOf(d.day) == dayOf(DateTime.now())).firstOrNull;
    double sum(int i) => all.fold<double>(0, (a, d) => a + d.io[i]);
    final t = io;
    return Section(Icons.swap_vert_rounded, AppColors.cyan, 'Total read and write', subtitle: 'Everything that went between the drives and the memory', children: [
      if (t != null)
        BigStats([
          ('Read since start', fmtBytes(t.bytesRead), AppColors.cyan),
          ('Written since start', fmtBytes(t.bytesWritten), AppColors.violet),
          ('Back from swap', fmtBytes(t.pagesIn * IoTotals.page), AppColors.green),
          ('Moved to swap', fmtBytes(t.pagesOut * IoTotals.page), AppColors.amber),
        ]),
      const SizedBox(height: 14),
      InfoGrid([
        if (today != null) ('Read today', fmtBytes(today.io[0])),
        if (today != null) ('Written today', fmtBytes(today.io[1])),
        if (all.isNotEmpty) ('Read, all days Satas counted', fmtBytes(sum(0))),
        if (all.isNotEmpty) ('Written, all days Satas counted', fmtBytes(sum(1))),
      ]),
      if (all.length > 1) ...[
        const SizedBox(height: 14),
        DayBars(values: fillDays({for (final d in all) dayOf(d.day): d.io[0] + d.io[1]}, 30), color: AppColors.cyan, label: fmtBytes, height: 120),
      ],
      const SizedBox(height: 10),
      const Text('“Since start” means since this PC started. No PC counts the bytes inside the memory chips themselves; this is what went to and from the drives, and swap is the place on a drive for memory that does not fit. Unlike an SSD, RAM does not wear out from writing.', style: T.small),
    ]);
  }

  Widget _boosts() {
    final now = DateTime.now(), l = boosts.reversed.toList();
    final month = l.where((b) => now.difference(b.at).inDays < 30);
    return Section(Icons.bolt_rounded, AppColors.green, 'Boost history', children: [
      if (l.isEmpty)
        const Text('No boost yet. Press “Boost RAM” above and it is written down here.', style: T.sub)
      else ...[
        InfoGrid([
          ('Boosts in 30 days', '${month.length}'),
          ('Freed in 30 days', fmtBytes(month.fold<int>(0, (a, b) => a + b.freed))),
          ('Best one', fmtBytes(l.map((b) => b.freed).reduce((a, b) => a > b ? a : b))),
        ]),
        const SizedBox(height: 10),
        for (final b in l.take(8))
          KV('${dayName(b.at)}, ${fmtTime(b.at)}', '${fmtBytes(b.freed)} freed${b.apps > 0 ? ' from ${b.apps} processes' : ''}${switch (b.how) { 'auto' => ' • by itself', 'cache' => ' • file cache', _ => '' }}'),
      ],
    ]);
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
