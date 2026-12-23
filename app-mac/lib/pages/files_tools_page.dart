import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/paths.dart' show home;
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/ps.dart';
import '../win/sevenzip.dart';

/// Shared "7-Zip needed" card.
class NeedSeven extends StatefulWidget {
  final VoidCallback done;
  const NeedSeven(this.done, {super.key});
  @override
  State<NeedSeven> createState() => _NeedSevenState();
}

class _NeedSevenState extends State<NeedSeven> {
  String? say;
  bool busy = false;
  @override
  Widget build(BuildContext context) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.download_rounded, AppColors.cyan, 'One-time setup',
              subtitle: say ?? 'Passwords need 7-Zip (free, open source, about 2 MB) from its official GitHub page. It stays inside Satas\'s folder.'),
          const SizedBox(height: 12),
          GlassButton('Install 7-Zip', icon: Icons.download_rounded, busy: busy, onPressed: () async {
            setState(() => busy = true);
            try {
              await SevenZip.install((s) => mounted ? setState(() => say = s) : null);
              widget.done();
            } catch (e) {
              setState(() => say = 'Failed: ${errText(e)}');
            }
            if (mounted) setState(() => busy = false);
          }),
        ]),
      );
}

class PwField extends StatefulWidget {
  final TextEditingController c;
  final String hint;
  const PwField(this.c, this.hint, {super.key});
  @override
  State<PwField> createState() => _PwFieldState();
}

class _PwFieldState extends State<PwField> {
  bool show = false;
  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.c,
        obscureText: !show,
        decoration: InputDecoration(
          hintText: widget.hint,
          isDense: true,
          prefixIcon: const Icon(Icons.key_rounded, size: 18),
          suffixIcon: IconButton(icon: Icon(show ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18), onPressed: () => setState(() => show = !show)),
        ),
      );
}

// ---------------------------------------------------------------- ZIP / 7z / lock
class ArchivePage extends StatefulWidget {
  final bool lockMode;
  const ArchivePage({super.key, this.lockMode = false});
  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<ArchivePage> {
  final pw = TextEditingController(), pw2 = TextEditingController(), openPw = TextEditingController();
  final inputs = <String>[];
  bool seven = false, busy = false, deleteAfter = false;
  String? status, err;

  @override
  void initState() {
    super.initState();
    if (widget.lockMode) seven = true;
  }

  Future<void> _make() async {
    if (inputs.isEmpty) return;
    if (pw.text != pw2.text) return setState(() => err = 'The two passwords are different.');
    if (widget.lockMode && pw.text.length < 6) return setState(() => err = 'Use a password of at least 6 characters.');
    final first = inputs.first;
    final base = inputs.length == 1 ? first.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '') : 'Archive';
    final loc = await getSaveLocation(suggestedName: '$base.${seven ? '7z' : 'zip'}', initialDirectory: File(first).parent.path);
    if (loc == null) return;
    setState(() {
      busy = true;
      err = null;
      status = 'Packing…';
    });
    final e = await SevenZip.make(loc.path, inputs, password: pw.text, seven: seven, progress: (p) => mounted ? setState(() => status = 'Packing… $p') : null);
    if (e == null && deleteAfter && File(loc.path).existsSync() && File(loc.path).lengthSync() > 0) {
      for (final i in inputs) {
        try {
          FileSystemEntity.isDirectorySync(i) ? Directory(i).deleteSync(recursive: true) : File(i).deleteSync();
        } catch (_) {}
      }
    }
    setState(() {
      busy = false;
      err = e;
      status = e == null ? 'Saved ${loc.path}${pw.text.isNotEmpty ? ' (locked with AES-256)' : ''}' : null;
      if (e == null) inputs.clear();
    });
    pw.clear();
    pw2.clear();
  }

  Future<void> _open() async {
    final f = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Archives', extensions: ['zip', '7z', 'rar', 'tar', 'gz', 'xz', 'iso', 'cab'])]);
    if (f == null) return;
    final dir = await getDirectoryPath(initialDirectory: File(f.path).parent.path, confirmButtonText: 'Unpack here');
    if (dir == null) return;
    setState(() {
      busy = true;
      err = null;
      status = 'Unpacking…';
    });
    final e = await SevenZip.extract(f.path, dir, password: openPw.text, progress: (p) => mounted ? setState(() => status = 'Unpacking… $p') : null);
    setState(() {
      busy = false;
      err = e;
      status = e == null ? 'Unpacked into $dir' : null;
    });
    openPw.clear();
    if (e == null) openThing(dir);
  }

