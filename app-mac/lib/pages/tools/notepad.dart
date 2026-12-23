import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

const _noteColors = [null, 0xFF22D3EE, 0xFFA78BFA, 0xFFF472B6, 0xFFFBBF24, 0xFF34D399, 0xFFF87171];

/// Simple notes: pin, colour, search. Everything stays on the phone.
class NotepadPage extends StatefulWidget {
  const NotepadPage({super.key});
  @override
  State<NotepadPage> createState() => _NotepadPageState();
}

class _NotepadPageState extends State<NotepadPage> {
  final store = JsonList('notes');
  String query = '';
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    store.load().then((_) => mounted ? setState(() => loaded = true) : null);
  }

  Future<void> _open([Json? note]) async {
    final res = await SubPage.open<Json?>(context, _NoteEditor(note: note));
    if (res == null) return;
    setState(() {
      store.items.removeWhere((n) => n['id'] == res['id']);
      if (res['delete'] != true && ('${res['title']}'.trim().isNotEmpty || '${res['body']}'.trim().isNotEmpty)) store.items.add(res);
    });
    store.save();
  }

  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    final list = store.items.where((n) => q.isEmpty || '${n['title']} ${n['body']}'.toLowerCase().contains(q)).toList()
      ..sort((a, b) {
        final p = (b['pinned'] == true ? 1 : 0) - (a['pinned'] == true ? 1 : 0);
        return p != 0 ? p : ((b['updated'] as num?) ?? 0).compareTo((a['updated'] as num?) ?? 0);
      });
    return GlassPage(
      title: 'Notepad',
      subtitle: '${store.items.length} notes • saved only on this Mac',
      back: true,
      actions: [IconButton(tooltip: 'New note', onPressed: _open, icon: Icon(Icons.add_rounded, color: AppColors.text))],
      children: [
        TextField(enableIMEPersonalizedLearning: false, 
          style: T.body,
          onChanged: (v) => setState(() => query = v),
          decoration: glassInput('Search notes', icon: Icons.search_rounded),
        ),
        GlassButton('New note', icon: Icons.edit_note_rounded, expand: true, onPressed: _open),
        if (loaded && list.isEmpty)
          EmptyHint(Icons.sticky_note_2_rounded, query.isEmpty ? 'No notes yet' : 'Nothing found',
              query.isEmpty ? 'Write ideas, lists, anything. Long-press a note to pin it.' : 'Try another word.'),
        for (final n in list) _tile(n),
      ],
    );
  }

  Widget _tile(Json n) {
    final c = n['color'] == null ? null : Color((n['color'] as num).toInt());
    final t = DateTime.fromMillisecondsSinceEpoch(((n['updated'] as num?) ?? 0).toInt());
    return GestureDetector(
      onLongPress: () {
        setState(() => n['pinned'] = n['pinned'] != true);
        store.save();
        toast(context, n['pinned'] == true ? 'Pinned' : 'Unpinned');
      },
      child: Glass(
        tint: c,
        onTap: () => _open(n),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${n['title']}'.trim().isEmpty ? 'Untitled' : '${n['title']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (n['pinned'] == true) Icon(Icons.push_pin_rounded, size: 16, color: c ?? AppColors.cyan),
          ]),
          if ('${n['body']}'.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${n['body']}', style: T.sub, maxLines: 4, overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: 6),
          Text(niceDate(t), style: T.small),
        ]),
      ),
    );
  }
}

class _NoteEditor extends StatefulWidget {
  final Json? note;
  const _NoteEditor({this.note});
  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final title = TextEditingController(text: '${widget.note?['title'] ?? ''}');
  late final body = TextEditingController(text: '${widget.note?['body'] ?? ''}');
  late int? color = (widget.note?['color'] as num?)?.toInt();
  late bool pinned = widget.note?['pinned'] == true;
  late final String id = '${widget.note?['id'] ?? newId()}';

  Json _result() => {
        'id': id,
        'title': title.text,
        'body': body.text,
        'color': color,
        'pinned': pinned,
        'updated': (title.text != '${widget.note?['title'] ?? ''}' || body.text != '${widget.note?['body'] ?? ''}')
            ? DateTime.now().millisecondsSinceEpoch
            : (widget.note?['updated'] ?? DateTime.now().millisecondsSinceEpoch),
      };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) Navigator.of(context).pop(_result());
      },
      child: SafeArea(
            child: Column(children: [
              Row(children: [
                IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: Icon(Icons.arrow_back_rounded, color: AppColors.text)),
                const Spacer(),
                IconButton(
                  tooltip: pinned ? 'Unpin' : 'Pin',
                  onPressed: () => setState(() => pinned = !pinned),
                  icon: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, color: pinned ? AppColors.cyan : AppColors.sub),
                ),
                IconButton(
                  tooltip: 'Copy',
                  onPressed: () => copyText(context, '${title.text}\n\n${body.text}'.trim()),
                  icon: Icon(Icons.copy_rounded, color: AppColors.sub),
                ),
                if (widget.note != null)
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () async {
                      if (await confirmDelete(context, 'this note') && context.mounted) Navigator.of(context).pop({'id': id, 'delete': true});
                    },
                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                  ),
              ]),
              SizedBox(
                height: 40,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                  for (final c in _noteColors)
                    GestureDetector(
                      onTap: () => setState(() => color = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        margin: const EdgeInsets.only(right: 10, top: 6, bottom: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c == null ? Colors.white.withValues(alpha: 0.1) : Color(c),
                          border: Border.all(color: color == c ? Colors.white : Colors.transparent, width: 2),
                        ),
                        child: c == null ? Icon(Icons.format_color_reset_rounded, size: 15, color: AppColors.sub) : null,
                      ),
                    ),
                ]),
              ),
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
                  TextField(enableIMEPersonalizedLearning: false, 
                    controller: title,
                    style: T.big.copyWith(fontSize: 24),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(hintText: 'Title', hintStyle: T.big.copyWith(fontSize: 24, color: AppColors.faint), border: InputBorder.none),
                  ),
                  TextField(enableIMEPersonalizedLearning: false, 
                    controller: body,
                    autofocus: widget.note == null,
                    style: T.body.copyWith(fontSize: 16, height: 1.5),
                    maxLines: null,
                    minLines: 12,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(hintText: 'Write something…', hintStyle: T.sub, border: InputBorder.none),
                  ),
                ]),
              ),
            ]),
      ),
    );
  }
}
