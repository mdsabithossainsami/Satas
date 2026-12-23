// Bookmarks: data, browser-file import, smart categories and the "is this site still working?" check.
// Pure Dart (no Flutter), so it can be tested on a computer with `dart run`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A category the app knows about. [rule] picks links for it when importing.
class CatSpec {
  final String key, name, icon;
  final int color;
  final RegExp? rule;
  const CatSpec(this.key, this.name, this.icon, this.color, [this.rule]);
}

RegExp _r(String s) => RegExp(s, caseSensitive: false);

/// The starting categories, in this order. All of them can be renamed, deleted or added to (Explore > Edit categories).
/// The words only help to sort a new link. Matching uses [matchOrder] instead of this order.
final defaultCats = <CatSpec>[
  CatSpec('movies', 'Movies & series', 'movie', 0, _r(r'movie|film|(?<!per)plex|cinema|netflix|imdb|letterboxd|justwatch|tubi|\bseries\b|streaming')),
  CatSpec('tv', 'Live TV & sports', 'tv', 1, _r(r'live ?tv|live television|iptv|(?<!pas)sport|cricket|cricinfo|fifa|football|olympic|world cup')),
  CatSpec('anime', 'Anime & cartoon', 'anime', 2, _r(r'cartoon|anime|crunchyroll|manga')),
  CatSpec('ai', 'AI chat', 'ai', 3, _r(r'chatgpt|openai|claude|gemini|deepseek|perplexity|grok|copilot|meta\.ai|mistral|poe\.com|qwen|huggingface|aistudio|\.ai/|\.ai$')),
  CatSpec('aiwrite', 'AI writing tools', 'pen', 4, _r(r'ai.?writ|rewrit|grammar|paraphras|quillbot|languagetool|deepl')),
  CatSpec('cyber', 'Cyber & OSINT', 'shield', 5, _r(r'osint|shodan|censys|whois|exif|pwn|hack|cyber|forensic|phish|exploit|bug.?bount|security|privacy|virustotal')),
  CatSpec('share', 'File sharing & downloads', 'share', 6, _r(r'pairdrop|wormhole|file shar|transfer files|snapdrop|localsend|downloader|wetransfer|dropbox')),
  CatSpec('tools', 'Tools', 'tool', 7, _r(r'pdf|tool|convert|\bdraw\b|planner|wallpaper|github|css|generator|calculator|translat|\bqr\b')),
];

/// Which rule wins when several match (more specific ones first).
const matchOrder = ['aiwrite', 'movies', 'tv', 'anime', 'ai', 'cyber', 'share', 'tools'];

CatSpec? specOf(String key) => defaultCats.where((c) => c.key == key).firstOrNull;

/// Where links go that fit no category, when the user brings them in on purpose.
const unsortedName = 'My links';

bool isLocalHost(String host) {
  if (host == 'localhost' || host.endsWith('.local') || host.endsWith('.lan')) return true;
  final ip = InternetAddress.tryParse(host);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final b = ip.rawAddress;
  return ip.type == InternetAddressType.IPv4 &&
      (b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168));
}

/// Picks a category key for a link, or null if none fits. [folder] is the browser folder it came from (a hint).
String? guessCat(String url, String title, [String folder = '']) {
  final u = Uri.tryParse(url);
  final host = (u?.host ?? '').toLowerCase();
  final text = '$host${u?.path ?? ''} ${title.toLowerCase()}';
  for (final k in matchOrder) {
    if (specOf(k)!.rule!.hasMatch(text)) return k;
  }
  final f = folder.toLowerCase();
  if (RegExp(r'movie|film|tv').hasMatch(f)) return 'movies';
  if (RegExp(r'ai text|writing').hasMatch(f)) return 'aiwrite';
  if (RegExp(r'cyber|hack|dark').hasMatch(f)) return 'cyber';
  if (RegExp(r'\bai\b').hasMatch(f)) return 'ai';
  if (RegExp(r'share').hasMatch(f)) return 'share';
  return null;
}

