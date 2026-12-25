import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'fetchers.dart' show getText;
import 'ytdlp.dart' show Engine, binDir;

/// 7-Zip (official build from github.com/ip7z/7zip): archives with AES-256 passwords.
class SevenZip {
  static String? get exe {
    for (final p in [
      '${binDir.path}\\7z\\x64\\7za.exe',
      '${Platform.environment['ProgramFiles']}\\7-Zip\\7z.exe',
    ]) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  static bool get ready => exe != null;

  /// Gets one file of the newest 7-Zip and compares it with the checksum GitHub shows.
  static Future<void> _file(Map release, String end, File to, void Function(String) say) async {
    final a = (release['assets'] as List).cast<Map>().firstWhere((a) => '${a['name']}'.endsWith(end));
    await Engine.fetchTo('${a['browser_download_url']}', to, say);
    if ('sha256:${await sha256.bind(to.openRead()).first}' != a['digest']) {
      to.deleteSync();
      throw 'The download is not the file it should be, so it was not used. Try again.';
    }
  }

  static Future<Map> _release() async => jsonDecode(await getText('https://api.github.com/repos/ip7z/7zip/releases/latest')) as Map;

  /// The small program that opens .7z files (0.6 MB).
  static Future<File> reader(void Function(String) say, {Map? fresh}) async {
    binDir.createSync(recursive: true);
    final zr = File('${binDir.path}\\7zr.exe');
    if (fresh != null || !zr.existsSync()) await _file(fresh ?? await _release(), '7zr.exe', zr, (p) => say('Getting the unpacker… $p'));
    return zr;
  }

  /// Downloads 7zr.exe, then uses it to unpack the full command-line 7-Zip (about 2 MB in all).
  static Future<void> install(void Function(String) say) async {
    final j = await _release(), zr = await reader(say, fresh: j);
    final extra = File('${binDir.path}\\7z-extra.7z');
    try {
      await _file(j, '-extra.7z', extra, (p) => say('Getting 7-Zip… $p'));
      final r = await Process.run(zr.path, ['x', extra.path, '-o${binDir.path}\\7z', '-y']);
      if (r.exitCode != 0 || !ready) throw Exception('Could not unpack 7-Zip: ${r.stdout}');
    } finally {
      if (extra.existsSync()) extra.deleteSync();
    }
  }

  /// Runs 7-Zip. (Piped passwords are read unreliably by 7-Zip, so it is passed as -p.)
  static Future<(int, String)> _run(List<String> args, String? password, void Function(String)? progress) async {
    final p = await Process.start(exe!, ['-bsp1', '-bso1', '-bse1', ...args, if (password != null && password.isNotEmpty) '-p$password']);
    await p.stdin.close();
    final out = StringBuffer();
    final lines = p.stdout.transform(systemEncoding.decoder);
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
