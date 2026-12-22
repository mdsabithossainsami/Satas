import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'secure_folder_page.dart';
import 'tools/common.dart' show glassInput;
import 'web_browser_page.dart';

// ---------------------------------------------------------------- settings + helpers

/// Downloader settings (Store key "dl_cfg").
class DlCfg {
  static String video = '1080';
  static String audio = 'mp3';
  static bool subs = false;
  static bool cookies = false;
  static bool subFiles = false;
  static String container = 'mp4';
  static bool autoUpdate = true;
  static bool clipboard = true;
  static bool wifiOnly = false;
  static String rate = '';
  static bool siteFolders = true;
  static bool ownPlayer = true;
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    final j = await Store.json('dl_cfg');
    if (j is Map) {
      video = '${j['video'] ?? video}';
      audio = '${j['audio'] ?? audio}';
      subs = j['subs'] == true;
      cookies = j['cookies'] == true;
      subFiles = j['subFiles'] == true;
      container = j['container'] == 'mkv' ? 'mkv' : 'mp4';
      autoUpdate = j['autoUpdate'] != false;
      clipboard = j['clipboard'] != false;
      wifiOnly = j['wifiOnly'] == true;
      rate = '${j['rate'] ?? ''}';
      siteFolders = j['siteFolders'] != false;
      ownPlayer = j['ownPlayer'] != false;
    }
    _loaded = true;
  }

  static Future<void> save() => Store.setJson('dl_cfg', {
        'video': video,
        'audio': audio,
        'subs': subs,
        'cookies': cookies,
        'subFiles': subFiles,
        'container': container,
        'autoUpdate': autoUpdate,
        'clipboard': clipboard,
        'wifiOnly': wifiOnly,
        'rate': rate,
        'siteFolders': siteFolders,
        'ownPlayer': ownPlayer,
      });
}

/// True inside the share popup (ShareActivity): messages go to an Android toast, since the popup closes right away.
bool dlPopupMode = false;

void dlToast(BuildContext context, String msg) {
  if (dlPopupMode) {
    PhoneApi.nativeToast(msg);
  } else {
    toast(context, msg);
  }
}

/// The first web link inside shared text ("Watch this https://youtu.be/…").
String? findUrl(String text) {
  final m = RegExp(r'https?://[^\s<>"]+').firstMatch(text);
  if (m != null) return m.group(0)!.replaceAll(RegExp(r'[).,;!?]+$'), '');
  final t = text.trim();
  if (RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(t)) return 'https://$t';
  return null;
}

/// Popular sites for the quick buttons.
const dlSites = [
  ('YouTube', 'https://m.youtube.com', Icons.smart_display_rounded, Color(0xFFFF4E45)),
  ('YT Music', 'https://music.youtube.com', Icons.library_music_rounded, Color(0xFFFF2D55)),
  ('Facebook', 'https://m.facebook.com', Icons.facebook_rounded, Color(0xFF4C8DFF)),
  ('Instagram', 'https://www.instagram.com', Icons.camera_alt_rounded, Color(0xFFE1306C)),
  ('TikTok', 'https://www.tiktok.com', Icons.music_note_rounded, Color(0xFF3EE6C8)),
  ('X', 'https://x.com', Icons.alternate_email_rounded, Color(0xFFE6E9FF)),
  ('Pinterest', 'https://www.pinterest.com', Icons.push_pin_rounded, Color(0xFFE60023)),
  ('Reddit', 'https://www.reddit.com', Icons.forum_rounded, Color(0xFFFF6B3D)),
  ('SoundCloud', 'https://soundcloud.com', Icons.graphic_eq_rounded, Color(0xFFFF7700)),
  ('Bilibili', 'https://m.bilibili.tv', Icons.live_tv_rounded, Color(0xFF00A1D6)),
  ('Search', 'https://duckduckgo.com', Icons.travel_explore_rounded, Color(0xFFFFC857)),
];

/// The quick buttons you see: the list above minus the ones you hid, plus your own (Store key "dl_sites").
class DlSites {
  static final changes = ValueNotifier<int>(0);
  static List<Json> mine = [];
  static Set<String> hidden = {};
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    final j = asJson(await Store.json('dl_sites'));
    mine = asJsonList(j['mine']);
    hidden = ((j['hidden'] as List?) ?? const []).map((e) => '$e').toSet();
    _loaded = true;
    changes.value++;
  }

  static Future<void> _save() async {
    changes.value++;
    await Store.setJson('dl_sites', {'mine': mine, 'hidden': hidden.toList()});
  }

  static List<(String, String, IconData, Color)> get all => [
        for (final s in dlSites)
          if (!hidden.contains(s.$2)) s,
        for (final m in mine) ('${m['n']}', '${m['u']}', Icons.language_rounded, AppColors.cyan),
      ];

  static Future<void> add(BuildContext context) async {
    final u = TextEditingController(), n = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Add a site'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: u, autofocus: true, keyboardType: TextInputType.url, autocorrect: false, decoration: glassInput('example.com', icon: Icons.link_rounded)),
          const SizedBox(height: 10),
          TextField(controller: n, maxLength: 16, decoration: glassInput('Name (optional)', icon: Icons.title_rounded)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add'))],
      ),
    );
    if (ok != true || !context.mounted) return;
    final url = findUrl(u.text.trim())?.replaceFirst('http://', 'https://');
    final host = Uri.tryParse(url ?? '')?.host ?? '';
    if (url == null || !host.contains('.')) return dlToast(context, 'Type a web address, like example.com');
    if (hidden.remove(url) || all.any((s) => s.$2 == url)) return _save();
    final name = n.text.trim().isNotEmpty ? n.text.trim() : host.replaceFirst(RegExp(r'^(www|m)\.'), '').split('.').first;
    mine.add({'n': name[0].toUpperCase() + name.substring(1), 'u': url});
    await _save();
  }

  static Future<void> remove(BuildContext context, String name, String url) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove $name?'),
        content: const Text('Only this button goes away. Add the address again to bring it back.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove'))],
      ),
    );
    if (ok != true) return;
    if (mine.any((m) => m['u'] == url)) {
      mine.removeWhere((m) => m['u'] == url);
    } else {
      hidden.add(url);
    }
    await _save();
  }
}

IconData kindIcon(String kind, [String mime = '']) => switch (kind) {
      'video' => Icons.movie_rounded,
      'audio' => Icons.music_note_rounded,
      'image' => Icons.image_rounded,
      _ => mime.startsWith('image/')
          ? Icons.image_rounded
          : mime.startsWith('video/')
              ? Icons.movie_rounded
              : mime.startsWith('audio/')
                  ? Icons.music_note_rounded
                  : Icons.insert_drive_file_rounded,
    };

Color kindColor(String kind, [String mime = '']) => switch (kindIcon(kind, mime)) {
      Icons.movie_rounded => AppColors.pink,
      Icons.music_note_rounded => AppColors.violet,
      Icons.image_rounded => AppColors.amber,
      _ => AppColors.cyan,
    };

String fmtSecs(num? s) {
  if (s == null || s <= 0) return '';
  final d = Duration(seconds: s.round());
  final h = d.inHours, m = d.inMinutes % 60, sec = d.inSeconds % 60;
  return h > 0 ? '$h:${'$m'.padLeft(2, '0')}:${'$sec'.padLeft(2, '0')}' : '$m:${'$sec'.padLeft(2, '0')}';
}

/// Live download list shared by the card and the page.
class DlJobs {
  static final jobs = ValueNotifier<List<Json>>([]);
  static final historyChanged = ValueNotifier<int>(0);
  static Timer? _t;
  static int _listeners = 0;
  static final Set<String> _done = {};

  static void watch() {
    _listeners++;
    _t ??= Timer.periodic(const Duration(milliseconds: 700), (_) => refresh());
    refresh();
  }

  static void unwatch() {
    _listeners--;
    if (_listeners <= 0) {
      _listeners = 0;
      _t?.cancel();
      _t = null;
    }
  }

  static Future<void> refresh() async {
    try {
      final l = await PhoneApi.dlJobs();
      var finished = false;
      for (final j in l) {
        if (j['status'] == 'done' && _done.add('${j['id']}')) finished = true;
      }
      jobs.value = l;
      if (finished) historyChanged.value++;
    } catch (_) {}
  }

