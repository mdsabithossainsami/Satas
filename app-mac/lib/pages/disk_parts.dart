// Sections of the Disks tab: what fills a drive (a live map), which app reads and writes, and the list of
// unsafe shut downs with the reason.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/disk_history.dart';
import '../core/format.dart';
import '../core/keep.dart';
import '../core/paths.dart' show baseName, home;
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/crashes.dart';
import '../win/daylog.dart';
import '../win/disk.dart';
import '../win/junk.dart';
import '../win/live.dart';
import '../win/pc_events.dart';
import '../win/power_log.dart';
import '../win/ps.dart';
import '../win/scan.dart';
import 'clean_page.dart';
import 'system_widgets.dart';

// ---------------------------------------------------------------- the map

/// The big kinds have a colour of their own; the rest is grey and told apart by its name.
Color kindColor(String k) => switch (k) {
      'Videos' => seriesColors[0],
      'Photos' => seriesColors[1],
      'Audio' => seriesColors[2],
      'Documents' => seriesColors[3],
      'Disk images' => seriesColors[4],
      'Installers & exe' => seriesColors[5],
      kindSystem => seriesColors[6],
      kindApps => seriesColors[7],
      _ => otherColor,
    };

IconData kindIcon(String k) => switch (k) {
      'Videos' => Icons.movie_rounded,
      'Photos' => Icons.photo_rounded,
      'Audio' => Icons.music_note_rounded,
      'Documents' => Icons.description_rounded,
      'Disk images' => Icons.album_rounded,
      'Installers & exe' => Icons.install_desktop_rounded,
      'Archives' => Icons.folder_zip_rounded,
      'Android apps' => Icons.android_rounded,
      'Linux files' => Icons.terminal_rounded,
      'Code' => Icons.code_rounded,
      kindSystem => Icons.terminal_rounded,
      kindApps => Icons.apps_rounded,
      kindAppData => Icons.data_object_rounded,
      kindBin => Icons.delete_rounded,
      _ => Icons.insert_drive_file_rounded,
    };

/// Squarified treemap: tiles as square as possible, area = size. [values] biggest first.
List<Rect> treemap(List<double> values, Size size) {
  final out = <Rect>[];
  final sum = values.fold<double>(0, (a, b) => a + b);
  if (sum <= 0 || size.isEmpty) return [for (final _ in values) Rect.zero];
  final k = size.width * size.height / sum;
  var r = Offset.zero & size;
  var i = 0;
  while (i < values.length) {
    final side = math.min(r.width, r.height);
    double worst(double rowSum, double lo, double hi) => math.max(side * side * hi / (rowSum * rowSum), rowSum * rowSum / (side * side * lo));
    var n = 1, rowSum = math.max(values[i] * k, 1e-6), lo = rowSum, hi = rowSum;
    while (i + n < values.length) {
      final v = math.max(values[i + n] * k, 1e-6);
      if (worst(rowSum + v, math.min(lo, v), math.max(hi, v)) > worst(rowSum, lo, hi)) break;
      rowSum += v;
      lo = math.min(lo, v);
      hi = math.max(hi, v);
      n++;
    }
    final thick = side <= 0 ? 0.0 : rowSum / side;
    var at = 0.0;
    for (var j = 0; j < n; j++) {
      final len = thick <= 0 ? 0.0 : math.max(values[i + j] * k, 1e-6) / thick;
      out.add(r.width >= r.height ? Rect.fromLTWH(r.left, r.top + at, thick, len) : Rect.fromLTWH(r.left + at, r.top, len, thick));
      at += len;
    }
    r = r.width >= r.height ? Rect.fromLTRB(math.min(r.left + thick, r.right), r.top, r.right, r.bottom) : Rect.fromLTRB(r.left, math.min(r.top + thick, r.bottom), r.right, r.bottom);
    i += n;
  }
  return out;
}

class SpaceMap extends StatelessWidget {
  final List<(String, int, int?)> parts; // name, bytes, files
  final int whole;
  final String? selected;
  final ValueChanged<String> onTap;
  const SpaceMap(this.parts, {super.key, required this.whole, this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, c) {
        final size = Size(c.maxWidth, 300);
        final l = [...parts]..sort((a, b) => b.$2.compareTo(a.$2));
        final rects = treemap([for (final p in l) p.$2.toDouble()], size);
        return SizedBox(
          height: size.height,
          child: Stack(children: [
            for (final (i, p) in l.indexed)
              if (rects[i].width > 3 && rects[i].height > 3)
                AnimatedPositioned.fromRect(
                  key: ValueKey(p.$1),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOut,
                  rect: rects[i].deflate(1),
                  child: _tile(p, rects[i]),
                ),
          ]),
        );
      });

