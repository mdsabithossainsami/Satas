// Pictures and videos of public Facebook and Instagram posts. The sites put everything a post holds into the page as
// JSON; this reads it, so pictures, albums and mixed posts work too (yt-dlp only knows videos there).
// The same file is in Satas for Windows, Linux and Android.
import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data' show BytesBuilder;

const socialAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

/// The site shows this only to people who are signed in.
class NeedsSignIn implements Exception {
  final String site;
  const NeedsSignIn(this.site);
  @override
  String toString() => '$site shows this only after signing in.';
}

String? socialSite(String url) {
  final h = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  if (RegExp(r'(^|\.)(instagram\.com|instagr\.am)$').hasMatch(h)) return 'Instagram';
  if (RegExp(r'(^|\.)(facebook\.com|fb\.com|fb\.watch)$').hasMatch(h)) return 'Facebook';
  return null;
}

/// Gets a page: its text and the address it ended at. As a guest with [getPage], or through a browser the user signed in to.
typedef PageGetter = Future<(String html, String address)> Function(String url);

/// [cookie]: the sign-in of Satas's own browser on the phone, when the user turned that on; it goes to this site only.
Future<(String, String)> getPage(String url, {String cookie = ''}) async {
  final c = HttpClient()
    ..userAgent = socialAgent
    ..connectionTimeout = const Duration(seconds: 12);
  try {
    var u = Uri.parse(url);
    for (var hop = 0; hop < 8; hop++) {
      final q = await c.getUrl(u);
      q.followRedirects = false;
      const {
        'accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'accept-language': 'en-US,en;q=0.9',
        'sec-fetch-mode': 'navigate',
        'sec-fetch-dest': 'document',
        'sec-fetch-site': 'none',
        'upgrade-insecure-requests': '1',
      }.forEach(q.headers.set);
      if (cookie.isNotEmpty && u.scheme == 'https' && socialSite('$u') != null && socialSite('$u') == socialSite(url)) q.headers.set('cookie', cookie);
      final r = await q.close().timeout(const Duration(seconds: 25));
      final to = r.headers.value('location');
      if (r.statusCode >= 300 && r.statusCode < 400 && to != null) {
        await r.drain<void>();
        u = u.resolve(to);
        continue;
      }
      if (r.statusCode == 404) throw Exception('This post is not there any more, or only some people may see it.');
      if (r.statusCode == 429) throw Exception('${socialSite(url)} asks for a break: too many links in a short time. Try again in a while.');
      if (r.statusCode >= 400) throw Exception('The site said ${r.statusCode}');
      final b = BytesBuilder(copy: false);
      await for (final x in r.timeout(const Duration(seconds: 25))) {
        b.add(x);
        if (b.length > 30 << 20) break;
      }
      return (utf8.decode(b.takeBytes(), allowMalformed: true), '$u');
    }
    throw Exception('The link goes round in circles.');
  } finally {
    c.close(force: true);
  }
}

/// All JSON blocks of a page.
List<dynamic> pageJson(String html) {
  final out = <dynamic>[];
  for (final m in RegExp(r'<script type="application/json"[^>]*>(.*?)</script>', dotAll: true).allMatches(html)) {
    try {
      out.add(jsonDecode(m[1]!));
    } catch (_) {}
  }
  return out;
}

/// Goes through JSON from the top; [see] returns true when the inside of this one needs no look.
void _walk(dynamic x, bool Function(Map m, String key) see, [String key = '']) {
  if (x is Map) {
    if (see(x, key)) return;
    x.forEach((k, v) => _walk(v, see, '$k'));
  } else if (x is List) {
    for (final v in x) {
      _walk(v, see, key);
    }
  }
}

String _plainText(String s) => s
    .replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16)))
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .trim();

int _n(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

String _name(String author, String id, int i, int of, String ext) =>
    '${[if (author.isNotEmpty) author, id, if (of > 1) '${i + 1}'.padLeft(2, '0')].join(' ').replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')}.$ext';

String _ext(String url, String other) {
  final p = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  for (final e in const ['jpg', 'jpeg', 'png', 'webp', 'heic', 'gif', 'mp4']) {
    if (p.endsWith('.$e')) return e == 'jpeg' ? 'jpg' : e;
  }
  return other;
}

