import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

/// Makes a ZIP from chosen files, or looks inside one and takes files out.
class ZipPage extends StatefulWidget {
  const ZipPage({super.key});
  @override
  State<ZipPage> createState() => _ZipPageState();
}

class _ZipPageState extends State<ZipPage> {
  List<Json> files = []; // for a new ZIP
  Json? made, opened, done;
  Set<String> chosen = {};
  final name = TextEditingController();
  bool busy = false;
  String progress = '';

  @override
  void dispose() {
    name.dispose();
    PhoneApi.call('zipStop');
    PhoneApi.call('zipClose');
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      busy = true;
      progress = '';
    });
    final t = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      final p = await PhoneApi.call<String>('zipProgress') ?? '';
      if (mounted && busy && p != progress) setState(() => progress = p);
    });
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    t.cancel();
    if (mounted) setState(() => busy = false);
  }

  Future<void> _pick() => _run(() async {
        PhoneApi.onExternal?.call();
        final l = asJsonList(await PhoneApi.call('zipPick'));
        if (l.isEmpty) return;
        final have = {for (final f in files) f['uri']};
        files = [...files, ...l.where((f) => !have.contains(f['uri']))];
        made = opened = done = null;
        if (name.text.isEmpty) {
          final d = DateTime.now();
          name.text = 'Files ${d.day} ${monthsShort[d.month - 1]}';
        }
      });

  Future<void> _make() => _run(() async {
        made = asJson(await PhoneApi.call('zipMake', {'uris': [for (final f in files) '${f['uri']}'], 'name': name.text.trim()}));
        files = [];
        name.clear();
      });

  Future<void> _open() => _run(() async {
        PhoneApi.onExternal?.call();
        final r = await PhoneApi.call('zipOpen');
        if (r == null) return;
        opened = asJson(r);
        chosen = {for (final f in asJsonList(opened!['files'])) '${f['name']}'};
        files = [];
        made = done = null;
      });

  Future<void> _extract() => _run(() async {
        done = asJson(await PhoneApi.call('zipExtract', {'names': chosen.toList(), 'name': '${opened!['name']}'}));
      });

  int _sum(Iterable<Json> l) => l.fold(0, (a, f) => a + ((f['size'] as num?)?.toInt() ?? 0).clamp(0, 1 << 60));

  @override
  Widget build(BuildContext context) {
    final inside = asJsonList(opened?['files']);
    return GlassPage(title: 'ZIP', subtitle: 'Everything happens on this phone', back: true, children: [
      Row(children: [
        Expanded(child: GlassButton(files.isEmpty ? 'Make a ZIP' : 'Add more', icon: Icons.add_rounded, onPressed: busy ? null : _pick)),
        const SizedBox(width: 10),
        Expanded(child: GlassButton('Open a ZIP', icon: Icons.folder_open_rounded, primary: false, onPressed: busy ? null : _open)),
      ]),
      if (busy)
        Glass(
          child: Row(children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 14),
            Expanded(child: Text(progress.isEmpty ? 'Working…' : 'File $progress', style: T.body)),
            TextButton(onPressed: () => PhoneApi.call('zipStop'), child: const Text('Stop')),
          ]),
        ),
      if (files.isNotEmpty) ...[
        TextField(controller: name, style: T.body, decoration: glassInput('Name', icon: Icons.folder_zip_rounded, suffix: '.zip')),
        Glass(
          child: Column(children: [
            for (final f in files)
              _row('${f['name']}', f['size'], IconButton(icon: Icon(Icons.close_rounded, size: 19, color: AppColors.sub), onPressed: busy ? null : () => setState(() => files.remove(f)))),
          ]),
        ),
        GlassButton('Make ZIP · ${files.length} file${files.length == 1 ? '' : 's'}, ${fmtBytes(_sum(files))}', icon: Icons.folder_zip_rounded, expand: true, onPressed: busy ? null : _make),
      ],
      if (made != null)
        Glass(
          tint: AppColors.green,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${made!['name']}', style: T.title),
            const SizedBox(height: 4),
            Text('${fmtBytes(made!['size'] as num)} · saved in Download/Satas', style: T.sub),
            const SizedBox(height: 14),
            GlassButton('Share', icon: Icons.share_rounded, expand: true, onPressed: () {
              PhoneApi.onExternal?.call();
              PhoneApi.call('shareUri', {'uri': made!['uri'], 'mime': 'application/zip'});
            }),
          ]),
        ),
      if (opened != null) ...[
        if (done != null)
          Glass(tint: AppColors.green, child: Text('${done!['count']} file${done!['count'] == 1 ? '' : 's'} saved in ${done!['folder']}', style: T.body)),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${opened!['name']}', style: T.title),
            const SizedBox(height: 4),
            Text('${inside.length} file${inside.length == 1 ? '' : 's'} · ${fmtBytes(_sum(inside))} after opening', style: T.sub),
            if (inside.length > 1)
              TextButton(
                onPressed: () => setState(() => chosen = chosen.length == inside.length ? {} : {for (final f in inside) '${f['name']}'}),
                child: Text(chosen.length == inside.length ? 'Choose none' : 'Choose all'),
              ),
            for (final f in inside.take(300))
              _row('${f['name']}', f['size'],
                  Checkbox(value: chosen.contains('${f['name']}'), onChanged: (v) => setState(() => v == true ? chosen.add('${f['name']}') : chosen.remove('${f['name']}')))),
            if (inside.length > 300) Text('and ${inside.length - 300} more', style: T.sub),
          ]),
        ),
        GlassButton('Extract ${chosen.length} file${chosen.length == 1 ? '' : 's'}', icon: Icons.unarchive_rounded, expand: true, onPressed: busy || chosen.isEmpty ? null : _extract),
      ],
      if (files.isEmpty && made == null && opened == null && !busy)
        const EmptyHint(Icons.folder_zip_rounded, 'Pack files into one', 'Choose files to make a ZIP, or open one to see what is inside before you extract it.'),
    ]);
  }

  Widget _row(String n, Object? size, Widget end) => Row(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n, style: T.body, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (size is num && size >= 0) Text(fmtBytes(size), style: T.small),
            ]),
          ),
        ),
        end,
      ]);
}
