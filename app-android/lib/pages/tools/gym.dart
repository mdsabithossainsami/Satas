import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

/// Gym attendance: which days you went, skipped or rested, with a weekly goal.
class GymPage extends StatefulWidget {
  const GymPage({super.key});
  @override
  State<GymPage> createState() => _GymPageState();
}

class _GymPageState extends State<GymPage> {
  Map<String, dynamic> days = {}; // date -> {s: went|skip|rest, note}
  int goal = 4;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    Store.json('gym').then((g) {
      if (!mounted || g is! Map) return;
      setState(() {
        days = Map<String, dynamic>.from(asJson(g['days']));
        goal = (g['goal'] as num?)?.toInt() ?? 4;
      });
    });
  }

  void _save() => Store.setJson('gym', {'days': days, 'goal': goal});

  String? _state(DateTime d) => (days[dKey(d)] as Map?)?['s'] as String?;

  Color _color(String? s) => switch (s) {
        'went' => AppColors.green,
        'skip' => AppColors.red,
        'rest' => AppColors.blue,
        _ => Colors.transparent,
      };

  Future<void> _day(DateTime d) async {
    final cur = asJson(days[dKey(d)]);
    final note = TextEditingController(text: '${cur['note'] ?? ''}');
    final res = await glassSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(niceDate(d, year: true), style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _choice(ctx, 'went', Icons.fitness_center_rounded, 'Went', cur['s'] == 'went')),
            const SizedBox(width: 8),
            Expanded(child: _choice(ctx, 'skip', Icons.close_rounded, 'Skipped', cur['s'] == 'skip')),
            const SizedBox(width: 8),
            Expanded(child: _choice(ctx, 'rest', Icons.bedtime_rounded, 'Rest day', cur['s'] == 'rest')),
          ]),
          const SizedBox(height: 12),
          TextField(enableIMEPersonalizedLearning: false, controller: note, style: T.body, textCapitalization: TextCapitalization.sentences, decoration: glassInput('What did you train? (optional)', icon: Icons.edit_note_rounded)),
          const SizedBox(height: 14),
          Row(children: [
            if (cur.isNotEmpty) ...[
              Expanded(child: GlassButton('Clear', primary: false, onPressed: () => Navigator.pop(ctx, 'clear'))),
              const SizedBox(width: 10),
            ],
            Expanded(child: GlassButton('Save note', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, cur['s'] ?? 'went'))),
          ]),
        ]));
    if (res == null) return;
    setState(() {
      if (res == 'clear') {
        days.remove(dKey(d));
      } else {
        days[dKey(d)] = {'s': res, if (note.text.trim().isNotEmpty) 'note': note.text.trim()};
      }
    });
    _save();
  }

  Widget _choice(BuildContext ctx, String id, IconData i, String label, bool on) => Glass(
        radius: 16,
        tint: on ? _color(id) : null,
        padding: const EdgeInsets.symmetric(vertical: 14),
        onTap: () => Navigator.pop(ctx, id),
        child: Column(children: [Icon(i, color: _color(id)), const SizedBox(height: 4), Text(label, style: T.small.copyWith(color: AppColors.text))]),
      );

  /// Days in a row you went (rest days don't break it, today not done yet doesn't either).
  int get streak {
    var n = 0;
    var d = dayOnly(DateTime.now());
    if (_state(d) == null) d = d.subtract(const Duration(days: 1));
    for (var i = 0; i < 3650; i++) {
      final s = _state(d);
      if (s == 'went') {
        n++;
      } else if (s != 'rest') {
        break;
      }
      d = d.subtract(const Duration(days: 1));
    }
    return n;
  }

  int _wentBetween(DateTime a, DateTime b) =>
      days.entries.where((e) => (e.value as Map)['s'] == 'went' && e.key.compareTo(dKey(a)) >= 0 && e.key.compareTo(dKey(b)) <= 0).length;

  @override
  Widget build(BuildContext context) {
    final now = dayOnly(DateTime.now());
    final weekStart = now.subtract(Duration(days: now.weekday - 1));
    final thisWeek = _wentBetween(weekStart, now);
    final monthEnd = DateTime(month.year, month.month + 1, 0);
    final inMonth = _wentBetween(month, monthEnd);
    final skipped = days.entries.where((e) => (e.value as Map)['s'] == 'skip' && e.key.startsWith(dKey(month).substring(0, 7))).length;
    final total = days.values.where((v) => (v as Map)['s'] == 'went').length;
    final today = _state(now);
    final notes = days.entries.where((e) => (e.value as Map)['note'] != null).toList()..sort((a, b) => b.key.compareTo(a.key));
    return GlassPage(
      title: 'Gym',
      subtitle: 'Days you went and days you missed',
      back: true,
      children: [
        Glass(
          child: Column(children: [
            Row(children: [
              Expanded(child: Stat('This week', '$thisWeek/$goal', color: thisWeek >= goal ? AppColors.green : AppColors.cyan)),
              Expanded(child: Stat('Streak', '$streak', unit: 'days', color: AppColors.amber)),
              Expanded(child: Stat('All time', '$total', unit: 'days')),
            ]),
            const SizedBox(height: 12),
            GlassBar((thisWeek / goal).clamp(0, 1), colors: [AppColors.green, AppColors.cyan]),
            const SizedBox(height: 8),
            Row(children: [
              Text('Weekly goal: $goal days', style: T.small),
              const Spacer(),
              IconButton(visualDensity: VisualDensity.compact, onPressed: goal > 1 ? () => setState(() { goal--; _save(); }) : null, icon: Icon(Icons.remove_circle_outline_rounded, color: AppColors.sub, size: 20)),
              IconButton(visualDensity: VisualDensity.compact, onPressed: goal < 7 ? () => setState(() { goal++; _save(); }) : null, icon: Icon(Icons.add_circle_outline_rounded, color: AppColors.sub, size: 20)),
            ]),
          ]),
        ),
        if (today != 'went')
          GlassButton('I went to the gym today', icon: Icons.fitness_center_rounded, expand: true, onPressed: () {
            HapticFeedback.mediumImpact();
            setState(() => days[dKey(now)] = {...asJson(days[dKey(now)]), 's': 'went'});
            _save();
          })
        else
          Glass(
            tint: AppColors.green,
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: AppColors.green),
              const SizedBox(width: 10),
              const Expanded(child: Text('Done for today. Nice work!', style: T.title)),
              TextButton(onPressed: () => _day(now), child: Text('Add note', style: T.small.copyWith(color: AppColors.cyan))),
            ]),
          ),
        Glass(
          child: Column(children: [
            MonthGrid(
              month: month,
              last: now,
              onMonth: (m) => setState(() => month = m),
              day: (d) => DayCell(
                d,
                fill: _state(d) == null ? null : _color(_state(d)).withValues(alpha: 0.35),
                dots: [if ((days[dKey(d)] as Map?)?['note'] != null) AppColors.text],
                onTap: d.isAfter(now) ? null : () => _day(d),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 14, runSpacing: 6, children: [
              _legend(AppColors.green, 'Went $inMonth'),
              _legend(AppColors.red, 'Skipped $skipped'),
              _legend(AppColors.blue, 'Rest'),
            ]),
            const SizedBox(height: 6),
            const Text('Tap a day to mark it. Swipe the calendar to change month.', style: T.small),
          ]),
        ),
        if (notes.isNotEmpty) ...[
          const SectionLabel('Workout notes'),
          Glass(
            child: Column(children: [
              for (final e in notes.take(30))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(width: 8, height: 8, margin: const EdgeInsets.only(top: 5, right: 10), decoration: BoxDecoration(shape: BoxShape.circle, color: _color((e.value as Map)['s'] as String?))),
                    SizedBox(width: 96, child: Text(niceDate(DateTime.parse(e.key)), style: T.small)),
                    Expanded(child: Text('${(e.value as Map)['note']}', style: T.body)),
                  ]),
                ),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _legend(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(t, style: T.small.copyWith(color: AppColors.text)),
      ]);
}