  static bool get busy => jobs.value.any((j) => j['status'] == 'running' || j['status'] == 'queued');
}

// ---------------------------------------------------------------- analysing a link

/// Reads a link and shows what can be downloaded from it.
/// [found] = videos the Satas browser spotted inside the page (used when the site itself isn't supported).
/// When Satas opens: if a new link was copied, offer to download it. Never runs when the switch is off,
/// and only a short fingerprint of the last link is kept, so the same link isn't offered twice.
Future<void> checkClipboardLink(BuildContext context, void Function(String url) open) async {
  await DlCfg.load();
  if (!DlCfg.clipboard) return;
  final d = await Clipboard.getData(Clipboard.kTextPlain);
  final u = findUrl(d?.text ?? '');
  if (u == null) return;
  final mark = u.hashCode.toString();
  if (await PhoneApi.getPref('dl_clip_last') == mark) return;
  await PhoneApi.setPref('dl_clip_last', mark);
  if (!context.mounted) return;
  final host = Uri.tryParse(u)?.host.replaceFirst('www.', '') ?? u;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    behavior: SnackBarBehavior.floating,
    content: Text('Copied link from $host. Download it?'),
    action: SnackBarAction(label: 'Download', onPressed: () => open(u)),
  ));
}

Future<void> analyzeLink(BuildContext context, String raw, {bool fromBrowser = false, List<Json> found = const [], String? pageTitle, String? ua}) async {
  final url = findUrl(raw);
  if (url == null) {
    dlToast(context, 'That doesn\'t look like a link');
    return;
  }
  await DlCfg.load();
  if (!context.mounted) return;
  var playlist = false;
  final u = Uri.tryParse(url);
  final q = u?.queryParameters ?? {};
  final listy = q.containsKey('list') || (u?.path.contains('/playlist') ?? false) || RegExp(r'/(@[^/]+|channel/[^/]+|c/[^/]+)(/(videos|shorts|streams))?/?$').hasMatch(u?.path ?? '');
  if (listy) {
    if (q.containsKey('v')) {
      final p = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('This link is part of a playlist'),
          content: const Text('Download only this video, or choose from the whole playlist?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('This video')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Whole playlist')),
          ],
        ),
      );
      if (p == null) return;
      playlist = p;
    } else {
      playlist = true;
    }
  }
  if (!context.mounted) return;
  final nav = Navigator.of(context);
  var cancelled = false;
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 18),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Reading the link…', style: T.title),
              const SizedBox(height: 4),
              Text(Uri.tryParse(url)?.host ?? url, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              const Text('The first time takes a little longer.', style: T.small),
            ]),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () {
                cancelled = true;
                Navigator.pop(ctx);
              },
              child: const Text('Cancel')),
        ],
      ),
    ),
  );
  Json? info;
  String? err;
  try {
    info = await PhoneApi.dlInfo(url, playlist: playlist, cookies: DlCfg.cookies);
  } on PlatformException catch (e) {
    err = e.message ?? '$e';
  } catch (e) {
    err = '$e';
  }
  if (cancelled) return;
  if (nav.canPop()) nav.pop();
  if (!context.mounted) return;
  if (info == null || info.isEmpty) {
    if (found.isNotEmpty) {
      await glassSheet(context, (ctx) => FoundSheet(found, pageUrl: url, pageTitle: pageTitle, ua: ua));
      return;
    }
    await _fallback(context, url, err ?? 'Nothing found');
    return;
  }
  if (info['_type'] == 'playlist' && info['entries'] is List) {
    await glassSheet(context, (ctx) => _PlaylistSheet(info!, url));
  } else {
    await glassSheet(context, (ctx) => _OptionsSheet(info!, url));
  }
}

String _shortErr(String e) {
  final l = e.split('\n').where((x) => x.contains('ERROR')).toList();
  final m = (l.isNotEmpty ? l.last.split('ERROR:').last : e.split('\n').first).trim();
  if (m.contains('Unsupported URL')) return 'This site has no video Satas can read.';
  if (m.toLowerCase().contains('login') || m.toLowerCase().contains('cookies')) {
    return 'This needs a login. Sign in with the Satas browser, turn on "Use browser login" in settings, then try again.';
  }
  if (m.contains('resolve') || m.contains('unreachable')) return 'No internet connection.';
  return m.length > 220 ? '${m.substring(0, 220)}…' : m;
}

/// yt-dlp couldn't read it: maybe it is a plain file, or a page with pictures.
Future<void> _fallback(BuildContext context, String url, String err) async {
  String? type;
  int? len;
  List<String> images = [];
  try {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    c.userAgent = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36';
    final req = await c.getUrl(Uri.parse(url));
    final res = await req.close().timeout(const Duration(seconds: 15));
    type = res.headers.contentType?.mimeType;
    len = res.contentLength;
    if (type != null && type.contains('html')) {
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length > 1500000) break;
      }
      images = pageImages(String.fromCharCodes(bytes), Uri.parse(url));
    } else {
      await res.drain<void>().catchError((_) {});
    }
    c.close(force: true);
  } catch (_) {}
  if (!context.mounted) return;
  if (type != null && !type.contains('html')) {
    final name = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'file';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download this file?'),
        content: Text('$name\n$type${len != null && len > 0 ? ' · ${fmtBytes(len)}' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok == true) {
      await PhoneApi.dlStart(url: url, kind: 'file', title: name, cookies: DlCfg.cookies);
      DlJobs.refresh();
      if (context.mounted) dlToast(context, 'Download started');
    }
    return;
  }
  if (images.isNotEmpty) {
    await glassSheet(context, (ctx) => _ImagesSheet(images, note: _shortErr(err)));
    return;
  }
  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Couldn\'t download this'),
      content: Text('${_shortErr(err)}\n\nSites change often. Updating the download engine fixes most problems.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        FilledButton(
          onPressed: () {
            Navigator.pop(ctx);
            updateEngine(context);
          },
          child: const Text('Update engine'),
        ),
      ],
    ),
  );
}

/// Picture addresses in a web page: og:image first, then <img> tags.
List<String> pageImages(String html, Uri base) {
  final out = <String>[];
  void add(String? s) {
    if (s == null || s.isEmpty || s.startsWith('data:')) return;
    s = s.replaceAll('&amp;', '&');
    final u = base.resolve(s).toString();
    if (!u.startsWith('http')) return;
    if (RegExp(r'(sprite|pixel|logo|icon|avatar|1x1|blank|spacer)', caseSensitive: false).hasMatch(u) && out.isNotEmpty) return;
    if (!out.contains(u)) out.add(u);
  }

  for (final m in RegExp(r'''<meta[^>]+(?:property|name)=["'](?:og:image|twitter:image)(?::src)?["'][^>]*>''', caseSensitive: false).allMatches(html)) {
    add(RegExp(r'''content=["']([^"']+)''').firstMatch(m.group(0)!)?.group(1));
  }
  for (final m in RegExp(r'''<img[^>]+>''', caseSensitive: false).allMatches(html)) {
    final tag = m.group(0)!;
    final srcset = RegExp(r'''srcset=["']([^"']+)''').firstMatch(tag)?.group(1);
    if (srcset != null) {
      final parts = srcset.split(',').map((e) => e.trim().split(' ').first).where((e) => e.isNotEmpty).toList();
      if (parts.isNotEmpty) {
        add(parts.last);
        continue;
      }
    }
    add(RegExp(r'''(?:data-src|src)=["']([^"']+)''').firstMatch(tag)?.group(1));
  }
  return out.take(60).toList();
}

Future<void> updateEngine(BuildContext context) async {
  dlToast(context, 'Updating the download engine…');
  try {
    final r = await PhoneApi.dlUpdate();
    final v = await PhoneApi.dlVersion();
    if (context.mounted) dlToast(context, r == 'updated' ? 'Engine updated to $v' : 'Engine is already the newest ($v)');
  } catch (e) {
    if (context.mounted) dlToast(context, 'Update failed. Check the internet and try again.');
  }
}

// ---------------------------------------------------------------- option sheets

class _Choice {
  final String kind, quality, label, detail;
  const _Choice(this.kind, this.quality, this.label, this.detail);
}

