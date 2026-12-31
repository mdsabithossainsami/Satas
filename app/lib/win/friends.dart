// The two other free programs by the maker of Satas: DockFinder (a Mac-like menu bar and Dock) and Dhaal (no ads).
// Nothing is fetched before a click. The file comes from the maker's own GitHub release and must match the checksum
// shown there. Dhaal's numbers are asked on this PC only (127.0.0.1); it answers with sums, never with names.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/store.dart';
import 'ps.dart';
import 'tools.dart' show Tool;
import 'ytdlp.dart' show Engine;

typedef FriendRelease = ({String version, String file, String url, String sha, int size});

class Friend extends ChangeNotifier {
  static const maker = 'mdsabithossainsami';
  final String name, repo;
  Friend._(this.name, this.repo);

  static final dock = Friend._('DockFinder', 'MyDockFinder');
  static final dhaal = Friend._('Dhaal', 'Dhaal');

  String get page => 'https://github.com/$maker/$repo';

  String? exe; // where it is on this PC
  bool looked = false, busy = false;
  String say = '';
  double? part; // 0..1 while the file comes in
  String? error;

  bool get here => exe != null;

  static Directory get _programs => Directory('${Platform.environment['LOCALAPPDATA']}\\Programs');

  /// Looks at the usual places first, then at what runs or starts with Windows (DockFinder can live in any folder).
  Future<bool> find() async {
    final env = Platform.environment;
    String? at;
    for (final p in [
      '${_programs.path}\\$name\\$name.exe',
      '${env['ProgramFiles']}\\$name\\$name.exe',
      '${env['ProgramFiles(x86)']}\\$name\\$name.exe',
      Store.get('friend_$name') ?? '',
    ]) {
      if (p.isNotEmpty && File(p).existsSync()) {
        at = p;
        break;
      }
    }
    if (at == null) {
      try {
        final r = await psJson("\$out = @(@(Get-Process -Name '$name').Path) + @((Get-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run').PSObject.Properties | Where-Object { \$_.Value -match '\\\\$name\\.exe' } | ForEach-Object { \$_.Value })",
            timeout: const Duration(seconds: 20));
        for (final x in r is List ? r : [r]) {
          final p = RegExp('[A-Za-z]:\\\\[^"]*?\\\\$name\\.exe', caseSensitive: false).firstMatch('$x')?[0];
          if (p != null && File(p).existsSync()) {
            at = p;
            break;
          }
        }
      } catch (_) {}
      if (at != null) Store.put('friend_$name', at); // found again at once next time
    }
    looked = true;
    exe = at;
    notifyListeners();
    return here;
  }

  Future<void> open() async {
    if (!here && !await find()) return;
    try {
      await Process.start(exe!, [], workingDirectory: File(exe!).parent.path, mode: ProcessStartMode.detached);
    } catch (e) {
      error = 'Windows did not start $name.';
      notifyListeners();
    }
  }

  /// The file for Windows in GitHub's answer: the installer if there is one, else the zip.
  @visibleForTesting
  FriendRelease pick(Map j) {
    final all = (j['assets'] as List? ?? []).cast<Map>();
    final a = all.where((a) => RegExp('^$name-Setup[\\w.\\-]*\\.exe\$').hasMatch('${a['name']}')).firstOrNull ??
        all.where((a) => RegExp('^$name[\\d.\\-v]*\\.zip\$').hasMatch('${a['name']}')).firstOrNull;
    if (a == null) throw 'There is no file for Windows in the newest version right now.';
    final url = '${a['browser_download_url']}', sha = '${a['digest'] ?? ''}'.replaceFirst('sha256:', '');
    if (!url.startsWith('$page/releases/download/') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) throw 'The file could not be checked, so it was not fetched.';
    return (version: '${j['tag_name']}'.replaceFirst('v', ''), file: '${a['name']}', url: url, sha: sha, size: a['size'] as int? ?? 0);
  }

