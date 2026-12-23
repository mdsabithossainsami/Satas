import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../win/clicks.dart';
import '../win/tracker.dart' show Tracker;

/// 1234567 -> "1,234,567"
String grouped(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

IconData clickIcon(ClickKind k) => switch (k) {
      ClickKind.laptopKeyboard => Icons.laptop_rounded,
      ClickKind.externalKeyboard => Icons.keyboard_rounded,
      ClickKind.mouse => Icons.mouse_rounded,
      ClickKind.touchpad => Icons.touch_app_rounded,
      ClickKind.software => Icons.keyboard_alt_outlined,
    };

Color clickColor(ClickKind k) => switch (k) {
      ClickKind.laptopKeyboard => AppColors.cyan,
      ClickKind.externalKeyboard => AppColors.violet,
      ClickKind.mouse => AppColors.green,
      ClickKind.touchpad => AppColors.amber,
      ClickKind.software => AppColors.pink,
    };

/// How many keys and clicks: which key, which button, which device, on which day. Totals can be edited.
class ClicksPage extends StatefulWidget {
  const ClicksPage({super.key});
  @override
  State<ClicksPage> createState() => _ClicksPageState();
}

class _ClicksPageState extends State<ClicksPage> {
  ClickStats s = ClickStats.read();
  Timer? t;
  int when = 3; // today, 7 days, 30 days, all, one day
  DateTime? day;
  int board = 0;
  int range = 1;
  int rows = 10;

  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 1), (_) => _again());
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  void _again() {
    if (mounted) setState(() => s = ClickStats.read());
  }

  Future<void> _edit(ClickKind k) async {
    final c = TextEditingController(text: '${s.total(k)}');
    final v = await showDialog<int>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text('${k.label} total'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Satas counted ${grouped(s.counted(k))}. Type the total you want to see; counting goes on from there. What was really counted is kept.'),
            const SizedBox(height: 12),
            TextField(controller: c, autofocus: true, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)], onSubmitted: (t) => Navigator.pop(x, int.tryParse(t))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(x, int.tryParse(c.text)), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    s.setTotal(k, v);
    _again();
  }

  /// First and last day of what is chosen (null = no limit).
  (String?, String?) get _span {
    final n = DateTime.now();
    String ago(int i) => dayOf(DateTime(n.year, n.month, n.day - i));
    return switch (when) {
      0 => (ago(0), null),
      1 => (ago(6), null),
      2 => (ago(29), null),
      3 => (null, null),
      _ => (dayOf(day!), dayOf(day!)),
    };
  }

  String get _whenText => switch (when) { 0 => 'today', 1 => 'in the last 7 days', 2 => 'in the last 30 days', 3 => 'since counting began', _ => dayName(day!).toLowerCase() };

  void _show(DateTime d) {
    final now = dayOf(DateTime.now()) == dayOf(d);
    setState(() {
      day = now ? null : d;
      when = now ? 0 : 4;
    });
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _span;
    final sums = {for (final k in ClickKind.values) k: s.sum(k, from: from, to: to)};
    final perDay = {for (final d in s.days.keys) d: s.onDay(d)};
    final most = perDay.entries.fold<(String, int)?>(null, (a, e) => a == null || e.value > a.$2 ? (e.key, e.value) : a);
    final edited = s.fix.values.any((v) => v != 0);
    final hours = List<double>.filled(24, 0);
    for (final x in sums.values) {
      x.hours.forEach((h, v) => hours[h % 24] += v);
    }
    return GlassPage(
      title: 'Clicks and keys',
      subtitle: s.since == null ? 'Nothing counted yet' : 'Counted since ${s.since!.day}/${s.since!.month}/${s.since!.year}, kept for ever',
      back: true,
      children: [
        Glass(
          tint: AppColors.cyan,
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('All time', style: T.sub),
                const SizedBox(height: 4),
                RollingText(grouped(s.all), style: T.hero.copyWith(fontSize: 54)),
                const SizedBox(height: 6),
                Text('${grouped(s.allToday)} today${most == null ? '' : ' • best day ${grouped(most.$2)}'}', style: T.sub),
              ]),
            ),
            if (!s.counting) const Pill('Not counting', AppColors.amber, icon: Icons.pause_rounded) else const Pill('Counting', AppColors.green, icon: Icons.fiber_manual_record_rounded),
          ]),
        ),
        Segmented(options: ['Today', '7 days', '30 days', 'All time', if (day != null) dayName(day!)], selected: when, onChanged: (i) => setState(() => when = i)),
        if (sums.values.any((t) => t.keys.isNotEmpty)) _keyboard(sums),
        _buttons(sums[ClickKind.mouse]!, sums[ClickKind.touchpad]!),
        LayoutBuilder(builder: (_, c) {
          final kinds = [for (final k in ClickKind.values) if (k != ClickKind.software || s.total(k) > 0) k];
          final cols = c.maxWidth > 900 ? kinds.length : 2;
          final w = (c.maxWidth - 12 * (cols - 1)) / cols;
          return Wrap(spacing: 12, runSpacing: 12, children: [
            for (final k in kinds)
              SizedBox(
                width: w,
                child: Glass(
                  onTap: () => _edit(k),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [IconBadge(clickIcon(k), clickColor(k)), const Spacer(), Icon(Icons.edit_rounded, size: 16, color: AppColors.faint)]),
                    const SizedBox(height: 14),
                    Text(k.label, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: RollingText(grouped(s.total(k)), style: T.big.copyWith(color: clickColor(k)))),
                    Text('${grouped(s.today(k))} today', style: T.small),
                  ]),
                ),
              ),
          ]);
        }),
        if (hours.any((h) => h > 0))
          Section2(icon: Icons.schedule_rounded, title: 'Time of day', children: [
            Text('Keys and clicks $_whenText, by hour', style: T.sub),
            const SizedBox(height: 12),
            ClockBars(hours, color: AppColors.cyan, label: (v) => grouped(v.round())),
          ]),
        _history(perDay),
        _devices(),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.counting,
              onChanged: Tracker.on
                  ? (v) {
                      Store.setFlag('clicks_on', v);
                      _again();
                    }
                  : null,
              title: const Text('Count keys and clicks'),
              subtitle: Text(Tracker.on ? 'macOS keeps a total of keys and clicks; the recorder writes down how much it grew. Which key was pressed is never known, so there is no picture of the keyboard here.' : 'The recorder is off. Turn on "Record screen time" in Activity first.', style: T.sub),
            ),
            if (edited) ...[
              const SizedBox(height: 10),
              GlassButton('Undo my edits', icon: Icons.undo_rounded, primary: false, onPressed: () {
                ClickStats.clearEdits();
                _again();
              }),
            ],
          ]),
        ),
        _summary(sums, hours, perDay),
      ],
    );
  }

  Widget _keyboard(Map<ClickKind, Tally> sums) {
    final k = board == 0 ? ClickKind.laptopKeyboard : ClickKind.externalKeyboard;
    final keys = sums[k]!.keys;
    final top = keys.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Section2(icon: Icons.keyboard_rounded, title: 'Keyboard: how often each key was pressed', children: [
      Segmented(options: const ['Laptop keyboard', 'External keyboard'], selected: board, onChanged: (i) => setState(() => board = i)),
      const SizedBox(height: 14),
      board == 0 ? KeyMap(keys, full: false, pad: sums[ClickKind.touchpad]) : KeyMap(keys, full: true, pad: sums[ClickKind.mouse]),
      const SizedBox(height: 12),
      if (top.isEmpty)
        Text('No key counted $_whenText. Keys are counted one by one since version 0.4; older totals have no key names.', style: T.sub)
      else
        Text('Most used: ${top.take(8).map((e) => '${keyName(e.key)} ${grouped(e.value)}').join('  •  ')}', style: T.sub),
    ]);
  }

  Widget _buttons(Tally m, Tally p) {
    final loose = math.max(0, p.c[0] - p.c[6] - p.c[7]), looseR = math.max(0, p.c[1] - p.c[8] - p.c[9]);
    Widget part(IconData i, Color c, String title, List<(String, int)> l) => Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(i, c, title),
            const SizedBox(height: 12),
            NameBars([for (final e in l) (e.$1, e.$2.toDouble(), grouped(e.$2), c)], nameWidth: 150),
          ]),
        );
    final a = part(Icons.mouse_rounded, clickColor(ClickKind.mouse), 'Mouse buttons', [
      ('Left', m.c[0]),
      ('Right', m.c[1]),
      ('Middle (wheel press)', m.c[2]),
      ('4th (back)', m.c[3]),
      ('5th (forward)', m.c[5]),
      ('Wheel steps', m.c[4]),
    ]);
    final b = part(Icons.touch_app_rounded, clickColor(ClickKind.touchpad), 'Touchpad', [
      ('Left', loose),
      ('Right', looseR),
      if (p.c[6] + p.c[7] > 0) ...[('Left, pressed', p.c[6]), ('Left, tapped', p.c[7])],
      if (p.c[8] + p.c[9] > 0) ...[('Right, pressed', p.c[8]), ('Right, 2-finger tap', p.c[9])],
      ('Scroll steps', p.c[4]),
      ('Middle', p.c[2]),
    ]);
    return SideBySide([a, b]);
  }

  Widget _history(Map<String, int> perDay) {
    final l = perDay.keys.toList()..sort((a, b) => b.compareTo(a));
    Widget cell(String t, [TextStyle? st]) => Expanded(child: Text(t, textAlign: TextAlign.right, style: st ?? T.sub));
    return Section2(icon: Icons.history_rounded, title: 'Every day', children: [
      RangePicker(range, (i) => setState(() => range = i)),
      const SizedBox(height: 12),
      DayBars(values: fillDays(perDay, rangeDays[range]), color: AppColors.cyan, label: (v) => grouped(v.round()), onTap: _show),
      const SizedBox(height: 14),
      Row(children: [const SizedBox(width: 120, child: Text('Day', style: T.small)), for (final x in const ['Total', 'Laptop keys', 'External keys', 'Mouse', 'Touchpad']) cell(x, T.small)]),
      for (final d in l.take(rows))
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _show(DateTime.parse(d)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              SizedBox(width: 120, child: Text(dayName(DateTime.parse(d)), style: T.body)),
              cell(grouped(perDay[d]!), T.body.copyWith(fontWeight: FontWeight.w700)),
              for (final k in ClickKind.values)
                if (k != ClickKind.software) cell(grouped(s.sum(k, from: d, to: d).clicks)),
            ]),
          ),
        ),
      if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 60), child: Text('Show more (${l.length - rows} days)')),
      const Text('Tap a day to see its keys and buttons above.', style: T.small),
    ]);
  }

  Widget _devices() => Section2(icon: Icons.devices_rounded, title: 'Each device', children: [
        if (s.devices.isEmpty) const Text('No device counted yet.', style: T.sub),
        for (final d in s.devices)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              IconBadge(clickIcon(d.kind), clickColor(d.kind)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${d.kind.label} • ${d.model}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
                  Text('${grouped(d.total.clicks)} in all • ${grouped(d.today.clicks)} today', style: T.small),
                ]),
              ),
              if (d.kind != ClickKind.software)
                PopupMenuButton<ClickKind>(
                  tooltip: 'Wrong kind?',
                  icon: const Icon(Icons.swap_horiz_rounded),
                  onSelected: (k) {
                    ClickStats.setKind(d.id, k);
                    _again();
                  },
                  itemBuilder: (_) => [
                    for (final k in ClickKind.values)
                      if (k != ClickKind.software && k.isKeyboard == d.kind.isKeyboard) PopupMenuItem(value: k, child: Text('This is: ${k.label}')),
                  ],
                ),
            ]),
          ),
      ]);

  Widget _summary(Map<ClickKind, Tally> sums, List<double> hours, Map<String, int> perDay) {
    final all = sums.values.fold(0, (a, x) => a + x.clicks);
    if (all == 0) return const SizedBox();
    final k = sums.entries.reduce((a, b) => a.value.clicks >= b.value.clicks ? a : b);
    final keys = <int, int>{};
    for (final x in sums.values) {
      x.keys.forEach((a, b) => keys[a] = (keys[a] ?? 0) + b);
    }
    final top = keys.isEmpty ? null : keys.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final hi = hours.reduce(math.max);
    final h = hours.indexOf(hi);
    final erase = (keys[0x0E] ?? 0) + (keys[0xD3] ?? 0), typed = keys.values.fold(0, (a, b) => a + b);
    return SummaryCard(numbers: [
      ('Keys and clicks $_whenText', grouped(all)),
      ('Most used', k.key.label),
      if (top != null) ('Most pressed key', '${keyName(top.key)} (${grouped(top.value)})'),
      if (hi > 0) ('Busiest hour', '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}'),
      ('Average a day', grouped((perDay.values.fold(0, (a, b) => a + b) / math.max(1, perDay.length)).round())),
    ], lines: [
      if (typed > 200) '${(erase * 100 / typed).toStringAsFixed(1)}% of your keys were Backspace or Delete.',
    ]);
  }
}

