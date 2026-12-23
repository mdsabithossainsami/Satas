import 'package:flutter/material.dart';

import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import 'system_widgets.dart' show fmtRate;
import '../ui/time_chart.dart';
import '../win/clicks.dart' show dayOf;
import '../win/transfers.dart';
import 'disk_parts.dart' show kindColor, kindIcon;

IconData howIcon(String how) => switch (how) { 'USB' => Icons.usb_rounded, 'Wormhole' => Icons.cyclone_rounded, _ => Icons.wifi_tethering_rounded };

/// Everything in one line: how much, how fast, with how many devices.
class ShareSummary extends StatelessWidget {
  final List<Shared> l;
  final String title;
  const ShareSummary(this.l, {super.key, this.title = 'Shared in all'});

  @override
  Widget build(BuildContext context) {
    final sent = l.where((s) => s.sent).fold<int>(0, (a, s) => a + s.bytes), got = l.where((s) => !s.sent).fold<int>(0, (a, s) => a + s.bytes);
    final fast = l.fold<double>(0, (a, s) => a > s.speed ? a : s.speed);
    final secs = l.fold<double>(0, (a, s) => a + s.secs);
    return SummaryCard(numbers: [
      (title, fmtBytes(sent + got)),
      ('Sent', fmtBytes(sent)),
      ('Received', fmtBytes(got)),
      ('Files', '${l.fold<int>(0, (a, s) => a + s.files)}'),
      ('Average speed', secs == 0 ? '—' : fmtRate((sent + got) / secs)),
      ('Fastest', fast == 0 ? '—' : fmtRate(fast)),
      ('Devices', '${l.map((s) => s.device).toSet().length}'),
    ]);
  }
}

/// One transfer.
class SharedRow extends StatelessWidget {
  final Shared s;
  const SharedRow(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    final kinds = s.kinds.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final what = s.name.isNotEmpty ? s.name : (s.files > 0 ? '${s.files} files' : (s.sent ? 'Copied to the drive' : 'Read from the drive'));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        IconBadge(howIcon(s.how), s.sent ? AppColors.cyan : AppColors.green),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(what, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('${s.sent ? 'To' : 'From'} ${s.device} • ${s.how} • ${dayName(s.at)}, ${fmtTime(s.at)}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        Expanded(
          flex: 3,
          child: Wrap(spacing: 10, runSpacing: 2, children: [
            for (final k in kinds.take(3))
              Row(mainAxisSize: MainAxisSize.min, children: [Icon(kindIcon(k.key), size: 15, color: kindColor(k.key)), const SizedBox(width: 4), Text('${k.key} ${fmtBytes(k.value)}', style: T.small)]),
          ]),
        ),
        SizedBox(width: 90, child: Text(fmtBytes(s.bytes), textAlign: TextAlign.right, style: T.title)),
        SizedBox(width: 100, child: Text(s.speed == 0 ? '—' : fmtRate(s.speed), textAlign: TextAlign.right, style: T.sub)),
      ]),
    );
  }
}

/// Every transfer over USB, LocalSend and Wormhole.
class TransfersPage extends StatefulWidget {
  const TransfersPage({super.key});
  @override
  State<TransfersPage> createState() => _TransfersPageState();
}

class _TransfersPageState extends State<TransfersPage> {
  int range = 3, how = 0, rows = 30;
  static const hows = ['All', 'USB', 'LocalSend', 'Wormhole'];

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now(), days = rangeDays[range];
    final from = days == 0 ? DateTime(0) : DateTime(n.year, n.month, n.day - days + 1);
    final l = Transfers.all().where((s) => !s.at.isBefore(from) && (how == 0 || s.how == hows[how])).toList();
    final per = <String, double>{}, dev = <String, double>{}, kinds = <String, double>{};
    for (final s in l) {
      per[dayOf(s.at)] = (per[dayOf(s.at)] ?? 0) + s.bytes;
      dev[s.device] = (dev[s.device] ?? 0) + s.bytes;
      s.kinds.forEach((k, v) => kinds[k] = (kinds[k] ?? 0) + v);
    }
    List<(String, double, String, Color)> bars(Map<String, double> m, Color Function(String) c) => [for (final e in (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(8)) (e.key, e.value, fmtBytes(e.value.round()), c(e.key))];
    Widget card(IconData i, Color c, String t, String? sub, Widget w) => Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [CardHeader(i, c, t, subtitle: sub), const SizedBox(height: 12), w]));
    return GlassPage(title: 'Transfer history', subtitle: 'What went over USB, Wi-Fi and Wormhole, kept on this Mac', back: true, onRefresh: () async => setState(() {}), children: [
      Segmented(options: hows, selected: how, onChanged: (i) => setState(() => how = i)),
      RangePicker(range, (i) => setState(() => range = i)),
      if (l.isEmpty)
        const EmptyHint(Icons.swap_vert_rounded, 'Nothing here yet', 'Copy files to a USB drive, or send some with LocalSend or Wormhole. Satas writes down how much, how fast and to which device.')
      else ...[
        card(Icons.bar_chart_rounded, AppColors.cyan, 'Every day', null, DayBars(values: fillDays(per, days), color: AppColors.cyan, label: (v) => fmtBytes(v.round()))),
        SideBySide([
          card(Icons.devices_rounded, AppColors.violet, 'Devices', null, NameBars(bars(dev, (_) => AppColors.violet), nameWidth: 170)),
          card(Icons.category_rounded, AppColors.amber, 'Kinds of files', null, kinds.isEmpty ? const Text('Not known', style: T.sub) : NameBars(bars(kinds, kindColor), nameWidth: 130)),
        ]),
        card(Icons.list_rounded, AppColors.green, 'Each transfer', 'USB copies are counted while the Satas recorder runs', Column(children: [
          for (final s in l.take(rows)) SharedRow(s),
          if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 60), child: Text('Show more (${l.length - rows})')),
        ])),
      ],
      ShareSummary(l),
    ]);
  }
}
