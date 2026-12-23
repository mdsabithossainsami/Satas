// Everything Satas counted, day by day, for as long as it has been on this Mac.
import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../core/disk_history.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/clicks.dart';
import '../win/datalog.dart';
import '../win/datause.dart';
import '../win/daylog.dart';
import '../win/electric.dart';
import '../win/pc_events.dart';
import '../win/power_log.dart';
import '../win/tracker.dart';
import 'clicks_page.dart' show grouped, clickColor;
import 'disks_page.dart' show fmtTB;
import 'system_widgets.dart' show Section;

/// One day in numbers; null = not recorded that day.
class DayRow {
  final String day;
  int? on, screen, clicks;
  num? down, up, read, written, wallWh, cpuTemp, diskTemp;
  DayRow(this.day);
  DateTime get date => DateTime.parse(day);
  num? get data => down == null ? null : down! + (up ?? 0);
}

/// Puts the separate logs together. Finished days are remembered, so opening it again is quick.
List<DayRow> readDayRows() {
  final m = <String, DayRow>{};
  DayRow at(String d) => m[d] ??= DayRow(d);
  final today = dayOf(DateTime.now());
  for (final d in DayLog.all()) {
    if (d.m.isEmpty) continue;
    at(d.day)
      ..on = d.v('on').round()
      ..read = d['read']
      ..written = d['written']
      ..wallWh = d['wallWh']
      ..cpuTemp = d['cpuTempAvg']
      ..diskTemp = d['diskTempAvg'];
  }
  if (usageDir.existsSync()) {
    for (final f in usageDir.listSync()) {
      final d = RegExp(r'/(\d{4}-\d\d-\d\d)\.json$').firstMatch(f.path)?.group(1);
      if (d == null) continue;
      final s = d == today ? UsageDay.read(DateTime.parse(d)).total : (_screen[d] ??= UsageDay.read(DateTime.parse(d)).total);
      if (s > 0) at(d).screen = s;
    }
  }
  final c = ClickStats.read();
  for (final d in c.days.keys) {
    at(d).clicks = c.onDay(d);
  }
  for (final d in DataLog.range(0).days) {
    at('${d['day']}')
      ..down = d['down'] as num?
      ..up = d['up'] as num?;
  }
  // The drive's own counters know more than the minute log: also what happened while Satas was not running.
  for (final id in DiskHistory.load().keys) {
    DiskHistory.series(id, 'w').forEach((d, v) {
      final x = at(d);
      if (v > (x.written ?? 0)) x.written = v;
    });
    DiskHistory.series(id, 'r').forEach((d, v) {
      final x = at(d);
      if (v > (x.read ?? 0)) x.read = v;
    });
    DiskHistory.series(id, 't').forEach((d, v) => at(d).diskTemp ??= v);
  }
  return m.values.toList()..sort((a, b) => a.day.compareTo(b.day));
}

