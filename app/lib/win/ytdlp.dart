// Download engine: yt-dlp (+ ffmpeg for merging, converting, cutting). Works for 1000+ sites and plain file links.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/social.dart';
import '../core/store.dart';
import '../core/web_eye.dart';
import 'fetchers.dart';
import 'tools.dart';

final binDir = Directory('${dataDir.path}\\bin');

class Engine {
  static String? exe; // yt-dlp.exe, or python
  static List<String> pre = []; // e.g. ['-m', 'yt_dlp'] when run through Python
  static String? ffmpegDir;
  static String? deno; // JavaScript runtime YouTube now needs
  static String? version;
  static final changed = ValueNotifier(0);

  static bool get ready => exe != null;
  static bool get hasFfmpeg => ffmpegDir != null;

  /// Finds the engine: Satas's own copy first, then one on the PATH, then a Python install with yt_dlp.
  static Future<void> find() async {
    exe = null;
    pre = [];
    version = null;
    final own = File('${binDir.path}\\yt-dlp.exe');
    final custom = Store.get('dl_engine');
    final tries = <(String, List<String>)>[
      if (custom != null && custom.isNotEmpty) (custom, []),
      if (own.existsSync()) (own.path, []),
      ('yt-dlp', []),
      ('python', ['-m', 'yt_dlp']),
      ('py', ['-m', 'yt_dlp']),
    ];
    for (final t in tries) {
      try {
        final r = await Process.run(t.$1, [...t.$2, '--version'], environment: _env).timeout(const Duration(seconds: 20));
        if (r.exitCode == 0 && '${r.stdout}'.trim().isNotEmpty) {
          exe = t.$1;
          pre = t.$2;
          version = '${r.stdout}'.trim().split('\n').first;
          break;
        }
      } catch (_) {}
    }
    ffmpegDir = null;
    if (File('${binDir.path}\\ffmpeg.exe').existsSync()) {
      ffmpegDir = binDir.path;
    } else {
      try {
        final r = await Process.run('where', ['ffmpeg']);
        if (r.exitCode == 0) ffmpegDir = File('${r.stdout}'.trim().split('\n').first.trim()).parent.path;
      } catch (_) {}
    }
    deno = null;
    if (File('${binDir.path}\\deno.exe').existsSync()) {
      deno = '${binDir.path}\\deno.exe';
    } else {
      try {
        final r = await Process.run('where', ['deno']);
        if (r.exitCode == 0) deno = '${r.stdout}'.trim().split('\n').first.trim();
      } catch (_) {}
    }
    changed.value++;
  }

  static bool get complete => ready && hasFfmpeg && deno != null;

  static Map<String, String> get _env => {'PYTHONIOENCODING': 'utf-8', 'PYTHONUTF8': '1', 'PYTHONUNBUFFERED': '1'};

  /// Arguments every run needs (JavaScript runtime for YouTube).
  static List<String> get common => [if (deno != null) ...['--js-runtimes', 'deno:$deno']];

  static Future<Process> start(List<String> args) => Process.start(exe!, [...pre, ...args], environment: _env);

  static Future<ProcessResult> run(List<String> args) => Process.run(exe!, [...pre, ...args], environment: _env, stdoutEncoding: utf8, stderrEncoding: utf8);

  /// Gets what is missing of yt-dlp, Deno and ffmpeg into Satas's own folder. [say] gets progress text.
  static Future<String?> install({required bool ffmpeg, required void Function(String) say}) async {
    await find();
    for (final t in Tools.missing([Tools.ytdlp, Tools.deno, if (ffmpeg) Tools.ffmpeg])) {
      void tell() => t.say.isEmpty ? null : say(t.say);
      t.addListener(tell);
      final e = await t.get();
      t.removeListener(tell);
      if (e != null) return '${t.name}: $e';
    }
    return ready ? null : 'The engine was saved but does not start.';
  }

  static Future<void> fetchTo(String url, File to, void Function(String) say) => _fetch(url, to, say);