class _OptionsSheet extends StatefulWidget {
  final Json info;
  final String url;
  const _OptionsSheet(this.info, this.url);
  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  int tab = 0;
  late List<_Choice> video, audio, image;
  int pick = 0;
  bool starting = false;

  // sound tracks (one per language) and subtitles
  late List<_Track> tracks;
  final Set<int> pickedTracks = {};
  late List<_Sub> subsList;
  final Set<String> pickedSubs = {};
  bool subFiles = DlCfg.subFiles;
  final partFrom = TextEditingController(), partTo = TextEditingController();
  bool part = false;
  bool hide = false;
  String when = 'now';
  String container = DlCfg.container;

  Json get i => widget.info;

  @override
  void initState() {
    super.initState();
    final formats = (i['formats'] is List ? i['formats'] as List : const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    // exact size when the site gives it, else bitrate × length (streamed formats have no size)
    num size(Json f) {
      final s = f['filesize'] ?? f['filesize_approx'];
      if (s is num && s > 0) return s;
      final t = f['tbr'], d = i['duration'];
      return t is num && d is num ? t * d * 125 : 0;
    }
    bool hasV(Json f) => f['vcodec'] != null && f['vcodec'] != 'none';
    bool hasA(Json f) => f['acodec'] != null && f['acodec'] != 'none';
    final audios = formats.where((f) => hasA(f) && !hasV(f)).toList()..sort((a, b) => ((a['abr'] ?? 0) as num).compareTo((b['abr'] ?? 0) as num));
    final bestAudio = audios.isEmpty ? 0 : size(audios.last);
    // Quality = the short side (a 1080x1920 Short is "1080p"), same as yt-dlp's "res" sort.
    int? res(Json f) {
      final h = f['height'], w = f['width'];
      if (h is! num || h <= 0) return null;
      return (w is num && w > 0 && w < h ? w : h).toInt();
    }
    final heights = <int>{};
    for (final f in formats) {
      final r = res(f);
      if (hasV(f) && r != null) heights.add(r);
    }
    final hs = heights.toList()..sort((a, b) => b.compareTo(a));
    video = [];
    for (final h in hs) {
      final at = formats.where((f) => hasV(f) && res(f) == h).toList();
      final h264 = at.where((f) => '${f['vcodec']}'.startsWith('avc')).toList();
      final pool = h264.isNotEmpty ? h264 : at;
      pool.sort((a, b) => size(a).compareTo(size(b)));
      var s = pool.isEmpty ? 0 : size(pool.last);
      if (s > 0 && !hasA(pool.last)) s += bestAudio;
      final fps = at.map((f) => (f['fps'] ?? 0) as num).fold<num>(0, (a, b) => b > a ? b : a);
      final hdr = at.any((f) => '${f['dynamic_range'] ?? ''}'.startsWith('HDR'));
      video.add(_Choice('video', '$h', _resName(h), [if (fps > 30) '${fps.round()} fps', if (hdr) 'HDR', if (s > 0) '≈ ${fmtBytes(s)}'].join(' · ')));
    }
    if (video.isEmpty && (formats.isEmpty || formats.any(hasV) || i['vcodec'] != 'none')) {
      final s = size(i);
      video.add(_Choice('video', 'best', 'Best quality', s > 0 ? '≈ ${fmtBytes(s)}' : 'Video'));
    }
    final dur = (i['duration'] ?? 0) as num;
    String est(int kbps) => dur > 0 ? '≈ ${fmtBytes(dur * kbps * 125)}' : '';
    audio = [
      _Choice('audio', 'mp3', 'MP3', ['Works everywhere', est(256)].where((e) => e.isNotEmpty).join(' · ')),
      _Choice('audio', 'm4a', 'M4A', ['Original AAC sound', if (bestAudio > 0) '≈ ${fmtBytes(bestAudio)}'].join(' · ')),
      _Choice('audio', 'best', 'Original', 'Keeps the site\'s own format (often Opus)'),
    ];
    final hasThumb = i['thumbnail'] != null || (i['thumbnails'] is List && (i['thumbnails'] as List).isNotEmpty);
    image = [if (hasThumb) const _Choice('image', 'best', 'Cover picture', 'The video\'s thumbnail, in JPG')];
    if (video.isEmpty) tab = audio.isNotEmpty ? 1 : 2;
    if (widget.url.contains('music.youtube.com') && audio.isNotEmpty) tab = 1; // songs: start on Audio

    // ---- sound tracks: one per language (YouTube dubbed videos, HLS with several audio languages…)
    final groups = <String, List<Json>>{};
    for (final f in audios) {
      final lang = '${f['language'] ?? ''}'.trim();
      groups.putIfAbsent(lang.isEmpty ? 'und' : lang, () => []).add(f);
    }
    tracks = [];
    if (groups.length > 1) {
      groups.forEach((lang, fs) {
        final note = fs.map((f) => '${f['format_note'] ?? ''}'.toLowerCase()).join(' ');
        final pref = fs.map((f) => (f['language_preference'] ?? -1) as num).fold<num>(-99, (a, b) => b > a ? b : a);
        tracks.add(_Track(lang, fs, original: note.contains('original') || pref >= 10, dubbed: note.contains('dub')));
      });
      tracks.sort((a, b) => a.original == b.original ? a.label.compareTo(b.label) : (a.original ? -1 : 1));
      pickedTracks.add(0);
    }

    // ---- subtitles: the site's own ones, plus the automatic captions in the spoken language and English/Bangla
    subsList = [];
    final manual = i['subtitles'] is Map ? Map<String, dynamic>.from(i['subtitles'] as Map) : <String, dynamic>{};
    manual.remove('live_chat');
    for (final e in manual.entries) {
      final l = e.value is List ? e.value as List : const [];
      final name = l.whereType<Map>().map((m) => '${m['name'] ?? ''}').firstWhere((n) => n.isNotEmpty, orElse: () => langName(e.key));
      subsList.add(_Sub(e.key, name, auto: false));
    }
    final autoCaps = i['automatic_captions'] is Map ? Map<String, dynamic>.from(i['automatic_captions'] as Map) : <String, dynamic>{};
    final spoken = autoCaps.keys.where((k) => k.endsWith('-orig')).toList();
    for (final k in spoken) {
      subsList.add(_Sub(k, '${langName(k.replaceAll('-orig', ''))} (auto)', auto: true));
    }
    for (final k in ['en', 'bn']) {
      if (autoCaps.containsKey(k) && !manual.containsKey(k) && !spoken.contains('$k-orig')) {
        subsList.add(_Sub(k, '${langName(k)} (auto-translated)', auto: true));
      }
    }
    if (DlCfg.subs) {
      for (final s in subsList.where((s) => !s.auto && (s.code.startsWith('en') || s.code.startsWith('bn')))) {
        pickedSubs.add(s.code);
      }
    }
    _defaultPick();
  }

  static String _resName(int h) => switch (h) {
        >= 4320 => '8K',
        >= 2160 => '4K',
        >= 1440 => '1440p (2K)',
        _ => '${h}p',
      };

  void _defaultPick() {
    final l = _list;
    pick = 0;
    if (tab == 0) {
      final want = int.tryParse(DlCfg.video) ?? 99999;
      final k = l.indexWhere((c) => (int.tryParse(c.quality) ?? 0) <= want);
      pick = k < 0 ? l.length - 1 : k;
    } else if (tab == 1) {
      final k = l.indexWhere((c) => c.quality == DlCfg.audio);
      pick = k < 0 ? 0 : k;
    }
    if (pick < 0) pick = 0;
  }

  List<_Choice> get _list => [video, audio, image][tab];

  /// Format ids of the chosen sound tracks (best one of each language for the chosen file type).
  List<String> _audioIds({required bool mp4, bool single = false}) {
    if (tracks.isEmpty || pickedTracks.isEmpty) return const [];
    final ids = <String>[];
    for (final k in (pickedTracks.toList()..sort())) {
      final fs = tracks[k].formats;
      final m4a = fs.where((f) => f['ext'] == 'm4a').toList();
      final pool = mp4 && m4a.isNotEmpty ? m4a : fs;
      pool.sort((a, b) => ((a['abr'] ?? a['tbr'] ?? 0) as num).compareTo((b['abr'] ?? b['tbr'] ?? 0) as num));
      ids.add('${pool.last['format_id']}');
      if (single) break;
    }
    return ids;
  }

  Future<void> _go() async {
    final l = _list;
    if (l.isEmpty) return;
    final c = l[pick];
    setState(() => starting = true);
    try {
      final subs = subsList.where((s) => pickedSubs.contains(s.code)).toList();
      final opts = <String, Object?>{
        if (c.kind == 'video') ...{
          'container': container,
          'audioIds': _audioIds(mp4: container == 'mp4'),
          'subs': subs.map((s) => s.code).toList(),
          'autoSubs': subs.any((s) => s.auto),
          'subFiles': subFiles,
        },
        if (c.kind == 'audio') 'audioIds': _audioIds(mp4: c.quality == 'm4a', single: true),
        if (part && _section2() != null) 'section': _section2(),
        if (hide) 'vault': true,
        if (when == 'night') 'startAt': _tonight().millisecondsSinceEpoch,
        if (when == 'wifi') ...{'startAt': DateTime.now().millisecondsSinceEpoch, 'wifi': true},
      };
      await PhoneApi.dlStart(
        url: '${i['webpage_url'] ?? widget.url}',
        kind: c.kind,
        quality: c.quality,
        title: '${i['title'] ?? ''}',
        thumb: i['thumbnail'] as String?,
        cookies: DlCfg.cookies,
        opts: opts,
      );
      if (c.kind == 'video') {
        DlCfg.video = c.quality == 'best' ? DlCfg.video : c.quality;
        DlCfg.subs = subs.isNotEmpty;
        DlCfg.subFiles = subFiles;
        DlCfg.container = container;
      }
      if (c.kind == 'audio') DlCfg.audio = c.quality;
      DlCfg.save();
      DlJobs.refresh();
      if (mounted) {
        Navigator.pop(context);
        dlToast(context, switch (when) { 'night' => 'Will download tonight at 2 AM', 'wifi' => 'Will download on Wi-Fi', _ => 'Download started' });
      }
    } catch (e) {
      if (mounted) {
        setState(() => starting = false);
        dlToast(context, 'Could not start: $e');
      }
    }
  }

  /// "1:20" or "80" → seconds text yt-dlp understands; null if empty or wrong
  String? _time(String t) {
    t = t.trim();
    if (t.isEmpty) return null;
    return RegExp(r'^\d+(:\d{1,2}){0,2}(\.\d+)?$').hasMatch(t) ? t : null;
  }

  String? _section2() {
    final a = _time(partFrom.text) ?? '0', b = _time(partTo.text);
    if (b == null && a == '0') return null;
    return '$a-${b ?? 'inf'}';
  }

  DateTime _tonight() {
    final n = DateTime.now();
    var t = DateTime(n.year, n.month, n.day, 2);
    if (!t.isAfter(n)) t = t.add(const Duration(days: 1));
    return t;
  }

  @override
  void dispose() {
    partFrom.dispose();
    partTo.dispose();
    super.dispose();
  }

  Widget _section(String title, String? hint) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title.toUpperCase(), style: T.label),
          if (hint != null) ...[const SizedBox(height: 3), Text(hint, style: T.small)],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final thumb = i['thumbnail'] as String?;
    final l = _list;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(rad(14)),
            child: Container(
              width: 120,
              height: 68,
              color: Colors.white.withValues(alpha: 0.06),
              child: thumb == null
                  ? Icon(Icons.movie_rounded, color: AppColors.sub)
                  : Image.network(thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(Icons.movie_rounded, color: AppColors.sub)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${i['title'] ?? 'Untitled'}', style: T.title, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text(
                [
                  '${i['uploader'] ?? i['channel'] ?? i['extractor_key'] ?? ''}',
                  fmtSecs(i['duration'] as num?),
                ].where((e) => e.isNotEmpty).join(' · '),
                style: T.small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        Segmented(
          options: ['Video ${video.length}', 'Audio', 'Picture'],
          selected: tab,
          onChanged: (t) => setState(() {
            tab = t;
            _defaultPick();
          }),
        ),
        const SizedBox(height: 10),
        if (l.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(tab == 0 ? 'No video here. Try Audio.' : 'Nothing to save here.', style: T.sub, textAlign: TextAlign.center),
          ),
        for (var k = 0; k < l.length; k++)
          InkWell(
            borderRadius: BorderRadius.circular(rad(14)),
            onTap: () => setState(() => pick = k),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(children: [
                Icon(k == pick ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: k == pick ? AppColors.cyan : AppColors.faint, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l[k].label, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                    if (l[k].detail.isNotEmpty) Text(l[k].detail, style: T.small),
                  ]),
                ),
              ]),
            ),
          ),
        // ---- sound languages
        if (tracks.isNotEmpty && tab != 2) ...[
          _section(tab == 0 ? 'Sound tracks' : 'Language',
              tab == 0 ? 'This video has ${tracks.length} languages. Pick two or more to keep them all (switch in your player).' : 'Pick the language to save.'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var k = 0; k < tracks.length; k++)
              _Pill(
                tracks[k].label,
                selected: pickedTracks.contains(k),
                onTap: () => setState(() {
                  if (tab == 1) {
                    pickedTracks
                      ..clear()
                      ..add(k);
                  } else if (pickedTracks.contains(k)) {
                    if (pickedTracks.length > 1) pickedTracks.remove(k);
                  } else {
                    pickedTracks.add(k);
                  }
                }),
              ),
          ]),
        ],
        // ---- subtitles
        if (tab == 0 && subsList.isNotEmpty) ...[
          _section('Subtitles', 'Chosen ones are put inside the video. Tap to add.'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in subsList.take(40))
              _Pill(
                s.name,
                selected: pickedSubs.contains(s.code),
                onTap: () => setState(() => pickedSubs.contains(s.code) ? pickedSubs.remove(s.code) : pickedSubs.add(s.code)),
              ),
          ]),
          if (pickedSubs.isNotEmpty)
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('Also save .srt files', style: T.body),
              subtitle: const Text('Next to the video, for players that need a separate file', style: T.small),
              value: subFiles,
              onChanged: (v) => setState(() => subFiles = v),
            ),
        ],
        if (tab == 0 && l.isNotEmpty) ...[
          _section('File type', container == 'mkv' ? 'MKV keeps every sound track and subtitle at full quality. Plays in VLC, MX Player and most phones.' : 'MP4 plays everywhere.'),
          Segmented(options: const ['MP4', 'MKV'], selected: container == 'mkv' ? 1 : 0, onChanged: (v) => setState(() => container = v == 1 ? 'mkv' : 'mp4')),
          const SizedBox(height: 10),
          Row(children: [
            Icon(Icons.info_outline_rounded, size: 16, color: AppColors.faint),
            const SizedBox(width: 8),
            const Expanded(child: Text('Title, channel, date, description, chapters and cover picture are saved inside the file.', style: T.small)),
          ]),
        ],
        if (tab != 2 && l.isNotEmpty) ...[
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Only a part', style: T.body),
            subtitle: const Text('Cut out just the bit you want, e.g. 1:20 to 2:05', style: T.small),
            value: part,
            onChanged: (v) => setState(() => part = v),
          ),
          if (part)
            Row(children: [
              Expanded(child: TextField(controller: partFrom, keyboardType: TextInputType.datetime, decoration: glassInput('From (0:00)'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: partTo, keyboardType: TextInputType.datetime, decoration: glassInput('To (end)'))),
            ]),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Hide in Secure Folder', style: T.body),
            subtitle: const Text('Not in Gallery or Files. Open it from Storage › Secure Folder.', style: T.small),
            value: hide,
            onChanged: (v) => setState(() => hide = v),
          ),
          _section('When', null),
          Wrap(spacing: 8, children: [
            for (final (id, name) in [('now', 'Now'), ('night', 'Tonight 2 AM'), ('wifi', 'Next Wi-Fi')])
              ChoiceChip(label: Text(name), selected: when == id, onSelected: (_) => setState(() => when = id)),
          ]),
        ],
        const SizedBox(height: 16),
        GlassButton(when == 'now' ? 'Download' : 'Plan download', icon: when == 'now' ? Icons.download_rounded : Icons.schedule_rounded, expand: true, busy: starting, onPressed: l.isEmpty || starting ? null : _go),
        const SizedBox(height: 8),
        Text('Saved in Download › Satas', style: T.small, textAlign: TextAlign.center),
        if (dlPopupMode)
          TextButton(onPressed: PhoneApi.openSatasDownloads, child: const Text('Open Satas downloads')),
      ]),
    );
  }
}

