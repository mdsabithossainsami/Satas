import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import '../../core/profile.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'bmi.dart' show latestWeight;
import 'common.dart';

const _meals = ['Breakfast', 'Lunch', 'Dinner', 'Snack'];
const _activity = [
  ('Little or no exercise', 1.2),
  ('Light (1–3 days a week)', 1.375),
  ('Moderate (3–5 days)', 1.55),
  ('Hard (6–7 days)', 1.725),
  ('Very hard / physical job', 1.9),
];

/// Rough calories for common foods (one normal serving).
const _foods = <(String, int)>[
  ('Rice, 1 cup cooked', 205),
  ('Rice, 1 plate', 400),
  ('Roti / chapati', 120),
  ('Paratha', 260),
  ('Bread, 1 slice', 80),
  ('Egg, boiled', 78),
  ('Egg, fried / omelette', 95),
  ('Dal, 1 cup', 230),
  ('Vegetables (bhaji), 1 cup', 120),
  ('Chicken curry, 1 cup', 300),
  ('Fish curry, 1 cup', 220),
  ('Beef curry, 1 cup', 350),
  ('Biryani, 1 plate', 500),
  ('Khichuri, 1 plate', 400),
  ('Noodles, 1 pack', 380),
  ('Singara / samosa', 250),
  ('Puri', 150),
  ('Banana', 105),
  ('Apple', 95),
  ('Mango', 200),
  ('Milk, 1 glass', 150),
  ('Tea with milk & sugar', 60),
  ('Coffee with milk & sugar', 70),
  ('Soft drink, 1 can', 140),
  ('Biscuits, 4 pieces', 160),
  ('Chips, small pack', 160),
  ('Burger', 450),
  ('Pizza, 1 slice', 285),
  ('Yogurt (doi), 1 cup', 150),
  ('Sweets (mishti), 1 piece', 150),
];

/// Food calories, medicines and health info.
class FoodHealthPage extends StatefulWidget {
  const FoodHealthPage({super.key});
  @override
  State<FoodHealthPage> createState() => _FoodHealthPageState();
}

