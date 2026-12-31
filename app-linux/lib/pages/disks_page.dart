import 'dart:async';
import 'dart:isolate';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/disk_history.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/motion.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/bench.dart';
import '../win/disk.dart';
import '../ui/summary.dart';
import '../win/live.dart';
import '../win/smart.dart';
import 'disk_apps.dart';
import 'disk_parts.dart';
import 'files_tools_page.dart' show DuplicatesPage;
import 'system_widgets.dart' show fmtRate;
import 'tools/common.dart';

String fmtTB(double b) => b >= 1e12 ? '${(b / 1e12).toStringAsFixed(2)} TB' : b >= 1e9 ? '${(b / 1e9).toStringAsFixed(1)} GB' : '${(b / 1e6).toStringAsFixed(0)} MB';

/// "5.318 TB (5,318.4 GB)": as exact as the drive counts.
String fmtExact(double b) => b >= 1e12 ? '${(b / 1e12).toStringAsFixed(3)} TB' : b >= 1e9 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB';
String fmtHours(double h) {
  if (h < 1) return '${(h * 60).round()} min';
  if (h < 48) return '${h.toInt()} h';
  final d = h / 24;
  if (d < 60) return '${d.toStringAsFixed(0)} days (${h.toInt()} h)';
  return '${(d / 30.4).toStringAsFixed(1)} months (${h.toInt()} h)';
}

Color healthColor(int v) => v >= 90 ? AppColors.green : v >= 70 ? AppColors.amber : v >= 40 ? AppColors.orange : AppColors.red;
Color tempColor(int c, int warn) => c >= (warn > 0 ? warn : 70) ? AppColors.red : c >= 55 ? AppColors.orange : c >= 45 ? AppColors.amber : AppColors.green;

class DisksPage extends StatefulWidget {
  const DisksPage({super.key});
  @override
  State<DisksPage> createState() => _DisksPageState();
}

class _DisksPageState extends State<DisksPage> with LiveState, PartsAware {
  List<DiskInfo> disks = [];
  int sel = 0;
  int view = 0; // one of [_views]
  static const _views = ['Overview', 'Space', 'Apps', 'History', 'Test & settings'];
  int range = 0; // temperature: 0 = 24 hours, then RangePicker's
  int dayRange = 1;
  int moreEvents = 15;
  Timer? slow;
  String? error;
  String? benchMsg;
  bool benching = false;
  int benchMb = 1024;

  @override
  void initState() {
    super.initState();
    _read(record: true);
    slow = Timer.periodic(const Duration(seconds: 5), (_) => _read(record: true));
  }

  @override
  void dispose() {
    slow?.cancel();
    super.dispose();
  }

