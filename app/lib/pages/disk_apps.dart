// Disks > Apps: which app read and wrote how much, on which day and in which hour.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/clicks.dart' show dayOf;
import '../win/daylog.dart';
import '../win/disk_log.dart';
import '../win/live.dart';
import '../win/power_log.dart';
import 'disks_page.dart' show fmtTB;
import 'system_widgets.dart';

const _howCounted = 'The disks count what really went to and from them. Apps are counted by what they asked for: Windows serves many files from memory, and data that apps pass to each other counts too. '
    'So the apps together can show more than the disks. The order of the apps is what matters.';
final _readColor = seriesColors[0], _writeColor = seriesColors[1];

/// What a program does with the disk, in plain words. Only for names people often wonder about.
String? diskReason(String app) {
  final n = app.toLowerCase();
  bool has(List<String> l) => l.any(n.contains);
  if (has(['defender', 'msmpeng', 'clam'])) return 'Checks files for viruses. Reads a lot during a scan and when many files change';
  if (has(['tiworker', 'trustedinstaller', 'packagekit', 'unattended-upgr', 'dpkg']) || n == 'apt' || n == 'apt-get') return 'Installs updates';
  if (has(['searchindexer', 'windows search', 'searchprotocol', 'searchfilter', 'tracker-', 'tracker3', 'baloo'])) return 'Makes the list that file search uses';
  if (has(['windows explorer', 'nautilus', 'thunar', 'dolphin', 'nemo', 'robocopy'])) return 'Copies and moves files';
  if (has(['windows services'])) return 'Many small parts of Windows together: updates, downloads, logs, backups';
  if (has(['windows (system)']) || n == 'kernel') return 'The system itself: moves data from memory to the disk';
  if (has(['webview'])) return 'Web pages inside other apps, such as WhatsApp, Teams and Widgets';
  if (has(['brave', 'chrome', 'chromium', 'firefox', 'librewolf', 'edge', 'opera', 'vivaldi'])) return 'Keeps pages, pictures and videos on the disk (its cache)';
  if (has(['dart', 'java', 'gradle', 'clang', 'ninja', 'msbuild', 'cl.exe', 'rustc', 'cargo'])) return 'Builds programs';
  if (has(['vmmem', 'virtualbox', 'vmware', 'qemu'])) return 'Another system running inside this one';
  if (has(['journal', 'rsyslog'])) return 'Writes the system\'s log';
  return null;
}

String _three(List<(String, double, double)> l) => l.take(3).map((a) => '${a.$1} ${fmtTB(a.$2 + a.$3)}').join('  •  ');

/// What the disks themselves did on these days: (read, written) per day.
Map<String, (double, double)> _diskDays() => {for (final d in DayLog.all()) d.day: (d.v('read'), d.v('written'))};

Widget _cell(String s, double w, [TextStyle? st]) => SizedBox(width: w, child: Text(s, textAlign: TextAlign.right, style: st ?? T.sub, maxLines: 1));
final _bold = T.body.copyWith(fontWeight: FontWeight.w700);

class _Head extends StatelessWidget {
  final String first, a, b, c;
  const _Head(this.first, this.a, this.b, this.c);
  @override
  Widget build(BuildContext context) =>
      Row(children: [Expanded(child: Text(first, style: T.small)), _cell(a, 100, T.small), _cell(b, 100, T.small), _cell(c, 100, T.small), const SizedBox(width: 24)]);
}

class _Line extends StatelessWidget {
  final Widget? icon;
  final String name, sub, a, b, c;
  final double part;
  final VoidCallback? onTap;
  const _Line({super.key, this.icon, required this.name, this.sub = '', required this.a, required this.b, required this.c, required this.part, this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            if (icon != null) ...[icon!, const SizedBox(width: 12)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: _bold, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (sub.isNotEmpty) Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                GlassBar(part.clamp(0, 1).toDouble(), colors: [_readColor, _readColor], height: 5),
              ]),
            ),
            const SizedBox(width: 12),
            _cell(a, 88),
            _cell(b, 100),
            _cell(c, 100, _bold),
            SizedBox(width: 24, child: onTap == null ? null : const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.faint)),
          ]),
        ),
      );
}

