// Where a program came from: the store of this Linux, Flatpak, Snap or somewhere else. Pure Dart.
// Linux programs have no signature like on Windows; what the store installed is signed and checked by the store.
import 'dart:io';

import '../../core/paths.dart';
import '../pkg.dart';
import '../ps.dart';

final _known = <String, String>{}; // file -> 'ok:where from', or '' = from nobody Linux knows

/// Is this program one of a Flatpak app? They see their own files, so their paths mean nothing outside.
bool inFlatpak(int id) => FileSystemEntity.typeSync('/proc/$id/root/.flatpak-info') != FileSystemEntityType.notFound;

/// For each file: 'ok:package bash', 'ok:Flatpak' … or '' when it does not come from a store.
Future<Map<String, String>> origins(Set<String> files) async {
  final ask = <String>[];
  for (final f in files) {
    if (_known.containsKey(f)) continue;
    if (f.startsWith('/app/') || f.contains('/flatpak/')) {
      _known[f] = 'ok:Flatpak';
    } else if (f.startsWith('/snap/') || f.startsWith('/var/lib/snapd/snap/')) {
      _known[f] = 'ok:Snap';
    } else if (f.startsWith('/nix/store/') || f.startsWith('/run/current-system/') || f.startsWith('/gnu/store/')) {
      _known[f] = 'ok:Nix';
    } else {
      ask.add(f);
    }
  }
  for (var i = 0; i < ask.length; i += 150) {
    final part = ask.sublist(i, i + 150 > ask.length ? ask.length : i + 150);
    final found = await _packages(part);
    for (final f in part) {
      _known[f] = found[f] == null ? _bySystem(f) : 'ok:package ${found[f]}';
    }
  }
  return {for (final f in files) f: _known[f] ?? ''};
}

/// No store to ask: files of Linux belong to root and nobody else may change them.
String _bySystem(String f) {
  if (pm != Pm.none && pm != Pm.emerge && pm != Pm.eopkg && pm != Pm.xbps && pm != Pm.apk && !sealedSystem) return '';
  return RegExp(r'^/(usr/(?!local/)|bin/|sbin/|lib)').hasMatch(f) && FileStat.statSync(f).mode & 0x12 == 0 ? 'ok:this Linux' : '';
}

/// Files can stand in the list of the store under /bin as well as under /usr/bin: both are the same folder today.
String _twin(String f) => f.startsWith('/usr/') ? f.substring(4) : '/usr$f';

Future<Map<String, String>> _packages(List<String> files) async {
  switch (pm) {
    case Pm.apt:
      return parseDpkg((await run('dpkg-query', ['-S', for (final f in files) ...[f, _twin(f)]])).$2, files);
    case Pm.dnf || Pm.zypper when has('rpm'):
      final l = (await run('rpm', ['-qf', '--qf', r'%{NAME}\n', ...files])).$2.trim().split('\n');
      // one line for each file, in order; a file that two packages own gives two lines, then each is asked alone
      if (l.length == files.length) return {for (final (i, f) in files.indexed) if (!l[i].contains(' ')) f: l[i]};
      final out = <String, String>{};
      for (final f in files) {
        final n = (await run('rpm', ['-qf', '--qf', r'%{NAME}\n', f])).$2.trim().split('\n').first;
        if (n.isNotEmpty && !n.contains(' ')) out[f] = n;
      }
      return out;
    case Pm.pacman:
      return {for (final m in RegExp(r'^(\S+) is owned by (\S+)', multiLine: true).allMatches((await run('pacman', ['-Qo', ...files])).$2)) m[1]!: m[2]!};
    default:
      return const {};
  }
}

/// Lines like "bash: /bin/bash" or "a, b: /usr/share/x".
Map<String, String> parseDpkg(String text, List<String> files) {
  final by = <String, String>{};
  for (final l in text.split('\n')) {
    final i = l.indexOf(': /');
    if (i > 0 && !l.startsWith('diversion')) by[l.substring(i + 2).trim()] = l.substring(0, i).split(',').first.split(':').first;
  }
  return {for (final f in files) if (by[f] ?? by[_twin(f)] case final p?) f: p};
}