class _Track {
  final String lang;
  final List<Json> formats;
  final bool original, dubbed;
  _Track(this.lang, this.formats, {this.original = false, this.dubbed = false});
  String get label => [
        lang == 'und' ? 'Default' : langName(lang),
        if (original) '(original)' else if (dubbed) '(dubbed)',
      ].join(' ');
}

class _Sub {
  final String code, name;
  final bool auto;
  _Sub(this.code, this.name, {required this.auto});
}

/// A small choice chip used in the download sheets.
class _Pill extends StatelessWidget {
  final String text;
  final bool selected;
  final VoidCallback onTap;
  const _Pill(this.text, {required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rad(20)),
            color: selected ? AppColors.cyan.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
            border: Border.all(color: selected ? AppColors.cyan : Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (selected) ...[Icon(Icons.check_rounded, size: 15, color: AppColors.cyan), const SizedBox(width: 5)],
            Text(text, style: T.body.copyWith(fontSize: 13, color: selected ? AppColors.text : AppColors.sub)),
          ]),
        ),
      );
}

/// Language name for a code like "en", "en-US", "bn", "hi-IN".
String langName(String code) {
  const names = {
    'en': 'English', 'bn': 'Bangla', 'hi': 'Hindi', 'ur': 'Urdu', 'ar': 'Arabic', 'es': 'Spanish', 'fr': 'French',
    'de': 'German', 'pt': 'Portuguese', 'ru': 'Russian', 'ja': 'Japanese', 'ko': 'Korean', 'zh': 'Chinese', 'id': 'Indonesian',
    'it': 'Italian', 'tr': 'Turkish', 'ta': 'Tamil', 'te': 'Telugu', 'ml': 'Malayalam', 'kn': 'Kannada', 'mr': 'Marathi',
    'gu': 'Gujarati', 'pa': 'Punjabi', 'ne': 'Nepali', 'th': 'Thai', 'vi': 'Vietnamese', 'fa': 'Persian', 'ms': 'Malay',
    'nl': 'Dutch', 'pl': 'Polish', 'uk': 'Ukrainian', 'fil': 'Filipino', 'he': 'Hebrew', 'sv': 'Swedish', 'el': 'Greek',
  };
  final parts = code.split(RegExp('[-_]'));
  final base = names[parts.first.toLowerCase()] ?? code;
  return parts.length > 1 && names.containsKey(parts.first.toLowerCase()) && parts[1].length == 2 ? '$base (${parts[1].toUpperCase()})' : base;
}

