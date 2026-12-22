import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

/// Class routine, exam countdown, CGPA and notes with pictures and PDFs, all sorted by subject.
class StudyPage extends StatefulWidget {
  const StudyPage({super.key});
  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  static const _tones = [Color(0xFF5BC8FF), Color(0xFFA78BFA), Color(0xFFFF8AC2), AppColors.green, AppColors.amber, AppColors.orange, Color(0xFF7DD3C0), AppColors.red];
  // the University Grants Commission scale used by universities in Bangladesh
  static const grades = <(String, double)>[('A+', 4), ('A', 3.75), ('A-', 3.5), ('B+', 3.25), ('B', 3), ('B-', 2.75), ('C+', 2.5), ('C', 2.25), ('D', 2), ('F', 0)];

  final classes = JsonList('study_classes'), exams = JsonList('study_exams'), terms = JsonList('study_terms'), notes = JsonList('study_notes');
  int tab = 0, day = DateTime.now().weekday;
  String subject = '', q = '';
  double? target, moreCredits;
  bool ready = false;

  @override
  void initState() {
    super.initState();
    Future.wait([classes.load(), exams.load(), terms.load(), notes.load()]).then((_) => mounted ? setState(() => ready = true) : null);
  }

  List<String> get subjects => {
        for (final l in [classes, exams, notes])
          for (final e in l.items)
            if ('${e['sub'] ?? ''}'.isNotEmpty) '${e['sub']}',
      }.toList()
        ..sort();
  Color _tone(String s) => _tones[s.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0xFFFF) % _tones.length];
  static int _min(dynamic v) => (v as num? ?? 0).toInt();
  String _time(int m) => TimeOfDay(hour: m ~/ 60 % 24, minute: m % 60).format(context);
  DateTime _examAt(Json e) => (DateTime.tryParse('${e['date']}') ?? DateTime.now()).add(Duration(minutes: _min(e['time'])));

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Study',
        subtitle: 'Routine, exams, CGPA and notes',
        back: true,
        children: [
          Segmented(options: const ['Routine', 'Exams', 'CGPA', 'Notes'], selected: tab, onChanged: (i) => setState(() => tab = i)),
          if (!ready) const Padding(padding: EdgeInsets.all(50), child: Center(child: CircularProgressIndicator())) else ...[_routine, _exams, _cgpa, _notes][tab](),
        ],
      );

  // ---------------- routine ----------------

  List<Json> _on(int d) => classes.items.where((c) => c['day'] == d).toList()..sort((a, b) => _min(a['from']).compareTo(_min(b['from'])));

  List<Widget> _routine() {
    final now = DateTime.now(), m = now.hour * 60 + now.minute, today = _on(now.weekday);
    final cur = today.where((c) => _min(c['from']) <= m && m < _min(c['to'])).firstOrNull;
    var next = today.where((c) => _min(c['from']) > m).firstOrNull;
    var ahead = 0;
    while (next == null && ahead < 7 && classes.items.isNotEmpty) {
      ahead++;
      next = _on((now.weekday - 1 + ahead) % 7 + 1).firstOrNull;
    }
    final l = _on(day);
    return [
      if (cur != null || next != null)
        Glass(
          tint: _tone('${(cur ?? next)!['sub']}'),
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cur != null ? 'NOW' : 'NEXT CLASS', style: T.label),
            const SizedBox(height: 4),
            Text('${(cur ?? next)!['sub']}', style: T.big),
            Text(_where((cur ?? next)!), style: T.sub),
            const SizedBox(height: 10),
            if (cur != null) ...[
              GlassBar(((m - _min(cur['from'])) / (_min(cur['to']) - _min(cur['from'])).clamp(1, 1440)).toDouble()),
              const SizedBox(height: 6),
              Text('${_min(cur['to']) - m} min left${next != null && ahead == 0 ? ' · then ${next['sub']} at ${_time(_min(next['from']))}' : ''}', style: T.small),
            ] else
              Text(ahead == 0 ? 'Starts in ${_span(_min(next!['from']) - m)}' : '${ahead == 1 ? 'Tomorrow' : weekdaysShort[(now.weekday - 1 + ahead) % 7]} at ${_time(_min(next!['from']))}', style: T.small),
          ]),
        ),
      Row(children: [
        for (var d = 0; d < 7; d++) // the week starts on Saturday
          Expanded(child: _dayChip((d + 5) % 7 + 1, now.weekday)),
      ]),
      if (l.isEmpty) EmptyHint(Icons.event_available_rounded, 'No class on ${weekdaysShort[day - 1]}', 'Add your classes once, they repeat every week.'),
      for (final c in l)
        Glass(
          onTap: () => _editClass(c),
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(width: 5, height: 46, decoration: BoxDecoration(color: _tone('${c['sub']}'), borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            SizedBox(
              width: 78,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_time(_min(c['from'])), style: T.body), Text(_time(_min(c['to'])), style: T.small)]),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${c['sub']}', style: T.title),
                if (_where(c).isNotEmpty) Text(_where(c), style: T.small),
              ]),
            ),
          ]),
        ),
      GlassButton('Add a class', icon: Icons.add_rounded, expand: true, onPressed: () => _editClass(null)),
    ];
  }

  String _where(Json c) => [if ('${c['room'] ?? ''}'.isNotEmpty) 'Room ${c['room']}', if ('${c['who'] ?? ''}'.isNotEmpty) '${c['who']}'].join(' · ');
  String _span(int m) => m >= 60 ? '${m ~/ 60} h ${m % 60} min' : '$m min';

  Widget _dayChip(int d, int today) => GestureDetector(
        onTap: () => setState(() => day = d),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          margin: const EdgeInsets.symmetric(horizontal: 2.5),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: d == day ? AppColors.cyan.withValues(alpha: 0.28) : Colors.white.withValues(alpha: 0.05),
            border: Border.all(color: d == today ? AppColors.cyan : Colors.transparent),
          ),
          child: Column(children: [Text(weekdaysShort[d - 1], style: T.small.copyWith(color: AppColors.text)), Text('${_on(d).length}', style: T.small)]),
        ),
      );

  Widget _subjectField(TextEditingController c, void Function(void Function()) set) => Column(children: [
        TextField(controller: c, style: T.body, textCapitalization: TextCapitalization.words, decoration: glassInput('Subject', icon: Icons.menu_book_rounded)),
        if (subjects.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final s in subjects) Padding(padding: const EdgeInsets.only(right: 6, top: 6), child: ActionChip(label: Text(s, style: T.small), onPressed: () => set(() => c.text = s))),
            ]),
          ),
      ]);

  Future<void> _editClass(Json? old) async {
    final sub = TextEditingController(text: '${old?['sub'] ?? ''}'), room = TextEditingController(text: '${old?['room'] ?? ''}'), who = TextEditingController(text: '${old?['who'] ?? ''}');
    var from = old == null ? 9 * 60 : _min(old['from']), to = old == null ? 10 * 60 + 30 : _min(old['to']);
    final days = {old == null ? day : _min(old['day'])};
    await glassSheet<void>(
      context,
      (x) => StatefulBuilder(builder: (x, set) {
        Future<void> pick(bool first) async {
          final v = first ? from : to;
          final t = await showTimePicker(context: x, initialTime: TimeOfDay(hour: v ~/ 60 % 24, minute: v % 60));
          if (t == null) return;
          set(() {
            final n = t.hour * 60 + t.minute;
            if (first) {
              to = (n + (to - from).clamp(10, 600)).clamp(0, 1439);
              from = n;
            } else {
              to = n;
            }
          });
        }

        return SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(old == null ? 'Add a class' : 'Edit class', style: T.num),
            const SizedBox(height: 14),
            _subjectField(sub, set),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: GlassButton(_time(from), icon: Icons.play_arrow_rounded, primary: false, onPressed: () => pick(true))),
              const SizedBox(width: 8),
              Expanded(child: GlassButton(_time(to), icon: Icons.stop_rounded, primary: false, onPressed: () => pick(false))),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 6, children: [
              for (var d = 0; d < 7; d++)
                () {
                  final w = (d + 5) % 7 + 1;
                  return FilterChip(
                    showCheckmark: false,
                    label: Text(weekdaysShort[w - 1]),
                    selected: days.contains(w),
                    onSelected: (v) => set(() {
                      if (old != null) days.clear();
                      v || old != null ? days.add(w) : days.remove(w);
                    }),
                  );
                }(),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: room, style: T.body, decoration: glassInput('Room'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: who, style: T.body, decoration: glassInput('Teacher'))),
            ]),
            const SizedBox(height: 16),
            _buttons(x, old, 'class', classes, () {
              if (sub.text.trim().isEmpty || days.isEmpty) return 'Type a subject and choose a day';
              if (to <= from) return 'The end must be after the start';
              final b = {'sub': sub.text.trim(), 'from': from, 'to': to, 'room': room.text.trim(), 'who': who.text.trim()};
              if (old != null) {
                old.addAll({...b, 'day': days.first});
              } else {
                for (final d in days) {
                  classes.items.add({...b, 'id': '${newId()}$d', 'day': d});
                }
                day = days.contains(day) ? day : days.first;
              }
              return null;
            }),
          ]),
        );
      }),
    );
  }

  /// Save and delete, the same for every editor here. [save] gives back what is wrong, or null.
  Widget _buttons(BuildContext x, Json? old, String what, JsonList list, String? Function() save, {Future<void> Function()? gone}) => Row(children: [
        if (old != null)
          IconButton(
            onPressed: () async {
              if (!await confirmDelete(x, 'this $what')) return;
              await gone?.call();
              list.items.remove(old);
              await list.save();
              if (x.mounted) Navigator.pop(x);
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
          ),
        Expanded(
          child: GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () {
            final e = save();
            if (e != null) return toast(x, e);
            list.save();
            Navigator.pop(x);
            if (mounted) setState(() {});
          }),
        ),
      ]);

  // ---------------- exams ----------------

  List<Widget> _exams() {
    final now = DateTime.now();
    final l = [...exams.items]..sort((a, b) => _examAt(a).compareTo(_examAt(b)));
    final next = l.where((e) => _examAt(e).isAfter(now)).toList(), past = l.where((e) => !_examAt(e).isAfter(now)).toList().reversed.toList();
    Widget tile(Json e, bool done) {
      final at = _examAt(e), left = dayOnly(at).difference(dayOnly(now)).inDays;
      final c = done ? AppColors.faint : left <= 2 ? AppColors.red : left <= 7 ? AppColors.amber : _tone('${e['sub']}');
      return Glass(
        onTap: () => _editExam(e),
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          SizedBox(
            width: 58,
            child: Column(children: [
              Text(done ? '✓' : left == 0 ? '${at.difference(now).inHours}' : '$left', style: T.big.copyWith(color: c)),
              Text(done ? 'done' : left == 0 ? 'hours' : left == 1 ? 'day' : 'days', style: T.small),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${e['sub']}', style: T.title),
              Text('${'${e['kind'] ?? ''}'.isEmpty ? '' : '${e['kind']} · '}${niceDate(at)} ${_time(_min(e['time']))}${'${e['room'] ?? ''}'.isEmpty ? '' : ' · Room ${e['room']}'}', style: T.small),
              if ('${e['note'] ?? ''}'.isNotEmpty) Text('${e['note']}', style: T.sub, maxLines: 3, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      );
    }

    return [
      if (next.isNotEmpty)
        Glass(
          tint: _tone('${next.first['sub']}'),
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('NEXT EXAM', style: T.label),
            const SizedBox(height: 4),
            Text('${next.first['sub']}', style: T.big),
            const SizedBox(height: 6),
            Text(() {
              final d = _examAt(next.first).difference(now);
              return '${d.inDays} days ${d.inHours % 24} hours left';
            }(), style: T.sub),
            if (next.length > 1) Text('${next.length} exams to go', style: T.small),
          ]),
        )
      else
        const EmptyHint(Icons.school_rounded, 'No exam coming', 'Add an exam to see how many days are left.'),
      for (final e in next) tile(e, false),
      GlassButton('Add an exam', icon: Icons.add_rounded, expand: true, onPressed: () => _editExam(null)),
      if (past.isNotEmpty) ...[const SectionLabel('Finished'), for (final e in past) tile(e, true)],
    ];
  }

  Future<void> _editExam(Json? old) async {
    final sub = TextEditingController(text: '${old?['sub'] ?? ''}'), room = TextEditingController(text: '${old?['room'] ?? ''}'), note = TextEditingController(text: '${old?['note'] ?? ''}');
    var date = old == null ? dayOnly(DateTime.now()).add(const Duration(days: 7)) : DateTime.tryParse('${old['date']}') ?? DateTime.now();
    var time = old == null ? 10 * 60 : _min(old['time']);
    var kind = '${old?['kind'] ?? 'Mid'}';
    await glassSheet<void>(
      context,
      (x) => StatefulBuilder(
        builder: (x, set) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(old == null ? 'Add an exam' : 'Edit exam', style: T.num),
            const SizedBox(height: 14),
            _subjectField(sub, set),
            const SizedBox(height: 10),
            Wrap(spacing: 6, children: [for (final k in const ['Class test', 'Mid', 'Final', 'Lab', 'Viva', 'Assignment']) ChoiceChip(label: Text(k), selected: kind == k, onSelected: (_) => set(() => kind = k))]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: GlassButton(niceDate(date), icon: Icons.event_rounded, primary: false, onPressed: () async {
                  final d = await pickDate(x, date);
                  if (d != null) set(() => date = d);
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(_time(time), icon: Icons.schedule_rounded, primary: false, onPressed: () async {
                  final t = await showTimePicker(context: x, initialTime: TimeOfDay(hour: time ~/ 60, minute: time % 60));
                  if (t != null) set(() => time = t.hour * 60 + t.minute);
                }),
              ),
            ]),
            const SizedBox(height: 10),
            TextField(controller: room, style: T.body, decoration: glassInput('Room or seat')),
            const SizedBox(height: 10),
            TextField(controller: note, style: T.body, maxLines: 4, minLines: 2, decoration: glassInput('Syllabus, chapters…')),
            const SizedBox(height: 16),
            _buttons(x, old, 'exam', exams, () {
              if (sub.text.trim().isEmpty) return 'Type a subject';
              final b = {'sub': sub.text.trim(), 'kind': kind, 'date': dKey(date), 'time': time, 'room': room.text.trim(), 'note': note.text.trim()};
              old != null ? old.addAll(b) : exams.items.add({...b, 'id': newId()});
              return null;
            }),
          ]),
        ),
      ),
    );
  }

  // ---------------- CGPA ----------------

  static double _point(Json c) => grades.firstWhere((g) => g.$1 == c['grade'], orElse: () => ('', 0)).$2;
  static (double, double) _sum(Iterable<Json> terms) {
    var cr = 0.0, p = 0.0;
    for (final t in terms) {
      for (final c in asJsonList(t['courses'])) {
        final k = (c['credit'] as num? ?? 0).toDouble();
        cr += k;
        p += k * _point(c);
      }
    }
    return (cr, p);
  }

  List<Widget> _cgpa() {
    final (cr, p) = _sum(terms.items);
    final g = cr == 0 ? 0.0 : p / cr;
    double? need;
    if (target != null && (moreCredits ?? 0) > 0) need = (target! * (cr + moreCredits!) - p) / moreCredits!;
    return [
      Glass(
        tint: AppColors.green,
        padding: const EdgeInsets.all(20),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('CGPA', style: T.label),
              Text(g.toStringAsFixed(2), style: T.hero),
              const SizedBox(height: 4),
              Text('${plainNum(cr)} credits · ${terms.items.length} semester${terms.items.length == 1 ? '' : 's'}', style: T.sub),
            ]),
          ),
          if (terms.items.length > 1)
            SizedBox(
              width: 130,
              child: MiniLine([
                for (final t in terms.items)
                  () {
                    final (c, x) = _sum([t]);
                    return c == 0 ? 0.0 : x / c;
                  }(),
              ], color: AppColors.green, height: 70),
            ),
        ]),
      ),
      for (final t in terms.items)
        () {
          final (c, x) = _sum([t]);
          return Glass(
            onTap: () => _editTerm(t),
            child: Column(children: [
              Row(children: [
                Expanded(child: Text('${t['name']}', style: T.title)),
                Text(c == 0 ? '—' : (x / c).toStringAsFixed(2), style: T.num),
              ]),
              const SizedBox(height: 6),
              for (final k in asJsonList(t['courses'])) KV('${k['name']}  (${plainNum(k['credit'] as num)})', '${k['grade']}'),
            ]),
          );
        }(),
      GlassButton('Add a semester', icon: Icons.add_rounded, expand: true, onPressed: () => _editTerm(null)),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.flag_rounded, AppColors.amber, 'What do I need?', subtitle: 'The GPA needed to reach your goal'),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(style: T.body, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: glassInput('Goal CGPA'), onChanged: (v) => setState(() => target = parseNum(v)))),
            const SizedBox(width: 8),
            Expanded(child: TextField(style: T.body, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: glassInput('Credits left'), onChanged: (v) => setState(() => moreCredits = parseNum(v)))),
          ]),
          if (need != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(need > 4 ? 'Not possible with these credits: it would need ${need.toStringAsFixed(2)}.' : need <= 0 ? 'You already have it.' : 'You need a GPA of ${need.toStringAsFixed(2)} in the credits left.', style: T.body.copyWith(color: need > 4 ? AppColors.red : AppColors.green)),
            ),
        ]),
      ),
      const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Grade points: A+ 4.00, A 3.75, A- 3.50, B+ 3.25, B 3.00, B- 2.75, C+ 2.50, C 2.25, D 2.00, F 0. Every course listed here counts, so for a retake keep only the result your university counts.', style: T.small)),
    ];
  }

  Future<void> _editTerm(Json? old) async {
    final name = TextEditingController(text: '${old?['name'] ?? 'Semester ${terms.items.length + 1}'}');
    final rows = [for (final c in asJsonList(old?['courses'])) (TextEditingController(text: '${c['name']}'), TextEditingController(text: plainNum(c['credit'] as num)), ValueNotifier('${c['grade']}'))];
    void add() => rows.add((TextEditingController(), TextEditingController(text: '3'), ValueNotifier('A')));
    if (rows.isEmpty) add();
    await glassSheet<void>(
      context,
      (x) => StatefulBuilder(
        builder: (x, set) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: name, style: T.title, decoration: glassInput('Semester name')),
            const SizedBox(height: 12),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(flex: 5, child: TextField(controller: r.$1, style: T.body, decoration: glassInput('Course'))),
                  const SizedBox(width: 6),
                  Expanded(flex: 2, child: TextField(controller: r.$2, style: T.body, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: glassInput('Cr'))),
                  const SizedBox(width: 6),
                  DropdownButton<String>(
                    value: r.$3.value,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.bg1,
                    items: [for (final g in grades) DropdownMenuItem(value: g.$1, child: Text(g.$1, style: T.body))],
                    onChanged: (v) => set(() => r.$3.value = v ?? 'A'),
                  ),
                  IconButton(visualDensity: VisualDensity.compact, onPressed: () => set(() => rows.remove(r)), icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.faint)),
                ]),
              ),
            TextButton.icon(onPressed: () => set(add), icon: const Icon(Icons.add_rounded), label: const Text('Add a course')),
            const SizedBox(height: 8),
            _buttons(x, old, 'semester', terms, () {
              final l = <Json>[];
              for (final r in rows) {
                final c = parseNum(r.$2.text);
                if (r.$1.text.trim().isEmpty && rows.length > 1) continue;
                if (c == null || c <= 0) return 'Type the credits of every course';
                l.add({'name': r.$1.text.trim().isEmpty ? 'Course' : r.$1.text.trim(), 'credit': c, 'grade': r.$3.value});
              }
              if (l.isEmpty) return 'Add a course first';
              final b = {'name': name.text.trim().isEmpty ? 'Semester' : name.text.trim(), 'courses': l};
              old != null ? old.addAll(b) : terms.items.add({...b, 'id': newId()});
              return null;
            }),
          ]),
        ),
      ),
    );
  }

  // ---------------- notes ----------------

  List<Widget> _notes() {
    final l = notes.items.where((n) => (subject.isEmpty || n['sub'] == subject) && (q.isEmpty || '${n['title']} ${n['text']} ${n['sub']}'.toLowerCase().contains(q))).toList()
      ..sort((a, b) => (b['at'] as num).compareTo(a['at'] as num));
    return [
      TextField(style: T.body, decoration: glassInput('Search notes', icon: Icons.search_rounded), onChanged: (v) => setState(() => q = v.trim().toLowerCase())),
      if (subjects.isNotEmpty)
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final s in ['', ...subjects])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(s.isEmpty ? 'All (${notes.items.length})' : '$s (${notes.items.where((n) => n['sub'] == s).length})'),
                  selected: subject == s,
                  onSelected: (_) => setState(() => subject = s),
                ),
              ),
          ]),
        ),
      GlassButton('New note', icon: Icons.note_add_rounded, expand: true, onPressed: () => _openNote(null)),
      if (l.isEmpty) const EmptyHint(Icons.folder_copy_rounded, 'No notes here', 'Write text, scan pages, or add pictures and PDFs. They are kept inside Satas.'),
      for (final n in l)
        Glass(
          onTap: () => _openNote(n),
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            if (asJsonList(n['files']).isNotEmpty) NoteThumb('${asJsonList(n['files']).first['file']}', size: 58) else IconBadge(Icons.description_rounded, _tone('${n['sub']}'), size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${n['title']}'.isEmpty ? 'Note' : '${n['title']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                if ('${n['text']}'.isNotEmpty) Text('${n['text']}', style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text('${n['sub']} · ${niceDate(DateTime.fromMillisecondsSinceEpoch((n['at'] as num).toInt()))}${asJsonList(n['files']).isEmpty ? '' : ' · ${asJsonList(n['files']).length} files'}', style: T.small.copyWith(color: _tone('${n['sub']}'))),
              ]),
            ),
          ]),
        ),
    ];
  }

  void _openNote(Json? n) => SubPage.open(context, NotePage(list: notes, note: n, subjects: subjects, subject: subject)).then((_) => mounted ? setState(() {}) : null);
}

