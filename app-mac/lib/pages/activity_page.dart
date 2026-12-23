import 'package:flutter/material.dart';

import '../core/format.dart';

import 'dart:io';

import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/time_chart.dart';
import '../core/paths.dart' show home;
import '../win/pc_events.dart';
import '../win/ps.dart' show openThing;
import '../win/tracker.dart';
import '../win/windows.dart' show Windows;

/// Screen time: per app, per hour, per day, sessions, plus Mac on / sleep history from Windows' event log.
class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});
  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> with PartsAware {
  int range = 0; // today, yesterday, then RangePicker's
  int eventDays = 7;
  List<Map<String, dynamic>>? events = PcEvents.all().isEmpty ? null : PcEvents.all();
  bool evBusy = true;
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    _events();
  }

  Future<void> _events() async {
    try {
      final l = await PcEvents.sync();
      if (mounted) setState(() { events = l; evBusy = false; });
    } catch (_) {
      if (mounted) setState(() { events ??= []; evBusy = false; });
    }
  }

  static String dur(int s) => s < 60 ? '${s}s' : (s < 3600 ? '${s ~/ 60} m' : '${s ~/ 3600} h ${(s % 3600) ~/ 60} m');

  List<UsageDay> _days() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (range) {
      0 => [UsageDay.read(today)],
      1 => [UsageDay.read(today.subtract(const Duration(days: 1)))],
      6 => [for (var i = _firstDay(today); i >= 0; i--) _past(DateTime(now.year, now.month, now.day - i), i)],
      _ => [for (var i = rangeDays[range - 2] - 1; i >= 0; i--) _past(DateTime(now.year, now.month, now.day - i), i)],
    };
  }

  static final _read = <DateTime, UsageDay>{};

  /// Finished days do not change any more, so each is read once.
  static UsageDay _past(DateTime d, int ago) => ago < 2 ? UsageDay.read(d) : (_read[d] ??= UsageDay.read(d));

  /// Days since the oldest saved day (all time).
  static int _firstDay(DateTime today) {
    DateTime? first;
    try {
      for (final f in usageDir.listSync().whereType<File>()) {
        final d = DateTime.tryParse(f.uri.pathSegments.last.replaceAll('.json', ''));
        if (d != null && (first == null || d.isBefore(first))) first = d;
      }
    } catch (_) {}
    return first == null ? 0 : DateTime.utc(today.year, today.month, today.day).difference(DateTime.utc(first.year, first.month, first.day)).inDays.clamp(0, 36500);
  }

  @override
  Widget build(BuildContext context) {
    final days = _days();
    final apps = <String, int>{};
    final hours = List<num>.filled(24, 0);
    var switches = 0;
    final sessions = <List<int>>[];
    for (final d in days) {
      d.apps.forEach((k, v) => apps[k] = (apps[k] ?? 0) + v);
      for (var h = 0; h < 24; h++) {
        hours[h] += d.hours[h] / 60;
      }
      switches += d.switches;
      sessions.addAll(d.sessions);
    }
    final total = apps.values.fold(0, (a, b) => a + b);
    final used = days.where((d) => d.total > 0).length;
    final sorted = apps.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final longest = sessions.fold<int>(0, (a, s) => (s[1] - s[0]) > a ? s[1] - s[0] : a);
    final first = sessions.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch((sessions.first[0] + 59) * 1000); // a sitting through midnight starts at 0:00, not at 23:59
    return GlassPage(
      loading: evBusy && events != null,
      title: 'Activity',
      subtitle: 'Screen time, apps, hours and Mac on / sleep history',
      parts: 'Activity',
      actions: [IconButton(onPressed: () => setState(() {}), icon: const Icon(Icons.refresh_rounded))],
      children: [
        Segmented(options: const ['Today', 'Yesterday', ...rangeNames], selected: range, onChanged: (i) => setState(() => range = i)),
        if (!Tracker.on)
          Glass(
            child: Row(children: [
              const Expanded(child: CardHeader(Icons.visibility_off_rounded, AppColors.amber, 'Screen time is off', subtitle: 'Turn it on to see which apps you use and when.')),
              GlassButton('Turn on', onPressed: () async {
                await Tracker.set(true);
                setState(() {});
              }),
            ]),
          ),
        if (Tracker.on && !Windows.canSeeFront) Glass(tint: AppColors.amber, child: CardHeader(Icons.info_outline_rounded, AppColors.amber, 'Only the total is counted here', subtitle: Windows.whyNot)),
        Part('Numbers at the top', BigStats([
          (range > 1 ? 'Daily average' : 'Screen time', dur(used == 0 ? 0 : total ~/ (range > 1 ? used : 1)), AppColors.cyan),
          ('Total', dur(total), AppColors.green),
          ('Sessions', '${sessions.length}', AppColors.violet),
          ('Longest sitting', dur(longest), AppColors.amber),
          ('App switches', '$switches', AppColors.pink),
          if (range < 2) ('First use', first == null ? '—' : fmtTime(first), AppColors.cyan),
        ])),
        if (range > 1)
          Part('Every day', Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.calendar_view_week_rounded, AppColors.cyan, 'Every day'),
              const SizedBox(height: 12),
              DayBars(values: [for (final d in days) (d.day, d.total / 3600)], color: AppColors.cyan, label: (v) => '${v.toStringAsFixed(1)} h'),
            ]),
          )),
        Part('By hour', Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.schedule_rounded, AppColors.violet, 'By hour', subtitle: range > 1 ? 'Minutes in each hour, all days added' : 'Minutes in each hour'),
            const SizedBox(height: 12),
            HourBars(hours, color: AppColors.violet, height: 120),
          ]),
        )),
        Part('Apps', Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.apps_rounded, AppColors.green, 'Apps', subtitle: sorted.isEmpty ? 'Nothing recorded yet' : '${sorted.length} apps'),
            const SizedBox(height: 8),
            for (final e in (showAll ? sorted : sorted.take(15)))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox(width: 190, child: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                  Expanded(child: GlassBar(sorted.first.value == 0 ? 0 : e.value / sorted.first.value, colors: [AppColors.green, AppColors.cyan], height: 8)),
                  SizedBox(width: 110, child: Text('${dur(e.value)}  ${total == 0 ? 0 : (e.value * 100 / total).round()}%', textAlign: TextAlign.right, style: T.sub)),
                ]),
              ),
            if (sorted.length > 15 && !showAll) GlassButton('Show all', primary: false, onPressed: () => setState(() => showAll = true)),
          ]),
        )),
        if (range < 2 && sessions.isNotEmpty)
          Part('Sessions', Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const CardHeader(Icons.timeline_rounded, AppColors.amber, 'Sessions', subtitle: 'A break of 2+ minutes starts a new one'),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in sessions.where((s) => s[1] - s[0] >= 60))
                  Pill(
                      '${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(s[0] * 1000)).format(context)} – ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(s[1] * 1000)).format(context)} • ${dur(s[1] - s[0])}',
                      AppColors.amber),
              ]),
            ]),
          )),
        Part('Mac on, sleep and wake', Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.power_settings_new_rounded, AppColors.cyan, 'Mac on, sleep and wake', subtitle: 'From macOS\' own log, so it covers days before Satas too. Kept for ever'),
            const SizedBox(height: 10),
            if (events == null) const Loader(busy: true),
            if (events != null && events!.isEmpty) Text('Nothing found.', style: T.sub),
            if (events != null)
              for (final g in _byDay(events!).entries.toList().reversed.take(eventDays))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(g.key, style: T.title),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final e in g.value)
                        Pill('${TimeOfDay.fromDateTime(DateTime.parse('${e['t']}').toLocal()).format(context)} ${e['what']}', _color('${e['what']}')),
                    ]),
                  ]),
                ),
            if (events != null && _byDay(events!).length > eventDays) TextButton(onPressed: () => setState(() => eventDays += 30), child: const Text('Show more days')),
          ]),
        )),
        Glass(
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: Tracker.on,
            onChanged: (v) async {
              await Tracker.set(v);
              setState(() {});
            },
            title: const Text('Record screen time'),
            subtitle: Text('Saves only app names and minutes, in ${usageDir.path.replaceFirst(home, '~')} on this Mac. Runs quietly from sign-in. Off = stops and removes the startup entry.', style: T.sub),
          ),
        ),
        Part('Screen time files', Glass(
          child: Row(children: [
            Expanded(child: Text('Your screen time files', style: T.sub)),
            GlassButton('Open folder', icon: Icons.folder_open_rounded, primary: false, onPressed: () => openThing(usageDir.path)),
          ]),
        )),
        if (total > 0)
          Part('Summary', SummaryCard(numbers: [
            ('Screen time', dur(total)),
            if (used > 1) ('Average a day', dur(total ~/ used)),
            ('Most used app', '${sorted.first.key} (${(sorted.first.value * 100 / total).round()}%)'),
            ('Busiest hour', TimeOfDay(hour: hours.indexOf(hours.reduce((a, b) => a > b ? a : b)), minute: 0).format(context)),
          ], lines: [
            if (longest > 2 * 3600) 'Your longest sitting was ${dur(longest)} without a break. Look away from the screen every 20 minutes.',
          ])),
      ],
    );
  }

  Map<String, List<Map<String, dynamic>>> _byDay(List<Map<String, dynamic>> ev) {
    final m = <String, List<Map<String, dynamic>>>{};
    for (final e in ev) {
      final t = DateTime.tryParse('${e['t']}')?.toLocal();
      if (t == null) continue;
      final k = dayName(t);
      (m[k] ??= []).add(e);
    }
    return m;
  }

  Color _color(String w) => switch (w) {
        'Started' || 'Woke up' || 'Signed in' => AppColors.green,
        'Sleep' => AppColors.violet,
        'Crashed / power cut' => AppColors.red,
        _ => AppColors.amber,
      };
}