/// One key: its place(s) in the count (a laptop's F keys have two: F1 and mute), and where it sits.
class _K {
  final int code, also;
  final double x, y, w, h;
  final IconData? icon;
  const _K(this.code, this.x, this.y, this.w, this.h, {this.also = -1, this.icon});
}

/// The keyboard with how often each key was pressed. One hue: the stronger, the more often.
/// Laptop = a common 15" laptop keyboard; external = a full-size keyboard.
class KeyMap extends StatelessWidget {
  final Map<int, int> keys;
  final bool full;
  final Tally? pad; // the touchpad below the laptop's keys, or the mouse next to the external keyboard
  const KeyMap(this.keys, {super.key, required this.full, this.pad});

  static List<_K> _row(double x, double y, double h, List<(int, double)> l) {
    final out = <_K>[];
    for (final (c, w) in l) {
      if (c != -1) out.add(_K(c, x, y, w, h));
      x += w;
    }
    return out;
  }

  static List<(int, double)> _same(List<int> l, [double w = 1]) => [for (final c in l) (c, w)];
  static const _digits = [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D];
  static const _q = [0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B];
  static const _a = [0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28];
  static const _z = [0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35];
  static const _f = [0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40, 0x41, 0x42, 0x43, 0x44, 0x57, 0x58];
  static const fnKey = 0x1FF; // the Fn key works inside the keyboard: Windows never hears of it