  /// A page of a drive that is away is drawn by this one: it has to follow.
  final tick = ValueNotifier<int>(0);
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    tick.value++;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    SmartHelper.poke();
  }

  String? helperSay;
  Future<void> _helper() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Set up the disk helper?'),
        content: const SizedBox(
          width: 460,
          child: Text('Linux shows the full health of a drive only to the administrator. Satas installs smartmontools (free, open source) from the store of your Linux and lets it run every 5 minutes.\n\n'
              'It only reads the drives. It never writes to them. Linux asks for your password once; you can remove it here at any time.'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Set it up'))],
      ),
    );
    if (ok != true) return;
    setState(() => helperSay = 'Starting…');
    final e = await SmartHelper.install((s) => mounted ? setState(() => helperSay = s) : null);
    if (!mounted) return;
    setState(() => helperSay = null);
    toast(context, e ?? 'Done. Every drive you plug in now shows its health');
    _read(record: true);
  }

  void _read({bool record = false}) {
    try {
      final d = readDisks();
      if (record) DiskHistory.record(d);
      if (mounted) setState(() => disks = d);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (disks.isEmpty) {
      return GlassPage(title: 'Disks', subtitle: 'Health, temperature and history', children: [
        error == null ? const Skeleton() : EmptyHint(Icons.error_outline, 'Could not read the disks', error!),
      ]);
    }
    final d = disks[sel.clamp(0, disks.length - 1)];
    final h = d.health;
    final view = Parts.view('Disks', _views, this.view);
    return GlassPage(
      title: 'Disks',
      subtitle: '${disks.length} drive${disks.length == 1 ? '' : 's'} • read straight from the drive, nothing is sent anywhere',
      parts: 'Disks',
      actions: [
        IconButton(tooltip: 'Copy a full report', onPressed: () => _copyReport(d), icon: Icon(Icons.copy_all_rounded, color: AppColors.text)),
      ],
      children: [
        if (disks.length > 1) Part('Table of all drives', _all()),
        if (disks.length > 1)
          Segmented(options: [for (final x in disks) '${x.letters.isEmpty ? 'Disk ${x.number}' : x.letters.map(placeName).join(' ')} · ${x.model}'], selected: sel, onChanged: (i) => setState(() => sel = i)),
        _top(d),
        PartTabs('Disks', options: _views, selected: view, onChanged: (i) => setState(() => this.view = i)),
        ...switch (view) {
          0 => [
              if (h == null)
                EmptyHint(Icons.info_outline_rounded, 'No health report yet', d.error ?? 'This drive does not share one.',
                    action: SmartHelper.installed || virtualDrive(d.model) ? null : GlassButton(helperSay ?? 'Set up the disk helper', icon: Icons.health_and_safety_rounded, busy: helperSay != null, onPressed: helperSay != null ? null : _helper)),
              if (h != null) _numbers(d, h),
              _volumes(d),
              _parts(d),
              if (h != null) ...[if (!h.ata || h.wear) _life(d, h), _why(d, h)],
              if (d.attrs.isNotEmpty) _attrs(d),
              ..._before(),
            ],
          1 => [
              SpaceView(d),
              TileGrid([TileItem(Icons.copy_all_rounded, AppColors.pink, 'Duplicate files', 'Same files kept twice', () => SubPage.open(context, const DuplicatesPage()))]),
            ],
          2 => [const DiskAppsView()],
          3 => [
              ..._history(d),
              ..._before(),
            ],
          _ => [_speed(d), _settings(d), _helperCard(), if (h != null && !h.ata) _raw(d, h)],
        },
        Part('Summary', _summary(d)),
      ],
    );
  }

  List<Widget> _history(DiskInfo d) => [
        _writeChart(d),
        if (DiskHistory.series(d.id, 't').isNotEmpty) _tempChart(d),
        if (DiskHistory.series(d.id, 'health').isNotEmpty) _healthChart(d),
        _dayTable(d),
        _events(d),
      ];

  /// Every connected drive in one table.
  Widget _all() {
    Widget c(String t, double w, [Color? col]) => SizedBox(width: w, child: Text(t, textAlign: TextAlign.right, maxLines: 1, style: T.body.copyWith(color: col, fontWeight: FontWeight.w700)));
    Widget head(String t, double w) => SizedBox(width: w, child: Text(t, textAlign: TextAlign.right, style: T.small));
    return Glass(
      child: Column(children: [
        Row(children: [const Expanded(child: Text('Connected drives', style: T.title)), head('Health', 80), head('Heat', 80), head('Read today', 110), head('Written today', 120), head('Free', 110)]),
        const SizedBox(height: 6),
        for (final (i, d) in disks.indexed)
          InkWell(
            onTap: () => setState(() => sel = i),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Icon(d.bus == 'USB' ? Icons.usb_rounded : Icons.storage_rounded, size: 20, color: i == sel ? AppColors.cyan : AppColors.sub),
                const SizedBox(width: 10),
                Expanded(child: Text('${d.letters.map(placeName).join(' ')}  ${d.model}  •  ${fmtTB(d.size.toDouble())} ${d.ssd ? 'SSD' : 'hard disk'}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (d.health case final h?) c('${scoreOf(h, warnC: d.limits?.warnC ?? 0).value}%', 80, healthColor(scoreOf(h).value)) else c('—', 80, AppColors.faint),
                if (d.temp case final t?) c('$t°C', 80, tempColor(t, d.limits?.warnC ?? 0)) else c('—', 80, AppColors.faint),
                c(fmtTB(DiskHistory.today(d).$1), 110),
                c(fmtTB(DiskHistory.today(d).$2), 120),
                c(_space(d).$2 == 0 ? '—' : fmtBytes(_space(d).$2 - _space(d).$1), 110),
              ]),
            ),
          ),
      ]),
    );
  }

  /// The partition table: also parts that are not open, such as Windows.
  Widget _parts(DiskInfo d) {
    final l = readParts(d.number);
    if (l.length < 2) return const SizedBox.shrink();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.account_tree_rounded, AppColors.blue, 'Parts of this drive', subtitle: 'As its partition table says'),
        const SizedBox(height: 10),
        for (final p in l)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Icon(p.linux ? Icons.terminal_rounded : Icons.window_rounded, size: 18, color: p.linux ? AppColors.amber : AppColors.sub),
              const SizedBox(width: 10),
              SizedBox(width: 260, child: Text(p.letter == null ? p.kind : '${placeName(p.letter!)}  ${p.kind}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Expanded(child: GlassBar(d.size == 0 ? 0 : p.size / d.size, height: 6)),
              SizedBox(width: 110, child: Text(fmtBytes(p.size), textAlign: TextAlign.right, style: T.title)),
            ]),
          ),
      ]),
    );
  }

  /// The drive's own table, as Hard Disk tools show it, with plain words for the lines that matter.
  static const _meaning = {
    1: 'Read errors (big numbers are normal on Seagate)', 5: 'Bad places replaced', 9: 'Hours on', 10: 'Trouble starting to spin', 12: 'Times switched on', 187: 'Errors it could not fix',
    188: 'Commands that took too long', 190: 'Temperature', 192: 'Power cut while working', 193: 'Head parked', 194: 'Temperature', 196: 'Tries to replace bad places', 197: 'Places waiting to be replaced',
    198: 'Places it could not read', 199: 'Cable errors', 177: 'Wear', 173: 'Wear', 231: 'Life left', 233: 'Life left', 202: 'Life used', 241: 'Written in all', 242: 'Read in all', 4: 'Starts and stops', 3: 'Time to spin up',
  };

  Widget _attrs(DiskInfo d) {
    Widget c(String t, double w, [TextStyle? s]) => SizedBox(width: w, child: Text(t, textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: s ?? T.sub));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.table_chart_rounded, AppColors.cyan, 'Full SMART table', subtitle: '${d.attrs.length} lines, from the drive itself${d.rpm > 0 ? ' • ${d.rpm} turns a minute' : ''}'),
        const SizedBox(height: 10),
        Row(children: [const Expanded(child: Text('What', style: T.small)), c('Now', 60, T.small), c('Worst', 60, T.small), c('Limit', 60, T.small), c('Number', 170, T.small)]),
        for (final a in d.attrs)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(Icons.circle, size: 9, color: a.failed ? AppColors.red : ((const [5, 197, 198].contains(a.id) && !a.raw.startsWith('0')) ? AppColors.amber : AppColors.green)),
              const SizedBox(width: 10),
              Expanded(child: Text(_meaning[a.id] ?? a.name, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
              c('${a.value}', 60),
              c('${a.worst}', 60),
              c('${a.thresh}', 60),
              c(a.raw, 170, T.title),
            ]),
          ),
      ]),
    );
  }

  int moreDays = 14;
  Widget _dayTable(DiskInfo d) {
    final days = Map<String, dynamic>.from(DiskHistory.of(d.id)['days'] as Map? ?? {});
    final ks = days.keys.toList()..sort((a, b) => b.compareTo(a));
    if (ks.isEmpty) return const SizedBox.shrink();
    final w = DiskHistory.series(d.id, 'w'), r = DiskHistory.series(d.id, 'r'), t = DiskHistory.series(d.id, 't');
    Widget c(String x, [TextStyle? s]) => Expanded(child: Text(x, textAlign: TextAlign.right, style: s ?? T.body));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.calendar_view_day_rounded, AppColors.blue, 'Day by day', subtitle: '${ks.length} day${ks.length == 1 ? '' : 's'} saved. It stays when the drive is unplugged'),
        const SizedBox(height: 10),
        Row(children: [const Expanded(child: Text('Day', style: T.small)), c('Read', T.small), c('Written', T.small), c('Average heat', T.small), c('Health', T.small)]),
        for (final k in ks.take(moreDays))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(child: Text(niceDate(DateTime.parse(k)), style: T.body)),
              c(fmtTB((r[k] ?? 0).toDouble())),
              c(fmtTB((w[k] ?? 0).toDouble())),
              c(t[k] == null ? '—' : '${t[k]!.round()}°C'),
              c((days[k] as Map)['health'] == null ? '—' : '${(days[k] as Map)['health']}%'),
            ]),
          ),
        if (ks.length > moreDays) TextButton(onPressed: () => setState(() => moreDays += 60), child: Text('Show more (${ks.length - moreDays})')),
      ]),
    );
  }

  /// Drives that are not plugged in now: what Satas remembers of them.
  List<Widget> _before() {
    final here = {for (final d in disks) d.id};
    final l = DiskHistory.known().where((e) => !here.contains(e.$1)).toList();
    if (l.isEmpty) return const [];
    return [
      const SectionLabel('Drives seen before'),
      TileGrid([
        for (final (id, e) in l)
          TileItem(
            Icons.sd_storage_rounded,
            AppColors.sub,
            '${e['model']}',
            [
              fmtTB((e['size'] as num? ?? 0).toDouble()),
              if (DiskHistory.series(id, 'health') case final h when h.isNotEmpty) 'health ${h[(h.keys.toList()..sort()).last]}%',
              if (e['seen'] ?? ((e['samples'] as List?)?.lastOrNull as List?)?.first case final num t) niceDate(DateTime.fromMillisecondsSinceEpoch(t.toInt())),
            ].join(' • '),
            () => SubPage.open(context, _PastDrive(this, id, e)),
          ),
      ], minWidth: 320),
    ];
  }

  /// (used, total) of all drive letters on this disk.
  static (int, int) _space(DiskInfo d) {
    var used = 0, total = 0;
    for (final l in d.letters) {
      final f = freeSpace(l);
      if (f == null) continue;
      used += f.$2 - f.$1;
      total += f.$2;
    }
    return (used, total);
  }

  Widget _summary(DiskInfo d) {
    final h = d.health;
    final (used, total) = _space(d);
    final t = DiskHistory.today(d);
    final w = DiskHistory.series(d.id, 'w'), free = DiskHistory.series(d.id, 'free');
    final ks = free.keys.toList()..sort();
    String? full;
    if (ks.length >= 7) {
      final days = DateTime.parse(ks.last).difference(DateTime.parse(ks.first)).inDays;
      final lost = (free[ks.first]! - free[ks.last]!) / (days == 0 ? 1 : days);
      if (lost > 50e6) full = 'The disk fills up by about ${fmtBytes(lost)} a day: full in about ${fmtHours(free[ks.last]! / lost * 24)}.';
    }
    final s = h == null ? null : scoreOf(h, warnC: d.limits?.warnC ?? 0);
    return SummaryCard(numbers: [
      if (s != null) ('Health', '${s.value}%'),
      if (d.temp != null) ('Temperature', '${d.temp}°C'),
      if (total > 0) ('Full', '${(used * 100 / total).round()}% • ${fmtBytes(total - used)} free'),
      ('Today', '${fmtTB(t.$1)} read • ${fmtTB(t.$2)} written'),
    ], lines: [
      if (s != null) s.verdict,
      if (total > 0 && used / total > 0.9) 'Very full. Keep 10% free so the SSD stays fast: see Space.',
      ?full,
      if (w.length > 1) 'On average ${fmtTB(w.values.fold<num>(0, (a, b) => a + b) / w.length)} is written a day over ${w.length} days.',
    ]);
  }

  // ---------------- top card ----------------

  Widget _top(DiskInfo d) {
    final h = d.health;
    final s = h == null ? null : scoreOf(h, warnC: d.limits?.warnC ?? 0);
    final warn = d.limits?.warnC ?? 0;
    final (used, total) = _space(d);
    final full = total == 0 ? 0.0 : used / total;
    final fullColor = full > 0.95 ? AppColors.red : (full > 0.88 ? AppColors.amber : AppColors.cyan);
    final v = live.diskSpeed[d.number];
    Widget ring(double value, Color c, String big, String small) => RingGauge(
          value: value,
          size: 136,
          colors: [c, c],
          center: Column(mainAxisSize: MainAxisSize.min, children: [RollingText(big, style: T.big.copyWith(fontSize: 27)), Text(small, style: T.sub)]),
        );
    Widget speed(String name, double now, List<double> hist, Color c) => SizedBox(
          width: 190,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Text(name, style: T.sub), const Spacer(), Text(fmtRate(now), style: T.title)]),
            const SizedBox(height: 4),
            Sparkline(series: [hist], colors: [c], height: 34),
          ]),
        );
    return Glass(
      tint: s == null ? null : healthColor(s.value),
      child: Wrap(spacing: 26, runSpacing: 18, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (s != null) ring(s.value / 100, healthColor(s.value), '${s.value}%', 'health'),
        if (d.temp case final t?) ring((t / 100).clamp(0, 1).toDouble(), tempColor(t, warn), '$t°C', 'now'),
        if (total > 0) ring(full, fullColor, '${(full * 100).round()}%', 'full'),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.model.isEmpty ? 'Disk ${d.number}' : d.model, style: T.big.copyWith(fontSize: 24)),
            const SizedBox(height: 6),
            if (s != null) Text(s.verdict, style: T.title.copyWith(color: healthColor(s.value))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              Pill(fmtTB(d.size.toDouble()), AppColors.cyan),
              Pill(d.bus, AppColors.violet),
              Pill(d.ssd ? 'SSD' : (d.rpm > 0 ? 'Hard disk ${d.rpm} rpm' : 'Hard disk'), AppColors.blue),
              if (d.ssd) Pill(d.trim ? 'TRIM on' : 'TRIM off', d.trim ? AppColors.green : AppColors.orange),
              if (d.letters.isNotEmpty) Pill(d.letters.map(placeName).join(' '), AppColors.amber),
              if (d.firmware.isNotEmpty) Pill('Firmware ${d.firmware}', AppColors.sub),
            ]),
            if (h != null && h.sensorsC.length > 1) ...[
              const SizedBox(height: 10),
              Text('Sensors inside: ${h.sensorsC.map((c) => '$c°C').join(' • ')}${warn > 0 ? ' • slows down at ${d.limits!.warnC}°C, critical at ${d.limits!.critC}°C' : ''}',
                  style: T.sub),
            ],
            const SizedBox(height: 12),
            Wrap(spacing: 24, runSpacing: 10, children: [
              speed('Reading', v?.read ?? 0, v?.readHist ?? const [], AppColors.cyan),
              speed('Writing', v?.write ?? 0, v?.writeHist ?? const [], AppColors.violet),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _why(DiskInfo d, NvmeHealth h) {
    final s = scoreOf(h, warnC: d.limits?.warnC ?? 0);
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.fact_check_rounded, healthColor(s.value), 'Why ${s.value}%', subtitle: 'From the report the drive keeps about itself'),
        const SizedBox(height: 10),
        for (final r in [...h.warnings, ...s.reasons])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(s.value >= 90 && h.warnings.isEmpty ? Icons.check_circle_rounded : Icons.error_rounded, size: 18, color: healthColor(s.value)),
              const SizedBox(width: 10),
              Expanded(child: Text(r, style: T.body)),
            ]),
          ),
      ]),
    );
  }

  // ---------------- numbers ----------------

  Widget _numbers(DiskInfo d, NvmeHealth h) {
    final t = DiskHistory.today(d);
    final my = DiskHistory.counted(d.id);
    final items = <(IconData, String, String, String?)>[
      if (h.ata) ...[
        (Icons.timer_rounded, 'Powered on', fmtHours(h.powerOnHours), 'Since the drive was made'),
        (Icons.power_settings_new_rounded, 'Times switched on', '${h.powerCycles.toInt()}', 'Since the drive was made'),
        (Icons.edit_rounded, 'Data written', h.counts ? fmtExact(h.writtenBytes) : fmtExact(my.$2), h.counts ? '${fmtExact(t.$2)} today' : 'Counted by Satas • ${fmtExact(t.$2)} today'),
        (Icons.menu_book_rounded, 'Data read', h.counts ? fmtExact(h.readBytes) : fmtExact(my.$1), h.counts ? '${fmtExact(t.$1)} today' : 'Counted by Satas • ${fmtExact(t.$1)} today'),
        if (h.wear) (Icons.battery_5_bar_rounded, 'Rated life used', '${h.usedPct}%', 'The drive\'s own wear estimate'),
        (Icons.healing_rounded, 'Bad places replaced', '${h.moved.toInt()}', 'Should stay 0, or not grow'),
        (Icons.hourglass_empty_rounded, 'Places waiting', '${h.waiting.toInt()}', 'Should stay 0'),
        (Icons.report_rounded, 'Data errors', '${h.mediaErrors.toInt()}', 'Should stay 0'),
        (Icons.cable_rounded, 'Cable errors', '${h.cable.toInt()}', 'The cable or box, not the drive'),
        (Icons.power_off_rounded, 'Unsafe shut downs', '${h.unsafeShutdowns.toInt()}', 'Power cut or pulled out'),
      ] else ...[
      (Icons.timer_rounded, 'Powered on', fmtHours(h.powerOnHours), 'Some drives count only busy time'),
      (Icons.power_settings_new_rounded, 'Times switched on', '${h.powerCycles.toInt()}', 'Since the drive was made'),
      (Icons.power_off_rounded, 'Unsafe shut downs', '${h.unsafeShutdowns.toInt()}', 'Tap to see when and why'),
      (Icons.edit_rounded, 'Data written', fmtExact(h.writtenBytes), '${fmtExact(t.$2)} today'),
      (Icons.menu_book_rounded, 'Data read', fmtExact(h.readBytes), '${fmtExact(t.$1)} today'),
      (Icons.battery_5_bar_rounded, 'Rated life used', '${h.usedPct}%', 'The drive\'s own wear estimate'),
      (Icons.inventory_2_rounded, 'Spare space', '${h.spare}%', 'Danger below ${h.spareThreshold}%'),
      (Icons.report_rounded, 'Data errors', '${h.mediaErrors.toInt()}', 'Should stay 0'),
      (Icons.list_alt_rounded, 'Error log entries', '${h.errorLogEntries.toInt()}', 'Often harmless'),
      (Icons.local_fire_department_rounded, 'Time too hot', '${h.warnTempMinutes} min', h.critTempMinutes > 0 ? '${h.critTempMinutes} min critical' : 'None critical'),
      (Icons.hourglass_bottom_rounded, 'Busy time', fmtHours(h.busyMinutes / 60), 'Really reading or writing'),
      (Icons.swap_vert_rounded, 'Commands', '${((h.readCmds + h.writeCmds) / 1e6).toStringAsFixed(1)} million', '${(h.readCmds / 1e6).toStringAsFixed(1)} M read • ${(h.writeCmds / 1e6).toStringAsFixed(1)} M write'),
      ],
    ];
    return LayoutBuilder(builder: (_, c) {
      final cols = c.maxWidth > 1100 ? 4 : c.maxWidth > 760 ? 3 : 2;
      final w = (c.maxWidth - 12 * (cols - 1)) / cols;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (final it in items)
          SizedBox(
            width: w,
            height: 98,
            child: Glass(
              radius: 20,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: it.$2 == 'Unsafe shut downs' ? () => SubPage.open(context, ShutdownsPage(d)) : null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Row(children: [
                  Icon(it.$1, size: 17, color: AppColors.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: Text(it.$2, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (it.$2 == 'Unsafe shut downs') Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.sub),
                ]),
                const SizedBox(height: 5),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(it.$3, style: T.num.copyWith(fontSize: 18))),
                Text(it.$4 ?? '', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ),
      ]);
    });
  }

  // ---------------- life estimate ----------------

  Widget _life(DiskInfo d, NvmeHealth h) {
    final avg = DiskHistory.avgWritePerDay(d.id);
    final days = ((DiskHistory.of(d.id)['days'] as Map?) ?? const {}).length; // the first days, with all the installing and copying, say little
    final tbw = (Store.jsonOf('tbw_${d.id}') as num?)?.toDouble();
    String? left;
    String how = '';
    if (h.usedPct >= 1 && h.powerOnHours > 24 * 30) {
      // the drive's own wear figure, spread over the time it has been on
      final perHour = h.usedPct / h.powerOnHours;
      final hoursLeft = (100 - h.usedPct) / perHour;
      left = fmtHours(hoursLeft);
      how = 'At the speed it has worn so far (${h.usedPct}% in ${fmtHours(h.powerOnHours)} of use).';
    } else if (tbw != null && avg != null && avg > 0 && days >= 14) {
      final daysLeft = (tbw * 1e12 - h.writtenBytes) / avg;
      left = daysLeft > 365 * 2 ? '${(daysLeft / 365).toStringAsFixed(0)} years' : '${daysLeft.toStringAsFixed(0)} days';
      how = 'From the rated ${tbw.toStringAsFixed(0)} TB of writes and your ${fmtTB(avg)} a day.';
    }
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.update_rounded, AppColors.violet, 'How long it may last', subtitle: 'An estimate, not a promise'),
        const SizedBox(height: 12),
        Wrap(spacing: 30, runSpacing: 12, children: [
          Stat('Writes a day', avg == null ? '—' : fmtTB(avg)),
          Stat('Rated writes (TBW)', tbw == null ? 'Not set' : '${tbw.toStringAsFixed(0)} TB'),
          if (tbw != null) Stat('Rated writes used', '${(h.writtenBytes / (tbw * 1e12) * 100).toStringAsFixed(1)}%'),
          Stat('Time left', left ?? 'Needs more history'),
        ]),
        const SizedBox(height: 8),
        Text(
          left != null
              ? how
              : 'Satas needs two weeks of history, $days so far (and the drive\'s rated TBW, from the box or the maker\'s site) to estimate this. '
                  'At ${h.usedPct}% used, the drive itself sees almost no wear.',
          style: T.sub,
        ),
        const SizedBox(height: 10),
        GlassButton(tbw == null ? 'Set rated TBW' : 'Change rated TBW', icon: Icons.edit_rounded, primary: false, onPressed: () => _setTbw(d, tbw)),
      ]),
    );
  }

  Future<void> _setTbw(DiskInfo d, double? now) async {
    final c = TextEditingController(text: now?.toStringAsFixed(0) ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rated writes (TBW)'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('How many terabytes the maker says this drive can write. It is on the box or the product page, e.g. 600.'),
          const SizedBox(height: 12),
          TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, decoration: glassInput('TB', suffix: 'TB')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Clear')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    final n = parseNum(v);
    await Store.setJson('tbw_${d.id}', n != null && n > 0 ? n : null);
    if (mounted) setState(() {});
  }

  // ---------------- charts ----------------

  List<List<num>> _samples(DiskInfo d) => [for (final s in (DiskHistory.of(d.id)[d.health == null && !d.past ? 'temps' : 'samples'] ?? DiskHistory.of(d.id)['temps'] ?? const []) as List) List<num>.from(s as List)];

  Widget _tempChart(DiskInfo d) {
    final cut = range == 5 ? 0 : DateTime.now().millisecondsSinceEpoch - const [1, 7, 30, 90, 365, 0][range] * 86400000;
    // every reading for a week, the average of each day for longer
    final s = range < 2
        ? [for (final x in _samples(d)) if (x[0] >= cut) (x[0].toDouble(), x[1].toDouble())]
        : [for (final e in (DiskHistory.series(d.id, 't').entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) if (DateTime.parse(e.key).millisecondsSinceEpoch >= cut) (DateTime.parse(e.key).millisecondsSinceEpoch.toDouble(), e.value.toDouble())];
    final temps = [for (final x in s) x.$2.round()];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.thermostat_rounded, AppColors.orange, 'Temperature',
            subtitle: temps.isEmpty ? 'Readings every 10 minutes' : 'Lowest ${temps.reduce((a, b) => a < b ? a : b)}°C • highest ${temps.reduce((a, b) => a > b ? a : b)}°C'),
        const SizedBox(height: 10),
        Segmented(options: const ['24 hours', ...rangeNames], selected: range, onChanged: (i) => setState(() => range = i)),
        const SizedBox(height: 12),
        TimeLine(spots: [for (final x in s) FlSpot(x.$1, x.$2)], color: AppColors.orange, unit: '°'),
      ]),
    );
  }

  Widget _writeChart(DiskInfo d) {
    final w = fillDays(DiskHistory.series(d.id, 'w'), rangeDays[dayRange]), r = fillDays(DiskHistory.series(d.id, 'r'), rangeDays[dayRange]);
    double sum(List<(DateTime, double)> l) => l.fold(0, (a, b) => a + b.$2);
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.edit_note_rounded, AppColors.cyan, 'Read and written each day', subtitle: d.health?.counts == true && !d.past ? 'Counted by the drive itself, kept for ever' : 'Kept for ever'),
        const SizedBox(height: 10),
        RangePicker(dayRange, (i) => setState(() => dayRange = i)),
        const SizedBox(height: 14),
        SideBySide([
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Written: ${fmtTB(sum(w))}', style: T.title),
            const SizedBox(height: 8),
            DayBars(values: w, color: AppColors.violet, label: fmtTB, height: 150),
          ]),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Read: ${fmtTB(sum(r))}', style: T.title),
            const SizedBox(height: 8),
            DayBars(values: r, color: AppColors.cyan, label: fmtTB, height: 150),
          ]),
        ]),
      ]),
    );
  }

  Widget _healthChart(DiskInfo d) {
    final days = Map<String, dynamic>.from(DiskHistory.of(d.id)['days'] as Map? ?? {});
    final ks = days.keys.toList()..sort();
    final spots = [for (final k in ks) FlSpot(DateTime.parse(k).millisecondsSinceEpoch.toDouble(), ((days[k] as Map)['health'] as num? ?? 0).toDouble())];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.monitor_heart_rounded, AppColors.green, 'Health over time', subtitle: ks.isEmpty ? '' : 'Watching since ${niceDate(DateTime.parse(ks.first), year: true)}'),
        const SizedBox(height: 12),
        TimeLine(spots: spots, color: AppColors.green, unit: '%', minY: 0, maxY: 100, height: 150),
      ]),
    );
  }

  Widget _events(DiskInfo d) {
    final all = (DiskHistory.of(d.id)['events'] as List? ?? []);
    final ev = [for (final e in all.reversed.take(moreEvents)) e as List];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.history_rounded, AppColors.violet, 'What happened', subtitle: 'Changes Satas noticed'),
        const SizedBox(height: 8),
        if (ev.isEmpty) const Text('Nothing yet.', style: T.sub),
        for (final e in ev)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(
                e[2] == 2 ? Icons.error_rounded : e[2] == 1 ? Icons.warning_rounded : Icons.circle,
                size: e[2] == 0 ? 8 : 18,
                color: e[2] == 2 ? AppColors.red : e[2] == 1 ? AppColors.orange : AppColors.sub,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text('${e[1]}', style: T.body)),
              Text(_when(e[0] as num), style: T.small),
            ]),
          ),
        if (all.length > moreEvents) TextButton(onPressed: () => setState(() => moreEvents += 50), child: Text('Show more (${all.length - moreEvents})')),
      ]),
    );
  }

  String _when(num ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${niceDate(d)}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }


  // ---------------- speed test ----------------

  Future<void> _runBench(DiskInfo d) async {
    final letter = d.letters.firstWhere((l) => (freeSpace(l)?.$1 ?? 0) > (benchMb + 512) * 1048576, orElse: () => '');
    if (letter.isEmpty) {
      setState(() => benchMsg = 'No open part of this disk has ${benchMb + 512} MB free for the test file.');
      return;
    }
    final port = ReceivePort();
    port.listen((m) => mounted ? setState(() => benchMsg = '$m') : null);
    setState(() {
      benching = true;
      benchMsg = 'Starting…';
    });
    try {
      final r = await runBench(testPath(letter), benchMb, port.sendPort);
      final list = List<dynamic>.from(Store.jsonOf('bench_${d.id}') as List? ?? []);
      list.add({...r.toJson(), 'at': DateTime.now().millisecondsSinceEpoch, 'mb': benchMb, 'on': letter});
      if (list.length > 30) list.removeAt(0);
      await Store.setJson('bench_${d.id}', list);
      benchMsg = null;
    } catch (e) {
      benchMsg = 'Test stopped: ${'$e'.replaceFirst('Exception: ', '')}';
    }
    port.close();
    if (mounted) setState(() => benching = false);
  }

  Widget _speed(DiskInfo d) {
    final list = [for (final x in (Store.jsonOf('bench_${d.id}') as List? ?? []).reversed) Map<String, dynamic>.from(x as Map)];
    final last = list.isEmpty ? null : list.first;
    String f(num v) => v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    Widget cell(String k, num? v, [num? iops]) => SizedBox(
          width: 170,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: T.sub),
            Text(v == null ? '—' : '${f(v)} MB/s', style: T.num),
            if (iops != null) Text('${iops.toStringAsFixed(0)} per second', style: T.small),
          ]),
        );
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.speed_rounded, AppColors.cyan, 'Speed test', subtitle: 'The file cache is skipped, so this is the drive\'s real speed'),
        const SizedBox(height: 12),
        Wrap(spacing: 18, runSpacing: 14, children: [
          cell('Read, big files', last?['sr'] as num?),
          cell('Write, big files', last?['sw'] as num?),
          cell('Read, small pieces', last?['rr'] as num?, last?['ri'] as num?),
          cell('Write, small pieces', last?['rw'] as num?, last?['wi'] as num?),
        ]),
        if (last != null) ...[
          const SizedBox(height: 8),
          Text('Last test ${_when(last['at'] as num)} on ${last['on']} with ${last['mb']} MB. Small pieces = random 4 KB, one at a time.', style: T.small),
        ],
        if (benchMsg != null) ...[const SizedBox(height: 10), Text(benchMsg!, style: T.body.copyWith(color: AppColors.amber))],
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          GlassButton(benching ? 'Testing…' : 'Run speed test', icon: Icons.play_arrow_rounded, busy: benching, onPressed: benching ? null : () => _runBench(d)),
          Segmented(options: const ['256 MB', '1 GB', '4 GB'], selected: const [256, 1024, 4096].indexOf(benchMb), onChanged: (i) => setState(() => benchMb = const [256, 1024, 4096][i])),
        ]),
        const SizedBox(height: 8),
        const Text('The test writes a temporary file and deletes it. It takes about 15 seconds; close big programs first for a fair result.', style: T.small),
        if (list.length > 1) ...[
          const SizedBox(height: 12),
          const Text('Earlier tests', style: T.title),
          for (final x in list.skip(1).take(8))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${_when(x['at'] as num)} • read ${f(x['sr'] as num)} • write ${f(x['sw'] as num)} • small read ${f(x['rr'] as num)} • small write ${f(x['rw'] as num)} MB/s', style: T.sub),
            ),
        ],
      ]),
    );
  }

  // ---------------- volumes, raw table, settings ----------------

  Widget _volumes(DiskInfo d) {
    final vols = [for (final l in d.letters) (l, freeSpace(l))].where((v) => v.$2 != null && v.$2!.$2 > 0).toList();
    if (vols.isEmpty) return const SizedBox.shrink();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.pie_chart_rounded, AppColors.amber, 'Open parts of this disk', subtitle: 'Space used'),
        const SizedBox(height: 10),
        for (final v in vols) ...[
          Row(children: [
            SizedBox(width: 170, child: Text(v.$1, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
            Expanded(child: GlassBar((v.$2!.$2 - v.$2!.$1) / v.$2!.$2)),
            const SizedBox(width: 12),
            SizedBox(width: 210, child: Text('${fmtBytes(v.$2!.$1)} free of ${fmtBytes(v.$2!.$2)}', style: T.sub, textAlign: TextAlign.right)),
          ]),
          const SizedBox(height: 10),
        ],
      ]),
    );
  }

  Widget _raw(DiskInfo d, NvmeHealth h) => Glass(
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Full report from the drive', style: T.title),
            subtitle: const Text('Every value, as the drive gives it (NVMe health log)', style: T.small),
            children: [
              for (final e in {
                'Critical warning bits': '${h.criticalWarning}',
                'Temperature': '${h.tempC} °C',
                'Available spare': '${h.spare} %',
                'Spare threshold': '${h.spareThreshold} %',
                'Percentage used': '${h.usedPct} %',
                'Data units read': '${(h.readBytes / 512000).toStringAsFixed(0)} (× 512 000 bytes)',
                'Data units written': '${(h.writtenBytes / 512000).toStringAsFixed(0)} (× 512 000 bytes)',
                'Host read commands': h.readCmds.toStringAsFixed(0),
                'Host write commands': h.writeCmds.toStringAsFixed(0),
                'Controller busy time': '${h.busyMinutes.toStringAsFixed(0)} min',
                'Power cycles': h.powerCycles.toStringAsFixed(0),
                'Power on hours': h.powerOnHours.toStringAsFixed(0),
                'Unsafe shutdowns': h.unsafeShutdowns.toStringAsFixed(0),
                'Media and data integrity errors': h.mediaErrors.toStringAsFixed(0),
                'Error information log entries': h.errorLogEntries.toStringAsFixed(0),
                'Warning temperature time': '${h.warnTempMinutes} min',
                'Critical temperature time': '${h.critTempMinutes} min',
                for (var i = 0; i < h.sensorsC.length; i++) 'Temperature sensor ${i + 1}': '${h.sensorsC[i]} °C',
                if (d.limits != null) 'Warning temperature limit': '${d.limits!.warnC} °C',
                if (d.limits != null) 'Critical temperature limit': '${d.limits!.critC} °C',
                'Serial number': d.serial,
              }.entries)
                Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: KV(e.key, e.value)),
            ],
          ),
        ),
      );

  Widget _settings(DiskInfo d) {
    final alert = (Store.jsonOf('disk_temp_alert') as num?)?.toInt() ?? (d.limits != null && d.limits!.warnC > 0 ? d.limits!.warnC - 5 : 70);
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.notifications_active_rounded, AppColors.pink, 'Warnings', subtitle: 'Satas tells you when something changes'),
        const SizedBox(height: 8),
        Row(children: [
          const Expanded(child: Text('Warn me when a drive is hotter than', style: T.body)),
          Text('$alert°C', style: T.title),
        ]),
        Slider(
          value: alert.toDouble().clamp(45, 95),
          min: 45,
          max: 95,
          divisions: 50,
          label: '$alert°C',
          onChanged: (v) => setState(() => Store.setJson('disk_temp_alert', v.round())),
        ),
        const Text('Also warns about new data errors, falling health and spare space, and the drive\'s own warnings.', style: T.sub),
      ]),
    );
  }

  Widget _helperCard() => Glass(
        child: Row(children: [
          Expanded(
            child: CardHeader(Icons.health_and_safety_rounded, SmartHelper.installed ? AppColors.green : AppColors.sub, 'Disk helper',
                subtitle: SmartHelper.installed ? 'On: reads the health of USB, SATA and hard disks every 5 minutes' : 'Needed once for the health of USB, SATA and hard disks'),
          ),
          const SizedBox(width: 12),
          GlassButton(helperSay ?? (SmartHelper.installed ? 'Remove' : 'Set up'), primary: !SmartHelper.installed, busy: helperSay != null, onPressed: helperSay != null
              ? null
              : () async {
                  if (!SmartHelper.installed) return _helper();
                  final e = await SmartHelper.remove();
                  if (!mounted) return;
                  setState(() {});
                  toast(context, e ?? 'Removed');
                }),
        ]),
      );

  void _copyReport(DiskInfo d) {
    final b = StringBuffer('Satas disk report • ${DateTime.now()}\n');
    for (final x in disks) {
      b.writeln('\nDisk ${x.number}: ${x.model} • ${fmtTB(x.size.toDouble())} • ${x.bus} • ${x.ssd ? 'SSD' : 'HDD'} • firmware ${x.firmware} • ${x.letters.join(' ')}');
      final h = x.health;
      if (h == null) {
        b.writeln('  No health report: ${x.error ?? ''}');
        continue;
      }
      final s = scoreOf(h, warnC: x.limits?.warnC ?? 0);
      b.writeln('  Health ${s.value}% (${s.verdict})');
      for (final r in s.reasons) {
        b.writeln('   - $r');
      }
      h.toJson().forEach((k, v) => b.writeln('  $k: $v'));
    }
    Clipboard.setData(ClipboardData(text: b.toString()));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Report copied. Paste it anywhere.')));
  }
}

