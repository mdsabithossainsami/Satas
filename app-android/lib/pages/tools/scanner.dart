import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

/// Document scanner: finds the page edges, makes the paper white and saves PDF, JPG, Word or PowerPoint.
class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  static const looks = [('clean', 'Clean'), ('bw', 'Black & white'), ('photo', 'Original')];
  final docs = JsonList('scans');
  bool ready = false, busy = false;

  @override
  void initState() {
    super.initState();
    docs.load().then((_) => mounted ? setState(() => ready = true) : null);
  }

  Future<void> _scan([Json? into]) async {
    PhoneApi.onExternal?.call();
    setState(() => busy = true);
    try {
      final p = (await PhoneApi.call<List>('docScan'))?.cast<String>() ?? [];
      if (p.isNotEmpty) {
        final now = DateTime.now();
        final d = into ?? {'id': newId(), 'name': 'Scan ${now.day} ${monthsShort[now.month - 1]} ${now.hour}.${now.minute.toString().padLeft(2, '0')}', 'look': 'clean', 'at': now.millisecondsSinceEpoch, 'pages': <String>[]};
        d['pages'] = [...(d['pages'] as List), ...p];
        if (into == null) docs.items.insert(0, d);
        await docs.save();
        if (mounted && into == null) _open(d);
      }
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  void _open(Json d) => SubPage.open(context, _DocPage(d, docs, () => _scan(d))).then((_) => mounted ? setState(() {}) : null);

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Scanner',
        subtitle: 'Everything happens on this phone',
        back: true,
        children: [
          Glass(
            tint: AppColors.cyan,
            padding: const EdgeInsets.all(22),
            child: Column(children: [
              Icon(Icons.document_scanner_rounded, size: 54, color: AppColors.cyan),
              const SizedBox(height: 12),
              const Text('Point at the paper. The edges are found by themselves, and shadows are removed.', style: T.sub, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              GlassButton('Scan pages', icon: Icons.photo_camera_rounded, expand: true, busy: busy, onPressed: _scan),
            ]),
          ),
          if (docs.items.isNotEmpty) const SectionLabel('Scans'),
          for (final d in docs.items)
            Glass(
              onTap: () => _open(d),
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                ScanThumb('${(d['pages'] as List).firstOrNull}|${d['look']}', width: 52, height: 68),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d['name']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${(d['pages'] as List).length} pages · ${niceDate(DateTime.fromMillisecondsSinceEpoch((d['at'] as num).toInt()))}', style: T.small),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
              ]),
            ),
          if (ready && docs.items.isEmpty) const EmptyHint(Icons.description_rounded, 'No scans yet', 'Your scans stay here until you delete them.'),
        ],
      );
}

class ScanThumb extends StatelessWidget {
  static final _cache = <String, Future<Uint8List?>>{};
  final String page; // file|look
  final double width, height;
  final int px;
  const ScanThumb(this.page, {super.key, required this.width, required this.height, this.px = 420});

  @override
  Widget build(BuildContext context) {
    if (_cache.length > 60) _cache.remove(_cache.keys.first);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: width,
        height: height,
        color: Colors.white.withValues(alpha: 0.08),
        child: FutureBuilder<Uint8List?>(
          future: _cache.putIfAbsent('$page@$px', () => PhoneApi.call<Uint8List>('docThumb', {'path': page, 'size': px}).catchError((_) => null)),
          builder: (_, s) => s.data == null ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : Image.memory(s.data!, fit: BoxFit.contain, gaplessPlayback: true),
        ),
      ),
    );
  }
}

class _DocPage extends StatefulWidget {
  final Json d;
  final JsonList docs;
  final Future<void> Function() more;
  const _DocPage(this.d, this.docs, this.more);
  @override
  State<_DocPage> createState() => _DocPageState();
}

class _DocPageState extends State<_DocPage> {
  static const formats = [('pdf', 'PDF', Icons.picture_as_pdf_rounded), ('jpg', 'JPG', Icons.image_rounded), ('docx', 'Word', Icons.description_rounded), ('pptx', 'PowerPoint', Icons.slideshow_rounded)];
  late final name = TextEditingController(text: '${widget.d['name']}');
  String format = 'pdf';
  bool ocr = false;
  String? busy;

  List<String> get pages => (widget.d['pages'] as List).cast<String>();
  String get look => '${widget.d['look']}';

  @override
  void dispose() {
    widget.d['name'] = name.text.trim().isEmpty ? 'Scan' : name.text.trim();
    if (widget.docs.items.contains(widget.d)) widget.docs.save();
    name.dispose();
    super.dispose();
  }