  /// Saves a file. When the connection drops it goes on where it stopped, up to five times.
  static Future<void> _fetch(String url, File to, void Function(String) say) async {
    final part = File('${to.path}.part');
    if (part.existsSync()) part.deleteSync();
    for (var turn = 1;; turn++) {
      final c = HttpClient()
        ..userAgent = 'Satas'
        ..connectionTimeout = const Duration(seconds: 20);
      try {
        var got = part.existsSync() ? part.lengthSync() : 0;
        final rq = await c.getUrl(Uri.parse(url));
        if (got > 0) rq.headers.set('range', 'bytes=$got-');
        final rs = await rq.close().timeout(const Duration(seconds: 30));
        if (rs.statusCode != 200 && rs.statusCode != 206) throw Exception('Server said ${rs.statusCode}');
        if (rs.statusCode == 200) got = 0; // it starts from the beginning
        final total = rs.contentLength < 0 ? 0 : rs.contentLength + got;
        final sink = part.openWrite(mode: got > 0 ? FileMode.append : FileMode.write);
        try {
          await for (final b in rs.timeout(const Duration(seconds: 40))) {
            sink.add(b);
            got += b.length;
            if (total > 0) say('${(got * 100 / total).toStringAsFixed(0)}% of ${(total / 1048576).toStringAsFixed(0)} MB');
          }
        } finally {
          await sink.close();
        }
        if (total > 0 && got != total) throw const HttpException('Connection closed too early');
        if (to.existsSync()) to.deleteSync();
        part.renameSync(to.path);
        return;
      } catch (e) {
        final net = e is SocketException || e is HttpException || e is TimeoutException || e is HandshakeException;
        if (!net || turn >= 5 || '$e'.contains('CERTIFICATE_VERIFY_FAILED')) {
          try {
            if (part.existsSync()) part.deleteSync();
          } catch (_) {}
          rethrow;
        }
        say('The connection dropped, trying again…');
        await Future<void>.delayed(Duration(seconds: turn * 2));
      } finally {
        c.close(force: true);
      }
    }
  }
}

/// What a link holds, from `yt-dlp -J`.
class LinkInfo {
  final Map<String, dynamic> raw;
  LinkInfo(this.raw);
  bool get isList => raw['_type'] == 'playlist';

  /// 'file', 'torrent', 'media' (found on a page) or 'telegram'; empty = yt-dlp.
  String get other => const {'file', 'torrent', 'media', 'telegram'}.contains(raw['_type']) ? '${raw['_type']}' : '';
  int get size => (raw['size'] as num?)?.toInt() ?? 0;
  String get title => '${raw['title'] ?? raw['id'] ?? 'Untitled'}';
  String? get thumb {
    final t = raw['thumbnail'] as String?;
    if (t != null) return t;
    final ts = raw['thumbnails'] as List?;
    return ts == null || ts.isEmpty ? null : (ts.last as Map)['url'] as String?;
  }

  String get site => '${raw['extractor_key'] ?? raw['ie_key'] ?? ''}';
  String get uploader => '${raw['uploader'] ?? raw['channel'] ?? raw['uploader_id'] ?? ''}';
  double? get duration => (raw['duration'] as num?)?.toDouble();
  bool get live => raw['is_live'] == true;
  List<Map<String, dynamic>> get entries => [for (final e in (raw['entries'] as List? ?? [])) if (e is Map) Map<String, dynamic>.from(e)];

  /// A video's quality is its short side: a 1080 x 1920 reel is "1080p".
  static int _res(Map f) {
    final h = (f['height'] as num?)?.toInt() ?? 0, w = (f['width'] as num?)?.toInt() ?? 0;
    return w > 0 && w < h ? w : h;
  }

  /// Video qualities on offer, biggest first.
  List<int> get heights {
    final s = <int>{};
    for (final f in (raw['formats'] as List? ?? [])) {
      final h = _res(f as Map);
      if (h >= 144 && f['vcodec'] != 'none') s.add(h);
    }
    return s.toList()..sort((a, b) => b - a);
  }

  bool get hasVideo => heights.isNotEmpty || (raw['vcodec'] != null && raw['vcodec'] != 'none');

  /// Approx size for a height, from the formats list.
  int? sizeFor(int? h, {bool audioOnly = false}) {
    int best(bool Function(Map) ok) {
      var b = 0;
      for (final f in (raw['formats'] as List? ?? [])) {
        final m = f as Map;
        if (!ok(m)) continue;
        final z = ((m['filesize'] ?? m['filesize_approx']) as num?)?.toInt() ?? 0;
        if (z > b) b = z;
      }
      return b;
    }

    final a = best((m) => m['vcodec'] == 'none' && m['acodec'] != 'none');
    if (audioOnly) return a == 0 ? null : a;
    final v = best((m) => _res(m) == h && m['vcodec'] != 'none');
    return v == 0 ? null : v + a;
  }

  List<String> get subLangs {
    final s = <String>{...((raw['subtitles'] as Map?)?.keys.cast<String>() ?? [])};
    return s.where((l) => l != 'live_chat').toList()..sort();
  }

  List<String> get autoLangs => [...((raw['automatic_captions'] as Map?)?.keys.cast<String>() ?? [])];
}