  @override
  Widget build(BuildContext context) {
    final lock = widget.lockMode;
    return GlassPage(
      title: lock ? 'Lock a folder' : 'ZIP & 7z',
      subtitle: lock ? 'Packs a folder into an encrypted .7z — names and contents hidden' : 'Pack files with or without a password, or open any archive',
      back: true,
      children: [
        if (!SevenZip.ready) NeedSeven(() => setState(() {})),
        if (SevenZip.ready) ...[
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(lock ? Icons.lock_rounded : Icons.archive_rounded, AppColors.cyan, lock ? 'Lock' : 'Pack', subtitle: inputs.isEmpty ? 'Pick files or a folder' : '${inputs.length} picked'),
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 10, children: [
                if (!lock)
                  GlassButton('Add files', icon: Icons.insert_drive_file_rounded, primary: false, onPressed: () async {
                    final f = await openFiles();
                    setState(() => inputs.addAll(f.map((x) => x.path)));
                  }),
                GlassButton('Add a folder', icon: Icons.folder_rounded, primary: false, onPressed: () async {
                  final d = await getDirectoryPath();
                  if (d != null) setState(() => inputs.add(d));
                }),
                if (inputs.isNotEmpty) GlassButton('Clear', icon: Icons.clear_rounded, primary: false, onPressed: () => setState(inputs.clear)),
              ]),
              for (final i in inputs) Padding(padding: const EdgeInsets.only(top: 6), child: Text(i, style: T.small)),
              const SizedBox(height: 14),
              if (!lock) Segmented(options: const ['.zip (opens everywhere)', '.7z (stronger, hides names)'], selected: seven ? 1 : 0, onChanged: (i) => setState(() => seven = i == 1)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: PwField(pw, lock ? 'Password' : 'Password (optional)')),
                const SizedBox(width: 10),
                Expanded(child: PwField(pw2, 'Type it again')),
              ]),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteAfter,
                onChanged: (v) => setState(() => deleteAfter = v ?? false),
                title: const Text('Delete the originals after packing'),
                subtitle: Text('Only if the archive was made without errors. Forgot the password = files are gone.', style: T.small),
              ),
              GlassButton(lock ? 'Lock' : 'Pack', icon: lock ? Icons.lock_rounded : Icons.archive_rounded, busy: busy, onPressed: inputs.isEmpty || (lock && pw.text.isEmpty) ? null : _make),
            ]),
          ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(lock ? Icons.lock_open_rounded : Icons.unarchive_rounded, AppColors.green, lock ? 'Unlock' : 'Open an archive', subtitle: 'zip, 7z, rar, tar, gz, iso…'),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: PwField(openPw, 'Password (if it has one)')),
                const SizedBox(width: 10),
                GlassButton(lock ? 'Unlock…' : 'Open…', icon: Icons.folder_open_rounded, busy: busy, onPressed: _open),
              ]),
            ]),
          ),
          if (status != null || err != null) Glass(tint: err != null ? AppColors.red : AppColors.green, child: Text(err ?? status!, style: T.title)),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- Duplicates
/// SHA-256 of a file, a piece at a time, so a film does not have to fit in memory.
String _hashFile(String path) {
  late Digest out;
  final sink = sha256.startChunkedConversion(ChunkedConversionSink.withCallback((l) => out = l.single));
  final f = File(path).openSync();
  try {
    while (true) {
      final b = f.readSync(1 << 20);
      if (b.isEmpty) break;
      sink.add(b);
    }
  } finally {
    f.closeSync();
  }
  sink.close();
  return out.toString();
}

List<List<(String, int)>> _findDupes(String root) {
  final bySize = <int, List<String>>{};
  final todo = [root];
  while (todo.isNotEmpty) {
    final List<FileSystemEntity> l;
    try {
      l = Directory(todo.removeLast()).listSync(followLinks: false);
    } catch (_) {
      continue; // a folder macOS does not let us open: go on with the others
    }
    for (final e in l) {
      if (e is Directory) {
        final n = e.path.split('/').last.toLowerCase();
        if (!n.startsWith('.trash') && n != 'trash' && !e.path.startsWith('/proc') && !e.path.startsWith('/sys') && !e.path.startsWith('/dev/')) todo.add(e.path);
      } else if (e is File) {
        try {
          final s = e.lengthSync();
          if (s >= 4096) (bySize[s] ??= []).add(e.path);
        } catch (_) {}
      }
    }
  }
  final groups = <List<(String, int)>>[];
  for (final entry in bySize.entries) {
    if (entry.value.length < 2) continue;
    final byHash = <String, List<String>>{};
    for (final p in entry.value) {
      try {
        final raf = File(p).openSync();
        final head = raf.readSync(65536);
        raf.closeSync();
        final quick = sha1.convert(head).toString();
        (byHash[quick] ??= []).add(p);
      } catch (_) {}
    }
    for (final same in byHash.values.where((v) => v.length > 1)) {
      // confirm with a full hash
      final full = <String, List<String>>{};
      for (final p in same) {
        try {
          (full[_hashFile(p)] ??= []).add(p);
        } catch (_) {}
      }
      for (final g in full.values.where((v) => v.length > 1)) {
        groups.add([for (final p in g) (p, entry.key)]);
      }
    }
  }
  groups.sort((a, b) => (b.first.$2 * (b.length - 1)).compareTo(a.first.$2 * (a.length - 1)));
  return groups;
}