// ---------------------------------------------------------------- data

String bmId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36) + (_seq++).toRadixString(36);
int _seq = 0;
int nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// Result of one check. state: up, warn (opens but something is off), moved, down.
class BmCheck {
  final int at;
  final String state;
  final int? code, ms;
  final String msg;
  final String? to; // new address when moved
  const BmCheck(this.at, this.state, this.msg, {this.code, this.ms, this.to});

  bool get works => state == 'up' || state == 'warn' || state == 'moved';

  Map<String, dynamic> toJson() => {'at': at, 's': state, 'm': msg, if (code != null) 'c': code, if (ms != null) 'ms': ms, if (to != null) 'to': to};
  static BmCheck? fromJson(Object? o) {
    if (o is! Map) return null;
    return BmCheck(o['at'] as int? ?? 0, o['s'] as String? ?? 'down', o['m'] as String? ?? '',
        code: o['c'] as int?, ms: o['ms'] as int?, to: o['to'] as String?);
  }
}

class BmCat {
  String id, name, icon;
  int color;
  String? key; // default category it came from
  bool open;
  BmCat(this.id, this.name, this.icon, this.color, {this.key, this.open = false});

  Map<String, dynamic> toJson() => {'id': id, 'n': name, 'i': icon, 'c': color, if (key != null) 'k': key, 'o': open};
  static BmCat fromJson(Map o) =>
      BmCat(o['id'] as String, o['n'] as String? ?? 'Category', o['i'] as String? ?? 'star', o['c'] as int? ?? 0,
          key: o['k'] as String?, open: o['o'] == true);
}

class Bm {
  String id, cat, title, url;
  int added;
  BmCheck? last;
  int? lastUp; // last time it worked
  int? downSince; // first check of the current offline stretch
  /// Last checks, oldest first: [time, state 0 up/1 warn/2 moved/3 down, ms or -1].
  List<List<int>> hist;
  Bm(this.id, this.cat, this.title, this.url, this.added, {this.last, this.lastUp, this.downSince, List<List<int>>? hist}) : hist = hist ?? [];

  String get host {
    final h = Uri.tryParse(url)?.host ?? '';
    return h.startsWith('www.') ? h.substring(4) : h;
  }

  void record(BmCheck c) {
    last = c;
    if (c.works) {
      lastUp = c.at;
      downSince = null;
    } else {
      downSince ??= c.at;
    }
    hist.add([c.at, const {'up': 0, 'warn': 1, 'moved': 2}[c.state] ?? 3, c.ms ?? -1]);
    if (hist.length > 12) hist.removeRange(0, hist.length - 12);
  }

  Map<String, dynamic> toJson() => {
        'id': id, 'cat': cat, 't': title, 'u': url, 'a': added,
        if (last != null) 'l': last!.toJson(),
        if (lastUp != null) 'lu': lastUp,
        if (downSince != null) 'ds': downSince,
        if (hist.isNotEmpty) 'h': hist,
      };
  static Bm fromJson(Map o) => Bm(o['id'] as String, o['cat'] as String? ?? '', o['t'] as String? ?? '', o['u'] as String? ?? '',
      o['a'] as int? ?? 0,
      last: BmCheck.fromJson(o['l']),
      lastUp: o['lu'] as int?,
      downSince: o['ds'] as int?,
      hist: (o['h'] as List?)?.map((e) => (e as List).cast<int>().toList()).toList());
}

/// Something in the bin: one link, or a category with its links.
class BinItem {
  final String id;
  final int at;
  final BmCat? cat; // set when a whole category was deleted
  final String? fromCat; // category name, for a single link
  final List<Bm> links;
  final int pos; // where it was in the list, so it goes back to the same place
  BinItem(this.id, this.at, this.links, {this.cat, this.fromCat, this.pos = -1});

