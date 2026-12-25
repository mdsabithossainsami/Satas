// The free helper programs of Satas in one place: what each one is for, how big it is, how to get it and how to renew it.
// Nothing is fetched before the user says yes. Every file comes from its makers' own page and must match the checksum
// published there. What is fetched here lives in Satas's own folder; nothing is installed on Windows.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'sevenzip.dart';
import 'wormhole.dart';
import 'ytdlp.dart' show Engine, binDir;

/// The newest release of a tool. [sha] is null when the makers show no checksum.
typedef ToolRelease = ({String version, String url, String? sha, DateTime? at});

class Tool extends ChangeNotifier {
  final String id, name, about, where, repo;
  final int mb; // about how much is fetched
  final RegExp file; // which file of the release
  final String exeName; // inside binDir
  final List<String> versionArgs;
  final RegExp versionIn;
  Tool._(this.id, this.name, this.about, this.where, this.repo, this.mb, String file, this.exeName, this.versionArgs, String versionIn)
      : file = RegExp(file),
        versionIn = RegExp(versionIn);

  String? have, latest; // null: not here, not looked yet
  bool busy = false, behind = false;
  String say = ''; // what happens now
  String? error;
  double? part; // 0..1 while a file comes in

  File get exe => File('${binDir.path}\\$exeName');

  /// Satas's own copy, the only one it renews. A copy that belongs to Windows or Python is left alone.
  bool get own => exe.existsSync();
  bool get ready => switch (id) {
        'ytdlp' => own || Engine.ready,
        'deno' => own || Engine.deno != null,
        'ffmpeg' => own || Engine.hasFfmpeg,
        '7zip' => SevenZip.ready,
        _ => own,
      };

  void _tell(String s) {
    say = s;
    final p = int.tryParse(RegExp(r'(\d{1,3})%').firstMatch(s)?[1] ?? '');
    part = p == null ? null : p / 100;
    notifyListeners();
  }

  /// The version that is here now.
  Future<String?> version() async {
    if (!own) return have = null;
    try {
      final r = await Process.run(exe.path, versionArgs).timeout(const Duration(seconds: 30));
      final m = versionIn.firstMatch('${r.stdout}\n${r.stderr}'), d = exe.lastModifiedSync();
      have = m == null ? '?' : m[1] ?? 'of ${d.day}/${d.month}/${d.year}'; // a daily build has only a date
    } catch (_) {
      have = '?'; // it is there but does not start
    }
    return have;
  }