/// One picture or video of a post: address, kind, small picture, size.
class _Media {
  final String id, url, kind;
  final String? thumb;
  final int w, h;
  const _Media(this.id, this.url, this.kind, this.thumb, this.w, this.h);
}

Map<String, dynamic>? _result(String site, String page, String id, String author, String text, List<_Media> l, {String? video}) {
  final seen = <String>{};
  final m = [for (final x in l) if (seen.add(x.id.isEmpty ? x.url : x.id)) x];
  if (m.isEmpty) return null;
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final head = [if (author.isNotEmpty) author, line.isEmpty ? id : line].join(': ');
  return {
    '_type': 'media', 'extractor_key': site, 'page': page, 'uploader': author, 'title': head.length > 120 ? '${head.substring(0, 118)}…' : head, //
    'thumbnail': m.first.thumb ?? (m.first.kind == 'Picture' ? m.first.url : null),
    'social': true, 'video': ?video,
    'entries': [
      for (final (i, x) in m.indexed)
        {'url': x.url, 'title': _name(author, id, i, m.length, _ext(x.url, x.kind == 'Video' ? 'mp4' : 'jpg')), 'kind': x.kind, 'main': true, 'thumb': ?x.thumb, if (x.w > 0) 'w': x.w, if (x.h > 0) 'h': x.h},
    ],
  };
}

/// What a public Facebook or Instagram link holds, in the form of a "media" LinkInfo. Null = nothing Satas can read there.
/// A post that is only one video also gets 'video': the address yt-dlp takes, for the choice of quality.
Future<Map<String, dynamic>?> readSocial(String url, {PageGetter get = getPage, void Function(String)? say}) async {
  final site = socialSite(url);
  if (site == null) return null;
  final (html, at) = await get(url);
  final path = Uri.parse(at).path;
  if (RegExp(r'^/(accounts/)?(login|checkpoint|challenge)').hasMatch(path)) throw NeedsSignIn(site);
  final j = pageJson(html);
  final r = site == 'Instagram' ? instagramPost(j, at) : await _facebook(j, at, get, say);
  if (r != null && RegExp(r'^\d+$').hasMatch('${r['title']}')) {
    // a reel page names no author; its summary for other sites does
    final m = RegExp(r'<meta property="og:title" content="([^"]+)').firstMatch(html)?[1];
    if (m != null) r['title'] = _plainText(m).replaceFirst(RegExp(r'^[\d.,KM]+ (views|reactions)[^|]*\| '), '');
  }
  // a story or a post for friends only gives an empty page to guests
  if (r == null && get == getPage && (path.startsWith('/stories/') || !html.contains('og:image'))) throw NeedsSignIn(site);
  return r;
}

// ---------------------------------------------------------------- Instagram

_Media? _igOne(Map m) {
  Map? best(dynamic l) {
    Map? b;
    for (final x in l is List ? l : const []) {
      if (x is Map && x['url'] is String && (b == null || _n(x['width']) > _n(b['width']))) b = x;
    }
    return b;
  }

  final pic = best((m['image_versions2'] as Map?)?['candidates']), vid = best(m['video_versions']);
  final id = '${m['pk'] ?? m['id'] ?? ''}', b = vid ?? pic;
  if (b == null) return null;
  final w = _n(b['width']), h = _n(b['height']);
  return _Media(id, b['url'] as String, vid != null ? 'Video' : 'Picture', pic?['url'] as String?, w > 0 ? w : _n(m['original_width']), h > 0 ? h : _n(m['original_height']));
}