/// The apps of some days, biggest first; tap one for its own history.
class _AppList extends StatefulWidget {
  final List<(String, double, double)> apps;
  const _AppList(this.apps, {super.key});
  @override
  State<_AppList> createState() => _AppListState();
}

class _AppListState extends State<_AppList> {
  int rows = 15, order = 0;

  @override
  Widget build(BuildContext context) {
    double by((String, double, double) a) => switch (order) { 0 => a.$2 + a.$3, 1 => a.$2, _ => a.$3 };
    final l = [...widget.apps]..sort((a, b) => by(b).compareTo(by(a)));
    if (l.isEmpty) return const Text('Nothing recorded for this time.', style: T.sub);
    final path = {for (final a in Live.i.apps) a.name: a.path};
    final top = math.max(1.0, by(l.first));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Segmented(options: const ['Most together', 'Most read', 'Most written'], selected: order, onChanged: (i) => setState(() => order = i)),
      const SizedBox(height: 12),
      const _Head('App', 'Read', 'Written', 'Together'),
      for (final a in l.take(rows))
        _Line(
          key: ValueKey(a.$1),
          icon: ExeIcon(path[a.$1] ?? '', a.$1),
          name: a.$1,
          sub: diskReason(a.$1) ?? '',
          a: fmtTB(a.$2),
          b: fmtTB(a.$3),
          c: fmtTB(a.$2 + a.$3),
          part: by(a) / top,
          onTap: () => SubPage.open(context, DiskAppPage(a.$1, path[a.$1] ?? '')),
        ),
      if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 50), child: Text('Show more (${l.length - rows})')),
    ]);
  }
}

/// The numbers above a list: the disks, and all apps together.
class _Totals extends StatelessWidget {
  final double read, written;
  final List<(String, double, double)> apps;
  final int days;
  const _Totals(this.read, this.written, this.apps, this.days);
  @override
  Widget build(BuildContext context) {
    final r = apps.fold<double>(0, (s, a) => s + a.$2), w = apps.fold<double>(0, (s, a) => s + a.$3);
    return BigStats([
      ('Read from the disks', fmtTB(read), _readColor),
      ('Written to the disks', fmtTB(written), _writeColor),
      if (days > 1) ('A day on average', fmtTB((read + written) / days), AppColors.violet) else ('Read and written', fmtTB(read + written), AppColors.violet),
      ('Asked for by apps', fmtTB(r + w), AppColors.sub),
    ]);
  }
}

/// One day by the hour: what the disks did, and which apps were behind it.
class _Hours extends StatefulWidget {
  final DateTime day;
  const _Hours(this.day);
  @override
  State<_Hours> createState() => _HoursState();
}

class _HoursState extends State<_Hours> {
  late List<(double, double)> disk;
  late DiskDay log;
  DateTime _at = DateTime(0);
  DateTime? _day; // the one that was read

  /// Read from the files once a minute at most: the page around it is drawn every second.
  void _again() {
    if (_day == widget.day && DateTime.now().difference(_at).inSeconds < 60) return;
    _day = widget.day;
    _at = DateTime.now();
    disk = diskHours(readMinutes(dayOf(widget.day)));
    log = DiskDay.read(widget.day);
  }