/// Videos and sounds the browser found inside a page (works on sites yt-dlp doesn't know).
class FoundSheet extends StatefulWidget {
  final List<Json> items; // {url, type: hls|dash|video|audio}
  final String pageUrl;
  final String? pageTitle, ua;
  const FoundSheet(this.items, {super.key, required this.pageUrl, this.pageTitle, this.ua});
  @override
  State<FoundSheet> createState() => _FoundSheetState();
}

class _FoundSheetState extends State<FoundSheet> {
  final Set<int> picked = {0};
  bool starting = false;

  String _label(Json m) {
    final u = Uri.tryParse('${m['url']}');
    final file = u?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    return switch ('${m['type']}') {
      'hls' => 'Video stream (HLS)',
      'dash' => 'Video stream (DASH)',
      'page' => 'Embedded player',
      _ => file.isEmpty ? 'Media file' : Uri.decodeComponent(file),
    };
  }

  IconData _icon(Json m) => '${m['type']}' == 'audio' ? Icons.music_note_rounded : Icons.movie_rounded;

  Future<void> _go() async {
    setState(() => starting = true);
    var n = 0;
    final base = (widget.pageTitle ?? '').trim().isEmpty ? (Uri.tryParse(widget.pageUrl)?.host ?? 'Video') : widget.pageTitle!.trim();
    for (final k in (picked.toList()..sort())) {
      final m = widget.items[k];
      final type = '${m['type']}';
      n++;
      await PhoneApi.dlStart(
        url: '${m['url']}',
        // streams go through yt-dlp + ffmpeg (joins the pieces); plain sound files are fetched directly
        kind: type == 'audio' ? 'file' : 'video',
        title: picked.length > 1 ? '$base ($n)' : base,
        cookies: DlCfg.cookies,
        opts: {'referer': widget.pageUrl, if (widget.ua != null) 'ua': widget.ua, 'container': DlCfg.container},
      );
    }
    DlJobs.refresh();
    if (mounted) {
      Navigator.pop(context);
      dlToast(context, n == 1 ? 'Download started' : '$n downloads started');
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Found on this page', style: T.title),
          const SizedBox(height: 4),
          Text('${widget.items.length} video${widget.items.length == 1 ? '' : 's'} playing or loaded here. Pick what to save.', style: T.small),
          const SizedBox(height: 10),
          for (var k = 0; k < widget.items.length; k++)
            CheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              value: picked.contains(k),
              onChanged: (v) => setState(() => v == true ? picked.add(k) : picked.remove(k)),
              secondary: Icon(_icon(widget.items[k]), color: AppColors.pink),
              title: Text(_label(widget.items[k]), style: T.body, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(Uri.tryParse('${widget.items[k]['url']}')?.host ?? '', style: T.small, maxLines: 1),
            ),
          const SizedBox(height: 12),
          GlassButton('Download', icon: Icons.download_rounded, expand: true, busy: starting, onPressed: picked.isEmpty || starting ? null : _go),
          const SizedBox(height: 8),
          Text('Tip: play the video first so Satas can see it.', style: T.small, textAlign: TextAlign.center),
        ]),
      );
}

class _PlaylistSheet extends StatefulWidget {
  final Json info;
  final String url;
  const _PlaylistSheet(this.info, this.url);
  @override
  State<_PlaylistSheet> createState() => _PlaylistSheetState();
}

class _PlaylistSheetState extends State<_PlaylistSheet> {
  late final List<Json> entries;
  final Set<int> chosen = {};
  String quality = DlCfg.video;
  bool audio = false;
  bool starting = false;

  @override
  void initState() {
    super.initState();
    entries = (widget.info['entries'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    chosen.addAll(List.generate(entries.length, (i) => i));
  }

  String _url(Json e) {
    final u = '${e['url'] ?? e['webpage_url'] ?? ''}';
    if (u.startsWith('http')) return u;
    if ('${e['ie_key']}' == 'Youtube' || '${widget.info['extractor_key']}'.startsWith('Youtube')) return 'https://www.youtube.com/watch?v=${e['id']}';
    return u;
  }

  Future<void> _go() async {
    setState(() => starting = true);
    var n = 0;
    for (final i in chosen.toList()..sort()) {
      final e = entries[i];
      final u = _url(e);
      if (!u.startsWith('http')) continue;
      final thumbs = e['thumbnails'];
      await PhoneApi.dlStart(
        url: u,
        kind: audio ? 'audio' : 'video',
        quality: audio ? DlCfg.audio : quality,
        title: '${e['title'] ?? ''}',
        thumb: thumbs is List && thumbs.isNotEmpty ? '${(thumbs.last as Map)['url']}' : null,
        cookies: DlCfg.cookies,
      );
      n++;
    }
    DlJobs.refresh();
    if (mounted) {
      Navigator.pop(context);
      dlToast(context, '$n downloads started');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${widget.info['title'] ?? 'Playlist'}', style: T.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      Text('${entries.length} items · ${chosen.length} chosen', style: T.small),
      const SizedBox(height: 12),
      Segmented(options: const ['Video', 'Audio'], selected: audio ? 1 : 0, onChanged: (v) => setState(() => audio = v == 1)),
      const SizedBox(height: 8),
      if (!audio)
        Wrap(spacing: 8, children: [
          for (final q in ['2160', '1080', '720', '480', '360'])
            ChoiceChip(label: Text(q == '2160' ? '4K' : '${q}p'), selected: quality == q, onSelected: (_) => setState(() => quality = q)),
        ])
      else
        Text('Each one is saved as ${DlCfg.audio.toUpperCase()}. Change it in downloader settings.', style: T.small),
      Row(children: [
        TextButton(
          onPressed: () => setState(() {
            if (chosen.length == entries.length) {
              chosen.clear();
            } else {
              chosen.addAll(List.generate(entries.length, (i) => i));
            }
          }),
          child: Text(chosen.length == entries.length ? 'Choose none' : 'Choose all'),
        ),
      ]),
      Flexible(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: entries.length,
          itemBuilder: (_, k) {
            final e = entries[k];
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: chosen.contains(k),
              onChanged: (v) => setState(() => v == true ? chosen.add(k) : chosen.remove(k)),
              title: Text('${k + 1}. ${e['title'] ?? e['id'] ?? 'Item'}', style: T.body, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: fmtSecs(e['duration'] as num?).isEmpty ? null : Text(fmtSecs(e['duration'] as num?), style: T.small),
            );
          },
        ),
      ),
      const SizedBox(height: 10),
      GlassButton('Download ${chosen.length}', icon: Icons.download_rounded, expand: true, busy: starting, onPressed: chosen.isEmpty || starting ? null : _go),
    ]);
  }
}

