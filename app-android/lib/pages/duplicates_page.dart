import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart' show niceDate;

/// Finds files you have more than once, and photos that look alike. One copy of each is always kept.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});
  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  static const kinds = {'image': ('Photos', Icons.image_rounded), 'video': ('Videos', Icons.movie_rounded), 'audio': ('Audio', Icons.music_note_rounded), 'doc': ('Documents', Icons.description_rounded), 'app': ('APK', Icons.android_rounded), 'zip': ('ZIP', Icons.folder_zip_rounded), 'other': ('Other', Icons.insert_drive_file_rounded)};
  static const sizes = [(0, 'Any size'), (1 << 20, '1 MB+'), (10 << 20, '10 MB+'), (100 << 20, '100 MB+')];
  bool access = true, similar = false, scanning = false, trash = true, working = false;
  List<Json>? groups;
  final pick = <String>{}; // paths to delete
  final fKind = <String>{};
  final fDir = <String>{}; // delete only from these folders
  int fMin = 0, shown = 30;
  String fExt = '';
  Json progress = {};
  Timer? _t;

  @override
  void initState() {
    super.initState();
    PhoneApi.allFilesAccess().then((v) => mounted ? setState(() => access = v) : null);
  }

  @override
  void dispose() {
    _t?.cancel();
    if (scanning) PhoneApi.call('dupStop');
    super.dispose();
  }

  Future<void> _scan() async {
    access = await PhoneApi.allFilesAccess();
    if (!mounted) return;
    setState(() {
      scanning = access;
      groups = null;
      pick.clear();
      fDir.clear();
      fKind.clear();
      fExt = '';
    });
    if (!access) return PhoneApi.openAllFilesAccess();
    _t = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      final p = asJson(await PhoneApi.call('dupProgress'));
      if (mounted) setState(() => progress = p);
    });
    try {
      final g = asJsonList(await PhoneApi.call('dupScan', {'dirs': <String>[], 'min': 1, 'similar': similar}));
      if (mounted) setState(() => groups = g);
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    _t?.cancel();
    if (mounted) setState(() => scanning = false);
  }

  static List<Json> _files(Json g) => asJsonList(g['files']);
  static int _i(dynamic v) => (v as num).toInt();
  static String _ext(Json f) => '${f['name']}'.contains('.') ? '${f['name']}'.split('.').last.toLowerCase() : '';

  List<Json> get _shown => [
        for (final g in groups ?? const <Json>[])
          if ((fKind.isEmpty || fKind.contains(g['kind'])) &&
              _i(g['size']) >= fMin &&
              (fExt.isEmpty || _files(g).any((f) => _ext(f) == fExt)) &&
              (fDir.isEmpty || _files(g).any((f) => fDir.contains(f['dir']))))
            g,
      ];

  /// Selects all copies but one in every shown group. Files outside the chosen folders are never selected.
  void _smart(String how) {
    final l = _shown;
    setState(() {
      for (final g in l) {
        final f = _files(g);
        pick.removeAll(f.map((e) => '${e['path']}'));
        if (how == 'none') continue;
        final may = f.where((e) => (fDir.isEmpty || fDir.contains(e['dir'])) && (fExt.isEmpty || _ext(e) == fExt)).toList();
        final keep = switch (how) {
          'new' => f.last,
          'old' => f.first,
          'big' => f.reduce((a, b) => _i(a['size']) >= _i(b['size']) ? a : b),
          _ => f.reduce((a, b) => '${a['path']}'.length <= '${b['path']}'.length ? a : b),
        };
        // with a folder chosen, the copy outside of it is the one that stays
        final outside = may.length < f.length;
        pick.addAll(may.where((e) => outside || e != keep).map((e) => '${e['path']}'));
      }
    });
  }

  void _tap(Json g, String path) {
    final f = _files(g).map((e) => '${e['path']}').toList();
    if (!pick.contains(path) && f.where((p) => !pick.contains(p)).length <= 1) return toast(context, 'One copy always stays');
    setState(() => pick.contains(path) ? pick.remove(path) : pick.add(path));
  }

  Future<void> _delete() async {
    final similarPicked = groups!.any((g) => g['same'] != true && _files(g).any((f) => pick.contains(f['path'])));
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text('Delete ${pick.length} files?'),
        content: Text('${fmtBytes(_size)} ${trash ? 'go to the Satas trash. You can put them back for 30 days; the space is free when the trash is emptied.' : 'are deleted for good. This cannot be undone.'}'
            '${similarPicked ? '\n\nSome of them are only similar photos, not the same file. Look at them first.' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white), onPressed: () => Navigator.pop(x, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => working = true);
    try {
      final r = asJson(await PhoneApi.call('dupDelete', {'paths': pick.toList(), 'trash': trash}));
      final gone = (r['paths'] as List).toSet();
      for (final g in groups!) {
        g['files'] = _files(g).where((f) => !gone.contains(f['path'])).toList();
      }
      groups!.removeWhere((g) => _files(g).length < 2);
      pick.clear();
      if (mounted) toast(context, '${r['n']} files ${trash ? 'moved to trash' : 'deleted'}, ${fmtBytes(_i(r['size']))}');
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => working = false);
  }

  late Map<String, int> _sizeOf = {};
  int get _size => pick.fold(0, (a, p) => a + (_sizeOf[p] ?? 0));

  @override
  Widget build(BuildContext context) {
    final l = groups == null ? <Json>[] : _shown;
    _sizeOf = {for (final g in groups ?? const <Json>[]) for (final f in _files(g)) '${f['path']}': _i(f['size'])};
    return Stack(children: [
      GlassPage(
        title: 'Duplicates',
        subtitle: 'Same files and look-alike photos',
        back: true,
        actions: [IconButton(tooltip: 'Trash', icon: const Icon(Icons.auto_delete_rounded, color: AppColors.text), onPressed: () => SubPage.open(context, const _TrashPage()))],
        children: [
          if (groups == null) ...[
            Glass(
              tint: AppColors.violet,
              padding: const EdgeInsets.all(22),
              child: Column(children: [
                Icon(Icons.file_copy_rounded, size: 50, color: AppColors.violet),
                const SizedBox(height: 12),
                if (scanning) ...[
                  Text('${progress['text'] ?? 'Starting'}', style: T.title),
                  const SizedBox(height: 4),
                  Text(_i(progress['all'] ?? 0) > 0 ? '${progress['done']} of ${progress['all']}' : '${progress['done'] ?? 0} files', style: T.sub),
                  const SizedBox(height: 14),
                  GlassBar(_i(progress['all'] ?? 0) > 0 ? _i(progress['done']) / _i(progress['all']) : 0.02),
                  const SizedBox(height: 14),
                  GlassButton('Stop', icon: Icons.stop_rounded, primary: false, onPressed: () => PhoneApi.call('dupStop')),
                ] else ...[
                  const Text('Files are compared by their full content, not only by name. Nothing is deleted until you choose it.', style: T.sub, textAlign: TextAlign.center),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Also find similar photos', style: T.title),
                        Text('Burst shots and resized copies. Slower.', style: T.small),
                      ]),
                    ),
                    Switch(value: similar, onChanged: (v) => setState(() => similar = v)),
                  ]),
                  const SizedBox(height: 10),
                  GlassButton(access ? 'Scan this phone' : 'Allow file access', icon: Icons.search_rounded, expand: true, onPressed: _scan),
                ],
              ]),
            ),
          ] else if (groups!.isEmpty)
            EmptyHint(Icons.check_circle_rounded, 'No duplicates', 'Every file on this phone is there only once.', action: GlassButton('Scan again', onPressed: _scan))
          else ...[
            Glass(
              tint: AppColors.violet,
              child: Row(children: [
                Expanded(child: Stat('Can be freed', fmtBytes(groups!.fold<int>(0, (a, g) => a + _files(g).fold<int>(0, (x, f) => x + _i(f['size'])) - _i(g['size']))), color: AppColors.green)),
                Expanded(child: Stat('Groups', '${l.length}', unit: 'of ${groups!.length}')),
                IconButton(tooltip: 'Scan again', onPressed: _scan, icon: const Icon(Icons.refresh_rounded, color: AppColors.sub)),
              ]),
            ),
            _filters(),
            const SectionLabel('Select for me, and keep'),
            _row([
              for (final s in const [('new', 'the newest'), ('old', 'the oldest'), ('big', 'the biggest'), ('short', 'the main folder'), ('none', 'Clear')])
                ActionChip(avatar: Icon(s.$1 == 'none' ? Icons.deselect_rounded : Icons.auto_fix_high_rounded, size: 16), label: Text(s.$2), onPressed: () => _smart(s.$1)),
            ]),
            for (final g in l.take(shown)) _group(g),
            if (l.length > shown) GlassButton('Show more (${l.length - shown})', primary: false, expand: true, onPressed: () => setState(() => shown += 40)),
            if (l.isEmpty) const EmptyHint(Icons.filter_alt_off_rounded, 'Nothing with these filters', 'Choose another type, size or folder.'),
            const SizedBox(height: 110),
          ],
        ],
      ),
      if (pick.isNotEmpty)
        Positioned(
          left: 16,
          right: 16,
          bottom: 20 + MediaQuery.paddingOf(context).bottom,
          child: Glass(
            tint: AppColors.red,
            padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
            child: Row(children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => trash = !trash),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text('${pick.length} files · ${fmtBytes(_size)}', style: T.title),
                    Row(children: [
                      Icon(trash ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 16, color: AppColors.sub),
                      const SizedBox(width: 4),
                      const Text('Keep in trash for 30 days', style: T.small),
                    ]),
                  ]),
                ),
              ),
              GlassButton('Delete', icon: Icons.delete_rounded, busy: working, onPressed: _delete),
            ]),
          ),
        ),
    ]);
  }

  Widget _row(List<Widget> c) => SizedBox(height: 42, child: ListView(scrollDirection: Axis.horizontal, children: [for (final w in c) Padding(padding: const EdgeInsets.only(right: 8), child: w)]));

  Widget _filters() {
    final has = groups!.map((g) => '${g['kind']}').toSet();
    final ext = <String, int>{}, dirs = <String, int>{};
    for (final g in groups!) {
      if (fKind.isNotEmpty && !fKind.contains(g['kind'])) continue;
      for (final f in _files(g)) {
        ext[_ext(f)] = (ext[_ext(f)] ?? 0) + 1;
        dirs['${f['dir']}'] = (dirs['${f['dir']}'] ?? 0) + _i(f['size']);
      }
    }
    final e = (ext.entries.where((x) => x.key.isNotEmpty).toList()..sort((a, b) => b.value.compareTo(a.value))).take(14);
    final d = dirs.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _row([
        for (final k in kinds.entries)
          if (has.contains(k.key))
            FilterChip(
              showCheckmark: false,
              avatar: Icon(k.value.$2, size: 16),
              label: Text(k.value.$1),
              selected: fKind.contains(k.key),
              onSelected: (v) => setState(() {
                v ? fKind.add(k.key) : fKind.remove(k.key);
                fExt = '';
              }),
            ),
      ]),
      const SizedBox(height: 8),
      _row([
        for (final s in sizes) ChoiceChip(label: Text(s.$2), selected: fMin == s.$1, onSelected: (_) => setState(() => fMin = s.$1)),
        for (final x in e) ChoiceChip(label: Text('.${x.key}'), selected: fExt == x.key, onSelected: (v) => setState(() => fExt = v ? x.key : '')),
      ]),
      const SizedBox(height: 8),
      ActionChip(
        avatar: const Icon(Icons.folder_rounded, size: 16),
        label: Text(fDir.isEmpty ? 'Delete from: any folder' : 'Delete from: ${fDir.length == 1 ? fDir.first.split('/').last : '${fDir.length} folders'}'),
        onPressed: () => glassSheet<void>(
          context,
          (x) => StatefulBuilder(
            builder: (x, set) => ListView(shrinkWrap: true, children: [
              const Text('Delete only from these folders', style: T.title),
              const Text('Copies in other folders are never selected.', style: T.small),
              for (final f in d.take(80))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(f.key, style: T.body),
                  subtitle: Text(fmtBytes(f.value), style: T.small),
                  value: fDir.contains(f.key),
                  onChanged: (v) {
                    set(() => v == true ? fDir.add(f.key) : fDir.remove(f.key));
                    setState(() {});
                  },
                ),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _group(Json g) {
    final f = _files(g), media = g['kind'] == 'image' || g['kind'] == 'video';
    return Glass(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${f.length} × ${fmtBytes(_i(g['size']))}', style: T.title)),
          Pill(g['same'] == true ? 'Same file' : 'Similar', g['same'] == true ? AppColors.green : AppColors.amber),
        ]),
        const SizedBox(height: 8),
        for (final x in f)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tap(g, '${x['path']}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                if (media)
                  GestureDetector(
                    onTap: () => _look('${x['path']}'),
                    child: _DupThumb('${x['path']}', 52),
                  )
                else
                  IconBadge(kinds[g['kind']]!.$2, AppColors.violet),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${x['name']}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${x['dir']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${niceDate(DateTime.fromMillisecondsSinceEpoch(_i(x['at'])), year: true)}${g['same'] == true ? '' : ' · ${fmtBytes(_i(x['size']))}'}', style: T.small),
                  ]),
                ),
                Icon(pick.contains(x['path']) ? Icons.check_circle_rounded : Icons.circle_outlined, color: pick.contains(x['path']) ? AppColors.red : AppColors.faint),
              ]),
            ),
          ),
      ]),
    );
  }

  void _look(String p) => showDialog<void>(context: context, builder: (x) => GestureDetector(onTap: () => Navigator.pop(x), child: InteractiveViewer(child: Center(child: _DupThumb(p, 320)))));
}