  static List<_K> _pad4(double x, double y, double w) => [
        ..._row(x, y, 1, _same(const [0x45, 0xB5, 0x37, 0x4A], w)),
        ..._row(x, y + 1, 1, _same(const [0x47, 0x48, 0x49], w)),
        ..._row(x, y + 2, 1, _same(const [0x4B, 0x4C, 0x4D], w)),
        ..._row(x, y + 3, 1, _same(const [0x4F, 0x50, 0x51], w)),
        _K(0x52, x, y + 4, 2 * w, 1),
        _K(0x53, x + 2 * w, y + 4, w, 1),
        _K(0x4E, x + 3 * w, y + 1, w, 2),
        _K(0x9C, x + 3 * w, y + 3, w, 2),
      ];

  static final List<_K> _laptop = () {
    const fw = 14.22 / 16, top = 0.72, nx = 14.36, nw = 0.82;
    const hot = [
      (0xA0, Icons.volume_off_rounded), (0xAE, Icons.volume_down_rounded), (0xB0, Icons.volume_up_rounded), (0xF3, Icons.mic_off_rounded), (0xE7, Icons.refresh_rounded), //
      (0x76, Icons.do_not_touch_rounded), (0xF2, Icons.airplanemode_active_rounded), (-1, Icons.settings_rounded), (-1, Icons.lock_rounded), (-1, Icons.monitor_rounded), //
      (0xF0, Icons.brightness_low_rounded), (0xF1, Icons.brightness_high_rounded),
    ];
    return [
      const _K(0x01, 0, 0, fw, top),
      for (var i = 0; i < 12; i++) _K(_f[i], fw * (i + 1), 0, fw, top, also: hot[i].$1, icon: hot[i].$2),
      ..._row(fw * 13, 0, top, _same(const [0xB7, 0xD2, 0xD3], fw)),
      const _K(0xA2, nx, 0, nw, top, icon: Icons.play_arrow_rounded),
      const _K(0xA4, nx + nw, 0, nw, top, icon: Icons.stop_rounded),
      const _K(0x90, nx + 2 * nw, 0, nw, top, icon: Icons.fast_rewind_rounded),
      const _K(0x99, nx + 3 * nw, 0, nw, top, icon: Icons.fast_forward_rounded),
      ..._row(0, top, 1, [(0x29, 0.86), ..._same(_digits), (0x0E, 1.36)]),
      ..._row(0, top + 1, 1, [(0x0F, 1.28), ..._same(_q), (0x2B, 0.94)]),
      ..._row(0, top + 2, 1, [(0x3A, 1.5), ..._same(_a), (0x1C, 1.72)]),
      ..._row(0, top + 3, 1, [(0x2A, 2.1), ..._same(_z), (0x36, 2.12)]),
      ..._row(0, top + 4, 1, const [(0x1D, 1.08), (fnKey, 1), (0xDB, 1), (0x38, 1), (0x39, 4.92), (0xB8, 1), (0x9D, 1.05), (0xCB, 1.05), (-1, 1.06), (0xCD, 1.06)]),
      const _K(0xC8, 12.1, top + 4, 1.06, 0.5),
      const _K(0xD0, 12.1, top + 4.5, 1.06, 0.5),
      ..._pad4(nx, top, nw),
    ];
  }();

