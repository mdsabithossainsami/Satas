// Satas brings itself up to date: from its GitHub page, or from a file the user picks.
//
// Whatever is new is looked at before anything old is touched: the checksum GitHub shows for the file, what the file is,
// and whether it starts on this Linux. Only then it takes the place of the old one, in one step. The data of Satas lies
// somewhere else and is never touched.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/paths.dart';
import '../core/store.dart';
import 'elevate.dart';
import 'ps.dart';
import 'unzip.dart' show makeRunnable, untar;

/// How Satas was put on this PC.
enum Kind { appImage, folder, package, other }

/// A newer Satas: a file on GitHub, or one on this PC.
class NewSatas {
  final String version, name, url, sha256, file; // url: on GitHub; file: here
  final int size;
  final String page;
  const NewSatas(this.version, this.name, {this.url = '', this.sha256 = '', this.file = '', this.size = 0, this.page = ''});
}

class SelfUpdate {
  /// The GitHub page this copy of Satas gets its updates from.
  static const repo = 'mdsabithossainsami/Satas';
  static bool get online => repo.isNotEmpty;

  static final _here = File(Platform.resolvedExecutable).parent.path;

  /// This version, as it stands in the program itself.
  static final String version = () {
    try {
      return '${(jsonDecode(File('$_here/data/flutter_assets/version.json').readAsStringSync()) as Map)['version']}';
    } catch (_) {
      return '';
    }
  }();

  static Kind get kind {
    if (_here.startsWith('/opt/') || _here.startsWith('/usr/')) return has('dpkg') ? Kind.package : Kind.other;
    final f = satasFile;
    if (baseName(f) == 'AppRun') return Kind.folder;
    return isAppImage(f) ? Kind.appImage : Kind.other;
  }

  static String get kindText => switch (kind) {
        Kind.appImage => 'one file (AppImage)',
        Kind.folder => 'a folder of its own',
        Kind.package => 'a package (.deb)',
        Kind.other => 'a build of its own',
      };

