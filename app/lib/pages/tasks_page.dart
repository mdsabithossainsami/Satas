import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import 'tools/age.dart';
import 'tools/bmi.dart';
import 'tools/budget.dart';
import 'tools/common.dart';
import 'files_tools_page.dart';
import 'tools/food_health.dart';
import 'tools/gym.dart';
import 'tools/notepad.dart';
import 'tools/plans.dart';
import 'tools/weight.dart';
import 'tools/safety.dart';

/// One to-do item. Saved as JSON; the Android side reads `date` + `time` to send reminders.
class Task {
  String id;
  String title;
  String note;
  String date; // yyyy-MM-dd
  String? time; // HH:mm, optional reminder
  bool done;
  int? doneAt;
  int created;
  String repeat; // '', daily, weekly, monthly: ticking it off plans the next one

  Task({required this.id, required this.title, this.note = '', required this.date, this.time, this.done = false, this.doneAt, required this.created, this.repeat = ''});

  factory Task.from(Json j) => Task(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        note: '${j['note'] ?? ''}',
        date: '${j['date'] ?? ''}',
        time: (j['time'] as String?)?.isEmpty == true ? null : j['time'] as String?,
        done: j['done'] == true,
        doneAt: (j['doneAt'] as num?)?.toInt(),
        created: (j['created'] as num?)?.toInt() ?? 0,
        repeat: '${j['repeat'] ?? ''}',
      );

  Json toJson() => {'id': id, 'title': title, 'note': note, 'date': date, 'time': time ?? '', 'done': done, 'doneAt': doneAt, 'created': created, 'repeat': repeat};
}

String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime parseDay(String s) => DateTime.tryParse(s) ?? DateTime.now();
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String niceDay(DateTime d) {
  final today = DateTime.now();
  final diff = DateTime(d.year, d.month, d.day).difference(DateTime(today.year, today.month, today.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == -1) return 'Yesterday';
  if (diff == 1) return 'Tomorrow';
  return '${_wd[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
}

String niceTime(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p[0]) ?? 0;
  final m = p.length > 1 ? p[1] : '00';
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'AM' : 'PM'}';
}