  @override
  Widget build(BuildContext context) {
    _again();
    final any = log.apps.isNotEmpty || disk.any((h) => h.$1 + h.$2 > 0);
    final hours = [for (var h = 23; h >= 0; h--) if (disk[h].$1 + disk[h].$2 >= 1e6 || (log.atHour(h).firstOrNull?.$2 ?? 0) >= 1e6) h];
    final top = hours.fold<double>(1, (a, h) => math.max(a, disk[h].$1 + disk[h].$2));
    return Section(Icons.schedule_rounded, AppColors.amber, 'Hour by hour', subtitle: 'When the disks worked, and the three busiest apps of each hour', children: [
      if (!any) const Text('Nothing recorded for this day.', style: T.sub),
      if (any) ...[
        SideBySide([
          for (final (name, color, v) in [('Read', _readColor, [for (final h in disk) h.$1]), ('Written', _writeColor, [for (final h in disk) h.$2])])
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: T.small), ClockBars(v, color: color, label: fmtTB)]),
        ]),
        const SizedBox(height: 16),
        const _Head('Hour', 'Read', 'Written', 'Together'),
        for (final h in hours)
          _Line(
            name: '${ClockBars.hour(h)} – ${ClockBars.hour((h + 1) % 24)}',
            sub: _three(log.atHour(h)),
            a: fmtTB(disk[h].$1),
            b: fmtTB(disk[h].$2),
            c: fmtTB(disk[h].$1 + disk[h].$2),
            part: (disk[h].$1 + disk[h].$2) / top,
          ),
        if (log.apps.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Apps by the hour are written down from the day this version of Satas was installed.', style: T.small)),
      ],
    ]);
  }
}

/// The same, opened from the search box.
class DiskAppsPage extends StatelessWidget {
  const DiskAppsPage({super.key});
  @override
  Widget build(BuildContext context) => const GlassPage(title: 'Apps on the disk', subtitle: 'Who read and wrote how much, and when', back: true, children: [DiskAppsView()]);
}

class DiskAppsView extends StatefulWidget {
  const DiskAppsView({super.key});
  @override
  State<DiskAppsView> createState() => _DiskAppsViewState();
}

