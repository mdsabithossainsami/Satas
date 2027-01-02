// Satas brings itself up to date from its own GitHub page.
//
// The file is only offered to Android when it is exactly the file GitHub lists (same SHA-256), is Satas, and is signed
// with the same key as this one. Android itself always asks before it installs. Your data stays as it is.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'store.dart';

/// An Android file of Satas on GitHub.
typedef NewSatas = ({String version, String name, String url, String sha, int size, String page});

class SelfUpdate extends ChangeNotifier {
  static final i = SelfUpdate();
  static const repo = 'mdsabithossainsami/Satas';
  static const page = 'https://github.com/$repo/releases/latest';

  String version = '', _dir = '';
  bool look = true; // once a day
  bool byItself = false; // get it on Wi-Fi without being asked
  NewSatas? next;
  File? file; // checked, ready for Android
  bool busy = false, asked = false;
  String say = '';
  double? part;
  String? error;

  Future<void> load() async {
    if (version.isEmpty) {
      final j = asJson(await PhoneApi.call('selfInfo'));
      version = '${j['version'] ?? ''}';
      _dir = '${j['dir'] ?? ''}';
    }
    look = await Store.flag('self_look', def: true);
    byItself = await Store.flag('self_get');
    notifyListeners();
  }

  void setLook(bool v) {
    look = v;
    Store.setFlag('self_look', v);
    notifyListeners();
  }

  void setByItself(bool v) {
    byItself = v;
    Store.setFlag('self_get', v);
    notifyListeners();
    if (v) _now();
  }

  /// "Get it by itself" was just turned on: a new one is fetched now, not a day later.
  Future<void> _now() async {
    if (next == null && !await check()) return;
    if (byItself && await PhoneApi.call<bool>('onWifi') == true) await get();
  }

  void _tell(String s, [double? p]) {
    say = s;
    part = p;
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

  /// The newest Android file in GitHub's answer (a list of releases). Not every release has one.
  static NewSatas? pick(List releases) {
    NewSatas? best;
    for (final r in releases.whereType<Map>()) {
      if (r['draft'] == true || r['prerelease'] == true) continue;
      for (final a in (r['assets'] as List? ?? const []).whereType<Map>()) {
        final v = RegExp(r'^Satas-Android-(\d+\.\d+\.\d+)\.apk$').firstMatch('${a['name']}')?[1];
        final url = '${a['browser_download_url']}', sha = '${a['digest'] ?? ''}'.replaceFirst('sha256:', '');
        if (v == null || !url.startsWith('https://github.com/$repo/releases/download/') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) continue;
        if (best != null && compare(v, best.version) <= 0) continue;
        best = (version: v, name: '${a['name']}', url: url, sha: sha, size: (a['size'] as num?)?.toInt() ?? 0, page: '${r['html_url'] ?? ''}');
      }
    }
    return best;
  }

  static String _reason(Object e) => switch (e) {
        String s => s,
        SocketException _ || HttpException _ || HandshakeException _ => 'No answer from GitHub. Is this phone online?',
        TimeoutException _ => 'GitHub did not answer in time. Try again.',
        FileSystemException _ => 'The file could not be saved. Is there enough free space?',
        _ => errText(e),
      };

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
      await PhoneApi.setPref('self_last', DateTime.now().toIso8601String());
    } catch (e) {
      error = _reason(e);
    } finally {
      c.close(force: true);
      busy = false;
      _tell('');
    }
    return next != null;
  }

  /// Gets the file and checks it. True when it is ready for Android.
  Future<bool> get() async {
    final n = next;
    if (busy || n == null || _dir.isEmpty) return false;
    if (file != null && file!.existsSync()) return true;
    busy = true;
    error = null;
    _tell('Getting Satas ${n.version}…');
    try {
      Directory(_dir).createSync(recursive: true);
      final f = File('$_dir/${n.name}');
      if (!f.existsSync() || f.lengthSync() != n.size) await _fetch(n, f);
      _tell('Checking the file…');
      final bad = await PhoneApi.call<String>('selfCheck', {'path': f.path, 'sha': n.sha, 'version': n.version});
      if (bad != null) {
        if (f.existsSync()) f.deleteSync();
        throw bad;
      }
      file = f;
    } catch (e) {
      error = _reason(e);
    }
    busy = false;
    _tell('');
    return file != null;
  }

  /// When the connection drops it goes on where it stopped, up to five times.
  Future<void> _fetch(NewSatas n, File to) async {
    final p = File('${to.path}.part');
    if (p.existsSync()) p.deleteSync();
    for (var turn = 1;; turn++) {
      final c = HttpClient()
        ..userAgent = 'Satas'
        ..connectionTimeout = const Duration(seconds: 20);
      try {
        var got = p.existsSync() ? p.lengthSync() : 0;
        final q = await c.getUrl(Uri.parse(n.url));
        if (got > 0) q.headers.set('range', 'bytes=$got-');
        final r = await q.close().timeout(const Duration(seconds: 30));
        if (r.statusCode != 200 && r.statusCode != 206) throw 'GitHub did not give the file (${r.statusCode}). Try again later.';
        if (r.statusCode == 200) got = 0;
        final sink = p.openWrite(mode: got > 0 ? FileMode.append : FileMode.write);
        var shown = -1;
        try {
          await for (final b in r.timeout(const Duration(seconds: 40))) {
            sink.add(b);
            got += b.length;
            final pc = n.size > 0 ? got * 100 ~/ n.size : 0;
            if (pc != shown) _tell('Getting Satas ${n.version}… ${shown = pc}% of ${(n.size / 1048576).round()} MB', n.size > 0 ? got / n.size : null);
          }
        } finally {
          await sink.close();
        }
        if (got != n.size) throw const HttpException('closed too early');
        p.renameSync(to.path);
        return;
      } catch (e) {
        if (turn >= 5 || !(e is SocketException || e is HttpException || e is TimeoutException || e is HandshakeException)) rethrow;
        _tell('The connection dropped, trying again…');
        await Future<void>.delayed(Duration(seconds: turn * 2));
      } finally {
        c.close(force: true);
      }
    }
  }

  /// Hands the file to Android, which asks the user. The first time Android wants "Allow from this source" for Satas.
  Future<void> install() async {
    if (!await get()) return;
    try {
      error = await PhoneApi.call<String>('openSelfInstall', {'path': file!.path, 'sha': next!.sha, 'version': next!.version});
    } catch (e) {
      error = _reason(e);
    }
    notifyListeners();
  }

  /// When Satas opens: clears away the last file, then looks for a newer one, once a day at most.
  /// True when there is something to tell the user.
  Future<bool> daily() async {
    await load();
    try {
      final d = Directory(_dir);
      if (d.existsSync()) {
        for (final f in d.listSync().whereType<File>()) {
          final v = RegExp(r'Satas-Android-(\d+\.\d+\.\d+)\.apk$').firstMatch(f.path)?[1];
          if (v == null || compare(v, version) <= 0) f.deleteSync();
        }
      }
    } catch (_) {}
    if (!look) return false;
    final last = DateTime.tryParse(await PhoneApi.getPref('self_last') ?? '');
    if (last != null && DateTime.now().difference(last).inHours.abs() < 20) return false;
    if (!await check()) {
      error = null; // no net at the start is nothing to complain about
      return false;
    }
    if (byItself && await PhoneApi.call<bool>('onWifi') == true) {
      await get();
      error = null;
    }
    return true;
  }
}