  Map<String, dynamic> toJson() => {
        'id': id, 'at': at,
        if (cat != null) 'cat': cat!.toJson(),
        if (fromCat != null) 'from': fromCat,
        'pos': pos,
        'links': links.map((e) => e.toJson()).toList(),
      };
  static BinItem fromJson(Map o) => BinItem(o['id'] as String, o['at'] as int? ?? 0,
      ((o['links'] as List?) ?? const []).map((e) => Bm.fromJson(e as Map)).toList(),
      cat: o['cat'] is Map ? BmCat.fromJson(o['cat'] as Map) : null, fromCat: o['from'] as String?, pos: o['pos'] as int? ?? -1);
}

const binDays = 30;

class BmData {
  List<BmCat> cats;
  List<Bm> links;
  List<BinItem> bin;
  int? lastCheck;

  /// Addresses you (or the monthly clean-up) took out: the browser import must not bring them back.
  final Set<String> gone = {};

  /// Starting categories the user deleted: new browser bookmarks must not bring them back.
  final Set<String> off = {};
  BmData(this.cats, this.links, this.bin, {this.lastCheck});

  factory BmData.empty() => BmData([], [], []);

  factory BmData.fromJson(Object? o) {
    if (o is! Map) return BmData.empty();
    final d = BmData(
      ((o['cats'] as List?) ?? const []).map((e) => BmCat.fromJson(e as Map)).toList(),
      ((o['links'] as List?) ?? const []).map((e) => Bm.fromJson(e as Map)).toList(),
      ((o['bin'] as List?) ?? const []).map((e) => BinItem.fromJson(e as Map)).toList(),
      lastCheck: o['lc'] as int?,
    );
    d.gone.addAll([for (final x in (o['gone'] as List?) ?? const []) '$x', for (final b in d.bin) for (final l in b.links) normUrl(l.url)]);
    d.off.addAll([for (final x in (o['off'] as List?) ?? const []) '$x']);
    d.purgeBin();
    return d;
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'cats': cats.map((e) => e.toJson()).toList(),
        'links': links.map((e) => e.toJson()).toList(),
        'bin': bin.map((e) => e.toJson()).toList(),
        if (gone.isNotEmpty) 'gone': gone.toList(),
        if (off.isNotEmpty) 'off': off.toList(),
        if (lastCheck != null) 'lc': lastCheck,
      };

  void purgeBin() => bin.removeWhere((b) => nowSec() - b.at > binDays * 86400);

  List<Bm> linksOf(String catId) => links.where((l) => l.cat == catId).toList();
  BmCat? cat(String id) => cats.where((c) => c.id == id).firstOrNull;

  /// The category for a default key, made (at its usual place) if missing.
  BmCat catFor(String? key) {
    off.remove(key);
    final s = key == null ? null : specOf(key);
    if (s == null) return cats.where((c) => c.name == unsortedName).firstOrNull ?? newCat(unsortedName);
    final have = cats.where((c) => c.key == key).firstOrNull;
    if (have != null) return have;
    final c = BmCat(bmId(), s.name, s.icon, s.color, key: key, open: key == 'movies');
    // Keep the default order among default categories.
    final myRank = defaultCats.indexOf(s);
    var at = cats.length;
    for (var i = 0; i < cats.length; i++) {
      final k = cats[i].key;
      if (k != null && defaultCats.indexWhere((d) => d.key == k) > myRank) {
        at = i;
        break;
      }
    }
    cats.insert(at, c);
    return c;
  }

  BmCat newCat(String name, {String icon = 'star', int color = 3}) {
    final c = BmCat(bmId(), name, icon, color, open: true);
    cats.add(c);
    return c;
  }

  bool hasUrl(String url) {
    final n = normUrl(url);
    return links.any((l) => normUrl(l.url) == n);
  }

  // ---- bin

  void deleteLink(Bm l) {
    final pos = links.indexOf(l);
    links.remove(l);
    gone.add(normUrl(l.url));
    bin.insert(0, BinItem(bmId(), nowSec(), [l], fromCat: cat(l.cat)?.name, pos: pos));
  }