class _DiskAppsViewState extends State<DiskAppsView> with LiveState {
  int when = 1; // now, today, yesterday, then RangePicker's
  List<PowerDay>? days;
  List<(String, double, double)> apps = const [];
  Map<DateTime, String> busiest = const {}; // day -> its three biggest apps
  Map<String, (double, double)> disk = {};
  DateTime _read = DateTime.now();
  int rows = 15, moreDays = 14;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (when == 0) return;
    final w = when, n = DateTime.now();
    _read = n;
    final l = switch (w) {
      1 => [PowerDay.read(DateTime(n.year, n.month, n.day))],
      2 => [PowerDay.read(DateTime(n.year, n.month, n.day - 1))],
      _ => await PowerDay.load(rangeDays[w - 3]),
    };
    final d = _diskDays();
    if (mounted && w == when) {
      setState(() {
        days = l;
        apps = topDiskApps(l);
        busiest = w < 3 ? const {} : {for (final x in l) x.day: _three(topDiskApps([x]))};
        disk = d;
      });
    }
  }

  void _pick(int i) {
    setState(() {
      when = i;
      days = null;
      rows = 15;
      moreDays = 14;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    // the recorder adds to today every minute
    if (when > 0 && DateTime.now().difference(_read).inSeconds >= 60) {
      _read = DateTime.now();
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _load() : null);
    }
    final l = days;
    final used = [for (final d in l ?? const <PowerDay>[]) if (d.apps.isNotEmpty || disk.containsKey(dayOf(d.day))) d];
    var read = 0.0, written = 0.0;
    for (final d in used) {
      read += disk[dayOf(d.day)]?.$1 ?? 0;
      written += disk[dayOf(d.day)]?.$2 ?? 0;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Segmented(options: const ['Now', 'Today', 'Yesterday', ...rangeNames], selected: when, onChanged: _pick),
      const SizedBox(height: 12),
      if (when == 0) _now() else if (l == null) const Loader(busy: true) else ...[
        _Totals(read, written, apps, used.length),
        const SizedBox(height: 12),
        Section(Icons.apps_rounded, AppColors.cyan, 'Which app reads and writes', subtitle: 'All disks together. Tap an app to see its days and hours', children: [
          _AppList(apps, key: ValueKey(when)),
          const SizedBox(height: 10),
          const Text(_howCounted, style: T.small),
        ]),
        const SizedBox(height: 12),
        if (when < 3) _Hours(l.first.day) else _dayTable(used),
      ],
    ]);
  }

  Widget _now() {
    double sum(AppUse a) => a.diskRead + a.diskWrite;
    final now = [for (final a in live.apps) if (sum(a) > 1024) a]..sort((a, b) => sum(b).compareTo(sum(a)));
    return Section(Icons.apps_rounded, AppColors.cyan, 'Which app reads and writes', subtitle: 'All disks together, this second', children: [
      if (now.isEmpty) const Text('No app is using the disks this second.', style: T.sub),
      if (now.isNotEmpty) const _Head('App', 'Reading', 'Writing', 'Together'),
      for (final a in now.take(rows))
        _Line(
          key: ValueKey(a.name),
          icon: ExeIcon(a.path, a.name),
          name: a.name,
          sub: diskReason(a.name) ?? '',
          a: fmtRate(a.diskRead),
          b: fmtRate(a.diskWrite),
          c: fmtRate(sum(a)),
          part: sum(a) / math.max(1, sum(now.first)),
          onTap: () => SubPage.open(context, DiskAppPage(a.name, a.path)),
        ),
      if (now.length > rows) TextButton(onPressed: () => setState(() => rows += 50), child: Text('Show more (${now.length - rows})')),
    ]);
  }

  Widget _dayTable(List<PowerDay> used) {
    final l = used.reversed.toList();
    double all(PowerDay d) => (disk[dayOf(d.day)]?.$1 ?? 0) + (disk[dayOf(d.day)]?.$2 ?? 0);
    final top = l.fold<double>(1, (a, d) => math.max(a, all(d)));
    return Section(Icons.calendar_view_day_rounded, AppColors.amber, 'Day by day', subtitle: 'What the disks did, and the busiest apps. Tap a day to see its hours', children: [
      if (l.isEmpty) const Text('Nothing recorded yet.', style: T.sub) else const _Head('Day', 'Read', 'Written', 'Together'),
      for (final d in l.take(moreDays))
        _Line(
          key: ValueKey(d.day),
          name: dayName(d.day),
          sub: busiest[d.day] ?? '',
          a: fmtTB(disk[dayOf(d.day)]?.$1 ?? 0),
          b: fmtTB(disk[dayOf(d.day)]?.$2 ?? 0),
          c: fmtTB(all(d)),
          part: all(d) / top,
          onTap: () => SubPage.open(context, DiskDayPage(d.day)),
        ),
      if (l.length > moreDays) TextButton(onPressed: () => setState(() => moreDays += 60), child: Text('Show more (${l.length - moreDays})')),
    ]);
  }
}

/// One day: totals, hours and all apps.
class DiskDayPage extends StatefulWidget {
  final DateTime day;
  const DiskDayPage(this.day, {super.key});
  @override
  State<DiskDayPage> createState() => _DiskDayPageState();
}

class _DiskDayPageState extends State<DiskDayPage> {
  late DateTime day = widget.day;

  void _move(int by) {
    final d = DateTime(day.year, day.month, day.day + by);
    if (!d.isAfter(DateTime.now())) setState(() => day = d);
  }

  @override
  Widget build(BuildContext context) {
    final apps = topDiskApps([PowerDay.read(day)]), d = _diskDays()[dayOf(day)] ?? (0.0, 0.0);
    return GlassPage(
      title: dayName(day),
      subtitle: 'Read and written on ${day.day}/${day.month}/${day.year}',
      back: true,
      actions: [
        IconButton(onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left_rounded), tooltip: 'Day before'),
        IconButton(onPressed: dayOf(DateTime.now()) == dayOf(day) ? null : () => _move(1), icon: const Icon(Icons.chevron_right_rounded), tooltip: 'Day after'),
      ],
      children: [
        _Totals(d.$1, d.$2, apps, 1),
        _Hours(day),
        Section(Icons.apps_rounded, AppColors.cyan, 'Apps of this day', subtitle: 'Tap an app to see its other days', children: [
          _AppList(apps, key: ValueKey(day)),
          const SizedBox(height: 10),
          const Text(_howCounted, style: T.small),
        ]),
      ],
    );
  }
}