  Future<void> _do(String what, Future<void> Function() f) async {
    if (busy != null) return;
    setState(() => busy = what);
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => busy = null);
  }

  void _set(List<String> p) {
    setState(() => widget.d['pages'] = p);
    widget.docs.save();
  }

  @override
  Widget build(BuildContext context) => GlassPage(
        title: '${pages.length} page${pages.length == 1 ? '' : 's'}',
        subtitle: 'Hold a page and drag to change the order',
        back: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
            onPressed: () async {
              if (!await confirmDelete(context, 'this scan')) return;
              await PhoneApi.call('docDrop', {'pages': pages});
              widget.docs.items.remove(widget.d);
              await widget.docs.save();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
        children: [
          TextField(controller: name, style: T.title, decoration: glassInput('File name')),
          SizedBox(
            height: 250,
            child: ReorderableListView(
              scrollDirection: Axis.horizontal,
              proxyDecorator: (c, _, _) => Material(color: Colors.transparent, child: c),
              onReorderItem: (a, b) {
                final p = [...pages];
                final x = p.removeAt(a);
                _set(p..insert(b, x));
              },
              children: [
                for (var i = 0; i < pages.length; i++)
                  Padding(
                    key: ValueKey(pages[i]),
                    padding: const EdgeInsets.only(right: 10),
                    child: Stack(children: [
                      GestureDetector(
                        onTap: () => SubPage.open(context, _Zoom('${pages[i]}|$look')),
                        child: ScanThumb('${pages[i]}|$look', width: 178, height: 250, px: 700),
                      ),
                      Positioned(left: 8, top: 8, child: CircleAvatar(radius: 13, backgroundColor: Colors.black54, child: Text('${i + 1}', style: T.small.copyWith(color: Colors.white)))),
                      if (pages.length > 1)
                        Positioned(
                          right: 2,
                          top: 2,
                          child: IconButton(
                            style: IconButton.styleFrom(backgroundColor: Colors.black45),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close_rounded, size: 18, color: Colors.white),
                            onPressed: () async {
                              if (!await confirmDelete(context, 'page ${i + 1}')) return;
                              await PhoneApi.call('docDrop', {'pages': [pages[i]]});
                              _set([...pages]..removeAt(i));
                            },
                          ),
                        ),
                    ]),
                  ),
              ],
            ),
          ),
          Segmented(
            options: [for (final l in _ScannerPageState.looks) l.$2],
            selected: _ScannerPageState.looks.indexWhere((l) => l.$1 == look).clamp(0, 2),
            onChanged: (i) {
              setState(() => widget.d['look'] = _ScannerPageState.looks[i].$1);
              widget.docs.save();
            },
          ),
          Row(children: [
            Expanded(
              child: GlassButton('Add pages', icon: Icons.add_a_photo_rounded, primary: false, onPressed: () async {
                await widget.more();
                if (mounted) setState(() {});
              }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton('Read text', icon: Icons.text_snippet_rounded, primary: false, busy: busy == 'text', onPressed: () => _do('text', () async {
                    final t = await PhoneApi.call<String>('docText', {'pages': pages, 'look': look}) ?? '';
                    if (!context.mounted) return;
                    if (t.isEmpty) return toast(context, 'No English text was found');
                    glassSheet<void>(
                      context,
                      (x) => Column(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: SingleChildScrollView(child: SelectableText(t, style: T.body))),
                        const SizedBox(height: 12),
                        GlassButton('Copy all', icon: Icons.copy_rounded, expand: true, onPressed: () => copyText(x, t)),
                      ]),
                    );
                  })),
            ),
          ]),
          const SectionLabel('Save as'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in formats) ChoiceChip(avatar: Icon(f.$3, size: 17), showCheckmark: false, label: Text(f.$2), selected: format == f.$1, onSelected: (_) => setState(() => format = f.$1)),
          ]),
          if (format == 'docx')
            Glass(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(children: [
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Make the text editable', style: T.title),
                    Text('English only. The layout is lost. Off: each page is a sharp picture.', style: T.small),
                  ]),
                ),
                Switch(value: ocr, onChanged: (v) => setState(() => ocr = v)),
              ]),
            ),
          GlassButton('Save in full quality', icon: Icons.save_alt_rounded, expand: true, busy: busy == 'save', onPressed: () => _do('save', () async {
                final r = await PhoneApi.call<String>('docSave', {'pages': pages, 'name': name.text, 'format': format, 'look': look, 'ocr': ocr});
                if (context.mounted) toast(context, 'Saved to Download/Satas: $r');
              })),
        ],
      );
}

class _Zoom extends StatelessWidget {
  final String page;
  const _Zoom(this.page);
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => Navigator.pop(context),
        child: InteractiveViewer(maxScale: 8, child: Center(child: ScanThumb(page, width: MediaQuery.sizeOf(context).width, height: MediaQuery.sizeOf(context).height * 0.9, px: 2600))),
      );
}
