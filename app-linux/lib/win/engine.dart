// The programs that do the downloading: yt-dlp with its helpers ffmpeg and Deno. Pure Dart: the recorder keeps them new.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/paths.dart';
import '../core/store.dart';
import 'unzip.dart';

final binDir = Directory('${dataDir.path}/bin');

/// The kind of processor, as the makers of programs write it.
final bool arm = Abi.current() == Abi.linuxArm64;

class Engine {
  static String? exe; // yt-dlp, or python
  static List<String> pre = []; // e.g. ['-m', 'yt_dlp'] when run through Python
  static String? ffmpegDir;
  static String? deno; // JavaScript runtime YouTube now needs
  static String? version;
  static void Function() onChange = () {};

  static bool get ready => exe != null;
  static bool get hasFfmpeg => ffmpegDir != null;
  static bool get canUpdate => exe != null && exe == _own.path;

  static File get _own => File('${binDir.path}/yt-dlp');
  static String get ytUrl => 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_linux${arm ? '_aarch64' : ''}';
  static String get denoUrl => 'https://github.com/denoland/deno/releases/latest/download/deno-${arm ? 'aarch64' : 'x86_64'}-unknown-linux-gnu.zip';
  static String get ffName => 'ffmpeg-master-latest-linux${arm ? 'arm64' : '64'}-gpl.tar.xz';
  static String get ffUrl => 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/$ffName';

  /// Finds the engine: Satas's own copy first, then one on this PC, then a Python with yt_dlp.
  static Future<void> find() async {
    exe = null;
    pre = [];
    version = null;
    final custom = Store.get('dl_engine');
    final tries = <(String, List<String>)>[
      if (custom != null && custom.isNotEmpty) (custom, []),
      if (_own.existsSync()) (_own.path, []),
      if (has('yt-dlp')) (which('yt-dlp')!, []),
      if (has('python3')) ('python3', ['-m', 'yt_dlp']),
    ];
    for (final t in tries) {
      try {
        final r = await Process.run(t.$1, [...t.$2, '--version'], environment: _env).timeout(const Duration(seconds: 30));
        if (r.exitCode == 0 && '${r.stdout}'.trim().isNotEmpty) {
          exe = t.$1;
          pre = t.$2;
          version = '${r.stdout}'.trim().split('\n').first;
          break;
        }
      } catch (_) {}
    }
    final ff = which('ffmpeg');
    ffmpegDir = File('${binDir.path}/ffmpeg').existsSync() ? binDir.path : (ff == null ? null : File(ff).parent.path);
    deno = File('${binDir.path}/deno').existsSync() ? '${binDir.path}/deno' : which('deno');
    onChange();
  }

  static bool get complete => ready && hasFfmpeg && deno != null;

  static Map<String, String> get _env => {'PYTHONIOENCODING': 'utf-8', 'PYTHONUTF8': '1', 'PYTHONUNBUFFERED': '1'};

  /// Arguments every run needs (JavaScript runtime for YouTube).
  static List<String> get common => [if (deno != null) ...['--js-runtimes', 'deno:$deno']];

  static Future<Process> start(List<String> args) => Process.start(exe!, [...pre, ...args], environment: _env);

  static Future<ProcessResult> run(List<String> args) => Process.run(exe!, [...pre, ...args], environment: _env, stdoutEncoding: utf8, stderrEncoding: utf8);

  /// Downloads the official yt-dlp and an ffmpeg build into Satas's own folder. [say] gets progress text.
  static Future<String?> install({required bool ffmpeg, required void Function(String) say}) async {
    binDir.createSync(recursive: true);
    try {
      if (!ready || pre.isNotEmpty) {
        await fetchTo(ytUrl, _own, (p) => say('1/3 Getting yt-dlp… $p'));
        makeRunnable(_own.path);
      }
      if (deno == null) await getDeno((p) => say('2/3 Getting Deno (for YouTube)… $p'));
      if (ffmpeg && !hasFfmpeg) await getFfmpeg((p) => say('3/3 Getting ffmpeg… $p'));
      await find();
      return ready ? null : 'The engine was saved but does not start.';
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    }
  }

  static Future<void> getDeno(void Function(String) say) async {
    final zip = File('${binDir.path}/deno.zip');
    try {
      await fetchTo(denoUrl, zip, say);
      unzip(zip, binDir);
      makeRunnable('${binDir.path}/deno');
    } finally {
      if (zip.existsSync()) zip.deleteSync();
    }
  }