/// Finds out what a link is and which helper is right for it.
Future<LinkInfo> readLink(String url, {void Function(String)? say}) async {
  if (isTorrent(url) || (url.endsWith('.torrent') && File(url).existsSync())) {
    if (!Helper.aria.ready) throw Exception('Torrents need aria2. Get it under "Download tools" in the settings of this page.');
    return openTorrent(url);
  }
  LinkInfo tg() => LinkInfo({'_type': 'telegram', 'title': 'Telegram ${Uri.parse(url).pathSegments.where((s) => s.isNotEmpty).join(' / ')}', 'extractor_key': 'Telegram'});
  if (isPrivateTelegram(url)) return tg();
  NeedsSignIn? closed;
  if (socialSite(url) != null) {
    try {
      final s = await _social(url, say);
      if (s != null) return s;
    } on NeedsSignIn catch (e) {
      closed = e;
    }
  } else {
    final file = await probeFile(url);
    if (file != null) return file;
  }
  if (!Engine.ready) return closed != null ? throw closed : await _page(url, say);
  try {
    final i = await _ytRead(url, const []);
    // a picture post, or a page yt-dlp only half understands: look at the page itself
    if (!i.isList && !i.hasVideo && i.duration == null && (i.raw['formats'] as List? ?? const []).isEmpty) return closed != null ? throw closed : await _page(url, say);
    if (i.isList && i.entries.isEmpty) return closed != null ? throw closed : await _page(url, say);
    return i;
  } catch (e) {
    if (closed != null || e is NeedsSignIn) throw closed ?? e;
    if (isTelegram(url)) return tg();
    // Some sites let only real browsers in: ask again looking like one.
    if (RegExp('403|Cloudflare|impersonat|429', caseSensitive: false).hasMatch('$e')) {
      try {
        return (await _ytRead(url, _likeBrowser))..raw['as_browser'] = true;
      } catch (_) {}
    }
    if (RegExp('Private video|DRM', caseSensitive: false).hasMatch('$e')) rethrow;
    try {
      return await _page(url, say);
    } on AsksForPerson {
      rethrow;
    } catch (_) {
      throw e is Exception ? e : Exception('$e');
    }
  }
}

/// Satas's own browser profile: empty at first; holds only what the user signs in to in its window.
final eyeDir = Directory('${dataDir.path}\\web');

/// Sites the user signed in to there.
Set<String> get eyeSites => {for (final x in Store.jsonOf('dl_eye') as List? ?? const []) '$x'};

/// The site first wants proof that a person is there. Only the user can give that, in the window.
class AsksForPerson implements Exception {
  @override
  String toString() => 'This site first wants to see that you are a person. Open it in the Satas window, answer its question there, then take what is on the page.';
}

/// Public posts of Facebook and Instagram. Null = not readable this way.
Future<LinkInfo?> _social(String url, void Function(String)? say) async {
  Map<String, dynamic>? r;
  NeedsSignIn? closed;
  try {
    r = await readSocial(url, say: say);
  } on NeedsSignIn catch (e) {
    closed = e;
  } catch (_) {} // yt-dlp may still know it
  if (r == null && WebEye.ready && eyeSites.contains(socialSite(url))) {
    say?.call('Reading it with your sign-in…');
    final eye = await WebEye.open(eyeDir);
    try {
      final p = await eye.page();
      r = await readSocial(url, get: p.html, say: say);
      await p.close();
    } on NeedsSignIn catch (e) {
      closed = e;
    } catch (_) {
    } finally {
      await eye.leave();
    }
  }
  if (r == null) return closed == null ? null : throw closed;
  // one video: yt-dlp offers every quality of it
  final v = r['video'];
  if (v is String && Engine.ready) {
    try {
      say?.call('Looking for the qualities…');
      // when that takes long, the video itself is known already
      final y = await _ytRead(v, const []).timeout(const Duration(seconds: 14));
      if (y.hasVideo) {
        y.raw
          ..['title'] = r['title']
          ..['go'] = v;
        return y;
      }
    } catch (_) {}
  }
  return LinkInfo(r);
}