  static final List<_K> _fullSize = () {
    const y = 1.25;
    return [
      const _K(0x01, 0, 0, 1, 1),
      for (var i = 0; i < 12; i++) _K(_f[i], 2 + i + (i ~/ 4) * 0.5, 0, 1, 1),
      ..._row(15.25, 0, 1, _same(const [0xB7, 0x46, 0x7F])),
      ..._row(0, y, 1, [(0x29, 1), ..._same(_digits), (0x0E, 2)]),
      ..._row(0, y + 1, 1, [(0x0F, 1.5), ..._same(_q), (0x2B, 1.5)]),
      ..._row(0, y + 2, 1, [(0x3A, 1.75), ..._same(_a), (0x1C, 2.25)]),
      ..._row(0, y + 3, 1, [(0x2A, 2.25), ..._same(_z), (0x36, 2.75)]),
      ..._row(0, y + 4, 1, const [(0x1D, 1.25), (0xDB, 1.25), (0x38, 1.25), (0x39, 6.25), (0xB8, 1.25), (0xDC, 1.25), (0xDD, 1.25), (0x9D, 1.25)]),
      ..._row(15.25, y, 1, _same(const [0xD2, 0xC7, 0xC9])),
      ..._row(15.25, y + 1, 1, _same(const [0xD3, 0xCF, 0xD1])),
      const _K(0xC8, 16.25, y + 3, 1, 1),
      ..._row(15.25, y + 4, 1, _same(const [0xCB, 0xD0, 0xCD])),
      ..._pad4(18.5, y, 1),
      // where most boards have media keys or a knob
      const _K(0xA0, 18.5, 0, 1, 1, icon: Icons.volume_off_rounded),
      const _K(0xAE, 19.5, 0, 1, 1, icon: Icons.volume_down_rounded),
      const _K(0xB0, 20.5, 0, 1, 1, icon: Icons.volume_up_rounded),
      const _K(0xA2, 21.5, 0, 1, 1, icon: Icons.play_arrow_rounded),
    ];
  }();