  Future<FriendRelease> release() async {
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final r = await (await c.getUrl(Uri.parse('https://api.github.com/repos/$maker/$repo/releases/latest'))).close().timeout(const Duration(seconds: 20));
      final body = await utf8.decodeStream(r).timeout(const Duration(seconds: 20));
      if (r.statusCode == 403 || r.statusCode == 429) throw 'GitHub answers only so many questions an hour. Try again a little later, or use the GitHub page.';
      if (r.statusCode != 200) throw 'GitHub did not answer (${r.statusCode}). Try again later.';
      return pick(jsonDecode(body) as Map);
    } finally {
      c.close(force: true);
    }
  }

  void _tell(String s) {
    say = s;
    final p = int.tryParse(RegExp(r'(\d{1,3})%').firstMatch(s)?[1] ?? '');
    part = p == null ? null : p / 100;
    notifyListeners();
  }

  /// Fetches and installs it. True when it is here afterwards.
  Future<bool> install() async {
    if (busy) return false;
    busy = true;
    error = null;
    _tell('Looking for the newest $name…');
    final dir = Directory.systemTemp.createTempSync('satas_get');
    try {
      final r = await release();
      final got = File('${dir.path}\\${r.file}');
      await Engine.fetchTo(r.url, got, (p) => _tell('Getting $name ${r.version}… $p'));
      _tell('Checking the file…');
      if ((await sha256.bind(got.openRead()).first).toString() != r.sha) throw 'The download is not the file GitHub lists, so it was thrown away. Try again.';
      if (r.file.endsWith('.exe')) {
        _tell('The installer of $name is open. Follow its steps.');
        final p = await Process.start(got.path, []);
        unawaited(p.stdout.drain<void>());
        unawaited(p.stderr.drain<void>());
        await p.exitCode;
        if (!await find()) throw '$name was not installed.';
      } else {
        _tell('Unpacking $name…');
        await _unpack(got, dir);
        await find();
      }
    } on ProcessException catch (_) {
      error = 'Windows did not start the installer. Use the GitHub page.';
    } catch (e) {
      error = Tool.reason(e);
    }
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
    busy = false;
    say = '';
    part = null;
    notifyListeners();
    return error == null && here;
  }

  /// A program that comes as a zip: into the user's own programs folder, with an entry in the Start menu.
  Future<void> _unpack(File zip, Directory dir) async {
    final tmp = Directory('${dir.path}\\new')..createSync();
    final p = await Process.run('${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe', ['-xf', zip.path, '-C', tmp.path]);
    final from = tmp.listSync(recursive: true).whereType<File>().where((f) => f.uri.pathSegments.last.toLowerCase() == '${name.toLowerCase()}.exe').firstOrNull?.parent;
    if (p.exitCode != 0 || from == null) throw 'Could not unpack $name. Is there enough free space?';
    final to = Directory('${_programs.path}\\$name')..createSync(recursive: true);
    for (final f in from.listSync(recursive: true).whereType<File>()) {
      final x = File('${to.path}${f.path.substring(from.path.length)}');
      x.parent.createSync(recursive: true);
      f.copySync(x.path);
    }
    // A shortcut is only a comfort: without it the program still works.
    try {
      await psJson("\$s = (New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Programs') + '\\$name.lnk'); "
          "\$s.TargetPath = Join-Path \$env:LOCALAPPDATA 'Programs\\$name\\$name.exe'; \$s.WorkingDirectory = Join-Path \$env:LOCALAPPDATA 'Programs\\$name'; \$s.Save()");
    } catch (_) {}
  }
}

/// unknown: not asked yet; away: Dhaal does not answer; old: a version without the counter.
enum ShieldState { unknown, away, old, off, on }

/// What Dhaal has blocked: right now, today and since it was installed.
class Shield extends ChangeNotifier {
  static final i = Shield();

  ShieldState state = ShieldState.unknown;
  int today = 0, ads = 0, trackers = 0, ever = 0;
  final _past = <(DateTime, int)>[]; // the last minute

  /// Blocked in the last minute (or since Satas is looking, if that is shorter).
  int get now => _past.isEmpty ? 0 : _past.last.$2 - _past.first.$2;

  @visibleForTesting
  void take(String json, DateTime at) {
    final j = jsonDecode(json) as Map, t = j['today'] as Map;
    int n(Map m, String k) => (m[k] as num?)?.toInt() ?? 0;
    today = n(t, 'blocked');
    ads = n(t, 'ads');
    trackers = n(t, 'trackers');
    ever = n(j, 'ever');
    state = j['on'] == true ? ShieldState.on : ShieldState.off;
    if (_past.isNotEmpty && (ever < _past.last.$2 || at.difference(_past.last.$1).inSeconds > 60)) _past.clear(); // counted anew, or a long pause
    _past.add((at, ever));
    _past.removeWhere((p) => at.difference(p.$1).inSeconds > 60);
  }

  int? _port;
  DateTime _askedPort = DateTime(0);

  /// Dhaal's door on this PC. It tells Windows where it is; otherwise the usual one.
  Future<int> _door() async {
    if (_port != null && (state == ShieldState.on || state == ShieldState.off)) return _port!;
    if (_port != null && DateTime.now().difference(_askedPort).inSeconds < 30) return _port!;
    _askedPort = DateTime.now();
    final t = await runText('reg', ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings', '/v', 'AutoConfigURL']).catchError((_) => '');
    return _port = int.tryParse(RegExp(r'http://127\.0\.0\.1:(\d{2,5})/dhaal\.pac').firstMatch(t)?[1] ?? '') ?? 47821;
  }

  bool _busy = false;
  Future<void> read() async {
    if (_busy) return;
    _busy = true;
    final c = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(milliseconds: 1500);
    try {
      final r = await (await c.getUrl(Uri.parse('http://127.0.0.1:${await _door()}/dhaal.now'))).close().timeout(const Duration(seconds: 3));
      final body = await utf8.decodeStream(r).timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) {
        take(body, DateTime.now());
      } else {
        state = r.statusCode == 404 ? ShieldState.old : ShieldState.away;
      }
    } catch (_) {
      state = ShieldState.away;
      _past.clear();
    } finally {
      c.close(force: true);
      _busy = false;
      notifyListeners();
    }
  }
}
