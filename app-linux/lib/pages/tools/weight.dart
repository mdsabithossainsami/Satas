import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/profile.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'bmi.dart' show bmiCategory;
import 'common.dart';

/// Ideal weight (Devine formula) in kg, needs height and sex.
double? idealWeight(Profile p) {
  final h = p.heightCm;
  if (h == null || h < 120) return null;
  final inchesOver5ft = math.max(0.0, h / 2.54 - 60);
  return (p.sex == 'f' ? 45.5 : 50.0) + 2.3 * inchesOver5ft;
}

/// Weight log with a chart, goal and ideal weight.
class WeightPage extends StatefulWidget {
  const WeightPage({super.key});
  @override
  State<WeightPage> createState() => _WeightPageState();
}

class _WeightPageState extends State<WeightPage> {
  final store = JsonList('weights');
  double? goal;
  int range = 1; // 0: 30 days, 1: 90 days, 2: all
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await store.load();
    final g = await Store.json('weight_goal');
    if (!mounted) return;
    setState(() {
      store.items.sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));
      goal = (g is num) ? g.toDouble() : null;
      loaded = true;
    });
  }

  Future<void> _add([Json? entry]) async {
    final ctl = TextEditingController(text: entry == null ? '${store.items.isEmpty ? '' : store.items.last['kg']}' : '${entry['kg']}');
    var date = DateTime.tryParse('${entry?['date'] ?? ''}') ?? DateTime.now();
    final res = await glassSheet<String>(context, (ctx) => StatefulBuilder(
          builder: (ctx, setS) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(entry == null ? 'Log weight' : 'Edit entry', style: T.big.copyWith(fontSize: 22)),
            const SizedBox(height: 14),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: ctl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: T.num,
              decoration: glassInput('Weight', suffix: 'kg', icon: Icons.monitor_weight_rounded),
            ),
            const SizedBox(height: 10),
            GlassButton(niceDate(date, year: true), icon: Icons.event_rounded, primary: false, onPressed: () async {
              final d = await pickDate(ctx, date, last: DateTime.now());
              if (d != null) setS(() => date = d);
            }),
            const SizedBox(height: 16),
            Row(children: [
              if (entry != null) ...[
                Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                const SizedBox(width: 10),
              ],
              Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
            ]),
          ]),
        ));
    if (res == null) return;
    setState(() {
      if (entry != null) store.items.remove(entry);
      final v = parseNum(ctl.text);
      if (res == 'save' && v != null && v > 0) {
        store.items.removeWhere((e) => e['date'] == dKey(date)); // one entry per day
        store.items.add({'date': dKey(date), 'kg': v});
      }
      store.items.sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));
    });
    store.save();
  }

  Future<void> _setGoal() async {
    final ctl = TextEditingController(text: goal?.toStringAsFixed(1) ?? '');
    final res = await glassSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Goal weight', style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 14),
          TextField(enableIMEPersonalizedLearning: false, controller: ctl, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: T.num, decoration: glassInput('Goal', suffix: 'kg')),
          const SizedBox(height: 16),
          Row(children: [
            if (goal != null) ...[
              Expanded(child: GlassButton('Remove', primary: false, onPressed: () => Navigator.pop(ctx, 'remove'))),
              const SizedBox(width: 10),
            ],
            Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
          ]),
        ]));
    if (res == 'remove') {
      setState(() => goal = null);
      Store.setJson('weight_goal', null);
    } else if (res == 'save') {
      final v = parseNum(ctl.text);
      if (v == null) return;
      setState(() => goal = v);
      Store.setJson('weight_goal', v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Profile.current.value;
    final all = store.items;
    final cutoff = DateTime.now().subtract(Duration(days: range == 0 ? 30 : 90));
    final shown = range == 2 ? all : all.where((e) => DateTime.parse('${e['date']}').isAfter(cutoff)).toList();
    final last = all.isEmpty ? null : (all.last['kg'] as num).toDouble();
    final first = shown.isEmpty ? null : (shown.first['kg'] as num).toDouble();
    final change = (last != null && first != null) ? last - first : null;
    final ideal = idealWeight(p);
    final h = p.heightCm;
    final bmi = (last != null && h != null) ? last / ((h / 100) * (h / 100)) : null;
    return GlassPage(
      title: 'Weight',
      subtitle: 'Track your weight over time',
      back: true,
      actions: [IconButton(tooltip: 'Log weight', onPressed: _add, icon: Icon(Icons.add_rounded, color: AppColors.text))],
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Stat('Now', last == null ? '–' : last.toStringAsFixed(1), unit: 'kg', color: AppColors.cyan)),
              Expanded(
                child: Stat('Change', change == null ? '–' : '${change > 0 ? '+' : ''}${change.toStringAsFixed(1)}',
                    unit: 'kg', color: change == null || change == 0 ? null : (change < 0 ? AppColors.green : AppColors.amber)),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: _setGoal,
                  child: Stat('Goal ✎', goal == null ? 'Set' : goal!.toStringAsFixed(1), unit: goal == null ? null : 'kg', color: AppColors.violet),
                ),
              ),
            ]),
            if (goal != null && last != null) ...[
              const SizedBox(height: 10),
              Text((last - goal!).abs() < 0.2 ? 'You reached your goal!' : '${(last - goal!).abs().toStringAsFixed(1)} kg to ${last > goal! ? 'lose' : 'gain'}',
                  style: T.small.copyWith(color: AppColors.text)),
            ],
            const SizedBox(height: 16),
            Segmented(options: const ['30 days', '90 days', 'All'], selected: range, onChanged: (i) => setState(() => range = i)),
            const SizedBox(height: 14),
            if (shown.length < 2)
              const Padding(padding: EdgeInsets.symmetric(vertical: 30), child: Center(child: Text('Log at least two days to see the chart', style: T.small)))
            else
              MiniLine([for (final e in shown) (e['kg'] as num).toDouble()], color: AppColors.cyan, height: 140, target: goal),
          ]),
        ),
        GlassButton('Log today\'s weight', icon: Icons.monitor_weight_rounded, expand: true, onPressed: _add),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.favorite_rounded, AppColors.green, 'Ideal weight',
                subtitle: h == null ? 'Add your height and sex in your profile (Settings) to see this' : 'For ${h.toStringAsFixed(0)} cm${p.sex == null ? '' : p.sex == 'f' ? ', female' : ', male'}'),
            if (h != null) ...[
              const SizedBox(height: 10),
              if (ideal != null) KV('Ideal (Devine formula)', '${ideal.toStringAsFixed(1)} kg'),
              KV('Healthy range (BMI 18.5–24.9)', '${(18.5 * h * h / 10000).toStringAsFixed(1)} – ${(24.9 * h * h / 10000).toStringAsFixed(1)} kg'),
              if (bmi != null) KV('Your BMI now', '${bmi.toStringAsFixed(1)} • ${bmiCategory(bmi).$1}', color: bmiCategory(bmi).$2),
            ],
          ]),
        ),
        if (all.isNotEmpty) ...[
          SectionLabel('Log (${all.length})'),
          Glass(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Column(children: [
              for (var i = all.length - 1; i >= math.max(0, all.length - 60); i--)
                InkWell(
                  onTap: () => _add(all[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(children: [
                      Expanded(child: Text(niceDate(DateTime.parse('${all[i]['date']}'), year: true), style: T.body)),
                      if (i > 0) _delta((all[i]['kg'] as num).toDouble() - (all[i - 1]['kg'] as num).toDouble()),
                      const SizedBox(width: 12),
                      Text('${(all[i]['kg'] as num).toStringAsFixed(1)} kg', style: T.num.copyWith(fontSize: 16)),
                    ]),
                  ),
                ),
            ]),
          ),
        ] else if (loaded)
          const EmptyHint(Icons.monitor_weight_rounded, 'No entries yet', 'Weigh yourself at the same time each day (morning is best) and log it here.'),
      ],
    );
  }

  Widget _delta(double d) => d.abs() < 0.05
      ? const Text('=', style: T.small)
      : Text('${d > 0 ? '▲' : '▼'} ${d.abs().toStringAsFixed(1)}', style: T.small.copyWith(color: d > 0 ? AppColors.amber : AppColors.green));
}