/// One app: how much on which day, and in which hours of one day.
class DiskAppPage extends StatefulWidget {
  final String name, path;
  const DiskAppPage(this.name, this.path, {super.key});
  @override
  State<DiskAppPage> createState() => _DiskAppPageState();
}

class _DiskAppPageState extends State<DiskAppPage> {
  int range = 1, more = 14;
  List<(DateTime, double, double)>? days;
  DateTime day = DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = range;
    final l = appByDay(await PowerDay.load(rangeDays[r]), widget.name);
    if (mounted && r == range) setState(() => days = l);
  }

  @override
  Widget build(BuildContext context) {
    final l = days ?? const <(DateTime, double, double)>[];
    double all((DateTime, double, double) d) => d.$2 + d.$3;
    final read = l.fold<double>(0, (s, d) => s + d.$2), written = l.fold<double>(0, (s, d) => s + d.$3);
    final most = l.isEmpty ? null : l.reduce((a, b) => all(b) > all(a) ? b : a);
    final hours = DiskDay.read(day).hoursOf(widget.name);
    return GlassPage(
      title: widget.name,
      subtitle: diskReason(widget.name) ?? 'What this app reads and writes',
      back: true,
      loading: days == null,
      children: [
        RangePicker(range, (i) {
          setState(() {
            range = i;
            days = null;
            more = 14;
          });
          _load();
        }),
        BigStats([
          ('Read', fmtTB(read), _readColor),
          ('Written', fmtTB(written), _writeColor),
          ('A day on average', l.isEmpty ? '—' : fmtTB((read + written) / l.length), AppColors.violet),
          ('Most in one day', most == null ? '—' : fmtTB(all(most)), AppColors.amber),
        ]),
        for (final (title, icon, color, pick) in [('Read per day', Icons.south_rounded, _readColor, 0), ('Written per day', Icons.north_rounded, _writeColor, 1)])
          Section(icon, color, title, subtitle: 'Tap a day to see its hours below', children: [
            DayBars(
              values: fillDays({for (final d in l) dayOf(d.$1): pick == 0 ? d.$2 : d.$3}, rangeDays[range]),
              color: color,
              label: fmtTB,
              onTap: (d) => setState(() => day = d),
            ),
          ]),
        Section(Icons.schedule_rounded, AppColors.amber, 'Hours: ${dayName(day)}', children: [
          if (hours.every((h) => h.$1 + h.$2 == 0))
            const Text('No hours for this day. They are written down from the day this version of Satas was installed.', style: T.sub)
          else
            SideBySide([
              for (final (name, color, v) in [('Read', _readColor, [for (final h in hours) h.$1]), ('Written', _writeColor, [for (final h in hours) h.$2])])
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: T.small), ClockBars(v, color: color, label: fmtTB)]),
            ]),
        ]),
        if (l.isNotEmpty)
          Section(Icons.calendar_view_day_rounded, AppColors.blue, 'Day by day', subtitle: 'Tap a day to see all its apps', children: [
            const _Head('Day', 'Read', 'Written', 'Together'),
            for (final d in l.reversed.take(more))
              _Line(
                key: ValueKey(d.$1),
                name: dayName(d.$1),
                a: fmtTB(d.$2),
                b: fmtTB(d.$3),
                c: fmtTB(all(d)),
                part: all(d) / math.max(1, all(most!)),
                onTap: () => SubPage.open(context, DiskDayPage(d.$1)),
              ),
            if (l.length > more) TextButton(onPressed: () => setState(() => more += 60), child: Text('Show more (${l.length - more})')),
          ]),
      ],
    );
  }
}
