// The pictures and videos of a post or a page, as a grid to choose from.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'downloader_page.dart' show DlCfg, DlJobs, dlToast;

String mediaGroup(Map e) => switch ('${e['kind']}') { 'Picture' => 'Pictures', 'Video' || 'Video stream' || 'Page' => 'Videos', 'Music' => 'Music', _ => 'Files' };

class MediaSheet extends StatefulWidget {
  final Json info; // {title, page, entries: [{url, title, kind, main, thumb, w, h}]}
  final String? ua;
  const MediaSheet(this.info, {super.key, this.ua});
  @override
  State<MediaSheet> createState() => _MediaSheetState();
}

class _MediaSheetState extends State<MediaSheet> {
  late final all = [for (final e in widget.info['entries'] as List) if (e is Map) Map<String, dynamic>.from(e)];
  late final main = {for (final (k, e) in all.indexed) if (e['main'] == true) k};
  late Set<int> picked = main.isEmpty ? {0} : {...main};
  bool small = false, starting = false;

  Future<void> _go() async {
    setState(() => starting = true);
    final names = <String>{};
    try {
      for (final k in picked.toList()..sort()) {
        final e = all[k], joined = e['kind'] == 'Video stream' || e['kind'] == 'Page';
        var n = '${e['title']}';
        if (!names.add(n)) n = '${k + 1}_$n';
        await PhoneApi.dlStart(
          url: '${e['url']}',
          kind: joined ? 'video' : 'file', // streams are put together by yt-dlp and ffmpeg
          quality: joined ? DlCfg.video : 'best',
          title: joined ? '${widget.info['title']}' : n,
          name: joined ? null : n,
          thumb: (e['thumb'] ?? (e['kind'] == 'Picture' ? e['url'] : null)) as String?,
          cookies: DlCfg.cookies,
          opts: {'referer': '${widget.info['page'] ?? ''}', 'ua': ?widget.ua, if (joined) 'container': DlCfg.container},
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => starting = false);
        dlToast(context, 'Could not start: $e');
      }
      return;
    }
    DlJobs.refresh();
    if (!mounted) return;
    final n = picked.length;
    Navigator.pop(context);
    dlToast(context, n == 1 ? 'Download started' : '$n downloads started');
  }

  @override
  Widget build(BuildContext context) {
    final show = [for (var k = 0; k < all.length; k++) if (small || main.isEmpty || main.contains(k)) k];
    final groups = {for (final k in show) mediaGroup(all[k])};
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${widget.info['title'] ?? 'Found on this page'}', style: T.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      if (show.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            TextButton(onPressed: () => setState(() => picked = show.toSet()), child: Text('All ${show.length}')),
            if (groups.length > 1)
              for (final g in groups) TextButton(onPressed: () => setState(() => picked = {for (final k in show) if (mediaGroup(all[k]) == g) k}), child: Text(g)),
            TextButton(onPressed: () => setState(() => picked = {}), child: const Text('None')),
          ]),
        )
      else
        const SizedBox(height: 12),
      Flexible(
        child: GridView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: show.length == 1 ? 1 : show.length <= 4 ? 2 : 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: show.length == 1 ? 1.3 : 1),
          itemCount: show.length,
          itemBuilder: (_, n) => _tile(show[n]),
        ),
      ),
      if (main.isNotEmpty && main.length < all.length) TextButton(onPressed: () => setState(() => small = !small), child: Text(small ? 'Hide the small ones' : 'Show the small ones too (${all.length - main.length})')),
      const SizedBox(height: 12),
      GlassButton(picked.isEmpty ? 'Tap to choose' : picked.length == 1 ? 'Download' : 'Download ${picked.length}', icon: Icons.download_rounded, expand: true, busy: starting, onPressed: picked.isEmpty || starting ? null : _go),
    ]);
  }

  Widget _tile(int k) {
    final e = all[k], on = picked.contains(k), pic = e['kind'] == 'Picture', img = e['thumb'] ?? (pic ? e['url'] : null);
    Widget blank() => Center(child: Icon(switch (mediaGroup(e)) { 'Videos' => Icons.movie_rounded, 'Music' => Icons.music_note_rounded, 'Pictures' => Icons.image_rounded, _ => Icons.insert_drive_file_rounded }, size: 32, color: AppColors.sub));
    final size = e['w'] is num && e['h'] is num ? '${e['w']}×${e['h']}' : e['size'] is num ? fmtBytes(e['size'] as num) : '';
    return Semantics(
      button: true,
      selected: on,
      label: '${e['title']}',
      child: GestureDetector(
        onTap: () => setState(() => on ? picked.remove(k) : picked.add(k)),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(rad(14)), color: Colors.white.withValues(alpha: 0.06)),
          foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(rad(14)), border: Border.all(color: on ? AppColors.cyan : Colors.white.withValues(alpha: 0.12), width: on ? 3 : 1)),
          child: Stack(fit: StackFit.expand, children: [
            img == null ? blank() : Opacity(opacity: on ? 1 : 0.55, child: Image.network('$img', cacheWidth: 400, fit: BoxFit.cover, errorBuilder: (_, _, _) => blank())),
            if (!pic && img != null) const Center(child: Icon(Icons.play_circle_fill_rounded, size: 38, color: Colors.white70)),
            if (on) Positioned(top: 6, right: 6, child: Icon(Icons.check_circle_rounded, color: AppColors.cyan)),
            if (size.isNotEmpty)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)), child: Text(size, style: T.small.copyWith(color: Colors.white, fontSize: 11))),
              ),
          ]),
        ),
      ),
    );
  }
}
