// Keeps up to date: the free open-source tools Satas downloads for you, the built-in link lists, and (through
// Windows' own winget) the apps installed on this PC. Versions come from the tools' official GitHub releases.
import 'dart:convert';
import 'dart:io';

import '../core/fmhy.dart';
import '../core/store.dart';
import 'alerts.dart' show showToast;
import 'fetchers.dart' show Helper;
import 'pc_updates.dart';
import 'sevenzip.dart';
import 'ytdlp.dart' show Engine, binDir;

class ToolCheck {
  final String id, name, about;
  final String? have, latest; // null: not installed / could not be checked
  final bool behind;
  const ToolCheck(this.id, this.name, this.about, {this.have, this.latest, this.behind = false});
  bool get installed => have != null;
}

class Updates {
  static File get _yt => File('${binDir.path}\\yt-dlp.exe');
  static File get _deno => File('${binDir.path}\\deno.exe');
  static File get _ff => File('${binDir.path}\\ffmpeg.exe');
  static File get _7z => File('${binDir.path}\\7z\\x64\\7za.exe');

  static bool get autoTools => Store.flagOf('upd_auto', def: true);
  static set autoTools(bool v) => Store.setFlag('upd_auto', v);
  static bool get autoApps => Store.flagOf('upd_apps');
  static set autoApps(bool v) => Store.setFlag('upd_apps', v);
  static DateTime? get lastAuto => DateTime.tryParse(Store.get('upd_last') ?? '');