/// Small picture of an attached photo, or of a PDF's first page.
class NoteThumb extends StatelessWidget {
  static final _cache = <String, Future<Uint8List?>>{};
  final String file;
  final double size;
  const NoteThumb(this.file, {super.key, this.size = 90});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: size,
          height: size,
          color: Colors.white.withValues(alpha: 0.08),
          child: FutureBuilder<Uint8List?>(
            future: _cache.putIfAbsent(file, () => PhoneApi.call<Uint8List>('noteThumb', {'file': file, 'size': 360}).catchError((_) => null)),
            builder: (_, s) => s.data == null ? const Icon(Icons.insert_drive_file_rounded, color: AppColors.faint) : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
          ),
        ),
      );
}

/// Write a note and attach scans, pictures and PDFs to it. Saves by itself when you go back.
class NotePage extends StatefulWidget {
  final JsonList list;
  final Json? note;
  final List<String> subjects;
  final String subject;
  const NotePage({super.key, required this.list, this.note, required this.subjects, required this.subject});
  @override
  State<NotePage> createState() => _NotePageState();
}

class _NotePageState extends State<NotePage> {
  late final sub = TextEditingController(text: '${widget.note?['sub'] ?? widget.subject}');
  late final title = TextEditingController(text: '${widget.note?['title'] ?? ''}');
  late final text = TextEditingController(text: '${widget.note?['text'] ?? ''}');
  late final List<Json> files = asJsonList(widget.note?['files']);
  late Json? note = widget.note;
  bool gone = false, busy = false;

