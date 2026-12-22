import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../services/files.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

const _mShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

IconData iconFor(String path, {bool dir = false}) {
  if (dir) return Icons.folder_rounded;
  return switch (categoryOf(path)) {
    'Images' => Icons.image_rounded,
    'Videos' => Icons.movie_rounded,
    'Audio' => Icons.music_note_rounded,
    'Documents' => Icons.description_rounded,
    'APKs' => Icons.android_rounded,
    'Archives' => Icons.folder_zip_rounded,
    _ => Icons.insert_drive_file_rounded,
  };
}

Color colorFor(String path, {bool dir = false}) {
  if (dir) return AppColors.amber;
  return switch (categoryOf(path)) {
    'Images' => AppColors.pink,
    'Videos' => AppColors.violet,
    'Audio' => AppColors.cyan,
    'Documents' => AppColors.blue,
    'APKs' => AppColors.green,
    'Archives' => AppColors.orange,
    _ => AppColors.sub,
  };
}

/// Live progress of a copy / move / delete, shown wherever files are managed.
class OpsPanel extends StatelessWidget {
  const OpsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final ops = FileOps.instance;
    return ListenableBuilder(
      listenable: ops,
      builder: (context, _) {
        if (!ops.running && ops.finishedAt == null) return const SizedBox.shrink();
        final done = !ops.running;
        final frac = ops.bytesTotal > 0 ? ops.bytesDone / ops.bytesTotal : (ops.filesTotal > 0 ? ops.filesDone / ops.filesTotal : 0.0);
        final eta = ops.eta;
        final title = done
            ? (ops.error != null
                ? 'Stopped: ${ops.error}'
                : ops.cancelled
                    ? 'Cancelled after ${ops.filesDone} files'
                    : switch (ops.kind) {
                        OpKind.delete => 'Deleted ${ops.filesDone} files • ${fmtBytes(ops.bytesDone)} freed',
                        OpKind.move => 'Moved ${ops.filesDone} files${ops.bytesDone > 0 ? ' • ${fmtBytes(ops.bytesDone)}' : ''}',
                        _ => 'Copied ${ops.filesDone} files • ${fmtBytes(ops.bytesDone)}',
                      })
            : '${ops.verb} ${ops.filesDone} of ${ops.filesTotal} files';
        return Glass(
          tint: done ? (ops.error != null ? AppColors.red : AppColors.green) : AppColors.cyan,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(done ? (ops.error != null ? Icons.error_rounded : Icons.check_circle_rounded) : Icons.sync_rounded,
                  color: done ? (ops.error != null ? AppColors.red : AppColors.green) : AppColors.cyan),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: T.title)),
              if (!done) TextButton(onPressed: ops.cancel, child: const Text('Cancel', style: TextStyle(color: AppColors.red))),
            ]),
            if (!done) ...[
              const SizedBox(height: 10),
              GlassBar(frac, height: 9),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text('${fmtBytes(ops.bytesDone)} of ${fmtBytes(ops.bytesTotal)}', style: T.small)),
                if (ops.kind != OpKind.delete) Text('${fmtSpeed(ops.speed)}${eta == null ? '' : ' • ${fmtDuration(eta)} left'}', style: T.small),
              ]),
              const SizedBox(height: 4),
              Text(ops.current, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ] else if (ops.kind != OpKind.delete && ops.error == null && ops.speed > 0)
              Text('Average speed ${fmtSpeed(ops.speed)}', style: T.small),
          ]),
        );
      },
    );
  }
}

/// A simple file manager: browse, open, select, copy/move/paste, rename, new folder, delete.
class FileBrowser extends StatefulWidget {
  final String root; // volume root, e.g. /storage/emulated/0
  final String rootName;
  final String? start;
  const FileBrowser({super.key, required this.root, required this.rootName, this.start});
  @override
  State<FileBrowser> createState() => _FileBrowserState();
}

class _Item {
  final FileSystemEntity e;
  final bool dir;
  final int size;
  final DateTime modified;
  int? folderBytes;
  int? children;
  _Item(this.e, this.dir, this.size, this.modified);
  String get name => nameOf(e.path);
}

class _FileBrowserState extends State<FileBrowser> {
  late String dir = widget.start ?? widget.root;
  List<_Item>? items;
  final selected = <String>{};
  final ops = FileOps.instance;
  int sort = 0; // 0 name, 1 size, 2 date

  @override
  void initState() {
    super.initState();
    _open(dir);
    ops.addListener(_opsChanged);
  }

  @override
  void dispose() {
    ops.removeListener(_opsChanged);
    super.dispose();
  }

  bool _wasRunning = false;
  void _opsChanged() {
    if (_wasRunning && !ops.running) _open(dir);
    _wasRunning = ops.running;
  }