/// What a page shows: from its plain text, and through the web eye when that holds no video.
Future<LinkInfo> _page(String url, void Function(String)? say) async {
  Object? why;
  LinkInfo? plain;
  final first = pageMedia(url).then<void>((v) => plain = v, onError: (Object e) => why = e);
  if (!WebEye.ready) {
    await first;
    return plain ?? (throw why!);
  }
  say?.call('Opening the page like a browser…');
  final eye = await WebEye.open(eyeDir);
  Map<String, dynamic>? seen;
  try {
    final p = await eye.page();
    await p.go(url);
    if (await p.asksForPerson()) throw AsksForPerson();
    say?.call('Looking for pictures and videos…');
    await p.scroll();
    seen = await p.look();
    await p.close();
  } on AsksForPerson {
    await first;
    if (plain == null) rethrow;
  } catch (e) {
    why ??= e;
  } finally {
    await eye.leave();
  }
  await first;
  final l = [...?(seen?['entries'] as List?)?.cast<Map<String, dynamic>>()];
  if (l.isEmpty) return plain ?? (throw why ?? Exception('No picture, video or file was found on this page.'));
  String key(Object? u) => '${Uri.tryParse('$u')?.host}${Uri.tryParse('$u')?.path}';
  final had = {for (final e in l) key(e['url'])}, main = l.any((e) => e['main'] == true);
  for (final e in plain?.entries ?? const <Map<String, dynamic>>[]) {
    if (had.add(key(e['url']))) l.add({...e, if (main) 'main': false});
  }
  return LinkInfo({...?seen, 'entries': l.take(300).toList()});
}

/// Takes what the page in the Satas window shows now.
Future<LinkInfo> takeFromWindow() async {
  final w = WebEye.window, p = await w?.front();
  if (w == null || p == null) throw Exception('Open a page in the Satas window first.');
  final url = '${await p.js('location.href')}', site = socialSite(url);
  if (site != null) {
    try {
      final t = await w.page();
      try {
        final r = await readSocial(url, get: t.html);
        if (r != null) {
          Store.setJson('dl_eye', {...eyeSites, site}.toList());
          return LinkInfo(r);
        }
      } finally {
        await t.close();
      }
    } catch (_) {}
  }
  final r = await p.look();
  if ((r['entries'] as List).isEmpty) throw Exception('No picture or video on this page yet. Open the post, or press play on the video, then try again.');
  return LinkInfo(r);
}

const _likeBrowser = ['--impersonate', 'chrome', '--extractor-args', 'generic:impersonate'];

Future<LinkInfo> _ytRead(String url, List<String> more) async {
  final r = await Engine.run(['-J', '--flat-playlist', '--no-warnings', '--socket-timeout', '15', ...Engine.common, ..._cookieArgs(), ...more, url]).timeout(const Duration(seconds: 90));
  if (r.exitCode != 0) {
    final err = '${r.stderr}'.trim().split('\n').where((l) => l.contains('ERROR')).join('\n');
    throw Exception(_plainError(err.isEmpty ? '${r.stderr}' : err));
  }
  return LinkInfo(Map<String, dynamic>.from(jsonDecode('${r.stdout}') as Map));
}

List<String> _cookieArgs() {
  final b = Store.get('dl_cookies');
  return b == null || b.isEmpty ? [] : ['--cookies-from-browser', b];
}

String _plainError(String e) {
  final t = e.replaceAll(RegExp(r'^ERROR:\s*', multiLine: true), '').trim();
  if (t.contains('Unsupported URL')) return 'This site or link is not supported.';
  if (t.contains('Sign in to confirm') || t.contains('login') || t.contains('cookies')) return 'This site wants you to be signed in. Turn on "Use my browser sign-in" in downloader settings, then try again.\n$t';
  if (t.contains('getaddrinfo') || t.contains('Failed to resolve') || t.contains('timed out')) return 'No internet connection, or the site did not answer.';
  if (t.contains('Private video')) return 'This video is private.';
  if (t.contains('Requested format is not available')) {
    return Engine.complete ? 'That quality is not offered for this video. Try "Best".' : 'This video needs ffmpeg and Deno too. Get them under "Download tools" in the settings of this page.';
  }
  if (t.contains('ffmpeg')) return 'This needs ffmpeg. Get it under "Download tools" in the settings of this page.\n$t';
  return t.length > 400 ? '${t.substring(0, 400)}…' : t;
}

// ---------------------------------------------------------------- jobs

enum JobState { queued, scheduled, running, paused, done, failed }

class DlJob {
  String id, url, title;
  String? thumb, site, file, error;
  Map<String, dynamic> opt; // see buildArgs
  JobState state;
  double progress = 0, speed = 0; // 0..1, bytes/s
  int? eta, total, done;
  String stage = '';
  int added, finished = 0, startAt = 0;
  Process? proc;

