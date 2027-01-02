// Satas brings itself up to date from its own GitHub page.
//
// The setup file is only used when it is exactly the file GitHub lists (same SHA-256), and it is looked at again right
// before it runs. The data of Satas lies in another folder and is never touched.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../core/store.dart';
import 'tools.dart' show Tool;
import 'ytdlp.dart' show Engine;

final _ver = DynamicLibrary.open('version.dll');
final _infoSize = _ver.lookupFunction<Uint32 Function(Pointer<Utf16>, Pointer<Uint32>), int Function(Pointer<Utf16>, Pointer<Uint32>)>('GetFileVersionInfoSizeW');
final _info = _ver.lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>), int Function(Pointer<Utf16>, int, int, Pointer<Void>)>('GetFileVersionInfoW');
final _value = _ver.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Utf16>, Pointer<Pointer<Uint32>>, Pointer<Uint32>),
    int Function(Pointer<Void>, Pointer<Utf16>, Pointer<Pointer<Uint32>>, Pointer<Uint32>)>('VerQueryValueW');

/// A setup file of Satas on GitHub.
typedef NewSatas = ({String version, String name, String url, String sha, int size, String page});

class SelfUpdate extends ChangeNotifier {
  static final i = SelfUpdate();
  static const repo = 'mdsabithossainsami/Satas';
  static const page = 'https://github.com/$repo/releases/latest';

  /// Look for a new version once a day.
  static bool get look => Store.flagOf('self_look', def: true);
  static set look(bool v) => Store.setFlag('self_look', v);

  /// Also get it, and put it in place when Satas is closed.
  static bool get byItself => Store.flagOf('self_get');
  static set byItself(bool v) => Store.setFlag('self_get', v);

  static final _here = File(Platform.resolvedExecutable).parent.path;

  /// This version, as it stands in the program itself.
  static final String version = versionOf(Platform.resolvedExecutable);

  /// The version written into a program: "1.33.0". Empty when it has none.
  static String versionOf(String exe) {
    final name = exe.toNativeUtf16(), all = r'\'.toNativeUtf16(), at = calloc<Pointer<Uint32>>(), len = calloc<Uint32>();
    Pointer<Uint8> b = nullptr;
    try {
      final n = _infoSize(name, len);
      if (n == 0) return '';
      b = calloc<Uint8>(n);
      if (_info(name, 0, n, b.cast()) == 0 || _value(b.cast(), all, at, len) == 0 || len.value < 16) return '';
      final hi = at.value[2], lo = at.value[3]; // dwFileVersionMS and dwFileVersionLS
      return '${hi >> 16}.${hi & 0xFFFF}.${lo >> 16}';
    } finally {
      for (final p in [name, all, at, len, if (b != nullptr) b]) {
        calloc.free(p);
      }
    }
  }

  /// Put here by the setup file. A copy that someone built or unpacked elsewhere is not replaced.
  static bool get installed => File('$_here\\unins000.exe').existsSync();

  static final _dir = Directory('${dataDir.path}\\update');

  NewSatas? next;
  File? file; // the checked setup file, ready to run
  bool busy = false, asked = false;
  String say = '';
  String? error;

  void _tell(String s) {
    say = s;
    notifyListeners();
  }