  static Future<String?> _out(String exe, List<String> a) async {
    try {
      final r = await Process.run(exe, a).timeout(const Duration(seconds: 30));
      return '${r.stdout}\n${r.stderr}'.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<Map?> _release(String repo, [String tag = '']) async {
    final c = HttpClient()
      ..userAgent = 'Satas'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final u = tag.isEmpty ? 'https://api.github.com/repos/$repo/releases/latest' : 'https://api.github.com/repos/$repo/releases/tags/$tag';
      final r = await (await c.getUrl(Uri.parse(u))).close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      return jsonDecode(await utf8.decodeStream(r)) as Map;
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static String? _v(String? s) {
    final t = (s ?? '').trim().replaceFirst(RegExp(r'^v'), '');
    return t.isEmpty ? null : t;
  }

  static String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';

  /// What each tool has now and what its makers have released.
  static Future<List<ToolCheck>> check() => Future.wait([
        () async {
          const n = 'yt-dlp', a = 'Downloads videos and music (Downloads tab)';
          if (!_yt.existsSync()) return const ToolCheck('ytdlp', n, a);
          final have = _v((await _out(_yt.path, ['--version']))?.split('\n').first) ?? '?';
          final l = _v((await _release('yt-dlp/yt-dlp'))?['tag_name'] as String?);
          return ToolCheck('ytdlp', n, a, have: have, latest: l, behind: l != null && l != have);
        }(),
        () async {
          const n = 'Deno', a = 'Lets yt-dlp read YouTube';
          if (!_deno.existsSync()) return const ToolCheck('deno', n, a);
          final have = RegExp(r'deno (\S+)').firstMatch(await _out(_deno.path, ['--version']) ?? '')?.group(1) ?? '?';
          final l = _v((await _release('denoland/deno'))?['tag_name'] as String?);
          return ToolCheck('deno', n, a, have: have, latest: l, behind: l != null && l != have);
        }(),
        () async {
          const n = 'ffmpeg', a = 'Joins video and sound, converts files';
          if (!_ff.existsSync()) return const ToolCheck('ffmpeg', n, a);
          final have = _ff.lastModifiedSync();
          final r = await _release('yt-dlp/FFmpeg-Builds', 'latest');
          final asset = ((r?['assets'] as List?) ?? []).cast<Map>().where((x) => x['name'] == 'ffmpeg-master-latest-win64-gpl.zip').firstOrNull;
          final at = DateTime.tryParse('${asset?['updated_at']}')?.toLocal();
          // a new build comes out every day; a week is close enough and saves a 150 MB download each day
          return ToolCheck('ffmpeg', n, a, have: 'built ${_day(have)}', latest: at == null ? null : 'built ${_day(at)}', behind: at != null && at.isAfter(have.add(const Duration(days: 7))));
        }(),
        () async {
          const n = '7-Zip', a = 'Zip and 7z files with passwords (Life tab)';
          if (!_7z.existsSync()) return const ToolCheck('7zip', n, a);
          final have = RegExp(r'7-Zip(?: \([a-z]\))? (\d+\.\d+)').firstMatch(await _out(_7z.path, ['i']) ?? '')?.group(1) ?? '?';
          final l = _v((await _release('ip7z/7zip'))?['tag_name'] as String?);
          return ToolCheck('7zip', n, a, have: have, latest: l, behind: l != null && l != have);
        }(),
        for (final h in const [Helper.aria, Helper.tdl])
          () async {
            final a = h == Helper.aria ? 'Torrents and big files in parts (Downloads tab)' : 'Private Telegram groups (Downloads tab)';
            if (!h.ready) return ToolCheck(h.name, h.name, a);
            final have = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(await _out(h.exe.path, [h == Helper.aria ? '--version' : 'version']) ?? '')?.group(1) ?? '?';
            final l = RegExp(r'(\d+\.\d+\.\d+)').firstMatch('${(await _release(h == Helper.aria ? 'aria2/aria2' : 'iyear/tdl'))?['tag_name']}')?.group(1);
            return ToolCheck(h.name, h.name, a, have: have, latest: l, behind: l != null && l != have);
          }(),
      ]);

  /// Updates one tool. Returns null when it worked, else what went wrong.
  static Future<String?> update(String id, void Function(String) say) async {
    try {
      switch (id) {
        case 'ytdlp':
          say('Updating yt-dlp…');
          final r = await Process.run(_yt.path, ['-U']);
          if (r.exitCode != 0) return 'yt-dlp: ${'${r.stdout}${r.stderr}'.trim().split('\n').last}';
        case 'deno':
          say('Updating Deno…');
          final r = await Process.run(_deno.path, ['upgrade']);
          if (r.exitCode != 0) return 'Deno: ${'${r.stderr}'.trim().split('\n').last}';
        case 'ffmpeg':
          final zip = File('${binDir.path}\\ffmpeg.zip');
          await Engine.fetchTo('https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip', zip, (p) => say('Getting ffmpeg… $p'));
          say('Unpacking ffmpeg…');
          final tmp = Directory('${binDir.path}\\ffx');
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
          tmp.createSync();
          try {
            final r = await Process.run('tar', ['-xf', zip.path, '-C', tmp.path]);
            if (r.exitCode != 0) return 'Could not unpack ffmpeg';
            for (final f in tmp.listSync(recursive: true).whereType<File>()) {
              final n = f.uri.pathSegments.last.toLowerCase();
              if (n == 'ffmpeg.exe' || n == 'ffprobe.exe') f.copySync('${binDir.path}\\$n').setLastModifiedSync(DateTime.now());
            }
          } finally {
            tmp.deleteSync(recursive: true);
            if (zip.existsSync()) zip.deleteSync();
          }
        case '7zip':
          await SevenZip.install(say);
        case 'aria2' || 'tdl':
          return await (id == 'tdl' ? Helper.tdl : Helper.aria).newest(say);
      }
      return null;
    } catch (e) {
      return '$e'.contains('used by another') ? 'It is in use right now. Try again when the download or zip job is done.' : '$e';
    }
  }

  // ------------------------------------------------------------------ link lists

  static DateTime? get listsAt {
    DateTime? t;
    for (final p in fmhyPages.where((p) => !p.own)) {
      final f = fmhyFile(p.id);
      if (f.existsSync()) {
        final m = f.lastModifiedSync();
        if (t == null || m.isAfter(t)) t = m;
      }
    }
    return t;
  }

  /// Gets every list again. Returns how many could be updated.
  static Future<int> updateLists([void Function(int done)? step]) async {
    var ok = 0, i = 0;
    for (final p in fmhyPages.where((p) => !p.own)) {
      try {
        await downloadFmhy(p.id);
        ok++;
      } catch (_) {}
      step?.call(++i);
    }
    return ok;
  }

  // ------------------------------------------------------------------ in the background

  /// Called by the background recorder every hour; does its work at most once a day.
  static Future<void> auto() async {
    final last = lastAuto;
    if (last != null && DateTime.now().difference(last).inHours < 20) return;
    Store.put('upd_last', DateTime.now().toIso8601String());
    final done = <String>[];
    if (autoTools) {
      for (final t in await check()) {
        if (t.behind && await update(t.id, (_) {}) == null) done.add(t.name);
      }
      final at = listsAt;
      if (at == null || DateTime.now().difference(at).inDays >= 7) {
        if (await updateLists() > 0) done.add('link lists');
      }
    }
    final left = PcUpdates.left;
    final apps = [...?await PcUpdates.apps()].where((a) => a.behind && !left.contains(a.id)).toList();
    if (apps.isNotEmpty) {
      final names = apps.map((a) => '${a.id} ${a.latest}').join(',');
      if (autoApps) {
        for (final a in apps) {
          if (await PcUpdates.updateApp(a) == null) done.add(a.name);
        }
      } else if (Store.get('upd_told') != names) {
        Store.put('upd_told', names);
        showToast('Satas: app updates', '${apps.length} apps on this PC have a new version. Open Satas > Updates.').catchError((_) {});
      }
    }
    if (done.isNotEmpty) showToast('Satas updated', done.join(', ')).catchError((_) {});
  }
}