class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});
  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  String? root;
  List<List<(String, int)>>? groups;
  final remove = <String>{};
  bool busy = false;
  String? msg;

  Future<void> _scan() async {
    final d = await getDirectoryPath(initialDirectory: root ?? home);
    if (d == null) return;
    setState(() {
      root = d;
      busy = true;
      groups = null;
      remove.clear();
    });
    final g = await compute(_findDupes, d);
    if (!mounted) return;
    setState(() {
      groups = g;
      busy = false;
      // tick every copy except the first (oldest path order) by default
      for (final x in g) {
        remove.addAll(x.skip(1).map((e) => e.$1));
      }
    });
  }

  Future<void> _delete() async {
    final size = groups!.expand((g) => g).where((e) => remove.contains(e.$1)).fold<int>(0, (a, e) => a + e.$2);
    final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                  title: Text('Move ${remove.length} copies to the Trash?'),
                  content: Text('Frees ${fmtBytes(size)}. You can restore them from the Trash.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Move')),
                  ],
                )) ??
        false;
    if (!ok) return;
    // Never every copy of a file: the last one always stays.
    for (final g in groups!) {
      if (g.every((e) => remove.contains(e.$1))) remove.remove(g.first.$1);
    }
    setState(() => busy = true);
    var done = 0, freed = 0;
    String? fail;
    for (final e in [for (final g in groups!) for (final x in g) if (remove.contains(x.$1)) x]) {
      final r = await toRecycleBin(e.$1);
      if (r == null) {
        done++;
        freed += e.$2;
      } else {
        fail ??= '${e.$1.split('/').last}: $r';
      }
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      msg = 'Moved $done cop${done == 1 ? 'y' : 'ies'} to the Trash (${fmtBytes(freed)}).${fail == null ? '' : ' Not moved: $fail'}';
      groups = groups!.map((g) => g.where((e) => File(e.$1).existsSync()).toList()).where((g) => g.length > 1).toList();
      remove.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final g = groups;
    final waste = g?.fold<int>(0, (a, x) => a + x.first.$2 * (x.length - 1)) ?? 0;
    return GlassPage(
      title: 'Duplicate files',
      subtitle: root == null ? 'Finds files that are exactly the same (checked byte by byte)' : root!,
      back: true,
      children: [
        Row(children: [
          GlassButton(busy && g == null ? 'Searching…' : 'Pick a folder', icon: Icons.folder_open_rounded, busy: busy && g == null, onPressed: busy ? null : _scan),
          const SizedBox(width: 10),
          if (remove.isNotEmpty) GlassButton('Move ${remove.length} to the Trash', icon: Icons.delete_rounded, primary: false, busy: busy && g != null, onPressed: _delete),
        ]),
        if (msg != null) Glass(tint: AppColors.green, child: Text(msg!)),
        if (g != null) BigStats([('Groups', '${g.length}', AppColors.cyan), ('Extra copies', '${g.fold<int>(0, (a, x) => a + x.length - 1)}', AppColors.amber), ('Space wasted', fmtBytes(waste), AppColors.red)]),
        if (g != null && g.isEmpty) const EmptyHint(Icons.check_circle_rounded, 'No duplicates', 'Every file in this folder is unique.'),
        if (g != null)
          for (final x in g.take(150))
            Glass(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 4),
                  child: Text('${x.first.$1.split('/').last} • ${fmtBytes(x.first.$2)} × ${x.length}', style: T.title),
                ),
                for (final e in x)
                  CheckboxListTile(
                    dense: true,
                    value: remove.contains(e.$1),
                    onChanged: (v) => setState(() => v == true ? remove.add(e.$1) : remove.remove(e.$1)),
                    title: Text(e.$1.replaceFirst(root ?? '', '…'), maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub),
                    secondary: IconButton(icon: const Icon(Icons.folder_open_rounded, size: 18), onPressed: () => showInFolder(e.$1)),
                  ),
              ]),
            ),
      ],
    );
  }
}