  Widget _tile((String, int, int?) p, Rect r) {
    final free = p.$1 == 'Free' || p.$1 == _later;
    final pct = whole == 0 ? 0 : p.$2 * 100 / whole;
    final color = free ? Colors.white.withValues(alpha: 0.05) : kindColor(p.$1).withValues(alpha: p.$1 == selected ? 0.8 : 0.5);
    final text = '${fmtBytes(p.$2)} • ${pct.toStringAsFixed(pct < 10 ? 1 : 0)}%';
    return Tooltip(
      message: '${p.$1}\n$text${p.$3 == null ? '' : '\n${p.$3} files'}',
      waitDuration: const Duration(milliseconds: 150),
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: free ? null : () => onTap(p.$1),
          child: r.width < 62 || r.height < 34
              ? const SizedBox.expand()
              : Padding(
                  padding: const EdgeInsets.all(9),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.text, height: 1.15)),
                    if (r.height > 52) Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text)),
                  ]),
                ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Space

/// A look through a drive goes on when you open another tab; coming back shows how far it is.
class _Running extends ChangeNotifier {
  static final all = <String, _Running>{};
  final String drive, id;
  DriveScan? now;
  String? error;
  _Running._(this.drive, this.id) {
    scanDrive(drive).listen((s) {
      if (s.at > 0) {
        Keep.put(_scanKey(id, drive), s.toJson(), disk: true);
        DiskHistory.saveKinds(id, drive, s.bytes, s.files);
      }
      now = s;
      notifyListeners();
    }, onError: (Object e) {
      error = 'Could not read the whole drive: $e';
    }, onDone: () {
      all.remove(drive);
      notifyListeners();
    });
  }
  factory _Running(String drive, String id) => all[drive] ??= _Running._(drive, id);
}

/// By drive and letter: another USB drive often gets the same letter.
String _scanKey(String id, String drive) => 'scan_${id.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}_${drive[0]}';

const _later = 'Not looked at yet';

class SpaceView extends StatefulWidget {
  final DiskInfo disk;
  const SpaceView(this.disk, {super.key});
  @override
  State<SpaceView> createState() => _SpaceViewState();
}

class _SpaceViewState extends State<SpaceView> {
  int sel = 0;
  DriveScan? scan;
  _Running? run;
  String? kind, msg;
  num? bin = Keep.get('bin');
  int? temp;
  int files = 12;

  String get drive => widget.disk.letters.isEmpty ? '' : widget.disk.letters[sel.clamp(0, widget.disk.letters.length - 1)];

  @override
  void initState() {
    super.initState();
    _open();
    _small();
  }

  @override
  void didUpdateWidget(SpaceView old) {
    super.didUpdateWidget(old);
    if (old.disk.id != widget.disk.id) {
      sel = 0;
      _open();
    }
  }

  @override
  void dispose() {
    run?.removeListener(_news);
    super.dispose();
  }

  /// Shows the last map at once, and makes a new one when it is older than a day.
  void _open() {
    run?.removeListener(_news);
    run = null;
    kind = null;
    files = 12;
    if (drive.isEmpty) return;
    scan = DriveScan.from(Keep.get<Map<String, dynamic>>(_scanKey(widget.disk.id, drive)));
    if (_Running.all.containsKey(drive) || scan == null || DateTime.now().millisecondsSinceEpoch - scan!.at > 86400000) _scan();
  }

  void _scan() {
    run?.removeListener(_news);
    run = _Running(drive, widget.disk.id)..addListener(_news);
    scan ??= run!.now;
    setState(() {});
  }

  void _news() {
    final r = run, s = r?.now;
    if (!mounted || r == null) return;
    setState(() {
      // while a finished map is on screen it stays until the new one is ready
      if (s != null && (s.at > 0 || scan == null || scan!.at == 0)) scan = s;
      msg = r.error ?? msg;
      if (!_Running.all.containsKey(r.drive)) {
        r.removeListener(_news);
        run = null;
      }
    });
  }