  /// Links that stayed offline for a whole month go to the bin (where they wait another [binDays] days).
  /// Needs a fresh check, so a link is never removed only because nobody looked at it.
  int dropDead() {
    final dead = links.where((l) {
      final c = l.last;
      if (c == null || c.state != 'down' || isLocalHost(Uri.tryParse(l.url)?.host ?? '')) return false;
      final firstDown = l.hist.reversed.takeWhile((h) => h[1] == 3).lastOrNull?.first;
      final since = l.downSince ?? firstDown;
      return since != null && c.at - since >= 30 * 86400;
    }).toList();
    deleteLinks(dead);
    return dead.length;
  }

  void deleteLinks(Iterable<Bm> ls) {
    for (final l in ls.toList()) {
      deleteLink(l);
    }
  }

  void deleteCat(BmCat c) {
    if (c.key != null) off.add(c.key!);
    final ls = linksOf(c.id);
    final pos = cats.indexOf(c);
    gone.addAll(ls.map((l) => normUrl(l.url)));
    links.removeWhere((l) => l.cat == c.id);
    cats.remove(c);
    bin.insert(0, BinItem(bmId(), nowSec(), ls, cat: c, pos: pos));
  }

  /// Puts it back. A link whose category is gone goes into a category of the same name.
  void restore(BinItem b) {
    bin.remove(b);
    gone.removeAll([for (final l in b.links) normUrl(l.url)]);
    if (b.cat != null) {
      off.remove(b.cat!.key);
      final same = cats.where((c) => c.id == b.cat!.id).firstOrNull;
      final c = same ?? b.cat!;
      if (same == null) cats.insert(b.pos >= 0 && b.pos <= cats.length ? b.pos : cats.length, c);
      for (final l in b.links) {
        l.cat = c.id;
        links.add(l);
      }
      return;
    }
    for (final l in b.links) {
      var c = cat(l.cat);
      if (c == null) {
        final name = b.fromCat ?? 'Restored';
        c = cats.where((x) => x.name == name).firstOrNull ?? newCat(name);
        l.cat = c.id;
      }
      links.insert(b.pos >= 0 && b.pos <= links.length ? b.pos : links.length, l);
    }
  }

  /// Adds links from a browser bookmarks file. Returns [added, already there].
  /// [again] also takes links you removed before (when you import a file yourself).
  List<int> importLinks(List<RawBm> raw, {bool again = true}) {
    var added = 0, dup = 0;
    final seen = {...links.map((l) => normUrl(l.url)), if (!again) ...gone};
    for (final r in raw) {
      final n = normUrl(r.url);
      final key = guessCat(r.url, r.title, r.folder);
      // By itself Satas takes only what fits a category the user still has; the rest stays in "Browser links".
      if (!again && (key == null || off.contains(key))) continue;
      if (!seen.add(n)) {
        dup++;
        continue;
      }
      final c = catFor(key);
      links.add(Bm(bmId(), c.id, cleanTitle(r.title, r.url), r.url, r.added ?? nowSec()));
      added++;
    }
    return [added, dup];
  }
}