  DlJob({required this.id, required this.url, required this.title, this.thumb, this.site, required this.opt, this.state = JobState.queued, int? added})
      : added = added ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'id': id, 'url': url, 'title': title, 'thumb': thumb, 'site': site, 'file': file, 'error': error, 'opt': opt,
        'state': state.name, 'progress': progress, 'total': total, 'added': added, 'finished': finished, 'startAt': startAt,
      };

  static DlJob fromJson(Map m) => DlJob(
        id: m['id'], url: m['url'], title: m['title'] ?? '', thumb: m['thumb'], site: m['site'], opt: Map<String, dynamic>.from(m['opt'] ?? {}),
        state: JobState.values.firstWhere((s) => s.name == m['state'], orElse: () => JobState.failed), added: m['added'],
      )
        ..file = m['file']
        ..error = m['error']
        ..progress = (m['progress'] as num?)?.toDouble() ?? 0
        ..total = m['total']
        ..finished = m['finished'] ?? 0
        ..startAt = m['startAt'] ?? 0;
}

File _outFile(DlJob j) => File('${(Directory('${dataDir.path}\\jobs')..createSync(recursive: true)).path}\\${j.id}.txt');

int get dlParts => (Store.jsonOf('dl_frags') as num?)?.toInt() ?? 8;

String get dlFolder => (Store.get('dl_folder') ?? '').isEmpty ? defaultFolder() : Store.get('dl_folder')!;

/// aria2 or tdl for what they do best; null = yt-dlp.
(String, List<String>)? otherEngine(DlJob j) {
  final o = j.opt, kind = '${o['kind'] ?? ''}';
  final folder = Store.flagOf('dl_per_site', def: true) ? '$dlFolder\\${safeName(kind == 'torrent' ? 'Torrents' : (j.site ?? 'Files'))}' : dlFolder;
  if (kind == 'telegram') return (Helper.tdl.exe.path, Telegram.args(j.url, folder));
  if (kind != 'torrent' && !(kind == 'file' && Helper.aria.ready)) return null;
  Directory(folder).createSync(recursive: true);
  final limit = Store.get('dl_rate') ?? '';
  o['dir'] = folder;
  return (Helper.aria.exe.path, [
    '-d', folder, '-c', '--file-allocation=none', '--summary-interval=1', '--human-readable=false', '--console-log-level=warn', '--stop-with-process=$pid', '--max-tries=10', '--retry-wait=3', '--connect-timeout=15', //
    if (limit.isNotEmpty) '--max-overall-download-limit=$limit',
    if (kind == 'torrent') ...[
      // what is still being fetched is shared with others, 1 MB/s at most (who gives nothing gets little); it stops when done
      '--seed-time=0', '--max-overall-upload-limit=1M', '--bt-max-peers=120', '--bt-request-peer-speed-limit=20M', '--listen-port=6890-6999', '--dht-listen-port=6890-6999', '--dht-entry-point=dht.transmissionbt.com:6881', '--bt-stop-timeout=900', '--bt-remove-unselected-file=true', '--dht-file-path=${dataDir.path}\\dht.dat', '--follow-torrent=mem',
      if (o['private'] != true && (Store.jsonOf('trackers') as List? ?? const []).isNotEmpty) '--bt-tracker=${(Store.jsonOf('trackers') as List).join(',')}',
      if ('${o['pick'] ?? ''}'.isNotEmpty) '--select-file=${o['pick']}',
      '${o['torrent']}',
    ] else ...[
      '-x${dlParts.clamp(1, 16)}', '-s${dlParts.clamp(1, 16)}', '-k1M', '--auto-file-renaming=${j.done == null}', '-o', safeName(j.title),
      '--user-agent=Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36',
      if ('${o['referer'] ?? ''}'.isNotEmpty) '--referer=${o['referer']}',
      j.url,
    ],
  ]);
}

String defaultFolder() => '${Platform.environment['USERPROFILE'] ?? 'C:'}\\Downloads\\Satas';