  Future<void> _small() async {
    final b = await cleanState();
    if (mounted) setState(() => bin = b.$3);
    Keep.put('bin', bin);
    final c = _temp, r = await compute(scanJunk, (c.dirs, c.minAgeDays, c.id));
    if (mounted) setState(() => temp = r.$1);
  }

  static JunkCat get _temp => junkCats().firstWhere((c) => c.id == 'temp');

  Future<bool> _sure(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(title), content: Text(text), actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ]),
      ) ??
      false;

  Future<void> _emptyBin() async {
    if (!await _sure('Empty the Trash?', 'Files in it (${fmtBytes(bin ?? 0)}) are deleted for good. This cannot be undone.')) return;
    await emptyTrash();
    if (mounted) setState(() => msg = 'Trash emptied');
    _small();
  }

  Future<void> _cleanTemp() async {
    if (!await _sure('Clean temporary files?', 'Deletes your own files in /tmp and /var/tmp that nobody changed for a day. This cannot be undone.')) return;
    final c = _temp, r = await compute(scanJunk, (c.dirs, c.minAgeDays, c.id));
    final freed = await compute(deleteFiles, r.$3);
    if (mounted) setState(() => msg = 'Freed ${fmtBytes(freed)}');
    _small();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.disk;
    if (drive.isEmpty) return const EmptyHint(Icons.pie_chart_outline_rounded, 'Not open', 'This disk is not opened (mounted) now, so there are no files to show. Click it in your file manager to open it.');
    final f = freeSpace(drive);
    final s = scan;
    final used = f == null ? 0 : f.$2 - f.$1;
    final busy = run != null;
    final rest = s == null ? 0 : used - s.total;
    final gap = const SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.letters.length > 1) ...[
        Segmented(options: d.letters, selected: sel, onChanged: (i) => setState(() {
              sel = i;
              _open();
            })),
        gap,
      ],
      Section(
        Icons.dashboard_rounded,
        AppColors.cyan,
        'What fills $drive',
        subtitle: s == null
            ? 'Looking through the drive…'
            : busy && s.at == 0
                ? 'Looking… ${s.count} files so far. The map grows while it looks'
                : '${s.count} files • ${busy ? 'looking again now' : 'checked ${dayName(DateTime.fromMillisecondsSinceEpoch(s.at)).toLowerCase()}'}',
        trailing: GlassButton(busy ? 'Looking…' : 'Check again', icon: Icons.refresh_rounded, primary: false, busy: busy, onPressed: busy ? null : _scan),
        children: [
          if (s != null)
            SpaceMap(
              [
                for (final e in s.sorted) (e.key, e.value, s.files[e.key]),
                if (rest > 1 << 30) (s.at == 0 ? _later : 'Closed to apps', rest, null),
                if (f != null && s.at > 0) ('Free', f.$1, null),
              ],
              whole: f?.$2 ?? s.total,
              selected: kind,
              onTap: (k) => setState(() {
                kind = kind == k ? null : k;
                files = 12;
              }),
            ),
          gap,
          if (s != null)
            KindTable(s.bytes, s.files, whole: f?.$2 ?? s.total, selected: kind, onTap: (k) => setState(() {
                  kind = kind == k ? null : k;
                  files = 12;
                })),
          if (s != null && s.at > 0) ...[
            const SizedBox(height: 10),
            Text('Tap a part to see its biggest files.${s.denied > 0 ? ' macOS keeps ${s.denied} folders closed to normal apps; their size is in "Closed to apps".' : ''}', style: T.small),
          ],
        ],
      ),
      gap,
      if (msg != null) ...[Glass(tint: AppColors.green, child: Text(msg!, style: T.body)), gap],
      TileGrid([
        TileItem(Icons.delete_sweep_rounded, AppColors.amber, 'Empty trash', bin == null ? '…' : fmtBytes(bin!), _emptyBin),
        TileItem(Icons.cleaning_services_rounded, AppColors.violet, 'Clean temp files', temp == null ? '…' : fmtBytes(temp!), _cleanTemp),
        TileItem(Icons.auto_awesome_rounded, AppColors.cyan, 'Smart clean', 'Caches, logs, crash files', () => SubPage.open(context, const CleanPage(back: true))),
      ]),
      if (s != null && s.folders.isNotEmpty) ...[gap, _folders(s)],
      if (s != null) ...[gap, _biggest(s)],
    ]);
  }

  Widget _folders(DriveScan s) {
    final l = (s.folders.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(12).toList();
    return Section(Icons.folder_rounded, AppColors.green, 'Biggest folders', subtitle: 'Your own folders. Click to open', children: [
      NameBars(
        [for (final e in l) (e.key.startsWith('$home/') ? e.key.substring(home.length + 1) : e.key, e.value.toDouble(), fmtBytes(e.value), seriesColors[0])],
        nameWidth: 220,
        onTap: (i) => openThing(l[i].key),
      ),
    ]);
  }

  Widget _biggest(DriveScan s) {
    final all = kind == null ? ([for (final e in s.biggest.entries) if (e.key != kindSystem) ...e.value]..sort((a, b) => b.$2.compareTo(a.$2))) : (s.biggest[kind] ?? const <(String, int)>[]);
    return Section(Icons.insert_drive_file_rounded, AppColors.amber, kind == null ? 'Biggest files' : 'Biggest files: $kind',
        subtitle: 'Click to show in its folder',
        trailing: kind == null ? null : TextButton(onPressed: () => setState(() => kind = null), child: const Text('Show all')),
        children: [
          if (all.isEmpty) const Text('None.', style: T.sub),
          for (final f in all.take(files))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(baseName(f.$1), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(f.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
              trailing: Text(fmtBytes(f.$2), style: T.sub),
              onTap: () => showInFolder(f.$1),
            ),
          if (all.length > files) TextButton(onPressed: () => setState(() => files += 30), child: const Text('Show more')),
        ]);
  }
}

/// What kinds of files are on a drive: how many, how much room, which part of the drive.
class KindTable extends StatelessWidget {
  final Map<String, int> bytes, files;
  final int whole;
  final String? selected;
  final ValueChanged<String>? onTap;
  const KindTable(this.bytes, this.files, {super.key, required this.whole, this.selected, this.onTap});

  static String gb(num b) => b >= 1e12 ? '${(b / 1e12).toStringAsFixed(2)} TB' : (b >= 1e7 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB');

  @override
  Widget build(BuildContext context) {
    final l = bytes.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    Widget cell(String t, double w, TextStyle s) => SizedBox(width: w, child: Text(t, textAlign: TextAlign.right, style: s, maxLines: 1));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(children: [
          const Expanded(flex: 3, child: Text('Kind of file', style: T.small)),
          const Expanded(flex: 4, child: SizedBox()),
          cell('Files', 100, T.small),
          cell('Size', 110, T.small),
          cell('Of the drive', 100, T.small),
        ]),
      ),
      for (final e in l)
        Material(
          color: Colors.white.withValues(alpha: selected == e.key ? 0.12 : 0.035),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap == null ? null : () => onTap!(e.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(children: [
                Expanded(
                  flex: 3,
                  child: Row(children: [
                    Icon(kindIcon(e.key), size: 18, color: kindColor(e.key)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e.key, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ]),
                ),
                Expanded(flex: 4, child: GlassBar(l.first.value == 0 ? 0 : e.value / l.first.value, colors: [kindColor(e.key), kindColor(e.key)], height: 6)),
                cell('${files[e.key] ?? 0}', 100, T.sub),
                cell(gb(e.value), 110, T.title),
                cell(whole == 0 ? '' : '${(e.value * 100 / whole).toStringAsFixed(e.value * 10 < whole ? 1 : 0)}%', 100, T.sub),
              ]),
            ),
          ),
        ),
    ].expand((w) => [w, const SizedBox(height: 4)]).toList());
  }
}