  static Future<void> getFfmpeg(void Function(String) say) async {
    final tar = File('${binDir.path}/ffmpeg.tar.xz'), tmp = Directory('${binDir.path}/ffx');
    try {
      await fetchTo(ffUrl, tar, say);
      say('Unpacking…');
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync();
      final e = await untar(tar.path, tmp.path);
      if (e != null) throw Exception('Could not unpack ffmpeg: $e');
      for (final f in tmp.listSync(recursive: true).whereType<File>()) {
        final n = baseName(f.path);
        if (n != 'ffmpeg' && n != 'ffprobe') continue;
        // a program that runs right now cannot be written over, but it can be replaced
        final next = f.copySync('${binDir.path}/$n.new')..setLastModifiedSync(DateTime.now());
        makeRunnable(next.path);
        next.renameSync('${binDir.path}/$n');
      }
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      if (tar.existsSync()) tar.deleteSync();
    }
  }

  /// Downloads a file. What GitHub offers for "the latest release" is also checked against the checksum GitHub shows.
  static Future<void> fetchTo(String url, File to, void Function(String) say) async {
    final sum = await checksumOf(url);
    final c = HttpClient()..userAgent = 'Satas';
    final part = File('${to.path}.part');
    try {
      final rs = await (await c.getUrl(Uri.parse(url))).close();
      if (rs.statusCode != 200) throw Exception('Server said ${rs.statusCode}');
      final sink = part.openWrite();
      var got = 0;
      final total = rs.contentLength;
      await for (final b in rs) {
        sink.add(b);
        got += b.length;
        if (total > 0) say('${(got * 100 / total).toStringAsFixed(0)}% of ${(total / 1048576).toStringAsFixed(0)} MB');
      }
      await sink.close();
      if (sum != null && '${await sha256.bind(part.openRead()).first}' != sum) {
        part.deleteSync();
        throw Exception('The download is not the file it should be. Nothing was installed.');
      }
      part.renameSync(to.path);
    } finally {
      c.close(force: true);
    }
  }

  /// The checksum GitHub shows for a file of a release, or null when it shows none.
  /// The newest version of a project: where its "latest" page leads to. GitHub's own list says no when many people share one address.
  static Future<String?> latestTag(String repo) async {
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final rq = await c.getUrl(Uri.parse('https://github.com/$repo/releases/latest'))
        ..followRedirects = false;
      final rs = await rq.close().timeout(const Duration(seconds: 15));
      unawaited(rs.drain<void>().catchError((_) {}));
      final to = rs.headers.value('location') ?? '';
      return to.contains('/tag/') ? Uri.decodeComponent(to.split('/tag/').last) : null;
    } catch (_) {
      return null;
    } finally {
      c.close();
    }
  }

  /// Projects that put a list of checksums beside their files.
  static const _lists = {'yt-dlp/yt-dlp': 'SHA2-256SUMS', 'iyear/tdl': 'tdl_checksums.txt', 'yt-dlp/FFmpeg-Builds': 'checksums.sha256'};

  static Future<String?> _fromList(String url, String repo, String file) async {
    final l = repo == 'denoland/deno' ? '$file.sha256sum' : _lists[repo];
    if (l == null) return null;
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await (await c.getUrl(Uri.parse('${url.substring(0, url.lastIndexOf('/'))}/$l'))).close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      for (final x in const LineSplitter().convert(await utf8.decodeStream(r))) {
        final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(?:.*/)?(\S+)$').firstMatch(x.trim());
        if (m != null && m[2] == file) return m[1]!.toLowerCase();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static Future<String?> checksumOf(String url) async {
    final m = RegExp(r'github\.com/([^/]+/[^/]+)/releases/(?:latest/download|download/([^/]+))/(.+)$').firstMatch(url);
    if (m == null) return null;
    final own = await _fromList(url, m[1]!, m[3]!);
    if (own != null) return own;
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await (await c.getUrl(Uri.parse('https://api.github.com/repos/${m[1]}/releases/${m[2] == null ? 'latest' : 'tags/${m[2]}'}'))).close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(await utf8.decodeStream(r)) as Map;
      final a = (j['assets'] as List).cast<Map>().where((a) => a['name'] == m[3]).firstOrNull;
      final s = '${a?['digest'] ?? ''}'.replaceFirst('sha256:', '');
      return s.length == 64 ? s : null;
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static Future<String> update() async {
    if (!canUpdate) return 'This engine came with your Linux or with Python. Update it there.';
    final r = await run(['-U']);
    await find();
    final out = '${r.stdout}\n${r.stderr}'.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
    return out.isEmpty ? 'Done' : out.last.trim();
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