class _ImagesSheet extends StatefulWidget {
  final List<String> images;
  final String note;
  const _ImagesSheet(this.images, {this.note = ''});
  @override
  State<_ImagesSheet> createState() => _ImagesSheetState();
}

class _ImagesSheetState extends State<_ImagesSheet> {
  final Set<int> chosen = {};

  Future<void> _go() async {
    for (final k in chosen) {
      await PhoneApi.dlStart(url: widget.images[k], kind: 'file', title: 'Picture', cookies: DlCfg.cookies);
    }
    DlJobs.refresh();
    if (mounted) {
      Navigator.pop(context);
      dlToast(context, '${chosen.length} pictures downloading');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Pictures on this page', style: T.title),
      if (widget.note.isNotEmpty) Text('No video found. ${widget.note}', style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 12),
      Flexible(
        child: GridView.builder(
          shrinkWrap: true,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
          itemCount: widget.images.length,
          itemBuilder: (_, k) => GestureDetector(
            onTap: () => setState(() => chosen.contains(k) ? chosen.remove(k) : chosen.add(k)),
            child: Stack(fit: StackFit.expand, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(rad(12)),
                child: Image.network(widget.images[k], fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(color: Colors.white10, child: Icon(Icons.broken_image_rounded, color: AppColors.faint))),
              ),
              if (chosen.contains(k))
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(rad(12)),
                    border: Border.all(color: AppColors.cyan, width: 3),
                    color: AppColors.cyan.withValues(alpha: 0.2),
                  ),
                  alignment: Alignment.topRight,
                  padding: const EdgeInsets.all(6),
                  child: Icon(Icons.check_circle_rounded, color: AppColors.cyan),
                ),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 12),
      GlassButton(chosen.isEmpty ? 'Tap pictures to choose' : 'Download ${chosen.length}',
          icon: Icons.download_rounded, expand: true, onPressed: chosen.isEmpty ? null : _go),
    ]);
  }
}

// ---------------------------------------------------------------- Explore card

/// Small downloader card at the top of the Explore tab.
class DownloaderCard extends StatefulWidget {
  const DownloaderCard({super.key});
  @override
  State<DownloaderCard> createState() => _DownloaderCardState();
}

class _DownloaderCardState extends State<DownloaderCard> {
  final link = TextEditingController();

  @override
  void initState() {
    super.initState();
    DlJobs.watch();
    DlSites.load();
  }

  @override
  void dispose() {
    DlJobs.unwatch();
    link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final u = findUrl(d?.text ?? '');
    if (u == null) {
      if (mounted) dlToast(context, 'No link copied');
      return;
    }
    link.text = u;
    if (mounted) analyzeLink(context, u);
  }