// ---------------------------------------------------------------- Apps

class DiskAppsView extends StatefulWidget {
  const DiskAppsView({super.key});
  @override
  State<DiskAppsView> createState() => _DiskAppsViewState();
}

class _DiskAppsViewState extends State<DiskAppsView> {
  int when = 0; // now, today, then RangePicker's
  List<PowerDay>? days;
  int rows = 15;

  Future<void> _load() async {
    if (when == 0) return;
    final w = when;
    final l = await PowerDay.load(when == 1 ? 1 : rangeDays[when - 2]);
    if (mounted && w == when) setState(() => days = l);
  }

  @override
  Widget build(BuildContext context) {
    final live = Live.i;
    Widget num1(String s, double w, [TextStyle? st]) => SizedBox(width: w, child: Text(s, textAlign: TextAlign.right, style: st ?? T.sub, maxLines: 1));
    Widget row(Widget icon, String name, String sub, String a, String b, String c, double part) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (sub.isNotEmpty) Text(sub, style: T.small),
                const SizedBox(height: 4),
                GlassBar(part, colors: [seriesColors[0], seriesColors[0]], height: 5),
              ]),
            ),
            const SizedBox(width: 12),
            num1(a, 100),
            num1(b, 100),
            num1(c, 100, T.body.copyWith(fontWeight: FontWeight.w700)),
          ]),
        );
    Widget head(String a, String b, String c) => Row(children: [const Expanded(child: Text('App', style: T.small)), num1(a, 100, T.small), num1(b, 100, T.small), num1(c, 100, T.small)]);

    final path = {for (final a in live.apps) a.name: a.path};
    final now = [for (final a in live.apps) if (a.diskRead + a.diskWrite > 1024) a]..sort((a, b) => (b.diskRead + b.diskWrite).compareTo(a.diskRead + a.diskWrite));
    final l = days == null ? null : topDiskApps(days!);
    return Section(Icons.apps_rounded, AppColors.cyan, 'Which app reads and writes', subtitle: 'All disks together. macOS often serves a file from memory, so apps can read more than the disk does', children: [
      Segmented(
          options: const ['Now', 'Today', ...rangeNames],
          selected: when,
          onChanged: (i) {
            setState(() {
              when = i;
              days = null;
              rows = 15;
            });
            _load();
          }),
      const SizedBox(height: 14),
      if (when == 0) ...[
        if (now.isEmpty) const Text('No app is using the disks this second.', style: T.sub),
        if (now.isNotEmpty) head('Reading', 'Writing', 'Together'),
        for (final a in now.take(rows))
          row(ExeIcon(a.path, a.name), a.name, '', fmtRate(a.diskRead), fmtRate(a.diskWrite), fmtRate(a.diskRead + a.diskWrite), (a.diskRead + a.diskWrite) / math.max(1, now.first.diskRead + now.first.diskWrite)),
      ] else if (l == null)
        const Loader(busy: true)
      else ...[
        if (l.isEmpty) const Text('Nothing recorded yet. Satas writes this down every minute from version 0.4 on.', style: T.sub),
        if (l.isNotEmpty) head('Read', 'Written', 'Together'),
        for (final a in l.take(rows))
          row(ExeIcon(path[a.$1] ?? '', a.$1), a.$1, '', fmtBytes(a.$2), fmtBytes(a.$3), fmtBytes(a.$2 + a.$3), (a.$2 + a.$3) / math.max(1, l.first.$2 + l.first.$3)),
        if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 50), child: Text('Show more (${l.length - rows})')),
      ],
    ]);
  }
}