/// A drive that is not here now, from what Satas saved.
class _PastDrive extends StatelessWidget {
  final _DisksPageState page;
  final String id;
  final Map e;
  const _PastDrive(this.page, this.id, this.e);

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: page.tick, builder: (_, _) => _page());

  Widget _page() {
    final d = DiskInfo.remembered(id, e);
    final last = e['last'] as Map?;
    final h = DiskHistory.series(id, 'health'), ks = h.keys.toList()..sort();
    final c = DiskHistory.counted(id);
    return GlassPage(title: d.model, subtitle: 'Not plugged in now. This is what Satas remembers', back: true, children: [
      BigStats([
        ('Last health', ks.isEmpty ? '—' : '${h[ks.last]}%', ks.isEmpty ? AppColors.sub : healthColor(h[ks.last]!.toInt())),
        ('Size', fmtTB(d.size.toDouble()), AppColors.cyan),
        ('Read here', fmtTB(c.$1), AppColors.blue),
        ('Written here', fmtTB(c.$2), AppColors.violet),
      ]),
      if (last != null)
        Glass(
          child: InfoGrid([
            ('Powered on', fmtHours((last['hours'] as num? ?? 0).toDouble())),
            ('Times switched on', '${(last['cycles'] as num? ?? 0).toInt()}'),
            ('Written in all', (last['written'] as num? ?? 0) == 0 ? '' : fmtTB((last['written'] as num).toDouble())),
            ('Read in all', (last['read'] as num? ?? 0) == 0 ? '' : fmtTB((last['read'] as num).toDouble())),
            ('Data errors', '${(last['mediaErr'] as num? ?? 0).toInt()}'),
            ('Life used', '${last['used'] ?? 0}%'),
          ]),
        ),
      for (final k in ((e['kinds'] as Map?) ?? const {}).entries)
        if (k.value case final Map m)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.dashboard_rounded, AppColors.cyan, 'Files on ${k.key}', subtitle: 'Looked at ${niceDate(DateTime.fromMillisecondsSinceEpoch((m['at'] as num).toInt()))}'),
              const SizedBox(height: 10),
              KindTable({for (final x in (m['b'] as Map).entries) '${x.key}': (x.value as num).toInt()}, {for (final x in (m['f'] as Map).entries) '${x.key}': (x.value as num).toInt()}, whole: d.size),
            ]),
          ),
      ...page._history(d),
    ]);
  }
}