final _screen = <String, int>{};

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> with PartsAware {
  List<DayRow>? rows;
  Timer? t;
  int range = 1, what = 0, shown = 14;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 60), _read);
    t = Timer.periodic(const Duration(seconds: 60), (_) {
      if (TickerMode.valuesOf(context).enabled) _read();
    });
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  void _read() {
    if (mounted) setState(() => rows = readDayRows());
  }

  @override
  Widget build(BuildContext context) {
    
    String deg(num v) => '${v.toStringAsFixed(1)}°C';
    final kinds = <(String, IconData, Color, num? Function(DayRow), String Function(num), bool)>[
      ('Mac on', Icons.power_settings_new_rounded, AppColors.cyan, (d) => d.on, spanText, false),
      ('Screen time', Icons.insights_rounded, AppColors.violet, (d) => d.screen, spanText, false),
      ('Keys and clicks', Icons.ads_click_rounded, AppColors.pink, (d) => d.clicks, (v) => grouped(v.round()), false),
      ('Internet', Icons.wifi_rounded, AppColors.green, (d) => d.data, fmtBytes, false),
      ('Disk written', Icons.edit_rounded, AppColors.blue, (d) => d.written, (v) => fmtTB(v.toDouble()), false),
      ('Electricity', Icons.bolt_rounded, AppColors.amber, (d) => d.wallWh, costText, false),
      ('Processor heat', Icons.thermostat_rounded, AppColors.orange, (d) => d.cpuTemp, deg, true),
      ('Disk heat', Icons.thermostat_rounded, AppColors.orange, (d) => d.diskTemp, deg, true),
    ];
    final all = rows;
    final from = fillDays(const {}, rangeDays[range]).first.$1;
    final l = all == null ? const <DayRow>[] : (rangeDays[range] == 0 ? all : all.where((d) => !d.date.isBefore(from)).toList());
    final what = Parts.view('History', [for (final x in kinds) x.$1], this.what);
    final k = kinds[what];
    num total((String, IconData, Color, num? Function(DayRow), String Function(num), bool) k) {
      final v = [for (final d in l) ?k.$4(d)];
      if (v.isEmpty) return 0;
      final s = v.reduce((a, b) => a + b);
      return k.$6 ? s / v.length : s;
    }

    return GlassPage(
      title: 'History',
      parts: 'History',
      subtitle: all == null || all.isEmpty ? 'Every day, kept for ever' : '${all.length} days saved since ${all.first.date.day}/${all.first.date.month}/${all.first.date.year} • nothing is deleted',
      actions: [IconButton(onPressed: _read, icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again')],
      children: [
        RangePicker(range, (i) => setState(() => range = i)),
        if (all == null) const Loader(busy: true),
        if (all != null) ...[
          LayoutBuilder(builder: (_, c) {
            final cols = c.maxWidth > 820 ? 4 : 2;
            final w = (c.maxWidth - 12 * (cols - 1)) / cols;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final (i, x) in kinds.indexed)
                if (Parts.shown('History', x.$1)) SizedBox(
                  width: w,
                  height: 92,
                  child: Glass(
                    radius: 20,
                    tint: i == what ? x.$3 : null,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    onTap: () => setState(() => this.what = i),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Row(children: [Icon(x.$2, size: 17, color: x.$3), const SizedBox(width: 8), Expanded(child: Text(x.$1, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis))]),
                      const SizedBox(height: 6),
                      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(l.any((d) => x.$4(d) != null) ? x.$5(total(x)) : '—', style: T.num)),
                    ]),
                  ),
                ),
            ]);
          }),
          Section(k.$2, k.$3, k.$1, subtitle: k.$6 ? 'Average of each day' : 'Every day. Tap a bar to open that day', children: [
            if (!l.any((d) => k.$4(d) != null))
              Text(what == 6 ? 'No processor temperature yet. Connect the sensor helper: Home > Processor.' : 'Nothing recorded yet in this time.', style: T.sub)
            else
              DayBars(values: fillDays({for (final d in l) if (k.$4(d) != null) d.day: k.$4(d)!}, rangeDays[range]), color: k.$3, label: k.$5, average: k.$6, height: 190, onTap: _open),
          ]),
          Part('Day by day', Section(Icons.calendar_month_rounded, AppColors.cyan, 'Day by day', subtitle: 'Tap a day to see all of it', children: [
            _line(['Day', 'Mac on', 'Screen', 'Keys, clicks', 'Internet', 'Disk written', 'Electricity'], true),
            for (final d in l.reversed.take(shown))
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _open(d.date),
                child: _line([dayName(d.date), for (final i in const [0, 1, 2, 3, 4, 5]) kinds[i].$4(d) == null ? '—' : kinds[i].$5(kinds[i].$4(d)!)], false),
              ),
            if (l.length > shown) TextButton(onPressed: () => setState(() => shown += 60), child: Text('Show more (${l.length - shown} days)')),
          ])),
          if (l.isNotEmpty) Part('Summary', _summary(l, kinds)),
        ],
      ],
    );
  }

  Widget _summary(List<DayRow> l, List<(String, IconData, Color, num? Function(DayRow), String Function(num), bool)> kinds) {
    final lines = <String>[];
    for (final i in const [1, 2, 3]) {
      final x = kinds[i];
      final has = l.where((d) => x.$4(d) != null).toList();
      if (has.length < 2) continue;
      final best = has.reduce((a, b) => x.$4(a)! >= x.$4(b)! ? a : b);
      final avg = has.fold<num>(0, (a, d) => a + x.$4(d)!) / has.length;
      lines.add('${x.$1}: on average ${x.$5(avg)} a day, most on ${dayName(best.date)} (${x.$5(x.$4(best)!)}).');
    }
    return SummaryCard(numbers: [
      ('Days with data', '${l.length}'),
      for (final i in const [0, 1, 3, 5]) if (l.any((d) => kinds[i].$4(d) != null)) (kinds[i].$1, kinds[i].$5(l.fold<num>(0, (a, d) => a + (kinds[i].$4(d) ?? 0)))),
    ], lines: lines);
  }

  void _open(DateTime d) => SubPage.open(context, DayPage(d));

  Widget _line(List<String> c, bool head) => Padding(
        padding: EdgeInsets.symmetric(vertical: head ? 2 : 9),
        child: Row(children: [
          for (final (i, t) in c.indexed)
            Expanded(flex: i == 0 ? 4 : 3, child: Text(t, textAlign: i == 0 ? TextAlign.left : TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: head ? T.small : (i == 0 ? T.body.copyWith(fontWeight: FontWeight.w700) : T.sub))),
        ]),
      );
}