  static bool isAppImage(String path) {
    try {
      final f = File(path).openSync();
      try {
        final b = f.readSync(11);
        return b.length == 11 && b[0] == 0x7F && b[1] == 0x45 && b[8] == 0x41 && b[9] == 0x49 && b[10] == 2;
      } finally {
        f.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- which one is new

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

  static final _names = {
    Kind.appImage: RegExp(r'^Satas-(\d+\.\d+\.\d+)-x86_64\.AppImage$'),
    Kind.folder: RegExp(r'^Satas-(\d+\.\d+\.\d+)-linux-x64\.tar\.gz$'),
    Kind.package: RegExp(r'^satas_(\d+\.\d+\.\d+)_amd64\.deb$'),
  };
  static String? versionIn(String name, Kind k) => _names[k]?.firstMatch(name)?[1];

  /// The newest file for this kind of Satas in the answer of GitHub (a list of releases). Not every release has one for Linux.
  static NewSatas? pick(List releases, Kind k) {
    NewSatas? best;
    for (final r in releases.whereType<Map>()) {
      if (r['draft'] == true || r['prerelease'] == true) continue;
      for (final a in (r['assets'] as List? ?? const []).whereType<Map>()) {
        final v = versionIn('${a['name']}', k);
        if (v == null || (best != null && compare(v, best.version) <= 0)) continue;
        final sum = '${a['digest'] ?? ''}'.replaceFirst('sha256:', '');
        best = NewSatas(v, '${a['name']}',
            url: '${a['browser_download_url']}', sha256: RegExp(r'^[0-9a-f]{64}$').hasMatch(sum) ? sum : '', size: (a['size'] as num?)?.toInt() ?? 0, page: '${r['html_url'] ?? ''}');
      }
    }
    return best;
  }

  /// Asks GitHub. Null: this is the newest. Throws with a plain sentence when it cannot tell.
  static Future<NewSatas?> check() async {
    if (!online) return null;
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await (await c.getUrl(Uri.parse('https://api.github.com/repos/$repo/releases?per_page=30'))).close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw Exception(r.statusCode == 403 || r.statusCode == 429 ? 'GitHub is busy right now. Try again in an hour' : 'GitHub said ${r.statusCode}');
      final best = pick(jsonDecode(await utf8.decodeStream(r).timeout(const Duration(seconds: 20))) as List, kind);
      Store.put('self_last', DateTime.now().toIso8601String());
      return best != null && version.isNotEmpty && compare(best.version, version) > 0 ? best : null;
    } on SocketException {
      throw Exception('No answer from GitHub. Is this PC online?');
    } on TimeoutException {
      throw Exception('GitHub did not answer in time');
    } finally {
      c.close(force: true);
    }
  }

  /// Look for a new version once a day.
  static bool get looks => Store.flagOf('self_look', def: Store.flagOf('upd_auto', def: true));
  static set looks(bool v) => Store.setFlag('self_look', v);

  /// Also put it in place without asking. A package needs the password, so that one always asks.
  static bool get canByItself => kind == Kind.appImage || kind == Kind.folder;
  static bool get byItself => canByItself && Store.flagOf('self_get');
  static set byItself(bool v) => Store.setFlag('self_get', v);

  /// At the start of Satas, once a day at most, and only when the user wants it.
  static Future<NewSatas?> checkQuietly() async {
    if (!online || !looks) return null;
    final last = DateTime.tryParse(Store.get('self_last') ?? '');
    if (last != null && DateTime.now().difference(last).inHours.abs() < 20) return null;
    try {
      return await check();
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- a file on this PC

  /// What a file is, if it is a Satas this one can become. Else a sentence that says why not.
  static Future<(NewSatas?, String?)> look(String path) async {
    final f = File(path), k = kind;
    if (!f.existsSync()) return (null, 'The file is not there.');
    final size = f.lengthSync(), name = baseName(path);
    if (isAppImage(path)) {
      if (k != Kind.appImage) return (null, _wrong);
      makeRunnable(path);
      final v = await _starts(path);
      return v == null ? (null, 'This file does not start on this Linux.') : (NewSatas(v, name, file: path, size: size), null);
    }
    if (name.endsWith('.deb')) {
      if (k != Kind.package) return (null, _wrong);
      final (code, out, _) = await run('dpkg-deb', ['-f', path, 'Package', 'Version', 'Architecture']);
      String of(String n) => RegExp('^$n: (.+)\$', multiLine: true).firstMatch(out)?[1]?.trim() ?? '';
      if (code != 0 || of('Package') != 'satas' || of('Architecture') != 'amd64') return (null, 'This package is not Satas, or it is damaged.');
      return (NewSatas(of('Version'), name, file: path, size: size), null);
    }
    if (name.endsWith('.tar.gz')) {
      if (k != Kind.folder) return (null, _wrong);
      final v = versionIn(name, Kind.folder);
      return v == null ? (null, 'This is not a Satas file. Its name looks like Satas-1.2.3-linux-x64.tar.gz.') : (NewSatas(v, name, file: path, size: size), null);
    }
    return (null, _wrong);
  }

  static String get _wrong => switch (kind) {
        Kind.appImage => 'This Satas is an AppImage, so choose a file that ends with .AppImage.',
        Kind.folder => 'This Satas lives in a folder, so choose a file that ends with .tar.gz.',
        Kind.package => 'This Satas was installed as a package, so choose a file that ends with .deb.',
        Kind.other => 'This Satas cannot put another one in its own place.',
      };

  /// New files of Satas in Downloads or right on a USB drive, the newest first.
  static List<String> nearby() {
    final k = kind, found = <(String, String)>[];
    final dirs = [downloadsDir];
    final user = Platform.environment['USER'] ?? '';
    for (final base in ['/media/$user', '/run/media/$user', '/media', '/mnt']) {
      try {
        dirs.addAll([for (final d in Directory(base).listSync().whereType<Directory>()) d.path]);
      } catch (_) {}
    }
    for (final d in dirs.toSet()) {
      try {
        for (final f in Directory(d).listSync(followLinks: false).whereType<File>()) {
          final v = versionIn(baseName(f.path), k);
          if (v != null && compare(v, version) > 0) found.add((v, f.path));
        }
      } catch (_) {}
    }
    found.sort((a, b) => compare(b.$1, a.$1));
    return [for (final f in found) f.$2];
  }

  // ---------------------------------------------------------------- putting it in place

  /// Starts the program only to ask its version: no window opens. Null when it does not start here.
  static Future<String?> _starts(String program) async {
    final (code, out, _) = await run(program, ['--version'], timeout: const Duration(seconds: 40), env: const {'APPIMAGE': '', 'SATAS_EXE': ''});
    if (code != 0) return null;
    return RegExp(r'^Satas (\d+\.\d+\.\d+)', multiLine: true).firstMatch(out)?[1];
  }

  static Future<String> _sum(File f) async => '${await sha256.bind(f.openRead()).first}';

  static Future<void> _fetch(NewSatas n, File to, void Function(String) say) async {
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 15);
    final sink = to.openWrite();
    try {
      final r = await (await c.getUrl(Uri.parse(n.url))).close().timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw Exception('GitHub said ${r.statusCode}');
      var got = 0;
      final all = r.contentLength > 0 ? r.contentLength : n.size;
      await for (final b in r.timeout(const Duration(seconds: 60))) {
        sink.add(b);
        got += b.length;
        if (all > 0) say('Getting Satas ${n.version}… ${got * 100 ~/ all}% of ${(all / 1048576).round()} MB');
      }
    } finally {
      await sink.close();
      c.close(force: true);
    }
  }

  /// Puts [n] in the place of this Satas. Null when it worked; the running one goes on until [restart].
  static Future<String?> install(NewSatas n, void Function(String) say) async {
    final k = kind;
    if (k == Kind.other) return _wrong;
    if (n.file.isEmpty && n.sha256.isEmpty) return 'GitHub shows no checksum for this file, so it was not installed. Try again later.';
    final me = satasFile, root = File(me).parent;
    // beside the old one, because only there it can take its place in one step
    final work = switch (k) { Kind.appImage => root, Kind.folder => root.parent, _ => Directory.systemTemp };
    Directory? box;
    try {
      try {
        box = work.createTempSync('.satas-new-');
      } catch (_) {
        return 'Satas may not write in ${work.path}. Move it to your home folder and try again.';
      }
      var f = File(n.file);
      if (n.file.isEmpty) {
        f = File('${box.path}/${n.name}');
        await _fetch(n, f, say);
        say('Checking the file…');
        if (await _sum(f) != n.sha256) return 'The download is not the file it should be. Nothing was changed.';
      }
      switch (k) {
        case Kind.appImage:
          final next = n.file.isEmpty ? f : f.copySync('${box.path}/new');
          makeRunnable(next.path);
          say('Trying whether it starts…');
          if (await _starts(next.path) != n.version) return 'The new Satas does not start on this Linux. The old one stays.';
          next.renameSync(me);
        case Kind.folder:
          say('Unpacking…');
          final e = await untar(f.path, box.path);
          final next = Directory('${box.path}/Satas-${n.version}');
          if (e != null || !File('${next.path}/AppRun').existsSync()) return 'Could not unpack the file. Nothing was changed.';
          say('Trying whether it starts…');
          if (await _starts('${next.path}/AppRun') != n.version) return 'The new Satas does not start on this Linux. The old one stays.';
          final old = Directory('${root.path}.old');
          if (old.existsSync()) {
            if (!_isSatas(old)) return 'There is a folder ${old.path} that is not from Satas. Move it away and try again.';
            old.deleteSync(recursive: true);
          }
          root.renameSync(old.path); // the running Satas still reads from it; the next start clears it away
          try {
            next.renameSync(root.path);
          } catch (_) {
            old.renameSync(root.path);
            rethrow;
          }
        case Kind.package:
          say('Your desktop asks for your password, then installs it…');
          // root works on its own copy, and looks once more whether it is the same file
          final (ok, text) = await runAdmin(packageScript(f.path, await _sum(f)), timeout: const Duration(minutes: 20));
          if (!ok) return text.length > 400 ? text.substring(text.length - 400) : text;
        case Kind.other:
          return _wrong;
      }
      return null;
    } catch (e) {
      return 'It did not work: ${'$e'.replaceFirst('Exception: ', '')}. The old Satas stays.';
    } finally {
      try {
        box?.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  static String packageScript(String file, String sum) => '''
set -e
d=\$(mktemp -d)
trap 'rm -rf "\$d"' EXIT
chmod 755 "\$d"
cp -- ${quoted(file)} "\$d/satas.deb"
chmod 644 "\$d/satas.deb"
echo "$sum  \$d/satas.deb" | sha256sum -c - >/dev/null
export DEBIAN_FRONTEND=noninteractive
apt-get install -y "\$d/satas.deb" >/dev/null || { apt-get update >/dev/null; apt-get install -y "\$d/satas.deb" >/dev/null; }''';

  /// Opens the new Satas and ends this one.
  static Future<bool> restart() async {
    if (!await startApart(satasFile)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    exit(0);
  }

  static bool _isSatas(Directory d) => File('${d.path}/AppRun').existsSync() && File('${d.path}/usr/lib/satas/satas').existsSync();

  /// What the last update left behind.
  static void tidy() {
    try {
      if (kind != Kind.folder) return;
      final root = File(satasFile).parent, old = Directory('${root.path}.old');
      if (old.existsSync() && _isSatas(old)) old.deleteSync(recursive: true);
    } catch (_) {}
  }
}
