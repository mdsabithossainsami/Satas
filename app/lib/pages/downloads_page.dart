import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/social.dart' show socialSite;
import '../core/store.dart';
import '../core/web_eye.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../ui/tool_row.dart';
import 'system_widgets.dart' show fmtRate;
import '../win/fetchers.dart';
import '../win/tools.dart';
import '../win/ytdlp.dart';
import 'tools/common.dart';

/// A link handed over from elsewhere (clipboard offer) to fill the box.
final pendingLink = ValueNotifier<String?>(null);

bool looksLikeLink(String t) => RegExp(r'^(https?://\S+|magnet:\?\S+)$').hasMatch(t.trim());

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> with PartsAware {
  final link = TextEditingController();
  String? now; // what the reader is doing
  bool canOpen = false; // the Satas window may help with this link
  bool get more => Store.flagOf('dl_more');
  final search = TextEditingController();
  final m = DlManager.i;
  LinkInfo? info;
  String? infoErr;
  bool reading = false, showSettings = false, showTools = false;
  static bool notNow = false; // said no to the video tools: not asked again until Satas starts again
  int view = 0; // 0 active, 1 finished, 2 all

  // chosen options
  bool audio = false, subs = false, meta = true, sponsor = false, part = false, chapters = false, thumbFile = false, subFile = false, lyrics = false;
  int? height;
  String ext = 'mp4', afmt = 'mp3', abr = '0', langs = 'en.*';
  final from = TextEditingController(), to = TextEditingController();
  Set<int> picked = {};
  DateTime? when;

  @override
  void initState() {
    super.initState();
    m.load();
    _last();
    m.addListener(_up);
    Engine.changed.addListener(_up);
    pendingLink.addListener(_take);
    _take();
  }

  @override
  void dispose() {
    m.removeListener(_up);
    Engine.changed.removeListener(_up);
    pendingLink.removeListener(_take);
    super.dispose();
  }

  /// The choices of last time, so that most downloads are one press.
  void _last() {
    final l = Store.jsonOf('dl_last');
    if (l is! Map) return;
    audio = l['audio'] == true;
    ext = const {'mp4', 'mkv', 'webm'}.contains(l['ext']) ? l['ext'] as String : 'mp4';
    afmt = const {'best', 'mp3', 'm4a', 'opus', 'flac', 'wav'}.contains(l['afmt']) ? l['afmt'] as String : 'mp3';
    abr = const {'0', '320K', '192K', '128K'}.contains(l['abr']) ? l['abr'] as String : '0';
    top = (l['top'] as num?)?.toInt();
  }

  int? top; // the highest quality asked for last time; null = best

  /// Back to plain: what is hidden must not change a download.
  void _plain() {
    subs = sponsor = part = chapters = thumbFile = subFile = lyrics = false;
    meta = true;
    when = null;
  }

  void _setMore(bool v) => setState(() {
        Store.setFlag('dl_more', v);
        if (!v) _plain();
      });

  void _up() => mounted ? setState(() {}) : null;

  void _take() {
    final l = pendingLink.value;
    if (l == null) return;
    pendingLink.value = null;
    link.text = l;
    _read();
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData('text/plain'))?.text?.trim() ?? '';
    if (t.isEmpty) return _snack('Nothing copied yet');
    link.text = t;
    _read();
  }

  void _snack(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  List<String> get _links => link.text.split(RegExp(r'\s+')).where(looksLikeLink).toList();

  /// Asks for the tools these links need, and gets them when the answer is yes. False: this cannot go on without them.
  Future<bool> _need(List<String> ls) async {
    await Future<void>.delayed(Duration.zero); // not while the page is being built
    if (Engine.version == null) await Engine.find(); // a copy that came with Python counts too
    if (!mounted) return false;
    final torrent = ls.any((l) => isTorrent(l) || l.toLowerCase().endsWith('.torrent')), tg = ls.any(isPrivateTelegram);
    if (torrent && !await askTools(context, [Tools.aria], why: 'Torrents need a small helper.')) return false;
    if (!mounted) return false;
    if (tg && !await askTools(context, [Tools.tdl], why: 'Private Telegram groups need a helper.')) return false;
    if (!mounted || Engine.complete) return mounted;
    var files = 0, others = 0;
    for (final l in ls.where((l) => !isTorrent(l) && !l.toLowerCase().endsWith('.torrent') && !isPrivateTelegram(l))) {
      await probeFile(l) != null ? files++ : others++;
      if (others > 0) break;
    }
    if (!mounted) return false;
    if (others > 0 && !notNow) {
      if (!await askTools(context, Tools.engine, why: 'Videos and music from web sites need these three.')) notNow = true;
    }
    if (!mounted) return false;
    // a plain file needs only the small one
    if (files > 0 && !Engine.ready && !await askTools(context, [Tools.aria], why: 'Files come faster and go on after a break with this small helper.')) return false;
    return mounted;
  }

  Future<void> _read() async {
    final ls = _links;
    if (ls.isEmpty) return setState(() => infoErr = 'Paste a link that starts with http');
    if (ls.length > 1) {
      setState(() {
        info = null;
        infoErr = null;
      });
      return;
    }
    setState(() {
      reading = true;
      info = null;
      infoErr = null;
      now = null;
      canOpen = false;
    });
    try {
      if (!await _need(ls)) return mounted ? setState(() => reading = false) : null;
      final i = await readLink(ls.first, say: (t) => mounted ? setState(() => now = t) : null);
      if (!mounted) return;
      setState(() {
        info = i;
        picked = {for (var k = 0; k < i.entries.length; k++) k};
        height = top == null ? null : i.heights.where((h) => h <= top!).firstOrNull;
        if (i.other.isEmpty && !i.isList && !i.hasVideo && i.duration != null) audio = true;
        // from a page: the main pictures and videos are ticked, not every small one
        if (i.other == 'media') {
          final main = {for (final (k, e) in i.entries.indexed) if (e['main'] == true || i.entries.length == 1) k};
          picked = main.isEmpty ? {0} : main;
        }
        final l = {...i.subLangs, ...i.autoLangs};
        subLangs = {if (l.contains('en')) 'en' else if (i.subLangs.isNotEmpty) i.subLangs.first};
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          infoErr = '$e'.replaceFirst('Exception: ', '');
          canOpen = WebEye.ready && !'$e'.contains('No internet');
        });
      }
    }
    if (mounted) setState(() => reading = false);
  }

  // ------------------------------------------------------------ the Satas window

  /// A browser window with its own empty profile: the user signs in or answers the site there, by hand.
  Future<void> _window(String url) async {
    try {
      final w = await WebEye.open(eyeDir, show: true);
      w.gone.future.then((_) => _up());
      setState(() => infoErr = null);
      final p = await w.page();
      await p.go(url);
    } catch (e) {
      if (mounted && WebEye.window == null) setState(() => infoErr = '$e'.replaceFirst('Exception: ', ''));
    }
    _up();
  }

  Future<void> _take2() async {
    setState(() {
      reading = true;
      now = 'Looking at the page in the Satas window…';
      infoErr = null;
    });
    try {
      final i = await takeFromWindow();
      if (!mounted) return;
      setState(() {
        info = i;
        fromPage = '${i.raw['page'] ?? ''}';
        final main = {for (final (k, e) in i.entries.indexed) if (e['main'] == true || i.entries.length == 1) k};
        picked = main.isEmpty ? {0} : main;
      });
      await WebEye.closeWindow();
    } catch (e) {
      if (mounted) setState(() => infoErr = '$e'.replaceFirst('Exception: ', ''));
    }
    if (mounted) setState(() => reading = false);
  }

  String? fromPage;

  Widget _windowCard() => Glass(
        tint: AppColors.cyan,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.web_asset_rounded, AppColors.cyan, 'The Satas window is open', subtitle: 'Sign in there if the site asks, open the post, or press play on the video. Then come back here.'),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('Take what is on the page', icon: Icons.download_rounded, busy: reading, onPressed: reading ? null : _take2),
            GlassButton('Close the window', icon: Icons.close_rounded, primary: false, onPressed: WebEye.closeWindow),
          ]),
        ]),
      );

  Map<String, dynamic> _opts({bool list = false, String? items}) => {
        'audio': audio, 'height': height, 'ext': ext, 'afmt': afmt, 'abr': abr, 'subs': subs, 'langs': info != null && subLangs.isNotEmpty ? subLangs.join(',') : langs, 'subFile': subFile,
        'meta': meta, 'sponsor': sponsor, 'chapters': chapters, 'thumbFile': thumbFile,
        if (part) 'from': from.text.trim(), if (part) 'to': to.text.trim(),
        'list': list, if (items != null) 'items': items,
        if (audio && lyrics) ...{'lyrics': true, 'artist': '${info?.raw['artist'] ?? info?.raw['creator'] ?? ''}', 'secs': info?.duration},
        if (info?.raw['as_browser'] == true) 'as_browser': true,
        if (info != null && info!.other.isEmpty && !info!.isList && !info!.hasVideo && info!.duration == null) 'kind': 'page',
      };

  Future<void> _go() async {
    var ls = _links.isEmpty && fromFile != null && info?.other == 'torrent' ? [fromFile!] : _links;
    if (ls.isEmpty && fromPage != null && info?.other == 'media') ls = [fromPage!];
    if (ls.isEmpty) return;
    if (info?.raw['go'] is String) ls = ['${info!.raw['go']}'];
    if (info == null || info!.other.isEmpty) {
      if (!audio && (info == null || info!.hasVideo)) top = height;
      Store.setJson('dl_last', {'audio': audio, 'ext': ext, 'afmt': afmt, 'abr': abr, 'top': ?top});
    }
    final media = info?.other == 'media' && info!.entries.indexed.any((e) => picked.contains(e.$1) && !_viaYt(e.$2)) && !Engine.ready;
    if (media && !await askTools(context, [Tools.aria], why: 'Files come faster and go on after a break with this small helper.')) return;
    if (!mounted || (ls.length > 1 || info == null) && !await _need(ls)) return;
    if (ls.length > 1 || info == null) if (!Engine.ready && !Helper.aria.ready && !Helper.tdl.ready) return _snack('Get the download tools first');
    final at = when?.millisecondsSinceEpoch ?? 0;
    DlJob mk(String url, String title, {String? thumb, String? site, bool list = false, String? items}) =>
        DlJob(id: newId() + url.hashCode.toRadixString(36), url: url, title: title, thumb: thumb, site: site, opt: _opts(list: list, items: items),
            state: at > 0 ? JobState.scheduled : JobState.queued)
          ..startAt = at;
    final o = info?.other ?? '';
    DlJob plain(String url, String title, Map<String, dynamic> opt, {String? thumb}) => DlJob(
        id: newId() + (url + title).hashCode.toRadixString(36), url: url, title: title, thumb: thumb, site: info?.site, opt: opt, state: at > 0 ? JobState.scheduled : JobState.queued)
      ..startAt = at;
    if (ls.length > 1) {
      _many(ls, mk);
      _snack('${ls.length} links added');
    } else if (o == 'file') {
      m.add(plain(ls.first, info!.title, {'kind': 'file'})..total = info!.size == 0 ? null : info!.size);
      _snack('Download started');
    } else if (o == 'telegram') {
      m.add(plain(ls.first, info!.title, {'kind': 'telegram'}));
    } else if (o == 'torrent') {
      if (picked.isEmpty) return _snack('Choose at least one file');
      final all = picked.length == info!.entries.length;
      m.add(plain(ls.first, info!.title, {'kind': 'torrent', 'torrent': info!.raw['torrent'], 'private': info!.raw['private'], if (!all) 'pick': (picked.toList()..sort()).map((k) => '${k + 1}').join(',')}));
      _snack('Torrent started');
    } else if (o == 'media') {
      if (picked.isEmpty) return _snack('Choose at least one');
      final names = <String>{};
      for (final k in picked.toList()..sort()) {
        final e = info!.entries[k], u = '${e['url']}';
        var n = '${e['title']}';
        if (extOf(n).isEmpty && e['kind'] == 'Picture') n = '$n.jpg';
        if (!names.add(n)) n = '${k + 1}_$n';
        m.add(plain(u, _viaYt(e) ? info!.title : n, {if (!_viaYt(e)) 'kind': 'file' else ..._opts(), 'referer': info!.raw['page']}, thumb: e['thumb'] as String? ?? (e['kind'] == 'Picture' ? u : info!.thumb)));
      }
      _snack('${picked.length} downloads started');
    } else if (info != null && info!.isList) {
      final all = picked.length == info!.entries.length;
      final items = (picked.toList()..sort()).map((k) => '${k + 1}').join(',');
      if (picked.isEmpty) return _snack('Choose at least one');
      m.add(mk(ls.first, '${info!.title} (${picked.length} of ${info!.entries.length})', thumb: info!.thumb, site: info!.site, list: true, items: all ? null : items));
      _snack('Playlist added');
    } else {
      m.add(mk(ls.first, info?.title ?? Uri.parse(ls.first).host, thumb: info?.thumb, site: info?.site));
      _snack(at > 0 ? 'Will start ${fmtTime(when!)}' : 'Download started');
    }
    setState(() {
      info = null;
      link.clear();
      fromPage = null;
      when = null;
      view = 0;
    });
  }

  Set<String> subLangs = {};

  /// Streams and players of other sites: yt-dlp puts them together.
  static bool _viaYt(Map e) => e['kind'] == 'Video stream' || e['kind'] == 'Page';

  /// Many links at once: each is looked at first, so a file, a torrent and a video each get the right helper.
  void _many(List<String> ls, DlJob Function(String, String) mk) {
    final social = ls.where((l) => socialSite(l) != null).toList();
    if (social.isNotEmpty) _socialMany(social, mk);
    for (final l in ls.where((l) => socialSite(l) == null)) {
      final j = mk(l, Uri.tryParse(l)?.host ?? 'Torrent');
      if (isTorrent(l) || isPrivateTelegram(l)) {
        readLink(l).then((i) {
          j
            ..title = i.title
            ..site = i.site
            ..opt = {'kind': i.other, 'torrent': i.raw['torrent'], 'private': i.raw['private']};
          m.add(j);
        }).catchError((e) => mounted ? _snack('$e'.replaceFirst('Exception: ', '')) : null);
        continue;
      }
      probeFile(l).then((i) {
        if (i != null) {
          j
            ..title = i.title
            ..site = i.site
            ..opt = {'kind': 'file'};
        }
        m.add(j);
      });
    }
  }

  /// Facebook and Instagram, one after the other: a post with pictures gives one download for each.
  Future<void> _socialMany(List<String> ls, DlJob Function(String, String) mk) async {
    var bad = 0;
    for (final l in ls) {
      try {
        final i = await readLink(l);
        if (i.other == 'media') {
          for (final e in i.entries.where((e) => e['main'] == true)) {
            m.add(DlJob(id: newId() + '${e['url']}'.hashCode.toRadixString(36), url: '${e['url']}', title: '${e['title']}', thumb: e['thumb'] as String? ?? '${e['url']}', site: i.site, opt: {'kind': 'file', 'referer': i.raw['page']}));
          }
        } else {
          m.add(mk('${i.raw['go'] ?? l}', i.title)
            ..thumb = i.thumb
            ..site = i.site);
        }
      } catch (_) {
        bad++;
      }
    }
    if (bad > 0 && mounted) _snack('$bad of ${ls.length} Facebook or Instagram links did not open. Try them one by one.');
  }

  Future<void> _torrentFile() async {
    final f = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Torrent', extensions: ['torrent'])]);
    if (f == null) return;
    link.text = '';
    setState(() {
      reading = true;
      info = null;
      infoErr = null;
    });
    try {
      if (!await _need([f.path])) return mounted ? setState(() => reading = false) : null;
      final i = await readLink(f.path);
      if (!mounted) return;
      setState(() {
        info = i;
        picked = {for (var k = 0; k < i.entries.length; k++) k};
        fromFile = f.path;
      });
    } catch (e) {
      if (mounted) setState(() => infoErr = '$e'.replaceFirst('Exception: ', ''));
    }
    if (mounted) setState(() => reading = false);
  }

  String? fromFile;

  @override
  Widget build(BuildContext context) {
    final q = search.text.trim().toLowerCase();
    final list = m.jobs.where((j) {
      final ok = view == 2 || (view == 1 ? j.state == JobState.done : j.state != JobState.done);
      return ok && (q.isEmpty || j.title.toLowerCase().contains(q) || j.url.toLowerCase().contains(q));
    }).toList();
    final running = m.jobs.where((j) => j.state == JobState.running).toList();
    final speed = running.fold<double>(0, (a, j) => a + j.speed);
    return GlassPage(
      title: 'Downloads',
      subtitle: running.isEmpty ? 'Videos, music, pictures, torrents and any file, from almost any site' : '${running.length} downloading • ${fmtRate(speed)}',
      parts: 'Downloads',
      actions: [
        IconButton(tooltip: 'Open the downloads folder', onPressed: _openFolder, icon: Icon(Icons.folder_open_rounded, color: AppColors.text)),
        IconButton(tooltip: 'Downloader settings', onPressed: () => setState(() => showSettings = !showSettings), icon: Icon(Icons.tune_rounded, color: AppColors.text)),
      ],
      children: [
        if (showSettings || Tools.missing(Tools.engine).isNotEmpty) _engineCard(),
        _input(),
        if (WebEye.window != null) _windowCard(),
        if (reading) Glass(child: Row(children: [const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)), const SizedBox(width: 14), Expanded(child: Text(now ?? 'Reading the link…', style: T.body))])),
        if (infoErr != null)
          Glass(
            tint: AppColors.red,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(infoErr!, style: T.body),
              if (canOpen && _links.isNotEmpty && WebEye.window == null) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  GlassButton(socialSite(_links.first) != null ? 'Sign in and open it' : 'Open it in a window', icon: Icons.web_asset_rounded, onPressed: () => _window(_links.first)),
                  if (infoErr!.contains('sign') && (Store.get('dl_cookies') ?? '').isEmpty && cookieSources().isNotEmpty)
                    GlassButton('Use my ${cookieSources().first.$1} sign-in', icon: Icons.login_rounded, primary: false, onPressed: () {
                      Store.put('dl_cookies', cookieSources().first.$2);
                      _read();
                    }),
                ]),
                const SizedBox(height: 8),
                const Text('It opens a separate browser window with its own empty profile. You type any password there yourself; Satas does not see it.', style: T.small),
              ],
            ]),
          ),
        if (info != null || _links.length > 1) _options(),
        if (showSettings) _settings(),
        Row(children: [
          Expanded(child: Segmented(options: ['Active ${m.jobs.where((j) => j.state != JobState.done).length}', 'Finished ${m.jobs.where((j) => j.state == JobState.done).length}', 'All'], selected: view, onChanged: (i) => setState(() => view = i))),
        ]),
        Part('Search and pause buttons', Row(children: [
          if (m.jobs.length > 8) Expanded(child: TextField(controller: search, onChanged: (_) => setState(() {}), decoration: glassInput('Search downloads', icon: Icons.search_rounded))),
          if (m.jobs.length > 8) const SizedBox(width: 8) else const Spacer(),
          if (view == 0 && list.isNotEmpty) ...[
            IconButton(tooltip: 'Pause all', onPressed: m.pauseAll, icon: Icon(Icons.pause_circle_rounded, color: AppColors.text)),
            IconButton(tooltip: 'Resume all', onPressed: m.resumeAll, icon: Icon(Icons.play_circle_rounded, color: AppColors.text)),
          ],
          if (view == 1 && list.isNotEmpty) IconButton(tooltip: 'Clear finished (files stay)', onPressed: m.clearFinished, icon: Icon(Icons.clear_all_rounded, color: AppColors.text)),
        ])),
        if (list.isEmpty) EmptyHint(Icons.download_rounded, view == 1 ? 'Nothing finished yet' : 'No downloads here', 'Paste a link above. YouTube, Facebook, Instagram, TikTok, X, SoundCloud and many more.'),
        for (final j in list.take(150)) _JobTile(j, key: ValueKey(j.id)),
        if (view != 0 && m.jobs.isNotEmpty)
          Part('Summary', () {
            final ok = m.jobs.where((j) => j.state == JobState.done).toList();
            return SummaryCard(numbers: [
              ('Finished', '${ok.length}'),
              ('Size', fmtBytes(ok.fold<int>(0, (a, j) => a + (j.total ?? 0)))),
              ('Not finished', '${m.jobs.length - ok.length}'),
              ('Sites', ok.map((j) => j.site ?? '').where((x) => x.isNotEmpty).toSet().take(4).join(', ')),
            ]);
          }()),
      ],
    );
  }

  // ------------------------------------------------------------ input

  Widget _input() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: link,
            minLines: 1,
            maxLines: 5,
            onSubmitted: (_) => _read(),
            onChanged: (_) => setState(() {}),
            style: T.body,
            decoration: glassInput('Paste a link here', icon: Icons.link_rounded),
          ),
          const SizedBox(height: 12),
          Row(children: [
            if (link.text.trim().isEmpty)
              GlassButton('Paste', icon: Icons.content_paste_go_rounded, busy: reading, onPressed: reading ? null : _paste)
            else
              GlassButton(_links.length > 1 ? 'Look at ${_links.length} links' : 'Go', icon: Icons.arrow_forward_rounded, busy: reading, onPressed: reading ? null : _read),
            const Spacer(),
            if (link.text.isNotEmpty)
              IconButton(
                  tooltip: 'Clear',
                  onPressed: () => setState(() {
                        link.clear();
                        info = null;
                        infoErr = null;
                        fromPage = null;
                      }),
                  icon: const Icon(Icons.close_rounded, color: AppColors.sub)),
            IconButton(tooltip: 'Open a .torrent file', onPressed: _torrentFile, icon: const Icon(Icons.hub_rounded, color: AppColors.sub)),
          ]),
        ]),
      );

  // ------------------------------------------------------------ options

  Widget _options() {
    final i = info;
    final many = _links.length > 1;
    final heights = i?.heights ?? const [2160, 1440, 1080, 720, 480, 360];
    final ff = Engine.hasFfmpeg;
    final o = i?.other ?? '';
    final isFile = o.isNotEmpty || i != null && !i.isList && !i.hasVideo && i.duration == null;
    String dur(double s) => fmtDuration(Duration(seconds: s.round()));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (i != null)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (i.thumb != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.network(i.thumb!, width: 200, height: 112, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(width: 200, height: 112)),
              ),
            if (i.thumb != null) const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(i.title, style: T.title.copyWith(fontSize: 18), maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  if (i.site.isNotEmpty) Pill(i.site, AppColors.cyan),
                  if (i.uploader.isNotEmpty) Pill(i.uploader, AppColors.violet),
                  if (i.duration != null) Pill(dur(i.duration!), AppColors.amber),
                  if (i.isList) Pill('${i.entries.length} items', AppColors.green),
                  if (i.live) Pill('LIVE', AppColors.red),
                  if (o == 'file') Pill(kindOfFile(i.title), AppColors.green),
                  if (o == 'file' || o == 'torrent') Pill(i.size == 0 ? 'Size not known' : fmtBytes(i.size), AppColors.amber),
                  if (o == 'file' && i.raw['parts'] == true) Pill(Helper.aria.ready ? 'In $dlParts parts at once' : 'Can come in parts', AppColors.cyan),
                  if (o == 'torrent') Pill('${i.entries.length} file${i.entries.length == 1 ? '' : 's'}', AppColors.green),
                  if (o == 'media') Pill('${i.entries.length} found on the page', AppColors.green),
                ]),
              ]),
            ),
          ]),
        if (o == 'telegram') ...[
          const SizedBox(height: 12),
          Text(Telegram.signedIn ? 'Uses your own Telegram account, and only for groups you are in. Some groups or files may still refuse.' : 'Sign in to Telegram once: Downloader settings, Telegram. You scan a code with your phone; Satas sees no password.', style: T.sub),
        ],
        if (many) Text('${_links.length} links. They all use the choices below.', style: T.title),
        if (!isFile) ...[
          const SizedBox(height: 16),
          Segmented(options: const ['Video', 'Music'], selected: audio ? 1 : 0, onChanged: (k) => setState(() => audio = k == 1)),
          const SizedBox(height: 12),
          if (!audio)
            Wrap(spacing: 8, runSpacing: 8, children: [
              _chip('Best${more ? '' : _size(i?.sizeFor(heights.firstOrNull))}', height == null, () => setState(() => height = null)),
              for (final h in more ? heights.take(8) : _few(heights)) _chip('${_label(h)}${_size(i?.sizeFor(h))}', height == h, () => setState(() => height = h)),
            ])
          else if (!more)
            Text(!ff || afmt == 'best' ? 'The original sound' : '${afmt.toUpperCase()}, ${abr == '0' || afmt == 'flac' || afmt == 'wav' ? 'best quality' : abr.toLowerCase()}', style: T.sub),
          if (more) ...[
            if (audio) ...[
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (ff) for (final f in ['mp3', 'm4a', 'opus', 'flac', 'wav']) _chip(f.toUpperCase(), afmt == f, () => setState(() => afmt = f)),
                _chip('Original${_size(i?.sizeFor(null, audioOnly: true))}', afmt == 'best', () => setState(() => afmt = 'best')),
              ]),
              if (ff && (afmt == 'mp3' || afmt == 'm4a' || afmt == 'opus')) ...[
                const SizedBox(height: 10),
                Segmented(options: const ['Best', '320k', '192k', '128k'], selected: ['0', '320K', '192K', '128K'].indexOf(abr), onChanged: (k) => setState(() => abr = ['0', '320K', '192K', '128K'][k])),
              ],
            ] else if (ff) ...[
              const SizedBox(height: 10),
              Segmented(options: const ['MP4 (plays everywhere)', 'MKV', 'WebM'], selected: ['mp4', 'mkv', 'webm'].indexOf(ext), onChanged: (k) => setState(() => ext = ['mp4', 'mkv', 'webm'][k])),
            ],
            const SizedBox(height: 14),
            const Text('Extras', style: T.sub),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _toggle('Subtitles', subs, (v) => subs = v),
              if (audio) _toggle('Lyrics (.lrc)', lyrics, (v) => lyrics = v),
              if (ff) _toggle('Cover, title and chapters', meta, (v) => meta = v),
              if (ff) _toggle('Skip sponsor parts', sponsor, (v) => sponsor = v),
              if (ff && !many) _toggle('Only a part', part, (v) => part = v),
              if (ff) _toggle('Split by chapters', chapters, (v) => chapters = v),
              _toggle('Save cover picture', thumbFile, (v) => thumbFile = v),
            ]),
          ],
          if (!ff) ...[
            const SizedBox(height: 8),
            Text('1080p and above, MP3 and cutting need ffmpeg (settings, top right).', style: T.small.copyWith(color: AppColors.amber)),
          ],
          if (subs) ...[
            if (i != null && (i.subLangs.isNotEmpty || i.autoLangs.isNotEmpty)) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final l in {...i.subLangs.take(24), ...i.autoLangs.where((l) => const {'en', 'bn', 'hi', 'ar', 'es'}.contains(l))})
                  _toggle('${_langName(l)}${i.subLangs.contains(l) ? '' : ' (automatic)'}', subLangs.contains(l), (v) => v ? subLangs.add(l) : subLangs.remove(l)),
              ]),
            ],
            const SizedBox(height: 10),
            Row(children: [
              if (i == null || (i.subLangs.isEmpty && i.autoLangs.isEmpty)) Expanded(
                child: TextField(
                  controller: TextEditingController(text: langs),
                  onChanged: (v) => langs = v.trim().isEmpty ? 'en.*' : v.trim(),
                  decoration: glassInput('Languages, e.g. en.*,bn  (all = every language)', icon: Icons.subtitles_rounded),
                ),
              ),
              const SizedBox(width: 10),
              _toggle('Separate .srt file', subFile, (v) => subFile = v),
            ]),
          ],
          if (part) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: from, decoration: glassInput('From, e.g. 1:20', icon: Icons.content_cut_rounded))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: to, decoration: glassInput('To, e.g. 2:05 (empty = end)'))),
            ]),
          ],
        ],
        if (i != null && (i.isList || (i.entries.length > 1 && (o == 'torrent' || o == 'media')))) ...[
          const SizedBox(height: 14),
          Row(children: [
            Text('${picked.length} of ${i.entries.length} chosen${o == 'torrent' ? ' • ${fmtBytes(picked.fold<int>(0, (a, k) => a + ((i.entries[k]['size'] as num?)?.toInt() ?? 0)))}' : ''}', style: T.title),
            const Spacer(),
            TextButton(onPressed: () => setState(() => picked = {for (var k = 0; k < i.entries.length; k++) k}), child: const Text('All')),
            if (o == 'media')
              if ({for (final e in i.entries) _group(e)}.length > 1)
                for (final t in {for (final e in i.entries) _group(e)})
                  TextButton(onPressed: () => setState(() => picked = {for (final (k, e) in i.entries.indexed) if (_group(e) == t) k}), child: Text(t)),
            TextButton(onPressed: () => setState(() => picked = {}), child: const Text('None')),
          ]),
          if (o == 'media') _grid(i) else ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: i.entries.length,
              itemBuilder: (_, k) {
                final e = i.entries[k];
                return CheckboxListTile(
                  dense: true,
                  value: picked.contains(k),
                  onChanged: (v) => setState(() => v == true ? picked.add(k) : picked.remove(k)),
                  title: Text('${k + 1}. ${e['title'] ?? e['id']}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: o.isNotEmpty ? Text([if (e['kind'] != null) '${e['kind']}', if (e['size'] is num) fmtBytes((e['size'] as num).toInt())].join(' • '), style: T.small) : e['duration'] is num ? Text(dur((e['duration'] as num).toDouble()), style: T.small) : null,
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          GlassButton(when != null ? 'Download at ${fmtTime(when!)}' : o == 'media' && picked.length > 1 ? 'Download ${picked.length}' : 'Download', icon: Icons.download_rounded, onPressed: _go),
          if (more) GlassButton(when == null ? 'Start later' : 'Change time', icon: Icons.schedule_rounded, primary: false, onPressed: _pickTime),
          if (when != null) TextButton(onPressed: () => setState(() => when = null), child: const Text('Start now instead')),
          TextButton.icon(onPressed: () => _setMore(!more), icon: Icon(more ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20), label: Text(more ? 'Fewer options' : 'More options')),
        ]),
      ]),
    );
  }

  /// The three qualities people choose most.
  static List<int> _few(List<int> l) {
    final out = <int>{};
    for (final want in const [1080, 720, 360]) {
      final h = l.where((h) => h <= want).firstOrNull;
      if (h != null && h != l.first) out.add(h);
    }
    return out.toList();
  }

  static String _group(Map e) => switch ('${e['kind']}') { 'Picture' => 'Pictures', 'Video' || 'Video stream' || 'Page' => 'Videos', 'Music' => 'Music', _ => 'Files' };

  bool small = false; // the small pictures of a page too

  Widget _grid(LinkInfo i) {
    final all = i.entries.indexed.toList(), main = all.where((e) => e.$2['main'] == true).toList();
    final show = small || main.isEmpty ? all : main;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: GridView.builder(
          shrinkWrap: true,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 170, mainAxisSpacing: 10, crossAxisSpacing: 10),
          itemCount: show.length,
          itemBuilder: (_, n) {
            final (k, e) = show[n];
            final on = picked.contains(k), pic = e['kind'] == 'Picture', img = e['thumb'] ?? (pic ? e['url'] : null);
            Widget blank() => Center(child: Icon(switch (_group(e)) { 'Videos' => Icons.movie_rounded, 'Music' => Icons.music_note_rounded, 'Pictures' => Icons.image_rounded, _ => Icons.insert_drive_file_rounded }, size: 36, color: AppColors.sub));
            final size = e['w'] is num && e['h'] is num ? '${e['w']} × ${e['h']}' : e['size'] is num ? fmtBytes((e['size'] as num).toInt()) : '';
            return Tooltip(
              message: '${e['title']}',
              waitDuration: const Duration(milliseconds: 700),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => on ? picked.remove(k) : picked.add(k)),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: on ? AppColors.cyan : Colors.white.withValues(alpha: 0.12), width: on ? 3 : 1)),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: 0.05)),
                  child: Stack(fit: StackFit.expand, children: [
                    img == null ? blank() : Opacity(opacity: on ? 1 : 0.55, child: Image.network('$img', cacheWidth: 340, fit: BoxFit.cover, errorBuilder: (_, _, _) => blank())),
                    if (!pic && img != null) const Align(child: Icon(Icons.play_circle_fill_rounded, size: 40, color: Colors.white70)),
                    if (on) Positioned(top: 8, right: 8, child: Icon(Icons.check_circle_rounded, color: AppColors.cyan)),
                    if (size.isNotEmpty)
                      Positioned(
                        left: 8,
                        bottom: 8,
                        child: Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)), child: Text(size, style: T.small.copyWith(color: Colors.white))),
                      ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
      if (main.isNotEmpty && main.length < all.length) TextButton(onPressed: () => setState(() => small = !small), child: Text(small ? 'Hide the small ones' : 'Show the small ones too (${all.length - main.length})')),
    ]);
  }

  static String _langName(String l) => const {'en': 'English', 'bn': 'Bangla', 'hi': 'Hindi', 'ar': 'Arabic', 'es': 'Spanish', 'fr': 'French', 'de': 'German', 'ja': 'Japanese', 'ko': 'Korean', 'ur': 'Urdu', 'en-US': 'English (US)', 'en-GB': 'English (UK)'}[l] ?? l;
  String _label(int h) => h >= 4320 ? '8K' : h >= 2160 ? '4K' : h >= 1440 ? '2K' : '${h}p';
  String _size(int? b) => b == null || b <= 0 ? '' : ' • ${fmtBytes(b)}';

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours: 1))));
    if (t == null) return;
    final n = DateTime.now();
    var d = DateTime(n.year, n.month, n.day, t.hour, t.minute);
    if (d.isBefore(n)) d = d.add(const Duration(days: 1));
    setState(() => when = d);
  }

  Widget _chip(String t, bool on, VoidCallback tap) => ChoiceChip(
        label: Text(t),
        selected: on,
        onSelected: (_) => tap(),
        labelStyle: T.body.copyWith(color: on ? Colors.black : AppColors.text, fontWeight: FontWeight.w700),
        selectedColor: AppColors.cyan,
        backgroundColor: Colors.white.withValues(alpha: 0.06),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        showCheckmark: false,
      );

  Widget _toggle(String t, bool on, void Function(bool) set) => FilterChip(
        label: Text(t),
        selected: on,
        onSelected: (v) => setState(() => set(v)),
        labelStyle: T.body.copyWith(color: on ? Colors.black : AppColors.text, fontWeight: FontWeight.w600),
        selectedColor: AppColors.cyan,
        checkmarkColor: Colors.black,
        backgroundColor: Colors.white.withValues(alpha: 0.06),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      );

  // ------------------------------------------------------------ engine + settings

  Widget _engineCard() {
    final miss = Tools.missing(Tools.engine);
    return Glass(
      tint: miss.isEmpty ? null : AppColors.amber,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.download_for_offline_rounded, miss.isEmpty ? AppColors.green : AppColors.amber, 'Download tools',
            subtitle: miss.isEmpty ? 'Ready. The icon beside each looks for a newer version.' : 'Videos and music need one download, only this first time (${Tools.size(miss)} MB).',
            trailing: IconButton(
              tooltip: showTools ? 'Show less' : 'Show the tools and their update icons',
              onPressed: () => setState(() => showTools = !showTools),
              icon: Icon(showTools ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.text),
            )),
        if (miss.isNotEmpty) ...[
          const SizedBox(height: 10),
          ListenableBuilder(
            listenable: Listenable.merge(miss),
            builder: (context, _) {
              final now = miss.where((t) => t.busy).firstOrNull;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (now != null && !showTools) ...[
                  LinearProgressIndicator(value: now.part, minHeight: 4, borderRadius: BorderRadius.circular(2)),
                  const SizedBox(height: 4),
                  Text(now.say, style: T.small),
                  const SizedBox(height: 10),
                ],
                GlassButton('Yes, get them now', icon: Icons.download_rounded, busy: now != null, onPressed: now != null ? null : () => askTools(context, Tools.engine).then((ok) => ok ? m.pump() : null)),
              ]);
            },
          ),
        ],
        if (showTools) ...[
          const SizedBox(height: 10),
          for (final t in [...Tools.engine, Tools.aria, Tools.tdl]) ToolRow(t, changed: _up),
          if (Helper.tdl.ready)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 32),
              child: GlassButton(Telegram.signedIn ? 'Telegram: sign in again' : 'Telegram: sign in', icon: Icons.qr_code_rounded, primary: !Telegram.signedIn, onPressed: () async {
                await Telegram.signIn();
                if (mounted) setState(() {});
              }),
            ),
        ],
      ]),
    );
  }

  Widget _settings() {
    final folder = (Store.get('dl_folder') ?? '').isEmpty ? defaultFolder() : Store.get('dl_folder')!;
    final cookies = Store.get('dl_cookies') ?? '', sources = cookieSources();
    Widget row(String t, String sub, Widget w) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t, style: T.title), Text(sub, style: T.small)])),
            const SizedBox(width: 12),
            w,
          ]),
        );
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.tune_rounded, AppColors.cyan, 'Downloader settings'),
        const SizedBox(height: 8),
        row('Save to', folder, GlassButton('Change', icon: Icons.folder_rounded, primary: false, onPressed: () async {
          final d = await getDirectoryPath(initialDirectory: folder);
          if (d != null) setState(() => Store.put('dl_folder', d));
        })),
        row('Folder for each site', 'YouTube, Facebook… each get their own folder', Switch(value: Store.flagOf('dl_per_site', def: true), onChanged: (v) => setState(() => Store.setFlag('dl_per_site', v)))),
        row('Downloads at the same time', '${m.parallel}', SizedBox(width: 220, child: Slider(value: m.parallel.toDouble(), min: 1, max: 6, divisions: 5, label: '${m.parallel}', onChanged: (v) => setState(() => Store.setJson('dl_parallel', v.round()))))),
        row('Connections per download', 'More = faster on big videos ($dlParts)',
            SizedBox(width: 220, child: Slider(value: dlParts.toDouble(), min: 1, max: 16, divisions: 15, label: '$dlParts', onChanged: (v) => setState(() => Store.setJson('dl_frags', v.round()))))),
        row('Speed limit', 'Leave room for calls and browsing', SizedBox(
          width: 220,
          child: Segmented(options: const ['None', '1 MB/s', '5 MB/s', '20 MB/s'], selected: ['', '1M', '5M', '20M'].indexOf(Store.get('dl_rate') ?? '').clamp(0, 3), onChanged: (k) => setState(() => Store.put('dl_rate', ['', '1M', '5M', '20M'][k]))),
        )),
        row('Show every option', 'File type, subtitles, cutting, start later. Off = only quality and Download.', Switch(value: more, onChanged: _setMore)),
        if (eyeDir.existsSync())
          row('Sign-ins in the Satas window', eyeSites.isEmpty ? 'Kept only on this computer, in its own browser profile' : '${eyeSites.join(', ')}. Kept only on this computer', GlassButton('Forget them', icon: Icons.logout_rounded, primary: false, onPressed: () async {
            await WebEye.closeWindow();
            try {
              eyeDir.deleteSync(recursive: true);
              Store.setJson('dl_eye', <String>[]);
              if (mounted) setState(() => _snack('Forgotten'));
            } catch (_) {
              if (mounted) _snack('The window is still closing. Try again in a moment.');
            }
          })),
        row('Skip ones I already have', 'Remembers every saved video, handy for channels and playlists', Switch(value: Store.flagOf('dl_archive'), onChanged: (v) => setState(() => Store.setFlag('dl_archive', v)))),
        row('Offer copied links', 'When you copy a link, Satas asks if you want it. Off = Satas never reads the clipboard.', Switch(value: Store.flagOf('dl_clip'), onChanged: (v) => setState(() => Store.setFlag('dl_clip', v)))),
        row('Use my browser sign-in', cookies.isEmpty ? 'Off. Needed only for private or age-limited videos. Cookies are read on this PC and sent only to that site.' : 'On. Firefox and LibreWolf work best; Chrome and Edge lock theirs',
            DropdownButton<String>(
              value: sources.any((s) => s.$2 == cookies) ? cookies : '',
              dropdownColor: const Color(0xFF14202A),
              items: [
                const DropdownMenuItem(value: '', child: Text('Off', style: T.body)),
                for (final b in sources) DropdownMenuItem(value: b.$2, child: Text(b.$1, style: T.body)),
              ],
              onChanged: (v) => setState(() => Store.put('dl_cookies', v)),
            )),
      ]),
    );
  }

  void _openFolder() {
    final f = (Store.get('dl_folder') ?? '').isEmpty ? defaultFolder() : Store.get('dl_folder')!;
    Directory(f).createSync(recursive: true);
    Process.run('explorer', [f]);
  }
}