Map<String, dynamic>? instagramPost(List<dynamic> json, String url) {
  final s = Uri.parse(url).pathSegments.where((x) => x.isNotEmpty).toList();
  final k = s.indexWhere((x) => const {'p', 'reel', 'reels', 'tv'}.contains(x));
  final code = k >= 0 && k + 1 < s.length ? s[k + 1] : null;
  final story = s.isNotEmpty && s.first == 'stories' ? (s.length > 2 ? s[2] : '') : null;
  if (code == null && story == null) return null;
  final items = <Map>[];
  _walk(json, (m, _) {
    if (m['image_versions2'] is! Map && m['video_versions'] is! List && m['carousel_media'] is! List) return false;
    if (code != null) {
      if (m['code'] == code) items.add(m);
      return m['code'] == code;
    }
    if (story!.isEmpty || '${m['pk']}' == story || '${m['id']}'.startsWith(story)) items.add(m);
    return true;
  });
  if (items.isEmpty) return null;
  final all = <_Media>[];
  for (final m in code != null ? [items.firstWhere((x) => x['carousel_media'] is List, orElse: () => items.first)] : items) {
    final parts = (m['carousel_media'] as List?)?.whereType<Map>().toList() ?? const <Map>[];
    for (final x in parts.isEmpty ? [m] : parts) {
      final one = _igOne(x);
      if (one != null) all.add(one);
    }
  }
  final first = items.first, user = first['user'] ?? first['owner'], cap = first['caption'];
  final author = user is Map ? '${user['username'] ?? user['full_name'] ?? ''}' : (story != null && s.length > 1 ? s[1] : '');
  final one = code != null && all.length == 1 && all.first.kind == 'Video';
  return _result('Instagram', url, code ?? 'story', author, cap is Map ? '${cap['text'] ?? ''}' : '', all, video: one ? 'https://www.instagram.com/reel/$code/' : null);
}

// ---------------------------------------------------------------- Facebook

_Media? _fbOne(Map m) {
  final id = '${m['id'] ?? m['videoId'] ?? ''}';
  Map? pic;
  void look(dynamic x) {
    if (x is Map && x['uri'] is String && (pic == null || _n(x['width']) * _n(x['height']) > _n(pic!['width']) * _n(pic!['height']))) pic = x;
  }

  for (final k in const ['viewer_image', 'photo_image', 'image', 'preferred_thumbnail', 'thumbnailImage', 'previewImage']) {
    look(m[k]);
    if (m[k] is Map) look((m[k] as Map)['image']);
  }
  String? hd, sd;
  _walk(m, (x, _) {
    for (final (k, v) in const [('browser_native_hd_url', true), ('playable_url_quality_hd', true), ('browser_native_sd_url', false), ('playable_url', false)]) {
      if (x[k] is String && (x[k] as String).startsWith('http')) v ? hd ??= x[k] as String : sd ??= x[k] as String;
    }
    if (x['progressive_url'] is String) {
      final q = x['metadata'];
      q is Map && q['quality'] == 'HD' ? hd ??= x['progressive_url'] as String : sd ??= x['progressive_url'] as String;
    }
    return false;
  });
  final v = hd ?? sd;
  if (v != null) return _Media(id, v, 'Video', pic?['uri'] as String?, _n(m['width']), _n(m['height']));
  return pic == null || '${m['__typename']}' == 'Video' ? null : _Media(id, pic!['uri'] as String, 'Picture', null, _n(pic!['width']), _n(pic!['height']));
}

/// The ids a Facebook address may name.
Set<String> facebookIds(String url) {
  final u = Uri.parse(url);
  return {
    for (final k in const ['fbid', 'story_fbid', 'v', 'id', 'multi_permalinks']) ?u.queryParameters[k],
    for (final s in u.pathSegments) if (RegExp(r'^(\d{6,}|pfbid\w+)$').hasMatch(s)) s,
  };
}

const _others = {'recent_posts', 'profile_logged_out_permalink_cards', 'lasso_blue_feed', 'related_videos', 'feedback', 'comments', 'mutated_story', 'nextMedia', 'prevMedia', 'nextMediaAfterNodeId', 'prevMediaBeforeNodeId'};