// ---------------------------------------------------------------- unsafe shut downs

/// One time the Mac or the drive lost power without a proper shut down.
class HardOff {
  final DateTime at;
  final String why, more;
  const HardOff(this.at, this.why, this.more);
}

/// Every time the Mac ended without a shut down, from macOS's own log, with the most likely reason.
Future<List<HardOff>> readHardOffs() async {
  final events = await PcEvents.sync(), crashes = await readCrashes().catchError((_) => <Crash>[]);
  final cut = [for (final e in events) if (e['what'] == 'Crashed / power cut') ?DateTime.tryParse('${e['t']}')];
  return hardOffsFrom(cut, [for (final c in crashes) if (c.kind == CrashKind.pc) c], (d) {
    // the last thing Satas saw before the power went
    final m = [...readMinutes(dayKeyOf(d.subtract(const Duration(days: 1)))), ...readMinutes(dayKeyOf(d))].where((x) => x.at.isBefore(d.add(const Duration(minutes: 2)))).lastOrNull;
    return m == null || d.difference(m.at).inMinutes > 15 ? null : (m.battery, m.ac, m.at);
  });
}

String dayKeyOf(DateTime d) => DiskHistory.dayKey(d);

List<HardOff> hardOffsFrom(List<DateTime> cuts, List<Crash> crashes, (double?, bool, DateTime)? Function(DateTime) before) => [
      for (final t in cuts)
        switch ((crashes.where((c) => c.at.difference(t).inMinutes.abs() < 10 && !c.title.contains('power')).firstOrNull, before(t))) {
          (final Crash c, _) => HardOff(t, 'macOS itself crashed', c.detail.isEmpty ? c.title : c.detail),
          (_, final was?) when was.$1 != null && !was.$2 && was.$1! <= 7 => HardOff(t, 'The battery ran empty', 'It was at ${was.$1!.round()}% and not on the charger.'),
          (_, final was) => HardOff(t, 'Power was cut or the Mac froze',
              'The log of macOS stops in the middle, without a shut down: the power button was held, the power went, or the Mac froze.${was == null ? '' : ' Last seen at ${was.$1?.round() ?? '—'}%, ${was.$2 ? 'on the charger' : 'on battery'}.'}'),
        },
    ]..sort((a, b) => b.at.compareTo(a.at));