/// All of one day.
class DayPage extends StatefulWidget {
  final DateTime day;
  const DayPage(this.day, {super.key});
  @override
  State<DayPage> createState() => _DayPageState();
}

class _DayPageState extends State<DayPage> {
  late DateTime day = widget.day;
  int line = 0;

  void _move(int by) {
    final d = DateTime(day.year, day.month, day.day + by);
    if (!d.isAfter(DateTime.now())) setState(() => day = d);
  }

  @override
  Widget build(BuildContext context) {
    final key = dayOf(day);
    final min = readMinutes(key), sum = DaySum.of(key, min), use = UsageDay.read(day), pow = PowerDay.read(day);
    final clicks = ClickStats.read().days[key] ?? const {};
    final row = readDayRows().where((d) => d.day == key).firstOrNull;
    final data = DataLog.day(key);
    final ev = [for (final e in PcEvents.all()) if (dayOf(DateTime.tryParse('${e['t']}')?.toLocal() ?? DateTime(0)) == key) e];
    
    final keys = <int, int>{};
    for (final t in clicks.values) {
      t.keys.forEach((k, v) => keys[k] = (keys[k] ?? 0) + v);
    }
    final topKeys = (keys.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(10).toList();
    final apps = (use.apps.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(10).toList();
    final io = topDiskApps([pow]).take(8).toList();
    final nets = [for (final n in (data?['nets'] as List? ?? const [])) n as Map];
    final net = ([for (final n in (data?['apps'] as List? ?? const [])) n as Map]..sort((a, b) => _b(b).compareTo(_b(a)))).take(8).toList();
    final lines = <(String, String, Color, double? Function(Minute), double?)>[
      ('Processor', '%', AppColors.cyan, (m) => m.cpu, 100),
      ('Memory', '%', AppColors.violet, (m) => m.ram, 100),
      ('Battery', '%', AppColors.green, (m) => m.battery, 100),
      ('Processor heat', '°', AppColors.orange, (m) => m.cpuTemp, null),
      ('Disk heat', '°', AppColors.orange, (m) => m.diskTemp, null),
      ('Socket', ' W', AppColors.amber, (m) => m.wall, null),
    ];
    final pick = lines[line];
    final step = (min.length / 480).ceil().clamp(1, 100);
    final spots = [for (var i = 0; i < min.length; i += step) if (pick.$4(min[i]) != null) FlSpot(min[i].at.millisecondsSinceEpoch.toDouble(), pick.$4(min[i])!)];
    return GlassPage(
      title: dayName(day),
      subtitle: '${day.day}/${day.month}/${day.year}',
      back: true,
      actions: [
        IconButton(onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left_rounded), tooltip: 'Day before'),
        IconButton(onPressed: dayOf(DateTime.now()) == key ? null : () => _move(1), icon: const Icon(Icons.chevron_right_rounded), tooltip: 'Day after'),
      ],
      children: [
        BigStats([
          ('Mac was on', row?.on == null ? '—' : spanText(row!.on!), AppColors.cyan),
          ('Screen time', use.total == 0 ? '—' : spanText(use.total), AppColors.violet),
          ('Keys and clicks', row?.clicks == null ? '—' : grouped(row!.clicks!), AppColors.pink),
          ('Internet', row?.data == null ? '—' : fmtBytes(row!.data!), AppColors.green),
          ('Disk read / written', row?.written == null ? '—' : '${fmtTB((row!.read ?? 0).toDouble())} / ${fmtTB(row.written!.toDouble())}', AppColors.blue),
          ('Electricity', row?.wallWh == null ? '—' : Price.own == null ? units(row!.wallWh!) : '${costText(row!.wallWh!)} • ${units(row.wallWh!)}', AppColors.amber),
        ]),
        Section(Icons.show_chart_rounded, pick.$3, 'Through the day', subtitle: min.isEmpty ? 'The minute-by-minute log begins with version 0.4' : null, children: [
          if (min.isNotEmpty) ...[
            Segmented(options: [for (final x in lines) x.$1], selected: line, onChanged: (i) => setState(() => line = i)),
            const SizedBox(height: 12),
            if (spots.length < 2)
              Text(line == 3 ? 'No processor temperature was read that day.' : 'Not enough readings.', style: T.sub)
            else
              TimeLine(spots: spots, color: pick.$3, unit: pick.$2, minY: pick.$5 == null ? null : 0, maxY: pick.$5, hole: Duration(minutes: 4 + step)),
            const SizedBox(height: 12),
            InfoGrid([
              if (sum['cpuAvg'] != null) ('Processor', 'average ${sum.v('cpuAvg').round()}%, most ${sum.v('cpuMax').round()}%'),
              if (sum['cpuTempAvg'] != null) ('Processor heat', 'average ${sum.v('cpuTempAvg').round()}°C, most ${sum.v('cpuTempMax').round()}°C'),
              if (sum['diskTempAvg'] != null) ('Disk heat', 'average ${sum.v('diskTempAvg').round()}°C, most ${sum.v('diskTempMax').round()}°C'),
              if (sum['onBat'] != null) ('On battery', spanText(sum.v('onBat'))),
            ]),
          ],
        ]),
        if (use.hours.any((h) => h > 0))
          Section(Icons.schedule_rounded, AppColors.violet, 'Screen time by hour', children: [ClockBars([for (final h in use.hours) h.toDouble()], color: AppColors.violet, label: spanText)]),
        SideBySide([
          _list(Icons.apps_rounded, AppColors.violet, 'Apps on screen', [for (final a in apps) (a.key, a.value.toDouble(), spanText(a.value))], seriesColors[6]),
          _list(Icons.storage_rounded, AppColors.blue, 'Apps on the disk', [for (final a in io) (a.$1, a.$2 + a.$3, fmtBytes(a.$2 + a.$3))], seriesColors[0]),
        ]),
        SideBySide([
          _list(Icons.wifi_rounded, AppColors.green, 'Internet by app', [for (final a in net) (DataUse.niceName('${a['name']}'), _b(a).toDouble(), fmtBytes(_b(a)))], seriesColors[2],
              under: nets.isEmpty ? null : nets.map((n) => '${n['name']} ${fmtBytes((n['bytes'] as num?) ?? 0)}').join('  •  ')),
          _list(Icons.keyboard_rounded, clickColor(ClickKind.laptopKeyboard), 'Most pressed keys', [for (final e in topKeys) (keyName(e.key), e.value.toDouble(), grouped(e.value))], seriesColors[4]),
        ]),
        if (ev.isNotEmpty)
          Section(Icons.power_settings_new_rounded, AppColors.cyan, 'On, sleep and off', children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in ev)
                Pill('${TimeOfDay.fromDateTime(DateTime.parse('${e['t']}').toLocal()).format(context)} ${e['what']}', switch ('${e['what']}') {
                  'Started' || 'Woke up' || 'Signed in' => AppColors.green,
                  'Sleep' => AppColors.violet,
                  'Crashed / power cut' => AppColors.red,
                  _ => AppColors.amber,
                }),
            ]),
          ]),
      ],
    );
  }

  static num _b(Map m) => ((m['down'] as num?) ?? 0) + ((m['up'] as num?) ?? 0);

  Widget _list(IconData i, Color c, String title, List<(String, double, String)> l, Color bar, {String? under}) => Section(i, c, title, children: [
        if (l.isEmpty) const Text('Nothing recorded.', style: T.sub),
        NameBars([for (final e in l) (e.$1, e.$2, e.$3, bar)], nameWidth: 120),
        if (under != null) ...[const SizedBox(height: 8), Text(under, style: T.small)],
      ]);
}