class _FoodHealthPageState extends State<FoodHealthPage> {
  int tab = 0;
  final food = JsonList('food');
  final meds = JsonList('meds');
  Json medLog = {}; // date -> [med ids taken]
  Json info = {};
  int activity = 1;
  double? weight;
  DateTime day = dayOnly(DateTime.now());
  String medQuery = '';
  bool showOldMeds = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Future.wait([food.load(), meds.load()]);
    final r = await Future.wait<Object?>([Store.json('med_log'), Store.json('health_info'), Store.json('activity_level'), latestWeight()]);
    if (!mounted) return;
    setState(() {
      medLog = r[0] is Map ? asJson(r[0]) : {};
      info = r[1] is Map ? asJson(r[1]) : {};
      activity = (r[2] as num?)?.toInt() ?? 1;
      weight = r[3] as double?;
    });
  }

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Food & health',
        subtitle: 'Calories, medicines and health notes',
        back: true,
        children: [
          Segmented(options: const ['Food', 'Medicines', 'Health info'], selected: tab, onChanged: (i) => setState(() => tab = i)),
          ...switch (tab) { 0 => _foodTab(), 1 => _medTab(), _ => _infoTab() },
        ],
      );

  // ---------------- food ----------------

  /// Mifflin-St Jeor × activity. Null when profile data is missing.
  int? get needed {
    final p = Profile.current.value;
    final age = p.age, h = p.heightCm, w = weight;
    if (age == null || h == null || w == null || p.sex == null) return null;
    final bmr = 10 * w + 6.25 * h - 5 * age + (p.sex == 'f' ? -161 : 5);
    return (bmr * _activity[activity].$2).round();
  }

  List<Widget> _foodTab() {
    final key = dKey(day);
    final items = food.items.where((f) => f['date'] == key).toList();
    final eaten = items.fold<int>(0, (a, f) => a + ((f['kcal'] as num?)?.toInt() ?? 0));
    final need = needed;
    final isToday = day == dayOnly(DateTime.now());
    final p = Profile.current.value;
    final missing = [
      if (p.heightCm == null) 'height',
      if (p.sex == null) 'sex',
      if (p.age == null) 'birthday',
      if (weight == null) 'weight (Weight tool)',
    ];
    // last 7 days
    final week = [
      for (var i = 6; i >= 0; i--)
        food.items.where((f) => f['date'] == dKey(day.subtract(Duration(days: i)))).fold<int>(0, (a, f) => a + ((f['kcal'] as num?)?.toInt() ?? 0)),
    ];
    final maxW = [...week, need ?? 0].fold<int>(1, (a, b) => a > b ? a : b);
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconButton(onPressed: () => setState(() => day = day.subtract(const Duration(days: 1))), icon: Icon(Icons.chevron_left_rounded, color: AppColors.text)),
            Expanded(child: Text(niceDate(day), style: T.title, textAlign: TextAlign.center)),
            IconButton(
                onPressed: isToday ? null : () => setState(() => day = day.add(const Duration(days: 1))),
                icon: Icon(Icons.chevron_right_rounded, color: isToday ? AppColors.faint : AppColors.text)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Stat('Eaten', '$eaten', unit: 'kcal', color: AppColors.amber)),
            Expanded(child: Stat('You need', need == null ? '–' : '$need', unit: need == null ? null : 'kcal', color: AppColors.cyan)),
            Expanded(
              child: Stat(need == null ? 'Left' : (eaten > need ? 'Over by' : 'Left'), need == null ? '–' : '${(need - eaten).abs()}',
                  unit: need == null ? null : 'kcal', color: need != null && eaten > need ? AppColors.red : AppColors.green),
            ),
          ]),
          if (need != null) ...[
            const SizedBox(height: 12),
            GlassBar((eaten / need).clamp(0, 1), colors: eaten > need ? [AppColors.orange, AppColors.red] : [AppColors.amber, AppColors.green]),
          ],
          const SizedBox(height: 14),
          SizedBox(
            height: 70,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Container(
                        height: 4 + 46 * week[i] / maxW,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          color: (i == 6 ? AppColors.amber : AppColors.amber.withValues(alpha: 0.45)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(weekdaysShort[day.subtract(Duration(days: 6 - i)).weekday - 1].substring(0, 1), style: T.small.copyWith(fontSize: 10)),
                    ]),
                  ),
                ),
            ]),
          ),
        ]),
      ),
      GlassButton('Add food', icon: Icons.restaurant_rounded, expand: true, onPressed: _addFood),
      for (final m in _meals)
        if (items.any((f) => f['meal'] == m))
          Glass(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(m, style: T.title)),
                Text('${items.where((f) => f['meal'] == m).fold<int>(0, (a, f) => a + ((f['kcal'] as num?)?.toInt() ?? 0))} kcal', style: T.small),
                const SizedBox(width: 8),
              ]),
              for (final f in items.where((f) => f['meal'] == m))
                Row(children: [
                  Expanded(child: Text('${f['name']}', style: T.body)),
                  Text('${f['kcal']}', style: T.sub),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => food.items.remove(f));
                      food.save();
                    },
                    icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.faint),
                  ),
                ]),
            ]),
          ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.local_fire_department_rounded, AppColors.orange, 'How much you need',
              subtitle: missing.isEmpty ? 'Mifflin-St Jeor formula from your profile' : 'Add your ${missing.join(', ')} to see it'),
          const SizedBox(height: 10),
          const Text('How active are you?', style: T.small),
          const SizedBox(height: 6),
          for (var i = 0; i < _activity.length; i++)
            RadioListTile<int>(
              dense: true,
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              activeColor: AppColors.cyan,
              value: i,
              groupValue: activity,
              onChanged: (v) {
                setState(() => activity = v ?? 1);
                Store.setJson('activity_level', activity);
              },
              title: Text(_activity[i].$1, style: T.body),
            ),
          if (need != null) ...[
            const Divider(color: AppColors.line),
            KV('To keep your weight', '$need kcal'),
            KV('To lose ~0.5 kg a week', '${need - 500} kcal'),
            KV('To gain ~0.5 kg a week', '${need + 500} kcal'),
          ],
        ]),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text('Food calories are rough averages for one normal serving. You can type your own numbers.', style: T.small),
      ),
    ];
  }

  Future<void> _addFood() async {
    final now = DateTime.now().hour;
    var meal = now < 11 ? 0 : now < 16 ? 1 : now < 21 ? 2 : 3;
    final name = TextEditingController();
    final kcal = TextEditingController();
    var q = '';
    final recent = <String, int>{};
    for (final f in food.items.reversed) {
      recent.putIfAbsent('${f['name']}', () => (f['kcal'] as num?)?.toInt() ?? 0);
      if (recent.length >= 8) break;
    }
    final res = await glassSheet<bool>(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
          final list = <(String, int)>[
            ...recent.entries.map((e) => (e.key, e.value)),
            ..._foods.where((f) => !recent.containsKey(f.$1)),
          ].where((f) => q.isEmpty || f.$1.toLowerCase().contains(q.toLowerCase())).toList();
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Add food', style: T.big.copyWith(fontSize: 22)),
            const SizedBox(height: 12),
            Segmented(options: _meals, selected: meal, onChanged: (i) => setS(() => meal = i)),
            const SizedBox(height: 10),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: name,
              style: T.body,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (v) => setS(() => q = v),
              decoration: glassInput('Search or type a food', icon: Icons.search_rounded),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 190,
              child: ListView(children: [
                for (final f in list)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: Icon(recent.containsKey(f.$1) ? Icons.history_rounded : Icons.restaurant_rounded, size: 18, color: AppColors.sub),
                    title: Text(f.$1, style: T.body),
                    trailing: Text('${f.$2} kcal', style: T.small),
                    onTap: () => setS(() {
                      name.text = f.$1;
                      kcal.text = '${f.$2}';
                    }),
                  ),
              ]),
            ),
            const SizedBox(height: 8),
            TextField(enableIMEPersonalizedLearning: false, controller: kcal, keyboardType: TextInputType.number, style: T.num, decoration: glassInput('Calories', suffix: 'kcal')),
            const SizedBox(height: 14),
            GlassButton('Add', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
          ]);
        }));
    final k = parseNum(kcal.text)?.round();
    if (res != true || name.text.trim().isEmpty || k == null) return;
    setState(() => food.items.add({'id': newId(), 'date': dKey(day), 'meal': _meals[meal], 'name': name.text.trim(), 'kcal': k}));
    food.save();
  }

  // ---------------- medicines ----------------

  bool _active(Json m) {
    final end = DateTime.tryParse('${m['end'] ?? ''}');
    return m['stopped'] != true && (end == null || !end.isBefore(dayOnly(DateTime.now())));
  }

  List<Widget> _medTab() {
    final q = medQuery.toLowerCase();
    final all = meds.items.where((m) => q.isEmpty || '${m['name']} ${m['doctor']} ${m['reason']} ${m['note']}'.toLowerCase().contains(q)).toList()
      ..sort((a, b) => '${b['start']}'.compareTo('${a['start']}'));
    final active = all.where(_active).toList();
    final old = all.where((m) => !_active(m)).toList();
    final todayKey = dKey(DateTime.now());
    final taken = ((medLog[todayKey] as List?) ?? const []).cast<Object?>().map((e) => '$e').toSet();
    return [
      TextField(enableIMEPersonalizedLearning: false, 
        style: T.body,
        onChanged: (v) => setState(() => medQuery = v),
        decoration: glassInput('Search medicine, doctor or reason', icon: Icons.search_rounded),
      ),
      GlassButton('Add medicine', icon: Icons.medication_rounded, expand: true, onPressed: _editMed),
      if (active.isNotEmpty && q.isEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.today_rounded, AppColors.green, 'Taken today', subtitle: '${taken.intersection(active.map((m) => '${m['id']}').toSet()).length} of ${active.length}'),
            const SizedBox(height: 6),
            for (final m in active)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeColor: AppColors.green,
                value: taken.contains('${m['id']}'),
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  final s = {...taken};
                  v == true ? s.add('${m['id']}') : s.remove('${m['id']}');
                  setState(() => medLog[todayKey] = s.toList());
                  Store.setJson('med_log', medLog);
                },
                title: Text('${m['name']}', style: T.body.copyWith(fontWeight: FontWeight.w700)),
                subtitle: Text([if ('${m['dose'] ?? ''}'.isNotEmpty) m['dose'], if ('${m['times'] ?? ''}'.isNotEmpty) m['times']].join(' • '), style: T.small),
              ),
          ]),
        ),
      if (all.isEmpty)
        EmptyHint(Icons.medication_rounded, q.isEmpty ? 'No medicines saved' : 'Nothing found',
            q.isEmpty ? 'Save what you take, the dose, who prescribed it and when. Find it later with search.' : 'Try another word.'),
      if (active.isNotEmpty) SectionLabel('Taking now (${active.length})'),
      for (final m in active) _medTile(m),
      if (old.isNotEmpty) ...[
        SectionLabel('Past medicines (${old.length})',
            trailing: TextButton(
              onPressed: () => setState(() => showOldMeds = !showOldMeds),
              child: Text(showOldMeds || q.isNotEmpty ? 'Hide' : 'Show', style: T.small.copyWith(color: AppColors.cyan)),
            )),
        if (showOldMeds || q.isNotEmpty) for (final m in old) _medTile(m),
      ],
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text('This is your own record, not medical advice. Always follow your doctor.', style: T.small),
      ),
    ];
  }

  Widget _medTile(Json m) {
    final start = DateTime.tryParse('${m['start'] ?? ''}');
    final end = DateTime.tryParse('${m['end'] ?? ''}');
    final days = medLog.values.where((l) => (l as List).map((e) => '$e').contains('${m['id']}')).length;
    return Glass(
      onTap: () => _editMed(m),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBadge(Icons.medication_rounded, _active(m) ? AppColors.green : AppColors.sub, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m['name']}', style: T.title),
            Text(
              [
                if ('${m['dose'] ?? ''}'.isNotEmpty) '${m['dose']}',
                if ('${m['times'] ?? ''}'.isNotEmpty) '${m['times']}',
                if ('${m['reason'] ?? ''}'.isNotEmpty) 'for ${m['reason']}',
              ].join(' • '),
              style: T.small.copyWith(color: AppColors.sub),
            ),
            if ('${m['doctor'] ?? ''}'.isNotEmpty) Text('Prescribed by ${m['doctor']}', style: T.small),
            Text(
              [
                if (start != null) 'From ${niceDate(start, year: true)}',
                if (end != null) 'to ${niceDate(end, year: true)}',
                if (days > 0) 'taken $days days',
              ].join(' '),
              style: T.small,
            ),
            if ('${m['note'] ?? ''}'.isNotEmpty) Text('${m['note']}', style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ]),
    );
  }

  Future<void> _editMed([Json? m]) async {
    final c = {
      for (final k in ['name', 'dose', 'times', 'doctor', 'reason', 'note']) k: TextEditingController(text: '${m?[k] ?? ''}'),
    };
    var start = DateTime.tryParse('${m?['start'] ?? ''}') ?? DateTime.now();
    DateTime? end = DateTime.tryParse('${m?['end'] ?? ''}');
    var stopped = m?['stopped'] == true;
    final res = await glassSheet<String>(context, (ctx) => StatefulBuilder(
          builder: (ctx, setS) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(m == null ? 'Add medicine' : 'Edit medicine', style: T.big.copyWith(fontSize: 22)),
              const SizedBox(height: 12),
              TextField(enableIMEPersonalizedLearning: false, controller: c['name'], autofocus: m == null, style: T.title, textCapitalization: TextCapitalization.words, decoration: glassInput('Medicine name', icon: Icons.medication_rounded)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: c['dose'], style: T.body, decoration: glassInput('Dose (500 mg)'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(enableIMEPersonalizedLearning: false, controller: c['times'], style: T.body, decoration: glassInput('When (1+0+1)'))),
              ]),
              const SizedBox(height: 8),
              TextField(enableIMEPersonalizedLearning: false, controller: c['doctor'], style: T.body, textCapitalization: TextCapitalization.words, decoration: glassInput('Doctor', icon: Icons.person_rounded)),
              const SizedBox(height: 8),
              TextField(enableIMEPersonalizedLearning: false, controller: c['reason'], style: T.body, textCapitalization: TextCapitalization.sentences, decoration: glassInput('For what? (fever, BP…)', icon: Icons.healing_rounded)),
              const SizedBox(height: 8),
              TextField(enableIMEPersonalizedLearning: false, controller: c['note'], style: T.body, minLines: 1, maxLines: 3, textCapitalization: TextCapitalization.sentences, decoration: glassInput('Note (after meal, side effects…)')),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: GlassButton('From ${niceDate(start)}', primary: false, onPressed: () async {
                    final d = await pickDate(ctx, start);
                    if (d != null) setS(() => start = d);
                  }),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GlassButton(end == null ? 'No end date' : 'To ${niceDate(end!)}', primary: false, onPressed: () async {
                    final d = await pickDate(ctx, end ?? start.add(const Duration(days: 7)));
                    setS(() => end = d);
                  }),
                ),
              ]),
              if (m != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: AppColors.cyan,
                  value: stopped,
                  onChanged: (v) => setS(() => stopped = v),
                  title: const Text('I stopped taking it', style: T.body),
                ),
              const SizedBox(height: 12),
              Row(children: [
                if (m != null) ...[
                  Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                  const SizedBox(width: 10),
                ],
                Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
              ]),
            ]),
          ),
        ));
    if (res == 'delete' && m != null) {
      if (!mounted || !await confirmDelete(context, '"${m['name']}"')) return;
      setState(() => meds.items.remove(m));
    } else if (res == 'save' && c['name']!.text.trim().isNotEmpty) {
      final j = {
        'id': m?['id'] ?? newId(),
        for (final e in c.entries) e.key: e.value.text.trim(),
        'start': dKey(start),
        'end': end == null ? null : dKey(end!),
        'stopped': stopped,
      };
      setState(() {
        if (m != null) meds.items.remove(m);
        meds.items.add(j);
      });
    } else {
      return;
    }
    meds.save();
  }

  // ---------------- health info ----------------

  static const _infoFields = [
    ('blood', 'Blood group', Icons.bloodtype_rounded, 'A+, O-…'),
    ('allergies', 'Allergies', Icons.warning_amber_rounded, 'Medicines or foods you react to'),
    ('conditions', 'Health conditions', Icons.monitor_heart_rounded, 'Diabetes, asthma, BP…'),
    ('doctors', 'My doctors', Icons.local_hospital_rounded, 'Names, hospitals, phone numbers'),
    ('emergency', 'Emergency contact', Icons.contact_phone_rounded, 'Who to call'),
    ('notes', 'Other notes', Icons.notes_rounded, 'Surgeries, vaccines, anything'),
  ];

  List<Widget> _infoTab() => [
        Glass(
          child: Column(children: [
            for (final f in _infoFields)
              InkWell(
                onTap: () => _editInfo(f.$1, f.$2, f.$4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    IconBadge(f.$3, AppColors.pink, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(f.$2, style: T.title.copyWith(fontSize: 15)),
                        Text('${info[f.$1] ?? ''}'.isEmpty ? 'Tap to add' : '${info[f.$1]}', style: '${info[f.$1] ?? ''}'.isEmpty ? T.small : T.body),
                      ]),
                    ),
                    Icon(Icons.edit_rounded, size: 16, color: AppColors.faint),
                  ]),
                ),
              ),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text('Saved only on this phone. Useful to show a doctor quickly.', style: T.small),
        ),
      ];

  Future<void> _editInfo(String key, String label, String hint) async {
    final ctl = TextEditingController(text: '${info[key] ?? ''}');
    final ok = await glassSheet<bool>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: T.big.copyWith(fontSize: 22)),
          const SizedBox(height: 12),
          TextField(enableIMEPersonalizedLearning: false, controller: ctl, autofocus: true, style: T.body, minLines: 1, maxLines: 6, textCapitalization: TextCapitalization.sentences, decoration: glassInput(hint)),
          const SizedBox(height: 14),
          GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, true)),
        ]));
    if (ok != true) return;
    setState(() => info[key] = ctl.text.trim());
    Store.setJson('health_info', info);
  }
}