/// Turns the chosen options into yt-dlp arguments.
List<String> buildArgs(DlJob j) {
  final o = j.opt;
  final ff = Engine.hasFfmpeg;
  final folder = (Store.get('dl_folder') ?? '').isEmpty ? defaultFolder() : Store.get('dl_folder')!;
  final perSite = Store.flagOf('dl_per_site', def: true);
  final list = o['list'] == true;
  final name = list ? '%(playlist_title).80B/%(playlist_index)03d - %(title).120B [%(id)s].%(ext)s' : '%(title).150B [%(id)s].%(ext)s';
  final a = <String>[
    '--newline', '--no-simulate', '--progress', '--no-mtime', '--windows-filenames', '--no-colors', '--continue',
    '--progress-template', 'download:SATAS %(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s',
    '--print-to-file', 'after_move:%(filepath)s', _outFile(j).path,
    '-P', folder,
    '-o', perSite ? '%(extractor_key)s/$name' : name,
    if (ff) ...['--ffmpeg-location', Engine.ffmpegDir!],
    ...Engine.common,
    '-N', '$dlParts',
    '--retries', '20', '--fragment-retries', '20', '--retry-sleep', 'exp=1:20',
    // one big file: aria2 fetches it in parts (not for YouTube, which has its own fast way)
    if (Helper.aria.ready && o['slow'] != true && !RegExp(r'youtu\.?be').hasMatch(j.url)) ...[
      '--downloader', 'http,https:${Helper.aria.exe.path}', '--downloader-args',
      'aria2c:-x${dlParts.clamp(1, 16)} -s${dlParts.clamp(1, 16)} -k1M --summary-interval=1 --human-readable=false --console-log-level=warn --file-allocation=none',
    ] else ...['--http-chunk-size', '10M'],
    if (o['as_browser'] == true) ..._likeBrowser,
    if ('${o['referer'] ?? ''}'.isNotEmpty) ...['--referer', '${o['referer']}'],
    if ((Store.get('dl_rate') ?? '').isNotEmpty) ...['-r', Store.get('dl_rate')!],
    if (Store.flagOf('dl_archive')) ...['--download-archive', '${dataDir.path}\\downloaded.txt'],
    ..._cookieArgs(),
    list ? '--yes-playlist' : '--no-playlist',
    if (list && (o['items'] ?? '').toString().isNotEmpty) ...['-I', '${o['items']}'],
  ];
  if (o['audio'] == true) {
    final f = '${o['afmt'] ?? 'best'}';
    if (f == 'best' || !ff) {
      a.addAll(['-f', 'ba[ext=m4a]/ba/b']);
    } else {
      a.addAll(['-f', 'ba/b', '-x', '--audio-format', f, '--audio-quality', '${o['abr'] ?? '0'}']);
    }
  } else if (o['kind'] != 'file') {
    final h = (o['height'] as num?)?.toInt();
    final ext = '${o['ext'] ?? 'mp4'}';
    if (ff) {
      a.addAll(['-f', 'bv*+ba/b', '--merge-output-format', ext]);
      a.addAll(['-S', ext == 'mp4' ? 'res${h == null ? '' : ':$h'},vcodec:h264,acodec:aac' : 'res${h == null ? '' : ':$h'}']);
    } else {
      a.addAll(['-f', 'b', if (h != null) ...['-S', 'res:$h']]);
    }
  }
  if (o['subs'] == true) {
    a.addAll(['--write-subs', if (o['autoSubs'] != false) '--write-auto-subs', '--sleep-subtitles', '1', '--ignore-errors', '--sub-langs', '${o['langs'] ?? 'en.*'}', '--convert-subs', 'srt']);
    if (ff && o['audio'] != true && o['subFile'] != true) a.add('--embed-subs');
  }
  if (ff && o['meta'] != false) a.addAll(['--embed-metadata', if (o['audio'] == true || o['ext'] != 'webm') '--embed-thumbnail', '--embed-chapters']);
  if (ff && o['sponsor'] == true) a.addAll(['--sponsorblock-remove', 'sponsor,selfpromo,interaction']);
  if (ff && (o['from'] ?? '').toString().isNotEmpty) a.addAll(['--download-sections', '*${o['from']}-${(o['to'] ?? '').toString().isEmpty ? 'inf' : o['to']}', '--force-keyframes-at-cuts']);
  if (ff && o['chapters'] == true) a.add('--split-chapters');
  if (o['thumbFile'] == true) a.add('--write-thumbnail');
  a.add(j.url);
  return a;
}

/// Runs the queue: a few at a time, saved between starts of the app.
class DlManager extends ChangeNotifier {
  static final i = DlManager._();
  DlManager._();

  final jobs = <DlJob>[];
  Timer? _tick, _saveSoon;
  bool _loaded = false;

  int get parallel => (Store.jsonOf('dl_parallel') as num?)?.toInt() ?? 2;
  int get active => jobs.where((j) => j.state == JobState.running).length;

