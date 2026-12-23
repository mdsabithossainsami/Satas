import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import 'engine.dart' show Engine, binDir;
import 'unzip.dart';

/// 7-Zip (official build from github.com/ip7z/7zip, or the one of this Mac): archives with AES-256 passwords.
class SevenZip {
  static File get own => File('${binDir.path}/7zz');
  static String? get exe => own.existsSync() ? own.path : (which('7zz') ?? which('7z') ?? which('7za'));

  static bool get ready => exe != null;

  /// Downloads the command-line 7-Zip (about 2 MB).
  static Future<void> install(void Function(String) say) async {
    binDir.createSync(recursive: true);
    final tag = await Engine.latestTag('ip7z/7zip');
    if (tag == null) throw Exception('GitHub does not answer just now. Try again later.');
    final url = 'https://github.com/ip7z/7zip/releases/download/$tag/7z${tag.replaceAll('.', '')}-mac.tar.xz';
    final tar = File('${binDir.path}/7zip.tar.xz'), tmp = Directory('${binDir.path}/7z.new');
    try {
      await Engine.fetchTo(url, tar, (p) => say('Getting 7-Zip… $p'));
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync();
      final e = await untar(tar.path, tmp.path);
      final f = File('${tmp.path}/7zz');
      if (e != null || !f.existsSync()) throw Exception('Could not unpack 7-Zip: ${e ?? 'the file is not in it'}');
      makeRunnable(f.path);
      f.renameSync(own.path);
    } finally {
      if (tar.existsSync()) tar.deleteSync();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }

  /// Runs 7-Zip. (Piped passwords are read unreliably by 7-Zip, so it is passed as -p.)
  static Future<(int, String)> _run(List<String> args, String? password, void Function(String)? progress) async {
    final p = await Process.start(exe!, ['-bsp1', '-bso1', '-bse1', ...args, if (password != null && password.isNotEmpty) '-p$password']);
    await p.stdin.close();
    final out = StringBuffer();
    final lines = p.stdout.transform(const Utf8Decoder(allowMalformed: true));
    await for (final chunk in lines) {
      out.write(chunk);
      final m = RegExp(r'(\d+)%').allMatches(chunk).lastOrNull;
      if (m != null) progress?.call('${m.group(1)}%');
    }
    return (await p.exitCode, out.toString());
  }

  /// Make an archive (.zip or .7z). With a password: AES-256; for .7z file names are hidden too.
  static Future<String?> make(String out, List<String> inputs, {String? password, bool seven = false, void Function(String)? progress}) async {
    final r = await _run([
      'a',
      seven ? '-t7z' : '-tzip',
      if (password != null && password.isNotEmpty) ...[if (seven) '-mhe=on' else '-mem=AES256'],
      '-mx=5',
      out,
      ...inputs,
    ], password, progress);
    return r.$1 == 0 ? null : _err(r.$2);
  }

  /// Opens every file in the archive without saving it: is it whole, and is the password right?
  static Future<String?> test(String archive, String password) async {
    final r = await _run(['t', archive], password, null);
    return r.$1 == 0 ? null : _err(r.$2);
  }

  /// Unpack into [dir]. Returns an error text or null.
  static Future<String?> extract(String archive, String dir, {String? password, void Function(String)? progress}) async {
    final r = await _run(['x', archive, '-o$dir', '-y', '-aou'], password ?? '', progress);
    return r.$1 == 0 ? null : _err(r.$2);
  }

  static String _err(String s) {
    if (s.contains('Wrong password')) return 'Wrong password.';
    if (s.contains('Can not open the file as archive')) return 'This file is not an archive Satas can open.';
    final l = s.split('\n').where((l) => l.contains('ERROR')).toList();
    return l.isEmpty ? 'Something went wrong.' : l.first.trim();
  }
}
