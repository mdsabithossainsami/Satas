import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

const _kinds = ['plan', 'someday', 'memory'];
const _kindNames = ['Plans', 'Someday', 'Memories'];
const _kindHints = [
  'Bigger goals with a target date: a trip, a course, saving for something.',
  'Things to do one day, no date needed: books, places, ideas.',
  'Moments you want to remember, with the date they happened.',
];

/// Plans with dates, someday ideas, and memories.
class PlansPage extends StatefulWidget {
  const PlansPage({super.key});
  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  final store = JsonList('plans');
  int tab = 0;
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    store.load().then((_) => mounted ? setState(() => loaded = true) : null);
  }

  Color get _color => [AppColors.cyan, AppColors.violet, AppColors.pink][tab];
  IconData _icon(int t) => [Icons.flag_rounded, Icons.lightbulb_rounded, Icons.favorite_rounded][t];

  Future<void> _edit([Json? item]) async {
    final title = TextEditingController(text: '${item?['title'] ?? ''}');
    final note = TextEditingController(text: '${item?['note'] ?? ''}');
    var kind = item == null ? tab : _kinds.indexOf('${item['kind']}').clamp(0, 2);
    DateTime? date = DateTime.tryParse('${item?['date'] ?? ''}') ?? (kind == 1 ? null : DateTime.now());
    final res = await glassSheet<String>(context, (ctx) => StatefulBuilder(
          builder: (ctx, setS) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(item == null ? 'Add' : 'Edit', style: T.big.copyWith(fontSize: 22)),
              const SizedBox(height: 12),
              Segmented(options: _kindNames, selected: kind, onChanged: (i) => setS(() => kind = i)),
              const SizedBox(height: 12),
              TextField(enableIMEPersonalizedLearning: false, controller: title, autofocus: item == null, style: T.title, textCapitalization: TextCapitalization.sentences, decoration: glassInput('Title')),
              const SizedBox(height: 10),
              TextField(enableIMEPersonalizedLearning: false, 
                controller: note,
                style: T.body,
                minLines: 2,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: glassInput(kind == 2 ? 'What happened? Who was there?' : 'Details (optional)'),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: GlassButton(date == null ? (kind == 2 ? 'Pick the date' : 'No date') : niceDate(date!, year: true),
                      icon: Icons.event_rounded, primary: false, onPressed: () async {
                    final d = await pickDate(ctx, date ?? DateTime.now());
                    if (d != null) setS(() => date = d);
                  }),
                ),
                if (date != null && kind != 2) ...[
                  const SizedBox(width: 8),
                  IconButton(onPressed: () => setS(() => date = null), icon: Icon(Icons.close_rounded, color: AppColors.sub)),
                ],
              ]),
              const SizedBox(height: 16),
              Row(children: [
                if (item != null) ...[
                  Expanded(child: GlassButton('Delete', primary: false, icon: Icons.delete_outline_rounded, onPressed: () => Navigator.pop(ctx, 'delete'))),
                  const SizedBox(width: 10),
                ],
                Expanded(child: GlassButton('Save', icon: Icons.check_rounded, onPressed: () => Navigator.pop(ctx, 'save'))),
              ]),
            ]),
          ),
        ));
    if (res == 'delete' && item != null) {
      if (!mounted || !await confirmDelete(context, '"${item['title']}"')) return;
      setState(() => store.items.remove(item));
    } else if (res == 'save' && title.text.trim().isNotEmpty) {
      final j = {
        'id': item?['id'] ?? newId(),
        'kind': _kinds[kind],
        'title': title.text.trim(),
        'note': note.text.trim(),
        'date': date == null ? null : dKey(date!),
        'done': item?['done'] == true,
        'created': item?['created'] ?? DateTime.now().millisecondsSinceEpoch,
      };
      setState(() {
        if (item != null) store.items.remove(item);
        store.items.add(j);
        tab = kind;
      });
    } else {
      return;
    }
    store.save();
  }

  @override
  Widget build(BuildContext context) {
    final list = store.items.where((i) => i['kind'] == _kinds[tab]).toList()
      ..sort((a, b) {
        if (tab == 2) return '${b['date']}'.compareTo('${a['date']}'); // newest memory first
        final d = (a['done'] == true ? 1 : 0) - (b['done'] == true ? 1 : 0);
        if (d != 0) return d;
        return '${a['date'] ?? '9999'}'.compareTo('${b['date'] ?? '9999'}');
      });
    final open = list.where((i) => i['done'] != true).length;
    return GlassPage(
      title: 'Plans & memories',
      subtitle: 'Goals, someday ideas and moments to keep',
      back: true,
      actions: [IconButton(tooltip: 'Add', onPressed: _edit, icon: Icon(Icons.add_rounded, color: AppColors.text))],
      children: [
        Segmented(options: _kindNames, selected: tab, onChanged: (i) => setState(() => tab = i)),
        ToolHeader(_icon(tab), _color, tab == 2 ? '${list.length} memories' : '$open open • ${list.length - open} done', _kindHints[tab]),
        GlassButton('Add to ${_kindNames[tab].toLowerCase()}', icon: Icons.add_rounded, expand: true, onPressed: _edit),
        if (loaded && list.isEmpty) EmptyHint(_icon(tab), 'Nothing here yet', 'Tap the button above to add your first one.'),
        for (final i in list) _tile(i),
      ],
    );
  }

  Widget _tile(Json i) {
    final d = DateTime.tryParse('${i['date'] ?? ''}');
    final done = i['done'] == true;
    final daysTo = d == null ? null : dayOnly(d).difference(dayOnly(DateTime.now())).inDays;
    return Glass(
      onTap: () => _edit(i),
      padding: const EdgeInsets.fromLTRB(10, 12, 16, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (tab != 2)
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {
              setState(() => i['done'] = !done);
              store.save();
            },
            icon: Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: done ? AppColors.green : AppColors.sub),
          )
        else
          Padding(padding: const EdgeInsets.fromLTRB(6, 4, 10, 0), child: Icon(Icons.favorite_rounded, color: AppColors.pink, size: 22)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${i['title']}',
                  style: T.title.copyWith(color: done ? AppColors.faint : null, decoration: done ? TextDecoration.lineThrough : null, decorationColor: AppColors.faint)),
              if ('${i['note']}'.isNotEmpty) Text('${i['note']}', style: T.small, maxLines: 3, overflow: TextOverflow.ellipsis),
              if (d != null) ...[
                const SizedBox(height: 6),
                Pill(
                  tab == 2
                      ? '${niceDate(d, year: true)}${daysTo! < -364 ? ' • ${(-daysTo / 365).floor()} years ago' : ''}'
                      : done
                          ? niceDate(d, year: true)
                          : daysTo! < 0
                              ? '${niceDate(d)} • ${-daysTo} days late'
                              : daysTo == 0
                                  ? 'Today'
                                  : '${niceDate(d)} • in $daysTo days',
                  tab == 2 ? AppColors.pink : (daysTo! < 0 && !done ? AppColors.red : AppColors.cyan),
                  icon: Icons.event_rounded,
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}