  Future<void> _open(String path) async {
    setState(() {
      dir = path;
      items = null;
      selected.clear();
    });
    final list = <_Item>[];
    try {
      await for (final e in Directory(path).list(followLinks: false)) {
        try {
          final st = await e.stat();
          list.add(_Item(e, st.type == FileSystemEntityType.directory, st.size, st.modified));
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) toast(context, 'Cannot open this folder');
    }
    _sort(list);
    if (!mounted || dir != path) return;
    setState(() => items = list);
    // folder sizes, a few at a time, in the background
    for (final it in list.where((i) => i.dir)) {
      if (!mounted || dir != path) return;
      try {
        it.children = Directory(it.e.path).listSync().length;
      } catch (_) {
        it.children = 0;
      }
      it.folderBytes = await folderSize(it.e.path);
      if (mounted && dir == path) setState(() {});
    }
    if (sort == 1 && mounted && dir == path) setState(() => _sort(list));
  }

  void _sort(List<_Item> l) {
    l.sort((a, b) {
      if (a.dir != b.dir) return a.dir ? -1 : 1;
      return switch (sort) {
        1 => (b.dir ? (b.folderBytes ?? 0) : b.size).compareTo(a.dir ? (a.folderBytes ?? 0) : a.size),
        2 => b.modified.compareTo(a.modified),
        _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      };
    });
  }

  bool get atRoot => dir == widget.root;

  void _up() {
    if (atRoot) {
      Navigator.of(context).maybePop();
    } else {
      _open(dir.substring(0, dir.lastIndexOf('/')));
    }
  }

  String _date(DateTime d) => '${_mShort[d.month - 1]} ${d.day}, ${d.year}';

  Future<void> _delete(List<String> paths) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded, color: AppColors.red, size: 32),
        title: Text('Delete ${paths.length} item${paths.length == 1 ? '' : 's'}?'),
        content: Text(
          '${paths.take(4).map(nameOf).join('\n')}${paths.length > 4 ? '\n…and ${paths.length - 4} more' : ''}\n\nThis deletes them for good. It cannot be undone.',
          style: T.sub,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => selected.clear());
      await ops.delete(paths);
    }
  }

  Future<void> _rename(_Item it) async {
    final c = TextEditingController(text: it.name);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(enableIMEPersonalizedLearning: false, controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Rename')),
        ],
      ),
    );
    if (v == null || v.isEmpty || v == it.name || v.contains('/')) return;
    try {
      final target = '$dir/$v';
      await it.e.rename(target);
      PhoneApi.mediaScan([it.e.path, target]);
      _open(dir);
    } catch (e) {
      if (mounted) toast(context, 'Could not rename: $e');
    }
  }

  Future<void> _newFolder() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New folder'),
        content: TextField(enableIMEPersonalizedLearning: false, controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Folder name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    if (v == null || v.isEmpty || v.contains('/')) return;
    try {
      await Directory('$dir/$v').create();
      _open(dir);
    } catch (e) {
      if (mounted) toast(context, 'Could not create folder');
    }
  }

  void _itemMenu(_Item it) {
    glassSheet(context, (ctx) {
      Widget opt(IconData i, String t, VoidCallback f, {Color? c}) => ListTile(
            leading: Icon(i, color: c ?? AppColors.text),
            title: Text(t, style: T.body.copyWith(color: c)),
            onTap: () {
              Navigator.pop(ctx);
              f();
            },
          );
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(it.name, style: T.title, maxLines: 2),
        Text(it.dir ? '${it.children ?? '…'} items • ${it.folderBytes == null ? '…' : fmtBytes(it.folderBytes!)}' : '${fmtBytes(it.size)} • ${_date(it.modified)}',
            style: T.small),
        const SizedBox(height: 8),
        if (!it.dir) opt(Icons.open_in_new_rounded, 'Open', () => PhoneApi.openFile(it.e.path)),
        opt(Icons.copy_rounded, 'Copy', () => _toClip([it.e.path], OpKind.copy)),
        opt(Icons.drive_file_move_rounded, 'Move', () => _toClip([it.e.path], OpKind.move)),
        opt(Icons.edit_rounded, 'Rename', () => _rename(it)),
        opt(Icons.check_circle_outline_rounded, 'Select', () => setState(() => selected.add(it.e.path))),
        opt(Icons.delete_rounded, 'Delete', () => _delete([it.e.path]), c: AppColors.red),
      ]);
    });
  }

  void _toClip(List<String> paths, OpKind k) {
    ops.clip = List.of(paths);
    ops.clipKind = k;
    setState(() => selected.clear());
    toast(context, '${paths.length} item${paths.length == 1 ? '' : 's'} ready. Open the target folder and tap Paste.');
  }

  Future<void> _paste() async {
    final paths = List.of(ops.clip);
    final move = ops.clipKind == OpKind.move;
    if (paths.any((p) => dir == p || dir.startsWith('$p/'))) {
      toast(context, "Can't paste a folder inside itself");
      return;
    }
    ops.clip = [];
    ops.clipKind = null;
    setState(() {});
    await ops.transfer(paths, dir, move: move);
  }

  @override
  Widget build(BuildContext context) {
    final rel = dir.length > widget.root.length ? dir.substring(widget.root.length + 1) : '';
    final crumbs = rel.isEmpty ? <String>[] : rel.split('/');
    final list = items;
    final selecting = selected.isNotEmpty;
    return PopScope(
      canPop: atRoot && !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          setState(() => selected.clear());
        } else {
          _up();
        }
      },
      child: Stack(children: [
        GlassPage(
          title: crumbs.isEmpty ? widget.rootName : crumbs.last,
          subtitle: crumbs.isEmpty ? 'Tap a folder to open it • hold to select' : '${widget.rootName} / ${crumbs.join(' / ')}',
          back: true,
          onRefresh: () => _open(dir),
          actions: [
            PopupMenuButton<int>(
              icon: Icon(Icons.sort_rounded, color: AppColors.text),
              onSelected: (v) => setState(() {
                sort = v;
                if (items != null) _sort(items!);
              }),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0, child: Text('Sort by name')),
                PopupMenuItem(value: 1, child: Text('Sort by size')),
                PopupMenuItem(value: 2, child: Text('Sort by date')),
              ],
            ),
            IconButton(onPressed: _newFolder, icon: Icon(Icons.create_new_folder_rounded, color: AppColors.text)),
          ],
          children: [
            if (!atRoot)
              Glass(
                radius: 18,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                onTap: _up,
                child: Row(children: [
                  Icon(Icons.arrow_upward_rounded, color: AppColors.cyan),
                  const SizedBox(width: 10),
                  Text('Up one folder', style: T.body.copyWith(color: AppColors.cyan, fontWeight: FontWeight.w700)),
                ]),
              ),
            const OpsPanel(),
            if (list == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else if (list.isEmpty)
              const EmptyHint(Icons.folder_open_rounded, 'Empty folder', 'Nothing in here.')
            else
              Glass(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(children: [for (final it in list) _row(it)]),
              ),
            const SizedBox(height: 70),
          ],
        ),
        // bottom action bar
        Positioned(
          left: 14,
          right: 14,
          bottom: MediaQuery.paddingOf(context).bottom + 12,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: selecting
                ? _bar(key: const ValueKey('sel'), children: [
                    Text('${selected.length} selected', style: T.title),
                    const Spacer(),
                    _barBtn(Icons.select_all_rounded, 'All', () => setState(() => selected.addAll(list!.map((i) => i.e.path)))),
                    _barBtn(Icons.copy_rounded, 'Copy', () => _toClip(selected.toList(), OpKind.copy)),
                    _barBtn(Icons.drive_file_move_rounded, 'Move', () => _toClip(selected.toList(), OpKind.move)),
                    _barBtn(Icons.delete_rounded, 'Delete', () => _delete(selected.toList()), color: AppColors.red),
                  ])
                : ops.clip.isNotEmpty
                    ? _bar(key: const ValueKey('clip'), children: [
                        Expanded(
                          child: Text('${ops.clipKind == OpKind.move ? 'Move' : 'Copy'} ${ops.clip.length} item${ops.clip.length == 1 ? '' : 's'} here?',
                              style: T.title),
                        ),
                        _barBtn(Icons.close_rounded, 'Cancel', () => setState(() => ops.clip = [])),
                        _barBtn(Icons.content_paste_rounded, 'Paste', ops.running ? null : _paste, color: AppColors.green),
                      ])
                    : const SizedBox.shrink(),
          ),
        ),
      ]),
    );
  }

  Widget _bar({required Key key, required List<Widget> children}) => Glass(
        key: key,
        blur: true,
        radius: 24,
        padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
        child: Row(children: children),
      );

  Widget _barBtn(IconData i, String t, VoidCallback? f, {Color? color}) => Jelly(
        depth: 0.1,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: f,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(i, color: f == null ? AppColors.faint : (color ?? AppColors.text)),
              Text(t, style: T.small.copyWith(fontSize: 10.5)),
            ]),
          ),
        ),
      );

  Widget _row(_Item it) {
    final sel = selected.contains(it.e.path);
    return InkWell(
      onTap: () {
        if (selected.isNotEmpty) {
          setState(() => sel ? selected.remove(it.e.path) : selected.add(it.e.path));
        } else if (it.dir) {
          _open(it.e.path);
        } else {
          PhoneApi.openFile(it.e.path).then((ok) {
            if (!ok && mounted) toast(context, 'No app can open this file');
          });
        }
      },
      onLongPress: () {
        HapticFeedback.mediumImpact();
        setState(() => sel ? selected.remove(it.e.path) : selected.add(it.e.path));
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        color: sel ? AppColors.cyan.withValues(alpha: 0.12) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(children: [
          sel
              ? IconBadge(Icons.check_rounded, AppColors.cyan, size: 38)
              : IconBadge(iconFor(it.e.path, dir: it.dir), colorFor(it.e.path, dir: it.dir), size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.name, style: T.body.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                it.dir ? '${it.children ?? '…'} items • ${_date(it.modified)}' : _date(it.modified),
                style: T.small,
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Text(it.dir ? (it.folderBytes == null ? '…' : fmtBytes(it.folderBytes!)) : fmtBytes(it.size), style: T.sub),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _itemMenu(it),
            icon: Icon(Icons.more_vert_rounded, color: AppColors.faint, size: 20),
          ),
        ]),
      ),
    );
  }
}