Future<Map<String, dynamic>?> _facebook(List<dynamic> json, String url, PageGetter get, void Function(String)? say) async {
  final ids = facebookIds(url), u = Uri.parse(url);
  final set = u.queryParameters['set'] ?? '';

  // one picture, or the first of an album ("set=a.…", "set=pcb.…"): the page names the next one each time
  final cur = _photoPage(json);
  if (cur != null) {
    final (media, author, text, next) = cur;
    final list = [media];
    if (RegExp(r'^(a|pcb|gm|oa)\.').hasMatch(set) || u.path.contains('/media/set')) await _album(list, next, set, get, say);
    return _result('Facebook', url, media.id, author, text, list);
  }

  // a post: everything attached to it, but not the other posts below it
  final list = <_Media>[];
  var author = '', text = '', more = 0;
  String? album;
  void take(Map node) {
    _walk(node, (m, key) {
      if (_others.contains(key)) return true;
      if (author.isEmpty && m['actors'] is List && (m['actors'] as List).isNotEmpty) author = '${((m['actors'] as List).first as Map)['name'] ?? ''}';
      if (text.isEmpty && key == 'message' && m['text'] is String) text = m['text'] as String;
      final all = m['all_subattachments'];
      if (all is Map && all['nodes'] is List) {
        final n = _n(all['count']);
        if (n > (all['nodes'] as List).length && n > more) more = n;
        for (final x in all['nodes'] as List) {
          final md = x is Map ? x['media'] : null;
          if (md is! Map) continue;
          final one = _fbOne(md);
          if (one != null) list.add(one);
          album ??= RegExp(r'set=(pcb\.\d+|a\.\d+)').firstMatch('${x['url'] ?? ''} ${md['url'] ?? ''}'.replaceAll('%2E', '.'))?[1];
        }
      }
      if (key == 'media' && const {'Photo', 'Video'}.contains(m['__typename'])) {
        final one = _fbOne(m);
        if (one != null) list.add(one);
        return true;
      }
      return false;
    });
  }

  _walk(json, (m, key) {
    if (_others.contains(key)) return true;
    if (list.isEmpty && (key == 'node_v2' || key == 'node') && m['comet_sections'] is Map) {
      take(m);
      return list.isNotEmpty;
    }
    return false;
  });
  if (list.isNotEmpty) {
    final had = {for (final x in list) x.id}.length;
    if (more > had && album != null) {
      final full = <_Media>[];
      await _album(full, list.first.id, album!, get, say, max: more);
      list.addAll(full);
    }
    final one = {for (final x in list) x.id}.length == 1 && list.first.kind == 'Video' && list.first.id.isNotEmpty;
    return _result('Facebook', url, ids.firstOrNull ?? list.first.id, author, text, list, video: one ? 'https://www.facebook.com/watch/?v=${list.first.id}' : null);
  }

  // a video or reel page
  _Media? vid;
  _walk(json, (m, key) {
    if (vid != null || _others.contains(key)) return true;
    if (!m.containsKey('videoDeliveryLegacyFields') && !m.containsKey('videoDeliveryResponseFragment') && !m.containsKey('playable_url')) return false;
    if (ids.isNotEmpty && !ids.contains('${m['id']}')) return false;
    vid = _fbOne(m);
    return vid != null;
  });
  if (vid == null) return null;
  return _result('Facebook', url, vid!.id, author, text, [vid!], video: 'https://www.facebook.com/watch/?v=${vid!.id}');
}

(_Media, String, String, String?)? _photoPage(List<dynamic> json) {
  _Media? media;
  var author = '', text = '';
  String? next;
  _walk(json, (m, key) {
    if (key == 'currMedia' && media == null && m['image'] is Map) media = _fbOne(m);
    if (key == 'nextMediaAfterNodeId' && m['id'] != null) next ??= '${m['id']}';
    if (key == 'owner' && author.isEmpty && m['name'] is String) author = m['name'] as String;
    if (key == 'message' && text.isEmpty && m['text'] is String) text = m['text'] as String;
    return key == 'comments' || key == 'feedback';
  });
  return media == null ? null : (media!, author, text, next);
}

/// Goes from picture to picture, without hurry: a site that is asked too fast stops answering.
Future<void> _album(List<_Media> list, String? next, String set, PageGetter get, void Function(String)? say, {int max = 100}) async {
  final seen = {for (final x in list) x.id};
  while (next != null && list.length < max && seen.add(next)) {
    say?.call('Picture ${list.length + 1}${max < 100 ? ' of $max' : ''}');
    try {
      final (html, _) = await get('https://www.facebook.com/photo/?fbid=$next&set=$set');
      final p = _photoPage(pageJson(html));
      if (p == null) return;
      list.add(p.$1);
      next = p.$4;
    } catch (_) {
      return; // what is here so far is kept
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}