class ShutdownsPage extends StatefulWidget {
  final DiskInfo disk;
  const ShutdownsPage(this.disk, {super.key});
  @override
  State<ShutdownsPage> createState() => _ShutdownsPageState();
}

class _ShutdownsPageState extends State<ShutdownsPage> {
  List<HardOff>? l;

  @override
  void initState() {
    super.initState();
    readHardOffs().then((v) {
      if (mounted) setState(() => l = v);
    }).catchError((_) {
      if (mounted) setState(() => l = []);
    });
  }

  static String _at(DateTime d) => '${dayName(d)}, ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${'${d.minute}'.padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';

  @override
  Widget build(BuildContext context) {
    final d = widget.disk;
    final count = d.health?.unsafeShutdowns.toInt() ?? 0;
    final h = DiskHistory.of(d.id);
    final first = h['first'] is num ? DateTime.fromMillisecondsSinceEpoch((h['first'] as num).toInt()) : null;
    // When the drive's own counter went up while Satas was watching.
    final seen = <HardOff>[
      for (final e in (h['events'] as List? ?? const []))
        if (e is List && '${e[1]}'.contains('was switched off'))
          HardOff(
            DateTime.fromMillisecondsSinceEpoch((e[0] as num).toInt()),
            'The drive lost power without a goodbye',
            d.bus == 'USB' ? 'Unplugged while in use? Use "Safely remove" first.' : 'Its counter went up, and the log shows no crash. This also happens when the drive is taken out of a USB box without "Safely remove".',
          ),
    ];
    final list = [...?l, for (final s in seen) if (!(l ?? const <HardOff>[]).any((x) => x.at.difference(s.at).inHours.abs() < 12)) s]..sort((a, b) => b.at.compareTo(a.at));
    final counted = seen.length;
    return GlassPage(
      title: 'Unsafe shut downs',
      subtitle: d.model,
      back: true,
      loading: l == null,
      children: [
        Glass(
          tint: count == 0 ? AppColors.green : AppColors.amber,
          child: Row(children: [
            Text('$count', style: T.hero),
            const SizedBox(width: 18),
            Expanded(
              child: Text(
                  'times this drive lost its power without being told first, since it was made. A few are normal and do no harm. Many can damage files that were being saved.', style: T.sub.copyWith(height: 1.45)),
            ),
          ]),
        ),
        Section(Icons.list_rounded, AppColors.violet, 'When and why', subtitle: 'From the log of macOS and from the drive', children: [
          if (l == null) const Loader(busy: true),
          if (l != null && list.isEmpty) const Text('None in the log of this macOS.', style: T.body),
          for (final e in list)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.power_off_rounded, size: 20, color: AppColors.amber),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(e.why, style: T.body.copyWith(fontWeight: FontWeight.w700)), Text(e.more, style: T.sub)])),
                const SizedBox(width: 12),
                Text(_at(e.at), style: T.small),
              ]),
            ),
          if (l != null && count - counted > 0) ...[
            const SizedBox(height: 10),
            Text(
                '${count - counted} of the $count happened before ${first == null ? 'Satas watched this drive' : 'Satas began to watch this drive (${dayName(first).toLowerCase()})'}. The drive only counts them; it does not keep the date or the reason, so nobody can tell those any more. From now on every new one gets its date here.',
                style: T.sub.copyWith(height: 1.45)),
          ],
        ]),
        Section(Icons.lightbulb_rounded, AppColors.green, 'How to avoid them', children: const [
          Text('• Shut down from the menu, not by holding the power button\n• Plug in the charger when the battery is below 10%\n• "Safely remove" a USB drive before you pull it out\n• Wait until the lights go off before you open the laptop', style: T.body),
        ]),
      ],
    );
  }
}