class _JobTile extends StatelessWidget {
  final DlJob j;
  const _JobTile(this.j, {super.key});

  @override
  Widget build(BuildContext context) {
    final m = DlManager.i;
    final c = switch (j.state) {
      JobState.done => AppColors.green,
      JobState.failed => AppColors.red,
      JobState.paused => AppColors.amber,
      JobState.scheduled => AppColors.violet,
      _ => AppColors.cyan,
    };
    final status = switch (j.state) {
      JobState.running => [
          j.stage,
          if (j.total != null) '${fmtBytes(j.done ?? 0)} of ${fmtBytes(j.total!)}',
          if (j.speed > 0) fmtRate(j.speed),
          if (j.eta != null && j.eta! > 0) '${fmtDuration(Duration(seconds: j.eta!))} left',
        ].where((s) => s.isNotEmpty).join(' • '),
      JobState.queued => 'Waiting for a free slot',
      JobState.scheduled => 'Starts ${fmtTime(DateTime.fromMillisecondsSinceEpoch(j.startAt))}',
      JobState.paused => 'Paused${j.progress > 0 ? ' at ${(j.progress * 100).toStringAsFixed(0)}%' : ''}',
      JobState.done => 'Saved${j.total != null ? ' • ${fmtBytes(j.total!)}' : ''} • ${niceDate(DateTime.fromMillisecondsSinceEpoch(j.finished))}',
      JobState.failed => j.error ?? 'Failed',
    };
    return Glass(
      padding: const EdgeInsets.all(14),
      tint: j.state == JobState.failed ? AppColors.red : null,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: j.thumb == null
              ? Container(width: 112, height: 63, color: c.withValues(alpha: 0.15), child: Icon(switch (j.opt['kind']) { 'torrent' => Icons.hub_rounded, 'telegram' => Icons.send_rounded, 'file' => Icons.insert_drive_file_rounded, _ => Icons.movie_rounded }, color: c))
              : Image.network(j.thumb!, width: 112, height: 63, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 112, height: 63, color: c.withValues(alpha: 0.15))),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(j.title, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Text(status, style: T.small.copyWith(color: j.state == JobState.failed ? AppColors.red : null), maxLines: 3, overflow: TextOverflow.ellipsis),
            if (j.state == JobState.running || j.state == JobState.paused) ...[
              const SizedBox(height: 8),
              GlassBar(j.progress, colors: [c, AppColors.violet], height: 7),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        if (j.state == JobState.running || j.state == JobState.queued || j.state == JobState.scheduled)
          IconButton(tooltip: 'Pause', onPressed: () => m.pause(j), icon: const Icon(Icons.pause_rounded, color: AppColors.text)),
        if (j.state == JobState.paused || j.state == JobState.failed)
          IconButton(tooltip: j.state == JobState.failed ? 'Try again' : 'Resume', onPressed: () => m.resume(j), icon: Icon(j.state == JobState.failed ? Icons.refresh_rounded : Icons.play_arrow_rounded, color: AppColors.text)),
        if (j.state == JobState.done && j.file != null) ...[
          IconButton(tooltip: 'Open', onPressed: () => Process.run('explorer', [j.file!]), icon: const Icon(Icons.play_circle_outline_rounded, color: AppColors.text)),
          IconButton(tooltip: 'Show in folder', onPressed: () => Process.run('explorer', ['/select,', j.file!]), icon: const Icon(Icons.folder_rounded, color: AppColors.text)),
        ],
        PopupMenuButton<int>(
          icon: const Icon(Icons.more_vert_rounded, color: AppColors.sub),
          color: const Color(0xFF14202A),
          onSelected: (k) async {
            if (k == 0) Clipboard.setData(ClipboardData(text: j.url));
            if (k == 1) {
              m.add(DlJob(id: newId(), url: j.url, title: j.title, thumb: j.thumb, site: j.site, opt: j.opt));
            }
            if (k == 2) m.remove(j);
            if (k == 3 && await confirmDelete(context, 'this file')) m.remove(j, deleteFile: true);
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 0, child: Text('Copy link')),
            const PopupMenuItem(value: 1, child: Text('Download again')),
            const PopupMenuItem(value: 2, child: Text('Remove from list (keep file)')),
            if (j.file != null && j.state == JobState.done) const PopupMenuItem(value: 3, child: Text('Delete file')),
          ],
        ),
      ]),
    );
  }
}