  /// 1.10.0 is newer than 1.9.2.
  static int compare(String a, String b) {
    List<int> n(String s) => [for (final x in s.split('.')) int.tryParse(x) ?? 0];
    final x = n(a), y = n(b);
    for (var i = 0; i < 3; i++) {
      final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }

  /// The newest setup file in GitHub's answer (a list of releases). Not every release has one for Windows.
  static NewSatas? pick(List releases) {
    NewSatas? best;
    for (final r in releases.whereType<Map>()) {
      if (r['draft'] == true || r['prerelease'] == true) continue;
      for (final a in (r['assets'] as List? ?? const []).whereType<Map>()) {
        final v = RegExp(r'^Satas-Setup-(\d+\.\d+\.\d+)\.exe$').firstMatch('${a['name']}')?[1];
        final url = '${a['browser_download_url']}', sha = '${a['digest'] ?? ''}'.replaceFirst('sha256:', '');
        if (v == null || !url.startsWith('https://github.com/$repo/releases/download/') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) continue;
        if (best != null && compare(v, best.version) <= 0) continue;
        best = (version: v, name: '${a['name']}', url: url, sha: sha, size: (a['size'] as num?)?.toInt() ?? 0, page: '${r['html_url'] ?? ''}');
      }
    }
    return best;
  }

  /// Asks GitHub. True when there is a newer one.
  Future<bool> check() async {
    if (busy) return false;
    busy = true;
    error = null;
    _tell('Asking GitHub…');
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final r = await (await c.getUrl(Uri.parse('https://api.github.com/repos/$repo/releases?per_page=30'))).close().timeout(const Duration(seconds: 20));
      final body = await utf8.decodeStream(r).timeout(const Duration(seconds: 20));
      if (r.statusCode == 403 || r.statusCode == 429) throw 'GitHub answers only so many questions an hour. Try again a little later.';
      if (r.statusCode != 200) throw 'GitHub did not answer (${r.statusCode}). Try again later.';
      final best = pick(jsonDecode(body) as List);
      final newer = best != null && version.isNotEmpty && compare(best.version, version) > 0;
      if (!newer || best.version != next?.version) file = null;
      next = newer ? best : null;
      asked = true;
      Store.put('self_last', DateTime.now().toIso8601String());
    } catch (e) {
      error = Tool.reason(e);
    } finally {
      c.close(force: true);
      busy = false;
      _tell('');
    }
    return next != null;
  }

  /// Gets the setup file and checks it. True when it is ready to run.
  Future<bool> get() async {
    final n = next;
    if (busy || n == null) return false;
    if (file != null) return true;
    busy = true;
    error = null;
    _tell('Getting Satas ${n.version}…');
    try {
      _dir.createSync(recursive: true);
      final f = File('${_dir.path}\\${n.name}');
      if (!await _same(f, n.sha)) {
        await Engine.fetchTo(n.url, f, (p) => _tell('Getting Satas ${n.version}… $p'));
        _tell('Checking the file…');
        if (!await _same(f, n.sha)) {
          f.deleteSync();
          throw 'The download is not the file GitHub lists, so it was thrown away. Try again.';
        }
      }
      file = f;
    } catch (e) {
      error = Tool.reason(e);
    }
    busy = false;
    _tell('');
    return file != null;
  }

  /// "Update by itself" was just turned on: a new one is fetched now, not a day later.
  Future<void> now() async {
    if (next == null && !await check()) return;
    if (byItself) await get();
  }

  static Future<bool> _same(File f, String sha) async => f.existsSync() && '${await sha256.bind(f.openRead()).first}' == sha;

  /// Runs the setup file. Satas has to end right after this, or the setup ends it. [open]: Satas opens again when it is done.
  Future<bool> run({required bool open}) async {
    final f = file, n = next;
    if (f == null || n == null || !installed) return false;
    try {
      if (!await _same(f, n.sha)) throw 'The file has changed since it was checked, so it was not used. Try again.';
      await Process.start(f.path, [open ? '/SILENT' : '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', if (open) '/OPENSATAS=1'], mode: ProcessStartMode.detached);
      return true;
    } catch (e) {
      file = null;
      error = Tool.reason(e);
      notifyListeners();
      return false;
    }
  }

  /// When Satas opens: clears away what the last update left, then looks for a newer one, once a day at most.
  /// True when there is something to tell the user.
  Future<bool> daily() async {
    var waiting = false; // fetched, but the PC went off before Satas was closed
    try {
      if (_dir.existsSync()) {
        for (final f in _dir.listSync().whereType<File>()) {
          final v = RegExp(r'Satas-Setup-(\d+\.\d+\.\d+)\.exe$').firstMatch(f.path)?[1];
          if (v == null || compare(v, version) <= 0) {
            f.deleteSync();
          } else {
            waiting = byItself;
          }
        }
      }
    } catch (_) {} // still in use: the next start does it
    if (!look || !installed) return false;
    final last = DateTime.tryParse(Store.get('self_last') ?? '');
    if (!waiting && last != null && DateTime.now().difference(last).inHours.abs() < 20) return false;
    if (!await check()) {
      error = null; // no net at the start is nothing to complain about
      return false;
    }
    if (byItself) await get();
    return true;
  }
}