  static const _short = {
    0x0E: 'Backspace', 0x36: 'Shift', 0xB8: 'Alt', 0xDC: 'Win', 0x9D: 'Ctrl', 0xC8: '↑', 0xD0: '↓', 0xCB: '←', 0xCD: '→', 0xD2: 'Ins', 0xD3: 'Del', 0xC9: 'PgUp', 0xD1: 'PgDn', //
    0xB7: 'PrtSc', 0x46: 'Scr', 0x7F: 'Pause', 0x45: 'Num', 0xB5: '/', 0x37: '*', 0x4A: '-', 0x4E: '+', 0x9C: 'Enter', 0x53: '.', fnKey: 'Fn',
    0x52: '0', 0x4F: '1', 0x50: '2', 0x51: '3', 0x4B: '4', 0x4C: '5', 0x4D: '6', 0x47: '7', 0x48: '8', 0x49: '9',
  };

  static String _few(int n) => n < 10000 ? '$n' : (n < 1000000 ? '${(n / 1000).toStringAsFixed(n < 100000 ? 1 : 0)}k' : '${(n / 1000000).toStringAsFixed(1)}M');
  static Color _heat(double f) => Color.lerp(const Color(0xFF123056), const Color(0xFF2F7FDC), f)!;

  @override
  Widget build(BuildContext context) {
    final l = full ? _fullSize : _laptop;
    final wide = full ? 22.5 : 17.64, high = full ? 6.25 : 5.72;
    final shown = {for (final k in l) ...[k.code, k.also]};
    final rest = keys.entries.where((e) => e.value > 0 && !shown.contains(e.key)).toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = keys.values.fold(0, math.max);
    return LayoutBuilder(builder: (_, c) {
      final mouse = full && pad != null;
      final unit = math.min(c.maxWidth, full ? 1280.0 : 1000.0) / (wide + (mouse ? 4.2 : 0.8));
      Widget key(_K k) {
        final own = keys[k.code] ?? 0, two = k.also < 0 ? 0 : keys[k.also] ?? 0, n = own + two;
        final f = top == 0 ? 0.0 : math.sqrt(math.min(1.0, n / top));
        final name = _short[k.code] ?? keyName(k.code);
        final flat = k.h < 0.6;
        return Positioned(
          left: k.x * unit + 1.5,
          top: k.y * unit + 1.5,
          width: k.w * unit - 3,
          height: k.h * unit - 3,
          child: Tooltip(
            waitDuration: const Duration(milliseconds: 120),
            message: k.code == fnKey
                ? 'Fn works inside the keyboard, Windows cannot see it'
                : [
                    '${keyName(k.code)}: ${grouped(own)}',
                    if (k.also >= 0) '${keyName(k.also)}: ${grouped(two)}',
                  ].join('\n'),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(flat ? 5 : 7),
                color: n == 0 ? Colors.white.withValues(alpha: 0.06) : _heat(f),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Flex(direction: flat ? Axis.horizontal : Axis.vertical, mainAxisSize: MainAxisSize.min, children: [
                  if (k.icon != null)
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(k.icon, size: 13, color: n == 0 ? AppColors.sub : AppColors.text),
                      if (k.also >= 0 || _f.contains(k.code)) Text(' $name', style: TextStyle(fontSize: 9, height: 1.1, color: n == 0 ? AppColors.faint : AppColors.text)),
                    ])
                  else
                    Text(name, style: TextStyle(fontSize: 12, height: 1.1, fontWeight: FontWeight.w700, color: n == 0 ? AppColors.faint : AppColors.text)),
                  if (flat && n > 0) const SizedBox(width: 4),
                  if (n > 0) Text(_few(n), style: const TextStyle(fontSize: 11, height: 1.25, fontWeight: FontWeight.w600, color: AppColors.text, fontFeatures: [FontFeature.tabularFigures()])),
                ]),
              ),
            ),
          ),
        );
      }

      final board = SizedBox(width: wide * unit, height: high * unit, child: Stack(children: [for (final k in l) key(k)]));
      final shell = BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: 0.09), Colors.white.withValues(alpha: 0.04)]),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (full)
          Row(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
            Container(padding: EdgeInsets.all(unit * 0.3), decoration: shell, child: board),
            if (mouse) ...[SizedBox(width: unit * 0.6), _mouse(unit, pad!)],
          ])
        else
          Container(
            decoration: shell,
            padding: EdgeInsets.all(unit * 0.38),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              board,
              // the touchpad sits under the space bar, left of the middle, as on the real one
              if (pad != null) Padding(padding: EdgeInsets.only(left: unit * 3.7, top: unit * 0.35), child: _touchpad(unit, pad!)),
            ]),
          ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Special and other keys: ${rest.take(24).map((e) => '${keyName(e.key)} ${grouped(e.value)}').join('  •  ')}', style: T.sub),
        ],
        if (!full) ...[
          const SizedBox(height: 6),
          const Text('The top row counts both: the F key and the picture on it. Brightness and volume keys are counted since version 0.7.', style: T.small),
        ],
      ]);
    });
  }

  Widget _zone(String name, int n, double f, BorderRadius r, {String? more}) => Tooltip(
        message: '$name: ${grouped(n)}${more == null ? '' : '\n$more'}',
        waitDuration: const Duration(milliseconds: 120),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(borderRadius: r, color: n == 0 ? Colors.white.withValues(alpha: 0.05) : _heat(f), border: Border.all(color: Colors.white.withValues(alpha: 0.10))),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(name, style: T.small.copyWith(color: AppColors.text)),
                Text(_few(n), style: T.title),
              ]),
            ),
          ),
        ),
      );

  Widget _touchpad(double u, Tally t) {
    final int tap = t.c[7] + math.max<int>(0, t.c[0] - t.c[6] - t.c[7]), most = math.max(1, math.max(tap, math.max(t.c[6], t.c[1])));
    double f(num n) => math.sqrt(n / most);
    const r = Radius.circular(12);
    return SizedBox(
      width: u * 5.7,
      height: u * 3.7,
      child: Column(children: [
        Expanded(flex: 3, child: SizedBox(width: double.infinity, child: _zone('Taps', tap, f(tap), const BorderRadius.vertical(top: r), more: 'Two-finger taps (right click): ${grouped(t.c[9])}'))),
        Expanded(
          flex: 2,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _zone('Left press', t.c[6], f(t.c[6]), const BorderRadius.only(bottomLeft: r))),
            Expanded(child: _zone('Right', t.c[1], f(t.c[1]), const BorderRadius.only(bottomRight: r), more: 'Pressed ${grouped(t.c[8])}, two-finger tap ${grouped(t.c[9])}')),
          ]),
        ),
      ]),
    );
  }

  Widget _mouse(double u, Tally t) {
    final most = math.max(1, math.max(t.c[0], t.c[1]));
    double f(int n) => math.sqrt(math.min(1.0, n / most));
    const r = Radius.circular(40), s = Radius.circular(6);
    return SizedBox(
      width: u * 2.9,
      height: u * 4.8,
      child: Column(children: [
        Expanded(
          flex: 5,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 5, child: _zone('Left', t.c[0], f(t.c[0]), const BorderRadius.only(topLeft: r))),
            Expanded(flex: 4, child: _zone('Wheel', t.c[2], f(t.c[2]), const BorderRadius.all(s), more: 'Wheel steps: ${grouped(t.c[4])}')),
            Expanded(flex: 5, child: _zone('Right', t.c[1], f(t.c[1]), const BorderRadius.only(topRight: r))),
          ]),
        ),
        Expanded(flex: 5, child: SizedBox(width: double.infinity, child: _zone('Side buttons', t.c[3] + t.c[5], f(t.c[3] + t.c[5]), const BorderRadius.vertical(bottom: r)))),
      ]),
    );
  }
}

class Section2 extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<Widget> children;
  const Section2({super.key, required this.icon, required this.title, required this.children});
  @override
  Widget build(BuildContext context) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [CardHeader(icon, AppColors.cyan, title), const SizedBox(height: 14), ...children]),
      );
}