String normUrl(String url) {
  var u = url.trim();
  final hash = u.indexOf('#');
  if (hash > 0) u = u.substring(0, hash);
  u = u.replaceFirst(RegExp(r'^https?://(www\.)?', caseSensitive: false), '').toLowerCase();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

String cleanTitle(String t, String url) {
  var s = t.replaceFirst(RegExp(r'^\(\d+\)\s*'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) {
    final h = Uri.tryParse(url)?.host ?? url;
    s = h.startsWith('www.') ? h.substring(4) : h;
  }
  return s.length > 120 ? '${s.substring(0, 117)}...' : s;
}

/// Makes "example.com/x" into "https://example.com/x". Returns null if it isn't a web address.
String? fixUrl(String input) {
  var s = input.trim();
  if (s.isEmpty || s.contains(' ')) return null;
  if (!RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(s)) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
  if (!u.host.contains('.') && !isLocalHost(u.host)) return null;
  return s;
}

// ---------------------------------------------------------------- import

class RawBm {
  final String url, title, folder;
  final int? added;
  RawBm(this.url, this.title, this.folder, this.added);
}

/// Reads the bookmarks file that Chrome, Edge, Firefox and Brave export ("bookmarks.html").
List<RawBm> parseBookmarksHtml(String html) {
  final out = <RawBm>[];
  final stack = <String>[];
  String? pending;
  final tok = RegExp(r'<h3[^>]*>(.*?)</h3>|<dl[^>]*>|</dl>|<a\s([^>]*)>(.*?)</a>', caseSensitive: false, dotAll: true);
  for (final m in tok.allMatches(html)) {
    final s = m.group(0)!;
    if (m.group(1) != null) {
      pending = _unescape(m.group(1)!);
    } else if (s.toLowerCase().startsWith('<dl')) {
      stack.add(pending ?? '');
      pending = null;
    } else if (s.toLowerCase() == '</dl>') {
      if (stack.isNotEmpty) stack.removeLast();
    } else {
      final attrs = m.group(2)!;
      final href = RegExp(r'href="([^"]*)"', caseSensitive: false).firstMatch(attrs)?.group(1);
      if (href == null) continue;
      final url = _unescape(href);
      final scheme = Uri.tryParse(url)?.scheme ?? '';
      if (scheme != 'http' && scheme != 'https') continue;
      final add = int.tryParse(RegExp(r'add_date="(\d+)"', caseSensitive: false).firstMatch(attrs)?.group(1) ?? '');
      out.add(RawBm(url, _unescape(m.group(3)!.replaceAll(RegExp(r'<[^>]+>'), '')), stack.where((e) => e.isNotEmpty).join('/'), add));
    }
  }
  return out;
}

String _unescape(String s) => s
    .replaceAllMapped(RegExp(r'&#(x?)([0-9a-f]+);', caseSensitive: false), (m) {
      final v = int.tryParse(m.group(2)!, radix: m.group(1)!.isEmpty ? 10 : 16);
      return v == null ? m.group(0)! : String.fromCharCode(v);
    })
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&');

// ---------------------------------------------------------------- site check

const _ua = 'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36';
const _cc2 = {'com', 'net', 'org', 'gov', 'edu', 'ac', 'co', 'info'};

/// "www2.example.com" → "example.com", "shop.example.co.uk" → "example.co.uk".
String baseDomain(String host) {
  final p = host.toLowerCase().split('.');
  if (p.length <= 2) return host.toLowerCase();
  final n = p.length >= 3 && _cc2.contains(p[p.length - 2]) && p.last.length == 2 ? 3 : 2;
  return p.sublist(p.length - n).join('.');
}

String _stripWww(String h) => h.startsWith('www.') ? h.substring(4) : h;

class _Hop {
  final int code;
  final String? location;
  final String body;
  final Map<String, String> headers;
  _Hop(this.code, this.location, this.body, this.headers);
}

Future<_Hop> _get(HttpClient c, Uri u, Duration timeout, [Map<String, Cookie>? jar]) async {
  final req = await c.getUrl(u).timeout(timeout);
  req.followRedirects = false;
  // Cookies live only for this one check (some sites redirect until a cookie is sent back).
  if (jar != null) req.cookies.addAll(jar.values);
  req.persistentConnection = false;
  req.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml,*/*;q=0.8');
  req.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
  final res = await req.close().timeout(timeout);
  if (jar != null) {
    try {
      for (final k in res.cookies) {
        jar[k.name] = Cookie(k.name, k.value);
      }
    } catch (_) {}
  }
  final bytes = <int>[];
  try {
    await for (final chunk in res.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > 24000) break;
    }
  } catch (_) {}
  final h = <String, String>{};
  res.headers.forEach((k, v) => h[k] = v.join(','));
  return _Hop(res.statusCode, res.headers.value(HttpHeaders.locationHeader), utf8.decode(bytes, allowMalformed: true).toLowerCase(), h);
}

final _deadText = RegExp(
    r'domain has been seized|this domain (is|may be) for sale|buy this domain|domain is parked|parked free|account has been suspended|'
    r'this site has been suspended|website is suspended|site not found|domain has expired|this domain has expired|'
    r'no such app|there isn.t a github pages site here|deployment.not.found|project not found');

/// Opens the link (only reading the start of the page, no cookies) and says if the site is working.
Future<BmCheck> checkLink(String url, {Duration timeout = const Duration(seconds: 12)}) async {
  final at = nowSec();
  final parsed = Uri.tryParse(url.trim());
  if (parsed == null || parsed.host.isEmpty) return BmCheck(at, 'down', 'Not a valid web address');
  var start = parsed;
  final h0 = start.host.toLowerCase();
  if (h0 == 'localhost' || h0.startsWith('127.') || h0 == '::1') return BmCheck(at, 'warn', 'Points to the device itself, not checked');
  final local = isLocalHost(h0);
  if (start.scheme == 'http' && !isLocalHost(start.host)) start = start.replace(scheme: 'https');
  var insecure = false;
  for (var attempt = 0; attempt < 2; attempt++) {
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = _ua
      ..autoUncompress = true;
    if (insecure) c.badCertificateCallback = (_, _, _) => true;
    final sw = Stopwatch()..start();
    int? firstMs;
    try {
      var u = start;
      _Hop? hop;
      final jar = <String, Cookie>{};
      for (var i = 0; i < 9; i++) {
        hop = await _get(c, u, timeout, jar);
        firstMs ??= sw.elapsedMilliseconds;
        if (hop.code >= 300 && hop.code < 400 && hop.location != null) {
          final next = u.resolve(hop.location!);
          if (next == u) break;
          u = next;
          continue;
        }
        break;
      }
      final h = hop!;
      final ms = firstMs;
      final fromHost = _stripWww(start.host.toLowerCase()), toHost = _stripWww(u.host.toLowerCase());
      final loginPage = RegExp(r'login|signin|sign-in|auth|sso|account|consent', caseSensitive: false).hasMatch(u.path);
      final moved = fromHost != toHost && !loginPage && (baseDomain(fromHost) != baseDomain(toHost) || !_sameSub(fromHost, toHost));
      String fin(String state) => insecure ? 'warn' : state;

      String movedTo() {
        final keepPath = start.path.length > 1 && u.path.length > 1;
        return keepPath ? u.toString() : '${u.scheme}://${u.authority}/';
      }

      final code = h.code;
      if (code >= 300 && code < 400) {
        if (moved) return BmCheck(at, 'moved', 'Moved to $toHost', code: code, ms: ms, to: movedTo());
        return BmCheck(at, 'down', 'Keeps redirecting (loop)', code: code, ms: ms);
      }
      final cfChallenge = h.headers.containsKey('cf-mitigated') || h.body.contains('just a moment') || h.body.contains('cf-chl') || h.body.contains('challenge-platform');
      if (code >= 200 && code < 300) {
        final dead = _deadText.firstMatch(h.body);
        if (dead != null) return BmCheck(at, 'down', _deadMsg(dead.group(0)!), code: code, ms: ms);
        if (moved) return BmCheck(at, 'moved', 'Moved to $toHost', code: code, ms: ms, to: movedTo());
        return BmCheck(at, fin('up'), insecure ? 'Opens, but its security certificate has a problem' : 'Working', code: code, ms: ms);
      }
      if (code == 401 || code == 403 || code == 429 || (code == 503 && cfChallenge) || code == 400 || code == 405 || code == 406) {
        final why = cfChallenge || code == 403 || code == 429 ? 'Working (has a robot check)' : (code == 401 ? 'Working (needs sign-in)' : 'Working');
        if (moved) return BmCheck(at, 'moved', 'Moved to $toHost', code: code, ms: ms, to: movedTo());
        return BmCheck(at, fin('up'), insecure ? 'Opens, but its security certificate has a problem' : why, code: code, ms: ms);
      }
      if (code == 404 || code == 410) {
        if (u.path.length > 1) {
          // The page is gone; is the site itself still there?
          try {
            final root = await _get(c, u.replace(path: '/', query: ''), timeout);
            if (root.code < 400 || root.code == 403) {
              return BmCheck(at, 'warn', 'Site works, but this page is gone ($code)', code: code, ms: ms);
            }
          } catch (_) {}
        }
        return BmCheck(at, 'down', 'Page not found ($code)', code: code, ms: ms);
      }
      if (code == 451) return BmCheck(at, 'down', 'Blocked for legal reasons (451)', code: code, ms: ms);
      if (code >= 520 && code <= 530) return BmCheck(at, 'down', 'Site server is broken ($code)', code: code, ms: ms);
      if (code >= 500) return BmCheck(at, 'down', 'Server error ($code)', code: code, ms: ms);
      return BmCheck(at, 'down', 'Error $code', code: code, ms: ms);
    } on HandshakeException {
      if (!insecure) {
        insecure = true;
        continue;
      }
      return BmCheck(at, 'down', 'Secure connection failed');
    } on SocketException catch (e) {
      final m = e.message.toLowerCase() + (e.osError?.message.toLowerCase() ?? '');
      if (m.contains('lookup') || m.contains('host') && m.contains('resolve') || e.osError?.errorCode == 7) {
        return BmCheck(at, 'down', 'Domain not found');
      }
      if (m.contains('refused')) return BmCheck(at, 'down', 'The server refused the connection');
      if (m.contains('timed out')) return BmCheck(at, 'down', local ? 'Not reachable on this network' : 'No answer (timed out)');
      if (m.contains('network is unreachable')) return BmCheck(at, 'down', 'No internet');
      return BmCheck(at, 'down', 'Could not connect');
    } on TimeoutException {
      return BmCheck(at, 'down', local ? 'Not reachable on this network' : 'No answer (timed out)');
    } on HttpException catch (e) {
      return BmCheck(at, 'down', e.message.toLowerCase().contains('closed') ? 'Connection dropped' : 'Bad answer from the site');
    } catch (e) {
      final s = '$e'.toLowerCase();
      if (s.contains('handshake') || s.contains('certificate')) {
        if (!insecure) {
          insecure = true;
          continue;
        }
      }
      if (s.contains('insecure http')) return BmCheck(at, 'warn', 'Plain http site, not checked');
      return BmCheck(at, 'down', 'Could not connect');
    } finally {
      c.close(force: true);
    }
  }
  return BmCheck(at, 'down', 'Could not connect');
}

/// "www6.example.com" vs "www18.example.com": numbered mirror → treat as moved.
bool _sameSub(String a, String b) => !(RegExp(r'^[a-z]+\d+\.').hasMatch(a) && RegExp(r'^[a-z]+\d+\.').hasMatch(b));

String _deadMsg(String hit) {
  if (hit.contains('seized')) return 'Domain seized by the authorities';
  if (hit.contains('sale') || hit.contains('buy this') || hit.contains('parked')) return 'Domain is parked or for sale';
  if (hit.contains('expired')) return 'Domain has expired';
  if (hit.contains('suspended')) return 'Site is suspended';
  return 'Site no longer exists';
}

/// Checks many links, a few at a time. [onEach] is called as each finishes; stop by returning false from [keepGoing].
Future<void> checkMany(List<Bm> list, void Function(Bm, BmCheck) onEach, {int parallel = 6, bool Function()? keepGoing}) async {
  var next = 0;
  Future<void> worker() async {
    while (next < list.length && (keepGoing?.call() ?? true)) {
      final l = list[next++];
      var r = await checkLink(l.url);
      if (r.state == 'down' && r.msg.contains('timed out') && (keepGoing?.call() ?? true)) {
        r = await checkLink(l.url, timeout: const Duration(seconds: 20)); // one more, slower try
      }
      if (!(keepGoing?.call() ?? true)) return;
      onEach(l, r);
    }
  }

  await Future.wait(List.generate(parallel, (_) => worker()));
}