  @override
  void dispose() {
    _save();
    for (final c in [sub, title, text]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (gone || (title.text.trim().isEmpty && text.text.trim().isEmpty && files.isEmpty)) return;
    final b = {'sub': sub.text.trim().isEmpty ? 'Other' : sub.text.trim(), 'title': title.text.trim(), 'text': text.text.trim(), 'files': files};
    final n = note;
    if (n == null) {
      widget.list.items.add(note = {...b, 'id': newId(), 'at': DateTime.now().millisecondsSinceEpoch});
    } else {
      if ('${[n['sub'], n['title'], n['text'], asJsonList(n['files']).length]}' != '${[b['sub'], b['title'], b['text'], files.length]}') n['at'] = DateTime.now().millisecondsSinceEpoch;
      n.addAll(b);
    }
    widget.list.save();
  }

  Future<void> _add(bool scan) async {
    PhoneApi.onExternal?.call();
    setState(() => busy = true);
    try {
      if (scan) {
        final p = (await PhoneApi.call<List>('docScan'))?.cast<String>() ?? [];
        if (p.isNotEmpty) {
          files.addAll(asJsonList(await PhoneApi.call('noteAdd', {'pages': p})));
          await PhoneApi.call('docDrop', {'pages': p});
        }
      } else {
        files.addAll(asJsonList(await PhoneApi.call('notePick')));
      }
      _save();
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _remove(Json f) async {
    if (!await confirmDelete(context, '“${f['name']}” from this note')) return;
    await PhoneApi.call('noteDelete', {'files': ['${f['file']}']});
    setState(() => files.remove(f));
    _save();
  }

  @override
  Widget build(BuildContext context) => GlassPage(
        title: note == null ? 'New note' : 'Note',
        subtitle: 'Saved by itself',
        back: true,
        actions: [
          if (note != null)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
              onPressed: () async {
                if (!await confirmDelete(context, 'this note and its files')) return;
                await PhoneApi.call('noteDelete', {'files': [for (final f in files) '${f['file']}']});
                gone = true;
                widget.list.items.remove(note);
                await widget.list.save();
                if (context.mounted) Navigator.pop(context);
              },
            ),
        ],
        children: [
          TextField(controller: sub, style: T.body, textCapitalization: TextCapitalization.words, decoration: glassInput('Subject', icon: Icons.menu_book_rounded)),
          if (widget.subjects.isNotEmpty) Wrap(spacing: 6, children: [for (final s in widget.subjects) ActionChip(label: Text(s, style: T.small), onPressed: () => setState(() => sub.text = s))]),
          TextField(controller: title, style: T.title, textCapitalization: TextCapitalization.sentences, decoration: glassInput('Title')),
          TextField(controller: text, style: T.body, maxLines: null, minLines: 6, textCapitalization: TextCapitalization.sentences, decoration: glassInput('Write here…')),
          Row(children: [
            Expanded(child: GlassButton('Scan', icon: Icons.document_scanner_rounded, busy: busy, onPressed: () => _add(true))),
            const SizedBox(width: 10),
            Expanded(child: GlassButton('Picture or PDF', icon: Icons.attach_file_rounded, primary: false, onPressed: () => _add(false))),
          ]),
          if (files.isNotEmpty)
            LayoutBuilder(
              builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
                for (final f in files)
                  GestureDetector(
                    onTap: () => SubPage.open(context, NoteViewer(f)),
                    onLongPress: () => _remove(f),
                    child: SizedBox(
                      width: (c.maxWidth - 20) / 3,
                      child: Column(children: [NoteThumb('${f['file']}', size: (c.maxWidth - 20) / 3), const SizedBox(height: 4), Text('${f['name']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)]),
                    ),
                  ),
              ]),
            ),
          if (files.isNotEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Tap to open, hold to remove.', style: T.small)),
        ],
      );
}

/// Opens a picture or PDF from a note, with zoom.
class NoteViewer extends StatefulWidget {
  final Json f;
  const NoteViewer(this.f, {super.key});
  @override
  State<NoteViewer> createState() => _NoteViewerState();
}

class _NoteViewerState extends State<NoteViewer> {
  final pages = <int, Future<Json>>{};
  int count = 1, at = 0;

  Future<Json> _get(int i) => pages.putIfAbsent(i, () async {
        final r = asJson(await PhoneApi.call('notePage', {'file': '${widget.f['file']}', 'page': i}));
        if (mounted && r['pages'] != count) setState(() => count = r['pages'] as int);
        pages.removeWhere((k, _) => (k - i).abs() > 4); // big pictures, so only the near ones stay
        return r;
      });

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.text)),
            Expanded(child: Text('${widget.f['name']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (count > 1) Text('${at + 1} / $count', style: T.sub),
            IconButton(
              onPressed: () {
                PhoneApi.onExternal?.call();
                PhoneApi.call('noteShare', {'file': '${widget.f['file']}', 'mime': '${widget.f['mime']}'});
              },
              icon: const Icon(Icons.share_rounded, color: AppColors.text),
            ),
          ]),
          Expanded(
            child: PageView.builder(
              scrollDirection: Axis.vertical,
              itemCount: count,
              onPageChanged: (i) => setState(() => at = i),
              itemBuilder: (_, i) => FutureBuilder<Json>(
                future: _get(i),
                builder: (_, s) => s.hasError
                    ? Center(child: Text(errText(s.error!), style: T.sub))
                    : s.data == null
                        ? const Center(child: CircularProgressIndicator())
                        : InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(s.data!['img'] as Uint8List))),
              ),
            ),
          ),
        ]),
      );
}

/// The line under "Study" in Life: what comes next.
Future<String> studyHint() async {
  final now = DateTime.now();
  final l = asJsonList(await Store.json('study_exams')).map((e) => ('${e['sub']}', DateTime.tryParse('${e['date']}'))).where((e) => e.$2 != null && !e.$2!.isBefore(dayOnly(now))).toList()
    ..sort((a, b) => a.$2!.compareTo(b.$2!));
  if (l.isEmpty) return '';
  final d = l.first.$2!.difference(dayOnly(now)).inDays;
  return '${l.first.$1}: ${d == 0 ? 'exam today' : 'exam in $d day${d == 1 ? '' : 's'}'}';
}