  @override
  Widget build(BuildContext context) {
    return Glass(
      tint: AppColors.cyan,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        GestureDetector(
          onTap: () => SubPage.open(context, const DownloaderPage()),
          child: CardHeader(Icons.download_rounded, AppColors.cyan, 'Downloader',
              subtitle: 'Video, music and pictures from 1000+ sites',
              trailing: ValueListenableBuilder(
                valueListenable: DlJobs.jobs,
                builder: (_, l, _) {
                  final n = l.where((j) => j['status'] == 'running' || j['status'] == 'queued').length;
                  return n > 0 ? Pill('$n active', AppColors.cyan, icon: Icons.downloading_rounded) : const Icon(Icons.chevron_right_rounded, color: AppColors.sub);
                },
              )),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: TextField(
              controller: link,
              style: T.body,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              enableIMEPersonalizedLearning: false,
              onSubmitted: (v) => analyzeLink(context, v),
              decoration: glassInput('Paste a link', icon: Icons.link_rounded),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(tooltip: 'Paste and go', onPressed: _paste, icon: const Icon(Icons.content_paste_go_rounded)),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 36,
          child: ValueListenableBuilder<int>(
            valueListenable: DlSites.changes,
            builder: (context, _, _) {
              final l = DlSites.all;
              return ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: l.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, k) => ActionChip(
                  avatar: Icon(l[k].$3, size: 16, color: l[k].$4),
                  label: Text(l[k].$1),
                  onPressed: () => SubPage.open(context, WebBrowserPage(start: l[k].$2)),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- page

class DownloaderPage extends StatefulWidget {
  final String? initialUrl;
  const DownloaderPage({super.key, this.initialUrl});
  @override
  State<DownloaderPage> createState() => _DownloaderPageState();
}

class _DownloaderPageState extends State<DownloaderPage> {
  final link = TextEditingController();
  final search = TextEditingController();
  List<Json> history = [];
  int filter = 0; // All, Video, Music, Pictures, Files
  String engine = '';
  final sel = <String>{}; // picked history entries
  bool allSaved = false, allJobs = false;

  @override
  void initState() {
    super.initState();
    DlCfg.load();
    DlSites.load();
    DlJobs.watch();
    DlJobs.historyChanged.addListener(_loadHistory);
    _loadHistory();
    if (widget.initialUrl != null) {
      link.text = widget.initialUrl!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) analyzeLink(context, widget.initialUrl!);
      });
    }
  }

  @override
  void dispose() {
    DlJobs.unwatch();
    DlJobs.historyChanged.removeListener(_loadHistory);
    link.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final h = await PhoneApi.dlHistory();
    if (!mounted) return;
    setState(() {
      history = h;
      sel.retainAll(h.map((e) => '${e['id']}'));
    });
  }

  /// Clears the picked entries. The files stay unless you choose to delete them too.
  Future<void> _clearSel() async {
    final n = sel.length;
    final v = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Clear $n ${n == 1 ? 'entry' : 'entries'}?'),
        content: const Text('"Clear" only removes them from this list. "Delete files" also removes the files from your phone for good.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, 2), child: const Text('Delete files', style: TextStyle(color: AppColors.red))),
          FilledButton(onPressed: () => Navigator.pop(c, 1), child: const Text('Clear')),
        ],
      ),
    );
    if (v == null) return;
    for (final id in sel.toList()) {
      await PhoneApi.dlForget(id, delete: v == 2);
    }
    sel.clear();
    await _loadHistory();
    if (mounted) dlToast(context, v == 2 ? '$n files deleted' : '$n cleared from the list');
  }

  void _pick(String id) => setState(() => sel.contains(id) ? sel.remove(id) : sel.add(id));

  Widget _more(int hidden, bool open, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(rad(14)),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(open ? 'Show less' : 'Show $hidden more', style: T.small.copyWith(color: AppColors.cyan)),
            AnimatedRotation(turns: open ? 0.5 : 0, duration: const Duration(milliseconds: 220), child: Icon(Icons.expand_more_rounded, color: AppColors.cyan)),
          ]),
        ),
      );

  bool _passes(Json h) {
    final mime = '${h['mime'] ?? ''}';
    final icon = kindIcon('${h['kind']}', mime);
    final ok = switch (filter) {
      1 => icon == Icons.movie_rounded,
      2 => icon == Icons.music_note_rounded,
      3 => icon == Icons.image_rounded,
      4 => icon == Icons.insert_drive_file_rounded,
      _ => true,
    };
    final q = search.text.trim().toLowerCase();
    return ok && (q.isEmpty || '${h['title']} ${h['name']} ${h['url']}'.toLowerCase().contains(q));
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final u = findUrl(d?.text ?? '');
    if (u == null) {
      if (mounted) dlToast(context, 'No link copied');
      return;
    }
    link.text = u;
    if (mounted) analyzeLink(context, u);
  }

  @override
  Widget build(BuildContext context) {
    final shown = history.where(_passes).toList();
    return GlassPage(
      back: true,
      title: 'Downloader',
      subtitle: 'Video, music and pictures',
      onRefresh: _loadHistory,
      actions: [
        IconButton(
          tooltip: 'Browser',
          onPressed: () => SubPage.open(context, const WebBrowserPage(start: 'https://duckduckgo.com')),
          icon: const Icon(Icons.public_rounded, color: AppColors.text),
        ),
        IconButton(
          tooltip: 'Secure Folder',
          onPressed: () => SubPage.open(context, const SecureFolderPage()),
          icon: const Icon(Icons.lock_rounded, color: AppColors.text),
        ),
        IconButton(tooltip: 'Settings', onPressed: _settings, icon: const Icon(Icons.tune_rounded, color: AppColors.text)),
      ],
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: link,
              style: T.body,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              enableIMEPersonalizedLearning: false,
              onSubmitted: (v) => analyzeLink(context, v),
              decoration: glassInput('Paste a video, song or file link', icon: Icons.link_rounded).copyWith(
                suffixIcon: link.text.isEmpty
                    ? null
                    : IconButton(icon: const Icon(Icons.close_rounded, color: AppColors.sub), onPressed: () => setState(link.clear)),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: GlassButton('Paste', icon: Icons.content_paste_rounded, primary: false, onPressed: _paste)),
              const SizedBox(width: 10),
              Expanded(child: GlassButton('Download', icon: Icons.download_rounded, onPressed: () => analyzeLink(context, link.text))),
            ]),
            const SizedBox(height: 10),
            const Text('Tip: in YouTube, Facebook or any app, tap Share › Satas.', style: T.small),
          ]),
        ),
        _sites(),
        ValueListenableBuilder(valueListenable: DlJobs.jobs, builder: (_, l, _) => _active(l)),
        if (history.isNotEmpty) ...[
          if (sel.isEmpty)
            SectionLabel('Saved · ${history.length}',
                trailing: GestureDetector(onTap: () => setState(() => sel.addAll(shown.map((h) => '${h['id']}'))), child: Text('SELECT', style: T.label.copyWith(color: AppColors.cyan))))
          else
            Row(children: [
              IconButton(onPressed: () => setState(sel.clear), icon: const Icon(Icons.close_rounded, color: AppColors.text)),
              Expanded(child: Text('${sel.length} selected', style: T.title)),
              TextButton(
                onPressed: () => setState(() {
                  final ids = shown.map((h) => '${h['id']}').toSet();
                  sel.containsAll(ids) ? sel.removeAll(ids) : sel.addAll(ids);
                }),
                child: const Text('All / none'),
              ),
              TextButton(onPressed: _clearSel, child: const Text('Clear', style: TextStyle(color: AppColors.red))),
            ]),
          TextField(
            controller: search,
            style: T.body,
            onChanged: (_) => setState(() {}),
            decoration: glassInput('Search downloads', icon: Icons.search_rounded),
          ),
          Segmented(
            options: const ['All', 'Video', 'Music', 'Pictures', 'Files'],
            selected: filter,
            onChanged: (i) => setState(() => filter = i),
          ),
          if (shown.isEmpty)
            const EmptyHint(Icons.search_off_rounded, 'Nothing here', 'No download matches.')
          else
            Glass(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: Column(children: [
                  for (final h in shown.take(allSaved || sel.isNotEmpty ? 300 : 5)) _historyRow(h),
                  if (shown.length > 5 && sel.isEmpty) _more(shown.length - 5, allSaved, () => setState(() => allSaved = !allSaved)),
                ]),
              ),
            ),
        ] else
          const EmptyHint(Icons.download_for_offline_rounded, 'No downloads yet',
              'Paste a link, or open a site below and tap the download button while a video plays.'),
      ],
    );
  }

  Widget _sites() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Expanded(child: Text('OPEN A SITE', style: T.label)),
            Text('Hold one to remove it', style: T.small),
          ]),
          const SizedBox(height: 12),
          ValueListenableBuilder<int>(valueListenable: DlSites.changes, builder: (context, _, _) => GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 8,
            childAspectRatio: 0.95,
            children: [
              for (final s in [...DlSites.all, ('Add site', '', Icons.add_rounded, AppColors.sub)])
                InkWell(
                  borderRadius: BorderRadius.circular(rad(16)),
                  onLongPress: s.$2.isEmpty ? null : () => DlSites.remove(context, s.$1, s.$2),
                  onTap: () => s.$2.isEmpty ? DlSites.add(context) : SubPage.open(context, WebBrowserPage(start: s.$2)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconBadge(s.$3, s.$4, size: 44),
                    const SizedBox(height: 6),
                    Text(s.$1, style: T.small.copyWith(color: AppColors.sub), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
            ],
          )),
        ]),
      );

  Widget _active(List<Json> l) {
    if (l.isEmpty) return const SizedBox.shrink();
    final anyDone = l.any((j) => j['status'] != 'running' && j['status'] != 'queued');
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('DOWNLOADS', style: T.label)),
          if (anyDone)
            TextButton(
              onPressed: () async {
                await PhoneApi.dlClearDone();
                DlJobs.refresh();
              },
              child: const Text('Clear finished'),
            ),
        ]),
        for (final j in l.take(allJobs ? l.length : 3)) _jobRow(j),
        if (l.length > 3) _more(l.length - 3, allJobs, () => setState(() => allJobs = !allJobs)),
      ]),
    );
  }

  Widget _jobRow(Json j) {
    final st = '${j['status']}';
    final p = ((j['progress'] ?? 0) as num).toDouble().clamp(0.0, 1.0);
    final eta = (j['eta'] ?? -1) as num;
    final col = switch (st) { 'done' => AppColors.green, 'failed' => AppColors.red, 'canceled' => AppColors.faint, _ => AppColors.cyan };
    final line = switch (st) {
      'queued' => 'Waiting…',
      'paused' || 'scheduled' || 'waiting' => '${j['phase']}',
      'running' => [
          '${j['phase']}',
          if ('${j['speed']}'.isNotEmpty) '${j['speed']}',
          if (p > 0 && p < 1) '${(p * 100).toStringAsFixed(0)}%',
          if (eta > 0) '${fmtSecs(eta)} left',
        ].where((e) => e.isNotEmpty).join(' · '),
      'done' => '${j['phase']}' == 'Hidden in the Satas vault' ? 'Hidden in Secure Folder' : 'Saved in Download › Satas',
      'failed' => '${j['error']}',
      _ => 'Canceled',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        IconBadge(kindIcon('${j['kind']}'), kindColor('${j['kind']}'), size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${j['title']}'.isEmpty ? '${j['url']}' : '${j['title']}',
                style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            if (st == 'running' || st == 'queued' || st == 'paused') ...[
              GlassBar(st == 'queued' ? 0 : p, height: 6),
              const SizedBox(height: 4),
            ],
            Text(line, style: T.small.copyWith(color: st == 'failed' ? AppColors.red : null), maxLines: 3, overflow: TextOverflow.ellipsis),
          ]),
        ),
        if (st == 'running' || st == 'queued')
          IconButton(tooltip: 'Pause', onPressed: () => PhoneApi.dlPause('${j['id']}').then((_) => DlJobs.refresh()), icon: const Icon(Icons.pause_rounded, color: AppColors.sub)),
        if (st == 'paused' || st == 'scheduled' || st == 'waiting')
          IconButton(tooltip: st == 'paused' ? 'Go on' : 'Start now', onPressed: () => PhoneApi.dlResume('${j['id']}').then((_) => DlJobs.refresh()), icon: Icon(Icons.play_arrow_rounded, color: col)),
        if (st == 'running' || st == 'queued' || st == 'paused' || st == 'scheduled' || st == 'waiting')
          IconButton(tooltip: 'Cancel', onPressed: () => PhoneApi.dlCancel('${j['id']}').then((_) => DlJobs.refresh()), icon: const Icon(Icons.close_rounded, color: AppColors.sub))
        else if (st == 'failed' || st == 'canceled')
          IconButton(tooltip: 'Try again', onPressed: () => PhoneApi.dlRetry('${j['id']}'), icon: Icon(Icons.refresh_rounded, color: col))
        else
          Icon(Icons.check_circle_rounded, color: col),
      ]),
    );
  }

  Widget _historyRow(Json h) {
    final mime = '${h['mime'] ?? ''}';
    final kind = '${h['kind']}';
    final at = DateTime.fromMillisecondsSinceEpoch(((h['at'] ?? 0) as num).toInt());
    return InkWell(
      borderRadius: BorderRadius.circular(rad(14)),
      onTap: () => sel.isEmpty ? _open(h) : _pick('${h['id']}'),
      onLongPress: () => _pick('${h['id']}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          sel.contains('${h['id']}') ? IconBadge(Icons.check_rounded, AppColors.cyan, size: 42) : IconBadge(kindIcon(kind, mime), kindColor(kind, mime), size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${h['title']}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(
                [
                  fmtBytes(((h['size'] ?? 0) as num)),
                  '${h['name']}'.split('.').last.toUpperCase(),
                  '${at.day}/${at.month}/${at.year}',
                ].join(' · '),
                style: T.small,
              ),
            ]),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _menu(h),
            icon: const Icon(Icons.more_vert_rounded, size: 20, color: AppColors.sub),
          ),
        ]),
      ),
    );
  }

  Future<void> _open(Json h) async {
    final mime = '${h['mime'] ?? ''}';
    if (DlCfg.ownPlayer && (mime.startsWith('video/') || mime.startsWith('audio/')) && await PhoneApi.play(uri: '${h['uri']}')) return;
    final ok = await PhoneApi.openMedia('${h['uri']}', '${h['mime'] ?? '*/*'}');
    if (ok || !mounted) return;
    if (!await PhoneApi.dlExists('${h['uri']}')) {
      if (!mounted) return;
      dlToast(context, 'This file was deleted. Removed from the list.');
      await PhoneApi.dlForget('${h['id']}');
      _loadHistory();
    } else if (mounted) {
      dlToast(context, 'No app can open this file');
    }
  }

  Future<void> _menu(Json h) async {
    final v = await glassSheet<String>(
      context,
      (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${h['title']}', style: T.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        Text('${h['name']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8),
        for (final (key, icon, label) in [
          ('open', Icons.open_in_new_rounded, 'Open'),
          ('share', Icons.share_rounded, 'Share'),
          ('again', Icons.download_rounded, 'Download again'),
          ('copy', Icons.link_rounded, 'Copy link'),
          ('forget', Icons.playlist_remove_rounded, 'Remove from list (keep file)'),
          ('delete', Icons.delete_outline_rounded, 'Delete file'),
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, color: key == 'delete' ? AppColors.red : AppColors.sub),
            title: Text(label, style: T.body.copyWith(color: key == 'delete' ? AppColors.red : null)),
            onTap: () => Navigator.pop(ctx, key),
          ),
      ]),
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'open':
        _open(h);
      case 'share':
        PhoneApi.shareUri('${h['uri']}', '${h['mime'] ?? '*/*'}');
      case 'again':
        analyzeLink(context, '${h['url']}');
      case 'copy':
        copyText(context, '${h['url']}', 'Link copied');
      case 'forget':
        await PhoneApi.dlForget('${h['id']}');
        _loadHistory();
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete this file?'),
            content: Text('${h['name']}\nIt is removed from your phone and can\'t be brought back.'),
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
          await PhoneApi.dlForget('${h['id']}', delete: true);
          _loadHistory();
          if (mounted) dlToast(context, 'Deleted');
        }
    }
  }

  Future<void> _settings() async {
    await DlCfg.load();
    try {
      engine = await PhoneApi.dlVersion();
    } catch (_) {}
    if (!mounted) return;
    await glassSheet(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, set) => SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Downloader settings', style: T.title),
            const SizedBox(height: 14),
            const Text('VIDEO QUALITY', style: T.label),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final q in ['2160', '1440', '1080', '720', '480', '360'])
                ChoiceChip(
                  label: Text(q == '2160' ? '4K' : q == '1440' ? '2K' : '${q}p'),
                  selected: DlCfg.video == q,
                  onSelected: (_) => set(() => DlCfg.video = q),
                ),
            ]),
            const SizedBox(height: 4),
            const Text('Used first; you can still pick another each time.', style: T.small),
            const SizedBox(height: 14),
            const Text('MUSIC FORMAT', style: T.label),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (q, l) in [('mp3', 'MP3'), ('m4a', 'M4A'), ('best', 'Original')])
                ChoiceChip(label: Text(l), selected: DlCfg.audio == q, onSelected: (_) => set(() => DlCfg.audio = q)),
            ]),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Subtitles', style: T.body),
              subtitle: const Text('Add subtitles to videos when there are any', style: T.small),
              value: DlCfg.subs,
              onChanged: (v) => set(() => DlCfg.subs = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use browser login', style: T.body),
              subtitle: const Text(
                  'For private or age-limited videos: sign in to the site in the Satas browser. Its cookies are then used for that site\'s downloads only. Off = nothing is shared.',
                  style: T.small),
              value: DlCfg.cookies,
              onChanged: (v) => set(() => DlCfg.cookies = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Offer copied links', style: T.body),
              subtitle: const Text('When you open Satas with a link copied, ask to download it. Off = Satas never reads the clipboard.', style: T.small),
              value: DlCfg.clipboard,
              onChanged: (v) => set(() => DlCfg.clipboard = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Wi-Fi only', style: T.body),
              subtitle: const Text('On mobile data, downloads wait and start by themselves on Wi-Fi', style: T.small),
              value: DlCfg.wifiOnly,
              onChanged: (v) => set(() => DlCfg.wifiOnly = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Folder for each site', style: T.body),
              subtitle: const Text('Download › Satas › YouTube, Facebook…', style: T.small),
              value: DlCfg.siteFolders,
              onChanged: (v) => set(() => DlCfg.siteFolders = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Play in Satas Player', style: T.body),
              subtitle: const Text('Subtitles on/off, sound track and speed in one place', style: T.small),
              value: DlCfg.ownPlayer,
              onChanged: (v) => set(() => DlCfg.ownPlayer = v),
            ),
            const SizedBox(height: 6),
            const Text('SPEED LIMIT', style: T.label),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (q, l) in [('', 'No limit'), ('500K', '0.5 MB/s'), ('1M', '1 MB/s'), ('2M', '2 MB/s'), ('5M', '5 MB/s')])
                ChoiceChip(label: Text(l), selected: DlCfg.rate == q, onSelected: (_) => set(() => DlCfg.rate = q)),
            ]),
            const SizedBox(height: 4),
            const Text('Leaves room for calls and browsing while a download runs.', style: T.small),
            const Divider(height: 26),
            Row(children: [
              const Icon(Icons.memory_rounded, color: AppColors.sub, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Download engine', style: T.body),
                  Text(engine.isEmpty ? 'yt-dlp' : 'yt-dlp $engine', style: T.small),
                ]),
              ),
              TextButton(
                onPressed: () async {
                  await updateEngine(context);
                  final v = await PhoneApi.dlVersion();
                  set(() => engine = v);
                },
                child: const Text('Update'),
              ),
            ]),
            const SizedBox(height: 4),
            const Text('Update when a site stops working. It downloads the newest engine from GitHub.', style: T.small),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Keep the engine up to date', style: T.body),
              subtitle: const Text('Checks GitHub at most once a day, only when you download. Off = Satas never checks by itself.', style: T.small),
              value: DlCfg.autoUpdate,
              onChanged: (v) => set(() => DlCfg.autoUpdate = v),
            ),
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.cleaning_services_rounded, color: AppColors.sub, size: 20),
              const SizedBox(width: 10),
              const Expanded(child: Text('Clear browser data (logins, cookies, history)', style: T.body)),
              TextButton(
                onPressed: () async {
                  await PhoneApi.clearBrowser();
                  if (ctx.mounted) toast(ctx, 'Browser data cleared');
                },
                child: const Text('Clear'),
              ),
            ]),
          ]),
        ),
      ),
    );
    DlCfg.save();
  }
}
