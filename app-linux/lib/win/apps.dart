// The programs on this PC with their size and maker, and removing them again with the store they came from.
import 'dart:io';

import '../core/paths.dart';
import 'elevate.dart';
import 'pc_updates.dart';
import 'pkg.dart';
import 'ps.dart';

/// Every app in the menu: {name, by, ver, date (YYYYMMDD), size (kB), id, source, store}.
Future<List<Map<String, dynamic>>> installedApps() async {
  final apps = await PcUpdates.apps() ?? const <PcApp>[];
  final more = <String, (int?, String, String)>{}; // package -> (kB, maker, date)
  String day(int seconds) => seconds <= 0 ? '' : DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toIso8601String().substring(0, 10).replaceAll('-', '');
  final names = [for (final a in apps) if (a.source == 'system') a.id];
  switch (pm) {
    case Pm.apt when names.isNotEmpty:
      for (final l in (await runText('dpkg-query', ['-W', '-f', r'${Package}\t${Installed-Size}\t${Maintainer}\n', ...names])).split('\n')) {
        final f = l.split('\t');
        if (f.length < 3) continue;
        var t = 0;
        for (final p in ['/var/lib/dpkg/info/${f[0]}.list', '/var/lib/dpkg/info/${f[0]}:amd64.list']) {
          final s = FileStat.statSync(p);
          if (s.type != FileSystemEntityType.notFound) t = s.modified.millisecondsSinceEpoch ~/ 1000;
        }
        more[f[0]] = (int.tryParse(f[1]), f[2].split('<').first.trim(), day(t));
      }
    case Pm.dnf || Pm.zypper when names.isNotEmpty:
      for (final l in (await runText('rpm', ['-q', '--qf', r'%{NAME}\t%{SIZE}\t%{VENDOR}\t%{INSTALLTIME}\n', ...names])).split('\n')) {
        final f = l.split('\t');
        if (f.length > 3) more[f[0]] = ((int.tryParse(f[1]) ?? 0) ~/ 1024, f[2], day(int.tryParse(f[3]) ?? 0));
      }
    case Pm.pacman when names.isNotEmpty:
      for (final b in (await runText('pacman', ['-Qi', ...names])).split('\n\n')) {
        String of(String k) => RegExp('^$k\\s*: (.*)\$', multiLine: true).firstMatch(b)?[1]?.trim() ?? '';
        final s = RegExp(r'([\d.]+) (\w)').firstMatch(of('Installed Size'));
        final t = FileStat.statSync('/var/lib/pacman/local/${of('Name')}-${of('Version')}/desc');
        more[of('Name')] = (s == null ? null : (double.parse(s[1]!) * const {'B': 0.001, 'K': 1, 'M': 1024, 'G': 1048576}[s[2]]!).round(), of('Packager').split('<').first.trim(), t.type == FileSystemEntityType.notFound ? '' : day(t.modified.millisecondsSinceEpoch ~/ 1000));
      }
    default:
  }
  if (apps.any((a) => a.source == 'flatpak')) {
    for (final l in (await runText('flatpak', ['list', '--app', '--columns=application,size'])).split('\n')) {
      final f = l.split('\t'), m = RegExp(r'([\d.,]+)\s*(\w)').firstMatch(f.last);
      if (f.length > 1 && m != null) more[f[0]] = (((double.tryParse(m[1]!.replaceAll(',', '.')) ?? 0) * (const {'k': 1, 'K': 1, 'M': 1024, 'G': 1048576}[m[2]] ?? 0)).round(), 'Flathub', '');
    }
  }
  return [
    for (final a in apps)
      if (a.source.isNotEmpty || a.id != satasFile)
        {
          'name': a.name, 'id': a.id, 'ver': a.have, 'source': a.source, 'store': a.store, //
          'by': more[a.id]?.$2 ?? switch (a.source) { 'flatpak' => 'Flatpak', 'snap' => 'Snap', '' => 'AppImage', _ => '' },
          'date': more[a.id]?.$3 ?? '',
          'size': more[a.id]?.$1 ?? (a.source.isEmpty && File(a.id).existsSync() ? File(a.id).lengthSync() ~/ 1024 : null),
          'loc': a.source.isEmpty ? File(a.id).parent.path : '',
        },
  ];
}

/// What else goes when this one is removed, so the user sees it before saying yes.
Future<List<String>> removedWith(Map<String, dynamic> a) async {
  if (a['source'] != 'system') return const [];
  final id = '${a['id']}';
  if (pm == Pm.apt) return [for (final m in RegExp(r'^Remv (\S+)', multiLine: true).allMatches(await runText('apt-get', ['-s', 'remove', id]))) if (m[1] != id) m[1]!];
  return const []; // the others refuse when something still needs it
}

/// Removes an app with the store it came from. Null when it is gone.
Future<String?> removeApp(Map<String, dynamic> a) async {
  final id = '${a['id']}';
  switch (a['source']) {
    case 'flatpak':
      final (code, _, err) = await run('flatpak', ['uninstall', '-y', '--noninteractive', id], timeout: const Duration(minutes: 10));
      return code == 0 ? null : err.trim().split('\n').last;
    case 'snap':
      final (code, _, err) = await run('pkexec', [askInWindow, 'snap', 'remove', id], timeout: const Duration(minutes: 10));
      return code == 0 ? null : lacksWindow(code, err) ? noWindow : (code == 126 ? 'The password window was closed.' : err.trim().split('\n').last);
    case 'system':
      if (sealedSystem) return 'This Linux keeps its own files closed. Remove it the way it wants (for example with rpm-ostree).';
      if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9.+_:@-]*$').hasMatch(id)) return 'Satas does not know this package.';
      final c = switch (pm) {
        Pm.apt => 'export DEBIAN_FRONTEND=noninteractive; apt-get remove -y $id',
        Pm.dnf || Pm.zypper => 'rpm -e $id',
        Pm.pacman => 'pacman -Rs --noconfirm $id',
        _ => null,
      };
      if (c == null) return 'Satas does not know how this Linux removes programs.';
      final (ok, text) = await runAdmin(c);
      if (ok) return null;
      final l = text.trim().split('\n').where((x) => x.trim().isNotEmpty).toList();
      return text.contains('is needed by') || text.contains('breaks dependency') ? 'Other programs still need it, so it was not removed.' : (l.isEmpty ? 'It did not work.' : l.last);
    default:
      return toRecycleBin(id); // an AppImage is one file
  }
}