  void load() {
    if (_loaded) return;
    _loaded = true;
    for (final m in (Store.jsonOf('dl_jobs') as List? ?? [])) {
      final j = DlJob.fromJson(m as Map);
      if (j.state == JobState.running) j.state = JobState.queued; // app was closed mid-way: carry on
      jobs.add(j);
    }
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => pump());
    Tools.sweep();
    Engine.find().then((_) => pump());
  }

  void _save() {
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(milliseconds: 600), () {
      final keep = jobs.take(400).map((j) => j.toJson()).toList();
      Store.setJson('dl_jobs', keep);
    });
  }

  void add(DlJob j) {
    jobs.insert(0, j);
    _save();
    pump();
    notifyListeners();
  }

  /// Starts waiting jobs while there is room.
  void pump() {
    if (!Engine.ready && !Helper.aria.ready && !Helper.tdl.ready) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final j in jobs.reversed) {
      if (active >= parallel) break;
      if (j.state == JobState.scheduled && j.startAt <= now) j.state = JobState.queued;
      if (j.state == JobState.queued) _run(j);
    }
    notifyListeners();
  }

  Future<void> _run(DlJob j) async {
    j
      ..state = JobState.running
      ..error = null
      ..stage = 'Starting…';
    _save();
    final errs = <String>[];
    try {
      final other = otherEngine(j);
      if (j.opt['kind'] == 'telegram' && !Helper.tdl.ready) throw 'Telegram needs tdl. Get it under "Download tools" in the settings of this page.';
      if (j.opt['kind'] == 'torrent' && !Helper.aria.ready) throw 'Torrents need aria2. Get it under "Download tools" in the settings of this page.';
      if (other == null && !Engine.ready) throw 'The download tools are not here yet. Get them under "Download tools" in the settings of this page.';
      final p = other == null ? await Engine.start(buildArgs(j)) : await Process.start(other.$1, other.$2);
      j.proc = p;
      p.stdin.close().catchError((_) {});
      p.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((l) {
        _line(j, l);
        if (other != null && RegExp('ERROR|errorCode|error:', caseSensitive: false).hasMatch(l)) errs.add(l);
      });
      p.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((l) {
        if (l.contains('ERROR') || other != null) errs.add(l);
      });
      final code = await p.exitCode;
      j.proc = null;
      final out = _outFile(j);
      if (out.existsSync()) {
        final files = out.readAsLinesSync().where((l) => l.trim().isNotEmpty).toList();
        if (files.isNotEmpty) j.file = files.length == 1 ? files.first.trim() : File(files.last.trim()).parent.path;
        if (code == 0) out.deleteSync();
      }
      if (other != null && code == 0) {
        final dir = '${j.opt['dir'] ?? ''}', f = '$dir\\${safeName(j.title)}';
        j.file = File(f).existsSync() || Directory(f).existsSync() ? f : (j.opt['kind'] == 'telegram' ? otherEngine(j)!.$2[4] : dir);
      }
      if (j.state != JobState.paused && code != 0 && other == null && j.opt['slow'] != true && Helper.aria.ready && !jobs.every((x) => x != j)) {
        // the site did not like many parts at once: once more, the quiet way
        j
          ..opt['slow'] = true
          ..state = JobState.queued;
        return pump();
      }
      if (j.state == JobState.paused) {
        // stopped by the user
      } else if (code == 0) {
        if (j.opt['lyrics'] == true) await _lyrics(j);
        try {
          final f = j.file == null ? null : File(j.file!);
          if (f != null && f.existsSync()) j.total = f.lengthSync();
        } catch (_) {}
        j
          ..state = JobState.done
          ..progress = 1
          ..finished = DateTime.now().millisecondsSinceEpoch
          ..stage = '';
      } else {
        j
          ..state = JobState.failed
          ..error = other == null ? _plainError(errs.isEmpty ? 'Stopped with code $code' : errs.join('\n')) : _otherError(j, code, errs);
      }
    } catch (e) {
      j
        ..state = JobState.failed
        ..error = '$e';
    }
    _save();
    notifyListeners();
    pump();
  }

  /// Saves the words next to the song, so players show them line by line.
  Future<void> _lyrics(DlJob j) async {
    final f = j.file;
    if (f == null || !File(f).existsSync()) return;
    j.stage = 'Looking for the lyrics…';
    notifyListeners();
    final t = await findLyrics(j.title, artist: '${j.opt['artist'] ?? ''}', seconds: (j.opt['secs'] as num?)?.toDouble());
    j.opt['lyricsFound'] = t != null;
    if (t != null) File('${f.substring(0, f.lastIndexOf('.'))}.lrc').writeAsStringSync(t);
  }

  static String _otherError(DlJob j, int code, List<String> errs) {
    final e = errs.join('\n');
    if (j.opt['kind'] == 'telegram') {
      if (RegExp('not authorized|login|AUTH_KEY|unauthorized', caseSensitive: false).hasMatch(e)) return 'Sign in to Telegram first: Downloader settings, Telegram.';
      return 'Telegram did not give this file. You must be a member of the group. ${errs.isEmpty ? '' : errs.last.trim()}';
    }
    if (j.opt['kind'] == 'torrent' && (code == 7 || code == 2)) return 'Nobody is sharing this torrent right now. Try again later: it goes on from where it stopped.';
    return switch (code) {
      3 || 4 => 'The file is not there any more (404).',
      6 || 19 => 'No internet connection, or the site did not answer.',
      9 => 'The disk is full.',
      22 || 24 => 'The site does not give this file without signing in.',
      _ => 'Stopped ($code). ${errs.isEmpty ? '' : errs.last.trim()}',
    };
  }

  static final _aria = RegExp(r'\[#\w+ .*?(\d+)B/(\d+)B(?:\((\d+)%\))?(?:.*?CN:(\d+))?(?:.*?SD:(\d+))?(?:.*?DL:(\d+)B)?');

  DateTime _lastNotify = DateTime(2000);

  void _line(DlJob j, String l) {
    if (l.startsWith('SATAS ')) {
      final p = l.substring(6).split('|');
      double? n(String s) => double.tryParse(s);
      final got = n(p[1]), tot = n(p[2]) ?? n(p[3]);
      j
        ..done = got?.toInt()
        ..total = tot?.toInt() ?? j.total
        ..speed = n(p[4]) ?? 0
        ..eta = n(p[5])?.toInt()
        ..stage = p[0] == 'finished' ? 'Finishing…' : 'Downloading';
      if (got != null && tot != null && tot > 0) j.progress = (got / tot).clamp(0, 1);
    } else if (_aria.firstMatch(l) case final m?) {
      final got = int.parse(m[1]!), tot = int.parse(m[2]!), sp = int.tryParse(m[6] ?? '') ?? 0;
      j
        ..done = got
        ..total = tot > 0 ? tot : j.total
        ..speed = sp.toDouble()
        ..eta = sp > 0 && tot > got ? (tot - got) ~/ sp : null
        ..stage = m[5] != null ? 'Torrent • ${m[4] ?? 0} connected, ${m[5]} with the whole file' : 'Downloading in ${m[4] ?? 1} parts';
      if (tot > 0) j.progress = (got / tot).clamp(0, 1);
    } else if (j.opt['kind'] == 'telegram') {
      final pc = RegExp(r'(\d+(?:\.\d+)?)%').firstMatch(l), sp = RegExp(r'([\d.]+)\s*([KMG])i?B/s').firstMatch(l);
      if (pc != null) j.progress = (double.parse(pc[1]!) / 100).clamp(0, 1);
      if (sp != null) j.speed = double.parse(sp[1]!) * const {'K': 1e3, 'M': 1e6, 'G': 1e9}[sp[2]]!;
      j.stage = 'From Telegram';
    } else if (l.startsWith('[Merger]') || l.startsWith('[VideoRemuxer]')) {
      j.stage = 'Joining video and sound…';
    } else if (l.startsWith('[ExtractAudio]')) {
      j.stage = 'Converting sound…';
    } else if (l.startsWith('[EmbedSubtitle]') || l.startsWith('[EmbedThumbnail]') || l.startsWith('[Metadata]')) {
      j.stage = 'Adding extras…';
    } else if (l.startsWith('[SponsorBlock]') || l.startsWith('[ModifyChapters]')) {
      j.stage = 'Removing sponsor parts…';
    } else if (l.startsWith('[download] Downloading item')) {
      j.stage = l.substring(11).trim();
    }
    final now = DateTime.now();
    if (now.difference(_lastNotify).inMilliseconds > 250) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  Future<void> _kill(DlJob j) async {
    final p = j.proc;
    if (p == null) return;
    // the engine starts a child process; stop the whole tree
    await Process.run('taskkill', ['/PID', '${p.pid}', '/T', '/F']);
  }

  Future<void> pause(DlJob j) async {
    if (j.state == JobState.running) {
      j.state = JobState.paused;
      await _kill(j);
    } else if (j.state == JobState.queued || j.state == JobState.scheduled) {
      j.state = JobState.paused;
    }
    _save();
    notifyListeners();
    pump();
  }

  void resume(DlJob j) {
    j.state = JobState.queued;
    j.startAt = 0;
    _save();
    pump();
  }

  Future<void> remove(DlJob j, {bool deleteFile = false}) async {
    await _kill(j);
    j.state = JobState.failed;
    jobs.remove(j);
    if (deleteFile && j.file != null) {
      try {
        File(j.file!).deleteSync();
      } catch (_) {}
    }
    _save();
    notifyListeners();
  }

  void clearFinished() {
    jobs.removeWhere((j) => j.state == JobState.done);
    _save();
    notifyListeners();
  }

  Future<void> pauseAll() async {
    for (final j in [...jobs]) {
      if (j.state == JobState.running || j.state == JobState.queued) await pause(j);
    }
  }

  void resumeAll() {
    for (final j in jobs) {
      if (j.state == JobState.paused || j.state == JobState.failed) j.state = JobState.queued;
    }
    _save();
    pump();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}