class TasksPage extends StatefulWidget {
  final bool active;
  const TasksPage({super.key, required this.active});
  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> with PartsAware {
  List<Task> tasks = [];
  List<Json> events = [];
  DateTime selected = DateTime.now();
  DateTime calMonth = DateTime(DateTime.now().year, DateTime.now().month);
  bool calOpen = true;
  bool loaded = false;
  int historyShown = 30;
  int part = 2; // Today, Calendar, Tools (Tools opens first)
  String studyNext = '';
  List<Json> habits = [];
  final quick = TextEditingController();
  final stripScroll = ScrollController(initialScrollOffset: 5 * 62.0);

  @override
  void dispose() {
    stripScroll.dispose();
    quick.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _studyHint();
    _load();
  }

  Future<void> _load() async {
    final raw = await Store.json('tasks');
    final ev = await Store.json('events');
    final hb = await Store.json('habits');
    final open = await Store.flag('tasks_cal_open', def: true);
    if (!mounted) return;
    setState(() {
      tasks = raw is List ? raw.map((e) => Task.from(asJson(e))).toList() : [];
      events = ev is List ? ev.map(asJson).toList() : [];
      habits = asJsonList(hb);
      calOpen = open;
      loaded = true;
    });
  }

  Future<void> _save() async {
    await Store.setJson('tasks', tasks.map((t) => t.toJson()).toList());
    PhoneApi.ensureService(); // reminders are checked by the background service
  }

  List<Task> _on(String day) => tasks.where((t) => t.date == day).toList()
    ..sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      return (a.time ?? '99').compareTo(b.time ?? '99');
    });

  void _toggle(Task t) {
    HapticFeedback.lightImpact();
    setState(() {
      t.done = !t.done;
      t.doneAt = t.done ? DateTime.now().millisecondsSinceEpoch : null;
      if (t.repeat.isNotEmpty) _planNext(t);
    });
    _save();
  }

  /// A repeating task: ticking it off adds the next one, un-ticking takes that one away again.
  void _planNext(Task t) {
    final id = '${t.id}+';
    if (!t.done) {
      tasks.removeWhere((x) => x.id == id && !x.done);
      return;
    }
    if (tasks.any((x) => x.id == id)) return;
    final today = dayOnly(DateTime.now());
    var d = parseDay(t.date);
    var months = 0;
    do {
      if (t.repeat == 'monthly') {
        months++;
        final from = parseDay(t.date);
        final last = DateTime(from.year, from.month + months + 1, 0).day; // 31st in a short month = its last day
        d = DateTime(from.year, from.month + months, from.day > last ? last : from.day);
      } else {
        d = DateTime(d.year, d.month, d.day + (t.repeat == 'weekly' ? 7 : 1));
      }
    } while (d.isBefore(today) || dayKey(d) == dayKey(today) && dayKey(today) == t.date);
    tasks.add(Task(id: id, title: t.title, note: t.note, date: dayKey(d), time: t.time, repeat: t.repeat, created: DateTime.now().millisecondsSinceEpoch));
  }

  void _quickAdd() {
    final v = quick.text.trim();
    if (v.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      tasks.add(Task(id: DateTime.now().microsecondsSinceEpoch.toString(), title: v, date: dayKey(part == 0 ? DateTime.now() : selected), created: DateTime.now().millisecondsSinceEpoch));
      quick.clear();
    });
    _save();
  }

  void _moveToToday(List<Task> l) {
    final today = dayKey(DateTime.now());
    setState(() {
      for (final t in l) {
        t.date = today;
      }
    });
    _save();
  }

  void _delete(Task t) {
    final i = tasks.indexOf(t);
    setState(() => tasks.remove(t));
    _save();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Deleted "${t.title}"'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            setState(() => tasks.insert(i.clamp(0, tasks.length), t));
            _save();
          },
        ),
      ));
  }

  Future<void> _edit([Task? t]) async {
    final title = TextEditingController(text: t?.title ?? '');
    final note = TextEditingController(text: t?.note ?? '');
    var date = t == null ? selected : parseDay(t.date);
    String? time = t?.time;
    var again = ['', 'daily', 'weekly', 'monthly'].indexOf(t?.repeat ?? '').clamp(0, 3);
    final saved = await glassSheet<bool>(context, (ctx) {
      return StatefulBuilder(builder: (ctx, setS) {
        return SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(t == null ? 'New task' : 'Edit task', style: T.big.copyWith(fontSize: 24)),
            const SizedBox(height: 16),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: title,
              autofocus: t == null,
              style: T.title,
              textCapitalization: TextCapitalization.sentences,
              decoration: _input('What do you need to do?'),
            ),
            const SizedBox(height: 10),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: note,
              style: T.body,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: _input('Note (optional)'),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: _chip(Icons.event_rounded, niceDay(date), () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (d != null) setS(() => date = d);
                }),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _chip(Icons.alarm_rounded, time == null ? 'No reminder' : niceTime(time!), () async {
                  final p = time?.split(':');
                  final r = await showTimePicker(
                    context: ctx,
                    initialTime: p == null ? TimeOfDay.now() : TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])),
                  );
                  if (r != null) setS(() => time = '${r.hour.toString().padLeft(2, '0')}:${r.minute.toString().padLeft(2, '0')}');
                }, onClear: time == null ? null : () => setS(() => time = null)),
              ),
            ]),
            const SizedBox(height: 12),
            Segmented(options: const ['Once', 'Daily', 'Weekly', 'Monthly'], selected: again, onChanged: (i) => setS(() => again = i)),
            const SizedBox(height: 20),
            GlassButton(t == null ? 'Add task' : 'Save', icon: Icons.check_rounded, expand: true, onPressed: () {
              if (title.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            }),
          ]),
        );
      });
    });
    if (saved != true || title.text.trim().isEmpty) return;
    setState(() {
      if (t == null) {
        tasks.add(Task(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          title: title.text.trim(),
          note: note.text.trim(),
          date: dayKey(date),
          time: time,
          repeat: ['', 'daily', 'weekly', 'monthly'][again],
          created: DateTime.now().millisecondsSinceEpoch,
        ));
      } else {
        t
          ..title = title.text.trim()
          ..note = note.text.trim()
          ..date = dayKey(date)
          ..time = time
          ..repeat = ['', 'daily', 'weekly', 'monthly'][again];
      }
      selected = date;
    });
    _save();
  }

  InputDecoration _input(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: T.sub,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      );

  Widget _chip(IconData icon, String label, VoidCallback onTap, {VoidCallback? onClear}) => Jelly(
        depth: 0.05,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(children: [
              Icon(icon, size: 18, color: AppColors.cyan),
              const SizedBox(width: 8),
              Expanded(child: Text(label, style: T.body.copyWith(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
              if (onClear != null) GestureDetector(onTap: onClear, child: const Icon(Icons.close_rounded, size: 16, color: AppColors.faint)),
            ]),
          ),
        ),
      );

  // ---------------- events (programs, functions, birthdays) ----------------

  static const _eventKinds = <(String, IconData)>[
    ('Event', Icons.event_rounded),
    ('Program', Icons.campaign_rounded),
    ('Function', Icons.celebration_rounded),
    ('Birthday', Icons.cake_rounded),
    ('Exam', Icons.school_rounded),
    ('Meeting', Icons.groups_rounded),
  ];
  static const _repeats = ['none', 'weekly', 'monthly', 'yearly'];
  static const _repeatNames = ['Once', 'Weekly', 'Monthly', 'Yearly'];

  IconData _eventIcon(Json e) => _eventKinds.firstWhere((k) => k.$1 == e['kind'], orElse: () => _eventKinds.first).$2;

  bool _occurs(Json e, DateTime d) {
    final start = DateTime.tryParse('${e['date']}');
    if (start == null || dayOnly(d).isBefore(dayOnly(start))) return false;
    return switch ('${e['repeat'] ?? 'none'}') {
      'weekly' => d.weekday == start.weekday,
      'monthly' => d.day == start.day,
      'yearly' => d.month == start.month && d.day == start.day,
      _ => dKey(d) == dKey(start),
    };
  }

  List<Json> _eventsOn(DateTime d) => events.where((e) => _occurs(e, d)).toList()..sort((a, b) => '${a['time'] ?? '99'}'.compareTo('${b['time'] ?? '99'}'));

  Future<void> _saveEvents() async {
    await Store.setJson('events', events);
    PhoneApi.ensureService();
  }

  Future<void> _editEvent([Json? e]) async {
    final title = TextEditingController(text: '${e?['title'] ?? ''}');
    final note = TextEditingController(text: '${e?['note'] ?? ''}');
    var date = DateTime.tryParse('${e?['date'] ?? ''}') ?? selected;
    String? time = (e?['time'] as String?)?.isEmpty == true ? null : e?['time'] as String?;
    var kind = '${e?['kind'] ?? 'Event'}';
    var repeat = _repeats.indexOf('${e?['repeat'] ?? 'none'}').clamp(0, 3);
    final res = await glassSheet<String>(context, (ctx) => StatefulBuilder(
          builder: (ctx, setS) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(e == null ? 'New event' : 'Edit event', style: T.big.copyWith(fontSize: 24)),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final k in _eventKinds)
                  ChoiceChip(
                    selected: kind == k.$1,
                    onSelected: (_) => setS(() {
                      kind = k.$1;
                      if (kind == 'Birthday') repeat = 3;
                    }),
                    avatar: Icon(k.$2, size: 16, color: kind == k.$1 ? const Color(0xFF07101F) : AppColors.sub),
                    label: Text(k.$1),
                    showCheckmark: false,
                    selectedColor: AppColors.pink,
                    backgroundColor: Colors.white.withValues(alpha: 0.06),
                    labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kind == k.$1 ? const Color(0xFF07101F) : AppColors.text),
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  ),
              ]),
              const SizedBox(height: 12),
              TextField(enableIMEPersonalizedLearning: false, controller: title, autofocus: e == null, style: T.title, textCapitalization: TextCapitalization.sentences, decoration: _input('What is it? (e.g. Cousin\'s wedding)')),
              const SizedBox(height: 10),
              TextField(enableIMEPersonalizedLearning: false, controller: note, style: T.body, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, decoration: _input('Place or note (optional)')),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: _chip(Icons.event_rounded, niceDay(date), () async {
                    final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(1950), lastDate: DateTime(2100));
                    if (d != null) setS(() => date = d);
                  }),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _chip(Icons.alarm_rounded, time == null ? 'All day' : niceTime(time!), () async {
                    final p = time?.split(':');
                    final r = await showTimePicker(context: ctx, initialTime: p == null ? const TimeOfDay(hour: 9, minute: 0) : TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])));
                    if (r != null) setS(() => time = '${r.hour.toString().padLeft(2, '0')}:${r.minute.toString().padLeft(2, '0')}');
                  }, onClear: time == null ? null : () => setS(() => time = null)),
                ),
              ]),
              const SizedBox(height: 12),
              Segmented(options: _repeatNames, selected: repeat, onChanged: (i) => setS(() => repeat = i)),
              if (time != null) ...[
                const SizedBox(height: 8),
                Text('You get a reminder at ${niceTime(time!)}${repeat > 0 ? ' every time it comes' : ''}.', style: T.small),
              ],
              const SizedBox(height: 18),
              Row(children: [
                if (e != null) ...[
                  Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                  const SizedBox(width: 10),
                ],
                Expanded(child: GlassButton(e == null ? 'Add event' : 'Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
              ]),
            ]),
          ),
        ));
    if (res == 'delete' && e != null) {
      setState(() => events.remove(e));
    } else if (res == 'save' && title.text.trim().isNotEmpty) {
      setState(() {
        if (e != null) events.remove(e);
        events.add({
          'id': e?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
          'title': title.text.trim(),
          'note': note.text.trim(),
          'date': dayKey(date),
          'time': time ?? '',
          'kind': kind,
          'repeat': _repeats[repeat],
        });
        selected = date;
        calMonth = DateTime(date.year, date.month);
      });
    } else {
      return;
    }
    _saveEvents();
  }

  Widget _eventTile(Json e, {DateTime? on}) {
    final start = DateTime.tryParse('${e['date']}');
    final years = (e['kind'] == 'Birthday' && start != null && on != null) ? on.year - start.year : 0;
    return Glass(
      radius: 22,
      tint: AppColors.pink,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      onTap: () => _editEvent(e),
      child: Row(children: [
        IconBadge(_eventIcon(e), AppColors.pink, size: 38),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${e['title']}${years > 0 ? ' (turns $years)' : ''}', style: T.title),
            if ('${e['note'] ?? ''}'.isNotEmpty) Text('${e['note']}', style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: [
              if (on != null && dKey(on) != dKey(selected)) Pill(niceDay(on), AppColors.amber, icon: Icons.event_rounded),
              Pill('${e['time'] ?? ''}'.isEmpty ? 'All day' : niceTime('${e['time']}'), AppColors.violet, icon: Icons.schedule_rounded),
              if (e['repeat'] != null && e['repeat'] != 'none') Pill(_repeatNames[_repeats.indexOf('${e['repeat']}').clamp(0, 3)], AppColors.cyan, icon: Icons.repeat_rounded),
            ]),
          ]),
        ),
      ]),
    );
  }

  // ---------------- calendar ----------------

  Widget _calendar() {
    final now = DateTime.now();
    final sel = dayKey(selected);
    final byDay = <String, List<Task>>{};
    for (final t in tasks) {
      byDay.putIfAbsent(t.date, () => []).add(t);
    }
    Widget cell(DateTime d) {
      final k = dayKey(d);
      final ts = byDay[k] ?? const <Task>[];
      final ev = events.any((e) => _occurs(e, d));
      return DayCell(
        d,
        selected: k == sel,
        dots: [
          if (ev) AppColors.pink,
          if (ts.isNotEmpty) ts.every((t) => t.done) ? AppColors.green : AppColors.amber,
        ],
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => selected = d);
        },
        onLongPress: () {
          setState(() => selected = d);
          _editEvent();
        },
      );
    }

    return Glass(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
      child: Column(children: [
        if (calOpen)
          MonthGrid(
            month: calMonth,
            onMonth: (m) => setState(() => calMonth = m),
            spacing: 4,
            day: cell,
            trailing: IconButton(
              tooltip: 'Show week only',
              onPressed: () => _setCalOpen(false),
              icon: Icon(Icons.unfold_less_rounded, color: AppColors.sub, size: 20),
            ),
          )
        else ...[
          Row(children: [
            const SizedBox(width: 12),
            Expanded(child: Text('${monthsLong[selected.month - 1]} ${selected.year}', style: T.title)),
            IconButton(tooltip: 'Show month', onPressed: () => _setCalOpen(true), icon: Icon(Icons.unfold_more_rounded, color: AppColors.sub, size: 20)),
          ]),
          _strip(),
        ],
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _dot(AppColors.pink, 'Event'),
          const SizedBox(width: 14),
          _dot(AppColors.amber, 'Tasks left'),
          const SizedBox(width: 14),
          _dot(AppColors.green, 'All done'),
          if (dayKey(now) != sel) ...[
            const SizedBox(width: 14),
            GestureDetector(
              onTap: () => setState(() {
                selected = now;
                calMonth = DateTime(now.year, now.month);
              }),
              child: Text('Today', style: T.small.copyWith(color: AppColors.cyan, fontWeight: FontWeight.w800)),
            ),
          ],
        ]),
      ]),
    );
  }

  Widget _dot(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: c)),
        const SizedBox(width: 5),
        Text(t, style: T.small),
      ]);

  void _setCalOpen(bool v) {
    setState(() => calOpen = v);
    Store.setFlag('tasks_cal_open', v);
  }

  // ---------------- tools ----------------

  Future<void> _studyHint() async {}

  static final _allTools = <(String, String, IconData, Color Function(), Widget Function())>[
    ('Link & QR check', 'Is this link safe?', Icons.qr_code_scanner_rounded, () => AppColors.blue, () => const LinkPage()),
    ('Authenticator', '2FA codes', Icons.pin_rounded, () => AppColors.pink, () => const AuthenticatorPage()),
    ('Passwords', 'Encrypted vault', Icons.password_rounded, () => AppColors.green, () => const PasswordsPage()),
    ('Notepad', 'Quick notes', Icons.sticky_note_2_rounded, () => AppColors.cyan, () => const NotepadPage()),
    ('Plans', 'Plans and memories', Icons.auto_awesome_rounded, () => AppColors.violet, () => const PlansPage()),
    ('Budget', 'Money in and out', Icons.account_balance_wallet_rounded, () => AppColors.green, () => const BudgetPage()),
    ('Food & health', 'Calories, medicine', Icons.restaurant_menu_rounded, () => AppColors.pink, () => const FoodHealthPage()),
    ('Gym', 'Workout days', Icons.fitness_center_rounded, () => AppColors.orange, () => const GymPage()),
    ('Weight', 'Log and goal', Icons.monitor_weight_rounded, () => AppColors.blue, () => const WeightPage()),
    ('BMI', 'Healthy range', Icons.accessibility_new_rounded, () => AppColors.green, () => const BmiPage()),
    ('Age', 'Exact age, days', Icons.cake_rounded, () => AppColors.amber, () => const AgePage()),
    ('Zip & unzip', 'With or without a password', Icons.folder_zip_rounded, () => AppColors.cyan, () => const ArchivePage()),
    ('Lock files', 'AES-256, only you can open', Icons.lock_rounded, () => AppColors.violet, () => const ArchivePage(lockMode: true)),
  ];

  /// The tools in small groups, so the eye finds one quickly.
  static const _groups = [
    ('Safe & private', ['Passwords', 'Authenticator', 'Link & QR check', 'Lock files']),
    ('Every day', ['Notepad', 'Plans', 'Budget', 'Zip & unzip']),
    ('Health', ['Food & health', 'Gym', 'Weight', 'BMI', 'Age']),
  ];

  List<Widget> _tools() => [
        for (final g in _groups)
          ...partTiles('Life', g.$1, [
            for (final n in g.$2)
              if (_allTools.where((t) => t.$1 == n).firstOrNull case final t?)
                TileItem(t.$3, t.$4(), t.$1, t.$2, () => SubPage.open(context, t.$5()).then((_) => _studyHint())),
          ], minWidth: 230),
      ];

  // ---------------- habits ----------------

  static const _habitIcons = <(String, IconData)>[
    ('water', Icons.water_drop_rounded),
    ('pray', Icons.mosque_rounded),
    ('read', Icons.menu_book_rounded),
    ('walk', Icons.directions_walk_rounded),
    ('study', Icons.school_rounded),
    ('sleep', Icons.bedtime_rounded),
    ('heart', Icons.favorite_rounded),
    ('star', Icons.star_rounded),
  ];
  IconData _habitIcon(Json h) => _habitIcons.firstWhere((e) => e.$1 == h['icon'], orElse: () => _habitIcons.last).$2;
  int _goal(Json h) => ((h['goal'] ?? 1) as num).toInt().clamp(1, 99);
  int _count(Json h, DateTime d) => ((asJson(h['log'])[dayKey(d)] ?? 0) as num).toInt();

  /// Days in a row the goal was reached. Today only counts once it is reached.
  int _streak(Json h) {
    var d = dayOnly(DateTime.now());
    var n = 0;
    if (_count(h, d) < _goal(h)) d = DateTime(d.year, d.month, d.day - 1);
    while (_count(h, d) >= _goal(h)) {
      n++;
      d = DateTime(d.year, d.month, d.day - 1);
    }
    return n;
  }

  void _tapHabit(Json h) {
    HapticFeedback.lightImpact();
    final log = asJson(h['log']), k = dayKey(DateTime.now());
    final n = _count(h, DateTime.now()) + 1;
    // one tap more than the goal starts over, so a wrong tap is easy to undo
    n > _goal(h) ? log.remove(k) : log[k] = n;
    setState(() => h['log'] = log);
    Store.setJson('habits', habits);
  }

  Future<void> _editHabit([Json? h]) async {
    final name = TextEditingController(text: '${h?['name'] ?? ''}');
    var icon = '${h?['icon'] ?? 'star'}';
    var goal = h == null ? 1 : _goal(h);
    final r = await glassSheet<String>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(h == null ? 'New habit' : 'Edit habit', style: T.big.copyWith(fontSize: 24)),
            const SizedBox(height: 14),
            TextField(enableIMEPersonalizedLearning: false, controller: name, autofocus: h == null, maxLength: 24, style: T.title, textCapitalization: TextCapitalization.sentences, decoration: _input('e.g. Drink water')),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final i in _habitIcons)
                GestureDetector(
                  onTap: () => setS(() => icon = i.$1),
                  child: AnimatedOpacity(opacity: icon == i.$1 ? 1 : 0.4, duration: const Duration(milliseconds: 180), child: IconBadge(i.$2, AppColors.cyan, size: 46)),
                ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              const Expanded(child: Text('Times a day', style: T.body)),
              IconButton(onPressed: goal > 1 ? () => setS(() => goal--) : null, icon: const Icon(Icons.remove_rounded)),
              Text('$goal', style: T.num),
              IconButton(onPressed: goal < 30 ? () => setS(() => goal++) : null, icon: const Icon(Icons.add_rounded)),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              if (h != null) ...[
                Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                const SizedBox(width: 10),
              ],
              Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
            ]),
          ]),
        ),
      ),
    );
    if (r == null || (r == 'save' && name.text.trim().isEmpty)) return;
    setState(() {
      if (r == 'delete') {
        habits.remove(h);
      } else if (h != null) {
        h.addAll({'name': name.text.trim(), 'icon': icon, 'goal': goal});
      } else {
        habits.add({'name': name.text.trim(), 'icon': icon, 'goal': goal, 'log': <String, dynamic>{}});
      }
    });
    Store.setJson('habits', habits);
  }

  Widget _habitCard() => Glass(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('HABITS', style: T.label)),
            Text(habits.isEmpty ? '' : 'Tap = done, hold = edit', style: T.small),
            IconButton(visualDensity: VisualDensity.compact, tooltip: 'Add habit', onPressed: () => _editHabit(), icon: Icon(Icons.add_rounded, color: AppColors.cyan)),
          ]),
          if (habits.isEmpty)
            const Text('Small things you want to do every day, like water or reading. Tap + to add one.', style: T.small)
          else
            SizedBox(
              height: 108,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: habits.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) {
                  final h = habits[i];
                  final n = _count(h, DateTime.now()), g = _goal(h), run = _streak(h);
                  final ok = n >= g;
                  return Jelly(
                    child: GestureDetector(
                      onTap: () => _tapHabit(h),
                      onLongPress: () => _editHabit(h),
                      child: SizedBox(
                        width: 72,
                        child: Column(children: [
                          SizedBox(
                            width: 58,
                            height: 58,
                            child: Stack(alignment: Alignment.center, fit: StackFit.expand, children: [
                              TweenAnimationBuilder<double>(
                                tween: Tween(end: (n / g).clamp(0, 1)),
                                duration: const Duration(milliseconds: 420),
                                curve: Curves.easeOutCubic,
                                builder: (_, v, _) => CircularProgressIndicator(value: v, strokeWidth: 5, strokeCap: StrokeCap.round, color: ok ? AppColors.green : AppColors.cyan, backgroundColor: Colors.white.withValues(alpha: 0.08)),
                              ),
                              Icon(_habitIcon(h), color: ok ? AppColors.green : AppColors.text, size: 24),
                            ]),
                          ),
                          const SizedBox(height: 6),
                          Text('${h['name']}', style: T.small.copyWith(color: AppColors.text), maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(run > 0 ? '$run day${run == 1 ? '' : 's'}' : '$n/$g', style: T.small.copyWith(color: run > 0 ? AppColors.amber : null), maxLines: 1),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final today = dayKey(DateTime.now());
    final sel = dayKey(selected);
    final list = _on(sel);
    final done = list.where((t) => t.done).length;
    final dayEvents = _eventsOn(selected);
    final overdue = tasks.where((t) => !t.done && t.date.compareTo(today) < 0).toList()..sort((a, b) => b.date.compareTo(a.date));
    // the next 30 days of events, shown on today
    final upcoming = <(DateTime, Json)>[];
    if (sel == today) {
      for (var i = 1; i <= 30 && upcoming.length < 6; i++) {
        final d = dayOnly(DateTime.now()).add(Duration(days: i));
        for (final e in _eventsOn(d)) {
          upcoming.add((d, e));
        }
      }
    }
    const views = ['Tools', 'Today', 'Calendar'];
    final open = Parts.view('Life', views, (part + 1) % 3), part_ = (open + 2) % 3;
    return GlassPage(
      title: 'Life',
      parts: 'Life',
      subtitle: 'Your day, calendar and tools',
      children: [
        PartTabs(
          'Life',
          options: views,
          selected: open,
          onChanged: (n) => setState(() {
            final i = (n + 2) % 3;
            part = i;
            if (i == 0) {
              selected = DateTime.now();
              calMonth = DateTime(selected.year, selected.month);
            }
          }),
        ),
        if (part_ == 0) ...[
          _dayCard(list, done, dayEvents),
          _quickField('Add a task for today'),
          if (overdue.isNotEmpty) ...[
            SectionLabel('Not finished (${overdue.length})',
                trailing: GestureDetector(onTap: () => _moveToToday(overdue), child: Text('MOVE TO TODAY', style: T.label.copyWith(color: AppColors.cyan)))),
            for (final t in overdue.take(allOverdue ? 100 : 3)) _taskTile(t, showDate: true),
            if (overdue.length > 3) TextButton(onPressed: () => setState(() => allOverdue = !allOverdue), child: Text(allOverdue ? 'Show less' : 'Show ${overdue.length - 3} more')),
            if (list.isNotEmpty || dayEvents.isNotEmpty) const SectionLabel('Today'),
          ],
          for (final e in dayEvents) _eventTile(e, on: selected),
          for (final t in list) _taskTile(t),
          Part('Habits', _habitCard()),
          if (upcoming.isNotEmpty) ...[
            const SectionLabel('Coming up'),
            for (final u in upcoming) _eventTile(u.$2, on: u.$1),
          ],
        ] else if (part_ == 1) ...[
          _calendar(),
          Row(children: [
            Expanded(child: GlassButton('Task', icon: Icons.add_task_rounded, onPressed: () => _edit())),
            const SizedBox(width: 10),
            Expanded(child: GlassButton('Event', icon: Icons.event_available_rounded, primary: false, onPressed: () => _editEvent())),
          ]),
          SectionLabel(niceDay(selected)),
          if (list.isEmpty && dayEvents.isEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Nothing planned on this day.', style: T.sub)),
          for (final e in dayEvents) _eventTile(e, on: selected),
          for (final t in list) _taskTile(t),
          ..._history(),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text('Tip: hold a day to add an event there. Swipe a task left to delete it.', style: T.small),
          ),
        ] else
          ..._tools(),
        if (tasks.isNotEmpty)
          SummaryCard(numbers: [
            ('Done today', '${_on(today).where((t) => t.done).length} of ${_on(today).length}'),
            ('Done in all', '${tasks.where((t) => t.done).length} of ${tasks.length}'),
            ('Not finished', '${overdue.length}'),
          ]),
      ],
    );
  }

  bool allOverdue = false;

  Widget _dayCard(List<Task> list, int done, List<Json> dayEvents) => Glass(
        tint: AppColors.cyan,
        child: Row(children: [
          SizedBox(
            width: 64,
            height: 64,
            child: Stack(alignment: Alignment.center, fit: StackFit.expand, children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: list.isEmpty ? 0 : done / list.length),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutBack,
                builder: (_, v, __) => CircularProgressIndicator(
                  value: v.clamp(0, 1),
                  strokeWidth: 7,
                  strokeCap: StrokeCap.round,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  color: AppColors.cyan,
                ),
              ),
              Center(child: Text(list.isEmpty ? '–' : '$done/${list.length}', style: T.title)),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(niceDate(DateTime.now()), style: T.big.copyWith(fontSize: 22)),
              Text(
                list.isEmpty
                    ? (dayEvents.isEmpty ? 'Nothing planned yet' : '${dayEvents.length} event${dayEvents.length == 1 ? '' : 's'} today')
                    : done == list.length
                        ? 'All done, nice work!'
                        : '${list.length - done} left to do',
                style: T.sub,
              ),
            ]),
          ),
        ]),
      );

  /// Type and press enter: the fastest way to add a task. The clock opens the full form.
  Widget _quickField(String hint) => TextField(
        enableIMEPersonalizedLearning: false,
        controller: quick,
        style: T.title,
        textInputAction: TextInputAction.done,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (_) => _quickAdd(),
        decoration: _input(hint).copyWith(
          prefixIcon: Icon(Icons.add_task_rounded, color: AppColors.cyan),
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'With time or repeat', onPressed: () => _edit(), icon: const Icon(Icons.alarm_add_rounded, color: AppColors.sub)),
            IconButton(tooltip: 'Add event', onPressed: () => _editEvent(), icon: const Icon(Icons.event_available_rounded, color: AppColors.sub)),
          ]),
        ),
      );

  /// Two weeks of dates you can swipe through.
  Widget _strip() {
    final now = DateTime.now();
    final days = [for (var i = -6; i <= 7; i++) DateTime(now.year, now.month, now.day + i)];
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        controller: stripScroll,
        itemCount: days.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final d = days[i];
          final key = dayKey(d);
          final isSel = key == dayKey(selected);
          final has = tasks.where((t) => t.date == key);
          final allDone = has.isNotEmpty && has.every((t) => t.done);
          return Jelly(
            depth: 0.08,
            child: GestureDetector(
              onTap: () => setState(() {
                selected = d;
                calMonth = DateTime(d.year, d.month);
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 54,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: isSel ? LinearGradient(colors: [AppColors.cyan, AppColors.violet]) : null,
                  color: isSel ? null : Colors.white.withValues(alpha: 0.06),
                  border: Border.all(color: Colors.white.withValues(alpha: isSel ? 0.3 : 0.1)),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(_wd[d.weekday - 1], style: T.small.copyWith(color: isSel ? const Color(0xFF07101F) : null)),
                  Text('${d.day}', style: T.num.copyWith(color: isSel ? const Color(0xFF07101F) : null)),
                  const SizedBox(height: 3),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: has.isEmpty
                          ? Colors.transparent
                          : allDone
                              ? AppColors.green
                              : (isSel ? const Color(0xFF07101F) : AppColors.amber),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _taskTile(Task t, {bool showDate = false}) {
    return Dismissible(
      key: ValueKey(t.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(color: AppColors.red.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(22)),
        child: const Icon(Icons.delete_rounded, color: AppColors.red),
      ),
      onDismissed: (_) => _delete(t),
      child: Glass(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
        onTap: () => _edit(t),
        child: Row(children: [
          Jelly(
            depth: 0.2,
            child: GestureDetector(
              onTap: () => _toggle(t),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutBack,
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: t.done ? LinearGradient(colors: [AppColors.green, AppColors.cyan]) : null,
                    border: Border.all(color: t.done ? Colors.transparent : Colors.white.withValues(alpha: 0.35), width: 2),
                  ),
                  child: t.done ? const Icon(Icons.check_rounded, size: 18, color: Color(0xFF07101F)) : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: T.title.copyWith(
                  color: t.done ? AppColors.faint : AppColors.text,
                  decoration: t.done ? TextDecoration.lineThrough : null,
                  decorationColor: AppColors.faint,
                ),
                child: Text(t.title),
              ),
              if (t.note.isNotEmpty) Text(t.note, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (showDate || t.time != null || t.repeat.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(spacing: 6, runSpacing: 4, children: [
                    if (showDate) Pill(niceDay(parseDay(t.date)), AppColors.amber, icon: Icons.event_rounded),
                    if (t.time != null) Pill(niceTime(t.time!), AppColors.violet, icon: Icons.alarm_rounded),
                    if (t.repeat.isNotEmpty) Pill('${t.repeat[0].toUpperCase()}${t.repeat.substring(1)}', AppColors.cyan, icon: Icons.repeat_rounded),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Past days: how much got done. Nothing is ever removed.
  List<Widget> _history() {
    final today = dayKey(DateTime.now());
    final byDay = <String, List<Task>>{};
    for (final t in tasks) {
      if (t.date.compareTo(today) < 0) byDay.putIfAbsent(t.date, () => []).add(t);
    }
    if (byDay.isEmpty) return [];
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    final all = byDay.values.expand((l) => l).toList();
    final doneAll = all.where((t) => t.done).length;
    final perfect = byDay.values.where((l) => l.every((t) => t.done)).length;
    return [
      SectionLabel('History (${days.length} days)'),
      Glass(
        child: Column(children: [
          Row(children: [
            Expanded(child: Stat('Done', '$doneAll/${all.length}', color: AppColors.green)),
            Expanded(child: Stat('Finished', '${(doneAll * 100 / all.length).round()}', unit: '%', color: AppColors.cyan)),
            Expanded(child: Stat('Perfect days', '$perfect', color: AppColors.amber)),
          ]),
          const SizedBox(height: 10),
          const Divider(color: AppColors.line),
          for (final d in days.take(historyShown))
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                selected = parseDay(d);
                calMonth = DateTime(selected.year, selected.month);
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Expanded(child: Text(niceDate(parseDay(d)), style: T.body.copyWith(fontWeight: FontWeight.w700))),
                  SizedBox(
                    width: 90,
                    child: GlassBar(byDay[d]!.where((t) => t.done).length / byDay[d]!.length, height: 6, colors: [AppColors.green, AppColors.cyan]),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 44,
                    child: Text('${byDay[d]!.where((t) => t.done).length}/${byDay[d]!.length}', style: T.sub, textAlign: TextAlign.right),
                  ),
                ]),
              ),
            ),
          if (days.length > historyShown)
            TextButton(
              onPressed: () => setState(() => historyShown += 60),
              child: Text('Show more (${days.length - historyShown} older days)', style: T.small.copyWith(color: AppColors.cyan)),
            ),
        ]),
      ),
    ];
  }
}

/// Life tools, for the search box.
List<(String, String, IconData, Color Function(), Widget Function())> get lifeTools => _TasksPageState._allTools;