  /// The newest release. Throws a sentence for people when GitHub cannot be asked.
  Future<ToolRelease> release() async {
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final r = await (await c.getUrl(Uri.parse('https://api.github.com/repos/$repo/releases/latest'))).close().timeout(const Duration(seconds: 20));
      final body = await utf8.decodeStream(r).timeout(const Duration(seconds: 20));
      if (r.statusCode == 403 || r.statusCode == 429) throw 'GitHub answers only so many questions an hour. Try again a little later.';
      if (r.statusCode != 200) throw 'GitHub did not answer (${r.statusCode}). Try again later.';
      return pick(jsonDecode(body) as Map);
    } finally {
      c.close(force: true);
    }
  }

  @visibleForTesting
  ToolRelease pick(Map j) {
    final a = (j['assets'] as List? ?? []).cast<Map>().where((a) => file.hasMatch('${a['name']}')).firstOrNull;
    if (a == null) throw 'The makers of $name have no file for Windows in their newest version yet.';
    final sum = '${a['digest'] ?? ''}'.replaceFirst('sha256:', '');
    return (
      version: RegExp(r'\d+(\.\d+)+').firstMatch('${j['tag_name']}')?[0] ?? '${j['tag_name']}',
      url: '${a['browser_download_url']}',
      sha: sum.length == 64 ? sum : known['${a['name']}'],
      at: DateTime.tryParse('${j['published_at']}'),
    );
  }

  /// Checksums of files whose makers show none on GitHub: measured from the official file.
  static const known = {
    'aria2-1.37.0-win-64bit-build1.zip': '67d015301eef0b612191212d564c5bb0a14b5b9c4796b76454276a4d28d9b288',
    'wormhole-william-windows-amd64.exe': '3070dfb895630fc01b4deabeffc3574681bb63f1dbd82f959aa663a6e09891fe',
  };

  /// Is there something newer? Fills [have], [latest] and [behind].
  Future<void> look() async {
    await version();
    try {
      final r = await release();
      latest = r.version;
      behind = own && isBehind(have, r.version, at: r.at, saved: own ? exe.lastModifiedSync() : null);
      error = null;
    } catch (e) {
      latest = null;
      behind = false;
      error = reason(e);
    }
    notifyListeners();
  }

  /// Compares 2.9.10 with 2.9.9 as numbers. A build without a number (older ffmpeg) goes by its date.
  static bool isBehind(String? have, String latest, {DateTime? at, DateTime? saved}) {
    if (have == null) return false;
    if (have == '?') return true;
    List<int>? n(String s) => RegExp(r'^\d+(\.\d+)*$').hasMatch(s) ? s.split('.').map(int.parse).toList() : null;
    final a = n(have), b = n(latest);
    if (b == null) return false;
    if (a == null) return at != null && saved != null && at.isAfter(saved);
    for (var i = 0; i < a.length || i < b.length; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  /// Gets the newest version, or renews the one that is here. The old one stays until the new one is complete.
  /// Returns null when it worked, else what went wrong.
  Future<String?> get() => _going ??= _get().whenComplete(() => _going = null);
  Future<String?>? _going; // asked for twice: both wait for the same download

  Future<String?> _get() async {
    busy = true;
    error = null;
    _tell('Looking for the newest $name…');
    try {
      binDir.createSync(recursive: true);
      if (id == '7zip') {
        await SevenZip.install(_tell);
      } else {
        await _fetch(await release());
      }
      await version();
      if (have == '?') throw '$name was saved, but it does not start on this PC.';
      latest = have;
      behind = false;
    } catch (e) {
      error = reason(e);
    }
    busy = false;
    part = null;
    say = '';
    await Engine.find();
    notifyListeners();
    return error;
  }

  Future<void> _fetch(ToolRelease r) async {
    if (r.sha == null) throw 'GitHub shows no checksum for the newest $name, so it was not used.';
    final ext = RegExp(r'\.(exe|zip|7z)$').firstMatch(r.url)![1]!;
    final got = File('${binDir.path}\\$id-new.$ext'), tmp = Directory('${binDir.path}\\$id-new');
    try {
      await Engine.fetchTo(r.url, got, (p) => _tell('Getting $name… $p'));
      _tell('Checking the file…');
      if ((await sha256.bind(got.openRead()).first).toString() != r.sha) throw 'The download is not the file it should be, so it was not used. Try again.';
      if (ext == 'exe') {
        _put(got, exe);
      } else {
        _tell('Unpacking $name…');
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        tmp.createSync();
        final ProcessResult p;
        if (ext == '7z') {
          p = await Process.run((await SevenZip.reader(_tell)).path, ['x', got.path, '-o${tmp.path}', '-y']);
        } else {
          p = await Process.run('${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe', ['-xf', got.path, '-C', tmp.path]);
        }
        final wanted = {exeName.toLowerCase(), if (id == 'ffmpeg') 'ffprobe.exe'};
        final files = [for (final f in tmp.listSync(recursive: true).whereType<File>()) if (wanted.contains(f.uri.pathSegments.last.toLowerCase())) f];
        if (p.exitCode != 0 || files.length < wanted.length) throw 'Could not unpack $name. Is there enough free space?';
        for (final f in files) {
          _put(f, File('${binDir.path}\\${f.uri.pathSegments.last.toLowerCase()}'));
        }
      }
    } finally {
      try {
        if (got.existsSync()) got.deleteSync();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// Puts the new file in place. When that fails the old one comes back.
  static void _put(File from, File to) {
    final old = File('${to.path}.old');
    if (old.existsSync()) old.deleteSync();
    if (to.existsSync()) to.renameSync(old.path);
    try {
      from.renameSync(to.path);
      to.setLastModifiedSync(DateTime.now());
    } catch (_) {
      if (old.existsSync() && !to.existsSync()) old.renameSync(to.path);
      rethrow;
    }
    try {
      if (old.existsSync()) old.deleteSync();
    } catch (_) {} // still running: it goes at the next update
  }

  /// Any error as a sentence that helps.
  static String reason(Object e) {
    final s = '$e'.replaceFirst('Exception: ', '');
    if (s.contains('CERTIFICATE_VERIFY_FAILED')) return 'Windows could not check the web site. Are the date and time of this PC right?';
    if (RegExp('SocketException|host lookup|HttpException|TimeoutException|timed out|Connection closed|HandshakeException').hasMatch(s)) return 'The internet connection did not work. Try again.';
    if (RegExp('errno = 112|not enough space', caseSensitive: false).hasMatch(s)) return 'There is not enough free space on this drive.';
    if (RegExp('used by another|errno = 32|errno = 5\\b').hasMatch(s)) return 'It is in use right now. Try again when the download is done.';
    return s;
  }
}

class Tools {
  static final ytdlp = Tool._('ytdlp', 'yt-dlp', 'Downloads videos and music from 1000+ sites', 'Downloads', 'yt-dlp/yt-dlp', 22, r'^yt-dlp\.exe$', 'yt-dlp.exe', ['--version'], r'(\d{4}\.\d+\.\d+(?:\.\d+)?)');
  static final deno = Tool._('deno', 'Deno', 'Lets yt-dlp open YouTube', 'Downloads', 'denoland/deno', 42, r'^deno-x86_64-pc-windows-msvc\.zip$', 'deno.exe', ['--version'], r'deno (\d+\.\d+\.\d+)');
  static final ffmpeg = Tool._('ffmpeg', 'ffmpeg', 'Joins video and sound, makes MP3, cuts parts', 'Downloads', 'GyanD/codexffmpeg', 34, r'^ffmpeg-[\d.]+-essentials_build\.7z$', 'ffmpeg.exe', ['-version'], r'ffmpeg version (?:(\d+(?:\.\d+)+)-|(?=N))');
  static final aria = Tool._('aria2', 'aria2', 'Torrents, and big files in 16 parts at once', 'Downloads', 'aria2/aria2', 2, r'win-64bit.*\.zip$', 'aria2c.exe', ['--version'], r'aria2 version (\d+\.\d+\.\d+)');
  static final tdl = Tool._('tdl', 'tdl', 'Private Telegram groups and channels you are in', 'Downloads', 'iyear/tdl', 13, r'^tdl_Windows_64bit\.zip$', 'tdl.exe', ['version'], r'(\d+\.\d+\.\d+)');
  static final wormhole = Tool._('wormhole', 'wormhole-william', 'Sends files to anyone with a short code', 'Wormhole', 'psanford/wormhole-william', 13, r'^wormhole-william-windows-amd64\.exe$', 'wormhole-william.exe', ['--version'], r'v?(\d+\.\d+\.\d+)');
  static final seven = Tool._('7zip', '7-Zip', 'Zip and 7z files with a password', 'Files', 'ip7z/7zip', 2, r'-extra\.7z$', r'7z\x64\7za.exe', ['i'], r'7-Zip(?: \([a-z]\))? (\d+\.\d+)');

  static final all = [ytdlp, deno, ffmpeg, aria, tdl, wormhole, seven];

  /// What a video needs.
  static final engine = [ytdlp, deno, ffmpeg];

  static Tool of(String id) => all.firstWhere((t) => t.id == id);
  static List<Tool> missing(List<Tool> l) => [for (final t in l) if (!t.ready) t];
  static int size(Iterable<Tool> l) => l.fold(0, (a, t) => a + t.mb);

  /// An old version that was still running when its new one came.
  static void sweep() {
    try {
      for (final f in binDir.listSync().whereType<File>()) {
        if (f.path.endsWith('.old')) f.deleteSync();
      }
    } catch (_) {}
  }

  /// One after the other; stops at the first that fails.
  static Future<String?> getAll(List<Tool> l) async {
    for (final t in l) {
      final e = await t.get();
      if (e != null) return '${t.name}: $e';
    }
    return null;
  }

  /// The wormhole program is the one of [Wormhole]: a check that both mean the same file.
  static bool get sameWormhole => wormhole.exe.path == Wormhole.exe.path;
}
