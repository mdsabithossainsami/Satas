// What yt-dlp cannot do: torrents and big files in many parts (aria2), private Telegram groups you are in (tdl),
// and pictures, videos and files found on any web page.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../core/browsers.dart';
import '../core/paths.dart';
import '../core/store.dart';
import 'elevate.dart' show quoted;
import 'engine.dart';
import 'pkg.dart';
import 'ps.dart' show inTerminal;
import 'unzip.dart';

const _ua = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

/// A helper program: aria2 from Homebrew (its makers give no Mac build), tdl from its official GitHub page.
class Helper {
  final String name, exeName, what;
  const Helper(this.name, this.exeName, this.what);

  static const aria = Helper('aria2', 'aria2c', 'Torrents, and big files in 16 parts at once');
  static const tdl = Helper('tdl', 'tdl', 'Private Telegram groups and channels you are in (10 MB)');

  File get _own => File('${binDir.path}/$exeName');
  File get exe => _own.existsSync() ? _own : File(which(exeName) ?? _own.path);
  bool get ready => _own.existsSync() || has(exeName);

  /// Satas keeps it new itself. What came from Homebrew is updated there.
  bool get mine => _own.existsSync();

  Future<String?> newest(void Function(String) say) => install(say);

  Future<String?> install(void Function(String) say) async {
    if (this == aria) {
      say('Homebrew installs aria2…');
      final e = await installPackages(const ['aria2']);
      Engine.onChange();
      return e ?? (ready ? null : 'aria2 was installed but does not start.');
    }
    final tar = File('${binDir.path}/$name.tar.gz'), tmp = Directory('${binDir.path}/$name.new');
    final url = 'https://github.com/iyear/tdl/releases/latest/download/tdl_MacOS_${arm ? 'arm64' : '64bit'}.tar.gz';
    try {
      binDir.createSync(recursive: true);
      if (await Engine.checksumOf(url) == null) return 'GitHub shows no checksum for it just now, so it was not installed. Try again later.';
      await Engine.fetchTo(url, tar, (p) => say('Getting $name… $p')); // checked against that checksum
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync();
      final e = await untar(tar.path, tmp.path);
      final f = tmp.listSync(recursive: true).whereType<File>().where((f) => baseName(f.path) == exeName).firstOrNull;
      if (e != null || f == null) return 'Could not unpack $name.';
      makeRunnable(f.path);
      f.renameSync(_own.path);
      Engine.onChange();
      return null;
    } catch (e) {
      return 'Could not get $name: ${'$e'.replaceFirst('Exception: ', '')}';
    } finally {
      try {
        if (tar.existsSync()) tar.deleteSync();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}

Future<String> getText(String url, {int max = 6 << 20, Map<String, String> headers = const {}}) async {
  final c = HttpClient()
    ..userAgent = _ua
    ..connectionTimeout = const Duration(seconds: 12);
  try {
    final q = await c.getUrl(Uri.parse(url));
    q.headers.set('accept-language', 'en-US,en;q=0.9');
    headers.forEach(q.headers.set);
    final r = await q.close().timeout(const Duration(seconds: 20));
    if (r.statusCode >= 400) throw Exception('The site said ${r.statusCode}');
    final b = BytesBuilder(copy: false);
    await for (final x in r.timeout(const Duration(seconds: 20))) {
      b.add(x);
      if (b.length > max) break;
    }
    return utf8.decode(b.takeBytes(), allowMalformed: true);
  } finally {
    c.close(force: true);
  }
}

// ---------------------------------------------------------------- what kind of link

const _files = {
  'zip', 'rar', '7z', 'tar', 'gz', 'xz', 'bz2', 'iso', 'img', 'exe', 'msi', 'apk', 'xapk', 'deb', 'rpm', 'appimage', 'dmg', 'pkg', 'pdf', 'epub', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'csv', 'txt', //
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'avif', 'bmp', 'svg', 'psd', 'mp4', 'mkv', 'webm', 'mov', 'avi', 'm4v', 'mp3', 'm4a', 'flac', 'wav', 'ogg', 'opus', 'srt', 'vtt', 'lrc', 'ttf', 'otf', 'vsix', 'msix', 'bin', 'gguf', 'safetensors',
};
String extOf(String path) {
  final n = path.split(RegExp(r'[\\/]')).last, i = n.lastIndexOf('.');
  return i < 0 ? '' : n.substring(i + 1).toLowerCase();
}

/// "Picture", "Video", "Program"… for the label on the card.
String kindOfFile(String name) => switch (extOf(name)) {
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'avif' || 'bmp' || 'svg' || 'heic' || 'psd' => 'Picture',
      'mp4' || 'mkv' || 'webm' || 'mov' || 'avi' || 'm4v' || 'ts' => 'Video',
      'mp3' || 'm4a' || 'flac' || 'wav' || 'ogg' || 'opus' || 'aac' => 'Music',
      'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'xz' || 'bz2' => 'Archive',
      'exe' || 'msi' || 'msix' => 'Windows program',
      'apk' || 'xapk' || 'apkm' => 'Android app',
      'deb' || 'rpm' || 'appimage' => 'macOS program',
      'iso' || 'img' => 'Disk image',
      'pdf' || 'epub' || 'doc' || 'docx' || 'xls' || 'xlsx' || 'ppt' || 'pptx' || 'txt' || 'csv' => 'Document',
      _ => 'File',
    };

bool isTorrent(String l) => l.startsWith('magnet:') || RegExp(r'\.torrent($|\?)', caseSensitive: false).hasMatch(l);
bool isTelegram(String l) => RegExp(r'^https?://(www\.)?(t\.me|telegram\.me|telegram\.dog)/').hasMatch(l);

/// t.me/c/… is always private. Others may be public: yt-dlp tries those first.
bool isPrivateTelegram(String l) => isTelegram(l) && l.contains('/c/');

/// Asks the server what is behind a link, without downloading it. Null = a web page, or no answer.
Future<LinkInfo?> probeFile(String url) async {
  final u = Uri.tryParse(url);
  if (u == null || !u.hasScheme) return null;
  final known = _files.contains(extOf(u.path));
  final c = HttpClient()
    ..userAgent = _ua
    ..connectionTimeout = const Duration(seconds: 6);
  try {
    // one byte: tells the size, and whether the server can send it in parts
    final q = await c.getUrl(u);
    q.headers.set('range', 'bytes=0-0');
    final r = await q.close().timeout(const Duration(seconds: 8));
    r.listen((_) {}, onError: (_) {}).cancel();
    if (r.statusCode >= 400) return null;
    final type = r.headers.contentType?.mimeType ?? '', cd = r.headers.value('content-disposition') ?? '';
    final page = type.contains('html') || type.contains('xml') && !known;
    if (page && !cd.contains('attachment')) return null;
    if (type.contains('mpegurl') || type.contains('dash')) return null; // a stream: yt-dlp's work
    if (!known && !cd.contains('filename') && !RegExp(r'octet|zip|pdf|image/|video/|audio/|x-').hasMatch(type)) return null;
    final range = RegExp(r'/(\d+)$').firstMatch(r.headers.value('content-range') ?? '');
    final size = int.tryParse(range?[1] ?? '') ?? (r.contentLength > 1 ? r.contentLength : 0);
    var name = RegExp("filename\\*=(?:UTF-8'')?([^;]+)", caseSensitive: false).firstMatch(cd)?[1] ?? RegExp(r'filename="?([^";]+)', caseSensitive: false).firstMatch(cd)?[1] ?? '';
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}
    if (name.isEmpty) name = Uri.decodeComponent((r.redirects.isEmpty ? u : r.redirects.last.location).pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'file');
    if (extOf(name).isEmpty && type.contains('/')) name = '$name.${type.split('/').last.split('+').first.replaceAll('jpeg', 'jpg').replaceAll('octet-stream', 'bin')}';
    return LinkInfo({'_type': 'file', 'title': safeName(name), 'size': size, 'parts': r.statusCode == 206, 'extractor_key': u.host, 'mime': type});
  } catch (_) {
    return null;
  } finally {
    c.close(force: true);
  }
}

String safeName(String n) {
  final s = n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim().replaceAll(RegExp(r'[. ]+$'), '');
  return s.isEmpty ? 'file' : (s.length > 160 ? '${s.substring(0, 150)}.${extOf(s)}' : s);
}

// ---------------------------------------------------------------- torrents

class TorrentFile {
  final String path;
  final int size;
  const TorrentFile(this.path, this.size);
}

/// Just enough of the torrent format to list what is inside.
class _Ben {
  final Uint8List b;
  int i = 0;
  _Ben(this.b);
  Object? read() {
    final c = b[i];
    if (c == 0x69) {
      final e = b.indexOf(0x65, i);
      final v = int.parse(ascii.decode(b.sublist(i + 1, e)));
      i = e + 1;
      return v;
    }
    if (c == 0x6C) {
      i++;
      final l = [];
      while (b[i] != 0x65) {
        l.add(read());
      }
      i++;
      return l;
    }
    if (c == 0x64) {
      i++;
      final m = <String, Object?>{};
      while (b[i] != 0x65) {
        final k = latin1.decode(read() as Uint8List);
        m[k] = read();
      }
      i++;
      return m;
    }
    final e = b.indexOf(0x3A, i), n = int.parse(ascii.decode(b.sublist(i, e)));
    i = e + 1 + n;
    return Uint8List.sublistView(b, e + 1, e + 1 + n);
  }
}

(String, List<TorrentFile>, bool) readTorrent(Uint8List bytes) {
  final info = (_Ben(bytes).read() as Map)['info'] as Map;
  String s(Object? v) => utf8.decode(v as Uint8List, allowMalformed: true);
  final name = s(info['name.utf-8'] ?? info['name']);
  final files = info['files'] as List?;
  if (files == null) return (name, [TorrentFile(name, info['length'] as int)], info['private'] == 1);
  return (name, [for (final f in files) TorrentFile(((f as Map)['path.utf-8'] ?? f['path'] as List).map(s).join('/'), f['length'] as int)], info['private'] == 1);
}

/// Public trackers that work over plain web ports: many networks block the usual torrent ports.
Future<List<String>> trackers() async {
  final old = Store.jsonOf('trackers') as List?, at = (Store.jsonOf('trackers_when') as num?)?.toInt() ?? 0;
  if (old != null && old.isNotEmpty && DateTime.now().millisecondsSinceEpoch - at < 86400000) return old.cast<String>();
  final out = <String>{};
  for (final n in const ['trackers_best', 'trackers_all_https']) {
    try {
      out.addAll(const LineSplitter().convert(await getText('https://raw.githubusercontent.com/ngosang/trackerslist/master/$n.txt')).where((l) => l.contains('://')));
    } catch (_) {}
  }
  if (out.isEmpty) return old?.cast<String>() ?? const [];
  Store.setJson('trackers', out.take(40).toList());
  Store.setJson('trackers_when', DateTime.now().millisecondsSinceEpoch);
  return out.take(40).toList();
}

Directory get _torrents => Directory('${dataDir.path}/torrents')..createSync(recursive: true);

/// What a torrent or magnet link holds. A magnet first has to find other people who have it.
Future<LinkInfo> openTorrent(String link) async {
  Uint8List bytes;
  String file;
  final more = await trackers();
  if (link.startsWith('magnet:')) {
    final before = {for (final f in _torrents.listSync()) f.path};
    final p = await Process.start(Helper.aria.exe.path, [
      '-d', _torrents.path, '--bt-metadata-only=true', '--bt-save-metadata=true', '--bt-stop-timeout=80', '--dht-file-path=${dataDir.path}/dht.dat', '--stop-with-process=$pid', '--seed-time=0', if (more.isNotEmpty) '--bt-tracker=${more.join(',')}', link, //
    ]);
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    await p.exitCode.timeout(const Duration(seconds: 100), onTimeout: () {
      p.kill();
      return -1;
    });
    final hash = RegExp(r'btih:([0-9a-zA-Z]+)').firstMatch(link)?[1]?.toLowerCase();
    final f = File('${_torrents.path}/$hash.torrent').existsSync()
        ? File('${_torrents.path}/$hash.torrent')
        : _torrents.listSync().whereType<File>().where((f) => f.path.endsWith('.torrent') && !before.contains(f.path)).firstOrNull;
    if (f == null) throw Exception('Nobody who has this torrent answered. Try again later, or a torrent with more seeders.');
    bytes = f.readAsBytesSync();
    file = f.path;
  } else if (link.startsWith('http')) {
    file = '${_torrents.path}/${sha1.convert(utf8.encode(link))}.torrent';
    await Engine.fetchTo(link, File(file), (_) {});
    bytes = File(file).readAsBytesSync();
  } else {
    file = '${_torrents.path}/${sha1.convert(utf8.encode(link))}.torrent';
    File(link).copySync(file);
    bytes = File(file).readAsBytesSync();
  }
  final (name, files, private) = readTorrent(bytes);
  return LinkInfo({
    '_type': 'torrent', 'title': name, 'torrent': file, 'private': private, 'size': files.fold<int>(0, (a, f) => a + f.size), 'extractor_key': 'Torrent', //
    'entries': [for (final f in files) {'title': f.path, 'size': f.size}],
  });
}

// ---------------------------------------------------------------- anything on a page

/// Pictures, videos, music and files a web page shows or links to, the biggest pictures first.
Future<LinkInfo> pageMedia(String url) async {
  final html = await getText(url);
  final base = Uri.parse(url);
  final found = <String, Map<String, dynamic>>{};
  String clean(String s) => s.replaceAll('&amp;', '&').replaceAll(r'\u0026', '&').replaceAll(r'\u002F', '/').replaceAll(r'\/', '/').trim();
  void add(String raw, String why) {
    var s = clean(raw);
    if (s.isEmpty || s.startsWith('data:') || s.startsWith('blob:')) return;
    // Pinterest and others show small copies: ask for the original
    s = s.replaceFirstMapped(RegExp(r'(i\.pinimg\.com)/\d+x\d*(_RS)?/'), (m) => '${m[1]}/originals/');
    final Uri u;
    try {
      u = base.resolve(s);
    } catch (_) {
      return;
    }
    if (!u.scheme.startsWith('http')) return;
    final e = extOf(u.path), stream = e == 'm3u8' || e == 'mpd';
    if (e == 'svg' || e == 'ico' || !(_files.contains(e) || stream || why == 'og')) return;
    if (RegExp(r'rsrc\.php|sprite|favicon|logo|avatar|emoji|pixel|1x1|badge', caseSensitive: false).hasMatch(u.path) && why != 'og') return;
    final k = u.toString().split('?').first;
    final title = safeName(Uri.decodeComponent(u.pathSegments.where((x) => x.isNotEmpty).lastOrNull ?? u.host));
    found.putIfAbsent(k, () => {'url': u.toString(), 'title': title, 'kind': stream ? 'Video stream' : (why == 'og' && e.isEmpty ? 'Picture' : kindOfFile(u.path)), 'main': why == 'og'});
  }

  String attr(String tag, String a) => RegExp('$a\\s*=\\s*["\']([^"\']+)', caseSensitive: false).firstMatch(tag)?[1] ?? '';
  for (final m in RegExp(r'<meta[^>]+>', caseSensitive: false).allMatches(html)) {
    final t = m[0]!, p = '${attr(t, 'property')} ${attr(t, 'name')}';
    if (RegExp(r'(og:(image|video|audio)(:secure_url|:url)?|twitter:(image|player:stream))(\s|$)').hasMatch(p)) add(attr(t, 'content'), 'og');
  }
  for (final m in RegExp(r'<(img|source|video|audio|a)\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final t = m[0]!;
    final set = attr(t, 'srcset');
    if (set.isNotEmpty) add(set.split(',').last.trim().split(' ').first, 'img');
    for (final a in const ['data-original', 'data-src', 'src', 'href']) {
      final v = attr(t, a);
      if (v.isNotEmpty) add(v, 'tag');
    }
  }
  for (final m in RegExp(r'https?:(?:\\?/){2}[^"\s<>)]+?\.(?:mp4|m3u8|webm|mp3|m4a|jpg|jpeg|png|webp|zip|apk|pdf)(?:\?[^"\s<>)\\]*)?', caseSensitive: false).allMatches(html.replaceAll(r'\/', '/'))) {
    add(m[0]!, 'text');
    if (found.length > 400) break;
  }
  if (found.isEmpty) throw Exception('No picture, video or file was found on this page. It wants you to be signed in, or it hides them.');
  final title = clean(RegExp(r'<title[^>]*>([^<]+)', caseSensitive: false).firstMatch(html)?[1] ?? base.host);
  int rank(Map e) => (e['main'] == true ? 0 : 10) + switch (e['kind']) { 'Video' || 'Video stream' => 0, 'Music' => 1, 'Picture' => 3, _ => 2 };
  final l = found.values.toList()..sort((a, b) => rank(a).compareTo(rank(b)));
  return LinkInfo({'_type': 'media', 'title': title, 'extractor_key': base.host.replaceFirst('www.', ''), 'page': url, 'entries': l.take(300).toList(), 'thumbnail': l.where((e) => e['kind'] == 'Picture').firstOrNull?['url']});
}

// ---------------------------------------------------------------- Telegram

class Telegram {
  static const ns = 'satas';
  static String get _dir => '${dataDir.path}/telegram';
  static List<String> get _store => ['--storage', 'type=bolt,path=$_dir', '-n', ns];

  /// Only says that the user went through the sign-in window; Telegram itself keeps the key.
  static bool get signedIn => Store.flagOf('tg_in') && Directory(_dir).existsSync();

  /// Opens tdl's own sign-in in a window: a QR code to scan with the phone's Telegram app. Satas sees no code or password.
  static Future<void> signIn() async {
    Directory(_dir).createSync(recursive: true);
    final script = File('$_dir/signin.sh')
      ..writeAsStringSync('#!/bin/sh\nclear\n'
          'echo "On your phone: Telegram > Settings > Devices > Link desktop device, then scan this code."\necho\n'
          '${[Helper.tdl.exe.path, 'login', '-T', 'qr', ..._store].map(quoted).join(' ')}\necho\nprintf "Press Enter to close this window. "\nread x\n');
    final e = await inTerminal(['/bin/sh', script.path]);
    if (e != null) throw Exception(e);
    Store.setFlag('tg_in', true);
  }

  static Future<void> signOut() async {
    Store.setFlag('tg_in', false);
    if (Directory(_dir).existsSync()) Directory(_dir).deleteSync(recursive: true);
  }

  static List<String> args(String link, String folder) => ['dl', '-u', link, '-d', folder, '-t', '8', '-l', '3', '--group', '--skip-same', '--continue', '--template', '{{ .MessageID }}_{{ filenamify .FileName }}', ..._store];
}

// ---------------------------------------------------------------- lyrics

/// Lyrics from LRCLIB (free, open), with the time of each line when it has them.
Future<String?> findLyrics(String title, {String artist = '', double? seconds}) async {
  final t = title.replaceAll(RegExp(r'[\(\[][^)\]]*(official|lyric|video|audio|hd|4k|remaster|visuali)[^)\]]*[\)\]]', caseSensitive: false), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  try {
    final j = jsonDecode(await getText('https://lrclib.net/api/search?${Uri(queryParameters: {'q': [if (artist.isNotEmpty && !t.contains(' - ')) artist, t].join(' ')}).query}'));
    final l = [for (final x in j as List) if (x is Map && (x['syncedLyrics'] ?? x['plainLyrics']) != null) x];
    if (l.isEmpty) return null;
    if (seconds != null) l.sort((a, b) => (((a['duration'] as num?) ?? 0) - seconds).abs().compareTo((((b['duration'] as num?) ?? 0) - seconds).abs()));
    if (seconds != null && (((l.first['duration'] as num?) ?? seconds) - seconds).abs() > 12) return null; // another song
    return '${l.first['syncedLyrics'] ?? l.first['plainLyrics']}';
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------- sign-ins of the browsers

/// (name, what yt-dlp calls it). Firefox and its relatives work best: Chrome and its relatives lock theirs with the key ring of the desktop.
List<(String, String)> cookieSources() {
  final out = <(String, String)>[];
  for (final b in browsersHere) {
    if (foxRoot(b) == null) {
      out.add((b, b.toLowerCase()));
      continue;
    }
    final l = [for (final p in foxProfiles(b)) if (File('$p/cookies.sqlite').existsSync()) p];
    if (l.isNotEmpty) out.insert(0, (b, 'firefox:${l.first}'));
  }
  return out;
}