class _DupThumb extends StatelessWidget {
  static final _cache = <String, Future<Uint8List?>>{};
  final String path;
  final double size;
  const _DupThumb(this.path, this.size);
  @override
  Widget build(BuildContext context) {
    if (_cache.length > 300) _cache.remove(_cache.keys.first);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: FutureBuilder<Uint8List?>(
          future: _cache.putIfAbsent(path, () => PhoneApi.call<Uint8List>('dupThumb', {'path': path}).catchError((_) => null)),
          builder: (_, s) => s.data == null ? Container(color: Colors.white10, child: const Icon(Icons.image_rounded, color: AppColors.faint)) : Image.memory(s.data!, fit: size > 100 ? BoxFit.contain : BoxFit.cover),
        ),
      ),
    );
  }
}

class _TrashPage extends StatefulWidget {
  const _TrashPage();
  @override
  State<_TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<_TrashPage> {
  List<Json>? l;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = asJsonList(await PhoneApi.call('dupTrash'));
    if (mounted) setState(() => l = r);
  }

  Future<void> _do(String m, List<Json> x) async {
    final n = await PhoneApi.call<int>(m, {'ids': [for (final e in x) '${e['id']}']}) ?? 0;
    if (mounted) toast(context, m == 'dupRestore' ? '$n files put back' : '$n files deleted for good');
    _load();
  }

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Trash',
        subtitle: l == null ? '' : '${l!.length} files · ${fmtBytes(l!.fold<int>(0, (a, e) => a + (e['size'] as num).toInt()))}',
        back: true,
        children: [
          if (l != null && l!.isEmpty) const EmptyHint(Icons.auto_delete_rounded, 'The trash is empty', 'Deleted duplicates stay here for 30 days.'),
          if (l != null && l!.isNotEmpty)
            Row(children: [
              Expanded(child: GlassButton('Put all back', icon: Icons.restore_rounded, primary: false, onPressed: () => _do('dupRestore', l!))),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton('Empty trash', icon: Icons.delete_forever_rounded, onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (x) => AlertDialog(
                      title: Text('Delete ${l!.length} files for good?'),
                      content: const Text('This cannot be undone.'),
                      actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(x, true), child: const Text('Delete', style: TextStyle(color: AppColors.red)))],
                    ),
                  );
                  if (ok == true) _do('dupEmpty', l!);
                }),
              ),
            ]),
          for (final e in (l ?? const <Json>[]).take(200))
            Glass(
              padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e['path']}'.split('/').last, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('${fmtBytes((e['size'] as num).toInt())} · deleted ${niceDate(DateTime.fromMillisecondsSinceEpoch((e['at'] as num).toInt()))}', style: T.small),
                  ]),
                ),
                IconButton(tooltip: 'Put back', onPressed: () => _do('dupRestore', [e]), icon: const Icon(Icons.restore_rounded, color: AppColors.sub)),
              ]),
            ),
        ],
      );
}
