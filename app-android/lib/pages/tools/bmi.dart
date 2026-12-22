import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/profile.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

(String, Color) bmiCategory(double b) => b < 18.5
    ? ('Underweight', AppColors.blue)
    : b < 25
        ? ('Healthy', AppColors.green)
        : b < 30
            ? ('Overweight', AppColors.amber)
            : ('Obese', AppColors.red);

/// Latest weight (kg) from the weight log, if any.
Future<double?> latestWeight() async {
  final raw = await Store.json('weights');
  if (raw is! List || raw.isEmpty) return null;
  final l = raw.map(asJson).toList()..sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));
  return (l.last['kg'] as num?)?.toDouble();
}

class BmiPage extends StatefulWidget {
  const BmiPage({super.key});
  @override
  State<BmiPage> createState() => _BmiPageState();
}

class _BmiPageState extends State<BmiPage> {
  final cm = TextEditingController();
  final ft = TextEditingController();
  final inch = TextEditingController();
  final kg = TextEditingController();
  bool feet = false, pounds = false;

  @override
  void initState() {
    super.initState();
    final p = Profile.current.value;
    if (p.heightCm != null) _setHeight(p.heightCm!);
    latestWeight().then((w) {
      if (w != null && mounted && kg.text.isEmpty) setState(() => kg.text = w.toStringAsFixed(1));
    });
  }

  void _setHeight(double c) {
    cm.text = c.toStringAsFixed(0);
    // round to whole inches first, so 181.9 cm shows 6 ft 0 in, never 5 ft 12 in
    final totalIn = (c / 2.54).round();
    ft.text = '${totalIn ~/ 12}';
    inch.text = '${totalIn % 12}';
  }

  double? get heightCm {
    if (!feet) return parseNum(cm.text);
    final f = parseNum(ft.text) ?? 0, i = parseNum(inch.text) ?? 0;
    final c = (f * 12 + i) * 2.54;
    return c > 0 ? c : null;
  }

  double? get weightKg {
    final v = parseNum(kg.text);
    if (v == null) return null;
    return pounds ? v * 0.453592 : v;
  }

  @override
  Widget build(BuildContext context) {
    final h = heightCm, w = weightKg;
    final bmi = (h != null && w != null && h > 50) ? w / ((h / 100) * (h / 100)) : null;
    final cat = bmi == null ? null : bmiCategory(bmi);
    final lo = h == null ? null : 18.5 * (h / 100) * (h / 100);
    final hi = h == null ? null : 24.9 * (h / 100) * (h / 100);
    String wt(double k) => pounds ? '${(k / 0.453592).toStringAsFixed(0)} lb' : '${k.toStringAsFixed(1)} kg';
    return GlassPage(
      title: 'BMI calculator',
      subtitle: 'Body mass index from height and weight',
      back: true,
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: Text('Height', style: T.title)),
              Segmented(options: const ['cm', 'ft/in'], selected: feet ? 1 : 0, onChanged: (i) => setState(() => feet = i == 1)),
            ]),
            const SizedBox(height: 10),
            if (!feet)
              TextField(enableIMEPersonalizedLearning: false, controller: cm, keyboardType: TextInputType.number, style: T.num, onChanged: (_) => setState(() {}), decoration: glassInput('Height', suffix: 'cm'))
            else
              Row(children: [
                Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: ft, keyboardType: TextInputType.number, style: T.num, onChanged: (_) => setState(() {}), decoration: glassInput('Feet', suffix: 'ft'))),
                const SizedBox(width: 10),
                Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: inch, keyboardType: TextInputType.number, style: T.num, onChanged: (_) => setState(() {}), decoration: glassInput('Inches', suffix: 'in'))),
              ]),
            const SizedBox(height: 16),
            Row(children: [
              const Expanded(child: Text('Weight', style: T.title)),
              Segmented(options: const ['kg', 'lb'], selected: pounds ? 1 : 0, onChanged: (i) {
                final k = weightKg;
                setState(() {
                  pounds = i == 1;
                  if (k != null) kg.text = (pounds ? k / 0.453592 : k).toStringAsFixed(1);
                });
              }),
            ]),
            const SizedBox(height: 10),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: kg,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: T.num,
              onChanged: (_) => setState(() {}),
              decoration: glassInput('Weight', suffix: pounds ? 'lb' : 'kg'),
            ),
          ]),
        ),
        if (bmi != null && cat != null)
          Glass(
            tint: cat.$2,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Your BMI', style: T.small),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(bmi.toStringAsFixed(1), style: T.hero.copyWith(color: cat.$2)),
                const SizedBox(width: 10),
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Pill(cat.$1, cat.$2)),
              ]),
              const SizedBox(height: 14),
              _scale(bmi),
              const SizedBox(height: 14),
              if (lo != null && hi != null) KV('Healthy weight for your height', '${wt(lo)} – ${wt(hi)}'),
              if (lo != null && w != null && w < lo) KV('To reach healthy', 'gain ${wt(lo - w)}', color: AppColors.blue),
              if (hi != null && w != null && w > hi) KV('To reach healthy', 'lose ${wt(w - hi)}', color: AppColors.amber),
            ]),
          ),
        if (h != null && h > 50 && (Profile.current.value.heightCm == null || (Profile.current.value.heightCm! - h).abs() > 0.5))
          GlassButton('Save height to my profile', icon: Icons.person_rounded, primary: false, expand: true, onPressed: () async {
            await Profile.save(Profile.current.value.copy(heightCm: h));
            if (context.mounted) {
              toast(context, 'Saved — the weight and calorie tools will use it');
              setState(() {});
            }
          }),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            'BMI is a quick guide for adults. It does not see muscle vs fat, so athletes can read high. '
            'Under 18.5 underweight • 18.5–24.9 healthy • 25–29.9 overweight • 30+ obese.',
            style: T.small,
          ),
        ),
      ],
    );
  }

  Widget _scale(double bmi) {
    const min = 14.0, max = 40.0;
    final pos = ((bmi - min) / (max - min)).clamp(0.0, 1.0);
    return LayoutBuilder(builder: (_, c) {
      return SizedBox(
        height: 34,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            top: 6,
            left: 0,
            right: 0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 10,
                child: Row(children: [
                  Expanded(flex: 45, child: Container(color: AppColors.blue)),
                  Expanded(flex: 64, child: Container(color: AppColors.green)),
                  Expanded(flex: 50, child: Container(color: AppColors.amber)),
                  Expanded(flex: 100, child: Container(color: AppColors.red)),
                ]),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeOutBack,
            left: pos * c.maxWidth - 9,
            top: 0,
            child: Container(
              width: 18,
              height: 22,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
              ),
            ),
          ),
        ]),
      );
    });
  }
}
