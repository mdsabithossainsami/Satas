// The programs on this Mac with their size and maker, and removing them again.
import 'dart:io';

import '../core/paths.dart';
import 'desktop_files.dart';
import 'pc_updates.dart';
import 'pkg.dart';
import 'ps.dart';

/// Every app of yours: {name, by, ver, date (YYYYMMDD), size (kB), id, source, store, loc}.
Future<List<Map<String, dynamic>>> installedApps() async {
  final known = {for (final a in await PcUpdates.apps() ?? const <PcApp>[]) a.name: a};
  final l = [for (final a in await readApps()) if (!a.ofSystem && a.path != satasApp) a];
  final sizes = <String, int>{};
  // many at once would make a hard disk crawl, so a few apps at a time. A giant like Xcode may stay without a size:
  // the list should not wait for it.
  final left = [for (final a in l) a.path], sw = Stopwatch()..start();
  Future<void> measure() async {
    while (left.isNotEmpty && sw.elapsed.inSeconds < 25) {
      final p = left.removeAt(0);
      final n = int.tryParse((await runText('/usr/bin/du', ['-sk', p], timeout: const Duration(seconds: 12))).split(RegExp(r'\s')).first);
      if (n != null) sizes[p] = n;
    }
  }

  await Future.wait([for (var i = 0; i < 4; i++) measure()]);
  return [
    for (final a in l)
      {
        'name': a.name, 'id': known[a.name]?.source == 'brew' ? known[a.name]!.id : a.path, 'ver': a.version, 'source': known[a.name]?.source == 'brew' ? 'brew' : '', 'store': a.store, //
        'by': a.maker.isNotEmpty ? a.maker : (a.store ? 'App Store' : ''), 'date': FileStat.statSync(a.path).changed.toIso8601String().substring(0, 10).replaceAll('-', ''), 'size': sizes[a.path], 'loc': a.path,
      },
  ];
}

/// What else goes when this one is removed. On a Mac every app is one piece.
Future<List<String>> removedWith(Map<String, dynamic> a) async => const [];

/// Removes an app: with Homebrew when it came from there, else it goes to the Trash. Null when it is gone.
Future<String?> removeApp(Map<String, dynamic> a) async {
  if (a['source'] == 'brew' && brew) {
    final (code, _, err) = await run(which('brew')!, ['uninstall', '--cask', '${a['id']}'], timeout: const Duration(minutes: 10));
    if (code == 0) return null;
    return err.trim().isEmpty ? 'It did not work.' : err.trim().split('\n').last;
  }
  final e = await toRecycleBin('${a['loc']}');
  return e == null ? null : 'It could not go to the Trash. Close the app first, or drag it there in Finder. ($e)';
}
