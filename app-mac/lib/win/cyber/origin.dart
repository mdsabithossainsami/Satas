// Who made a program: every program on a Mac carries a signature of its maker. This asks macOS for the name in it.
import 'dart:io';
import 'dart:math';

import '../ps.dart';

final _known = <String, String>{}; // file -> 'ok:maker', or '' = nobody known

/// The app a program is inside of, else the program itself.
String signedPart(String f) => RegExp(r'^.*?\.app(?=/)').firstMatch(f)?[0] ?? f;

/// Reads the answer of "codesign -dvv" for several programs: file -> 'ok:maker' or ''.
Map<String, String> parseSigns(String t) {
  final out = <String, String>{};
  for (final b in t.split(RegExp(r'^Executable=', multiLine: true)).skip(1)) {
    final file = b.split('\n').first.trim(), who = [for (final m in RegExp(r'^Authority=(.+)$', multiLine: true).allMatches(b)) m[1]!.trim()];
    if (who.isEmpty) {
      out[file] = '';
    } else if (!who.first.startsWith('Developer ID') && who.contains('Apple Code Signing Certification Authority')) {
      out[file] = 'ok:Apple';
    } else if (who.first == 'Apple Mac OS Application Signing') {
      out[file] = 'ok:the App Store';
    } else if (who.first.startsWith('Developer ID Application')) {
      out[file] = 'ok:${who.first.replaceFirst(RegExp(r'^Developer ID Application: '), '').replaceFirst(RegExp(r' \([A-Z0-9]{10}\)$'), '')}';
    } else {
      out[file] = '';
    }
  }
  return out;
}

/// Where each of these files came from: 'ok:maker' or '' when it has no signature of a maker Apple knows.
Future<Map<String, String>> origins(Iterable<String> files) async {
  final ask = [for (final f in files.toSet()) if (f.startsWith('/') && !_known.containsKey(f)) f];
  final parts = <String>[];
  for (final f in ask) {
    // these places belong to macOS and nobody can write there
    if (RegExp(r'^/(System|bin|sbin|usr/(?!local/)|Library/Apple/|(private/)?var/db/com\.apple\.xpc\.roleaccountd\.staging/)').hasMatch(f)) {
      _known[f] = 'ok:Apple';
    } else {
      parts.add(f);
    }
  }
  for (var i = 0; i < parts.length; i += 40) {
    final some = parts.sublist(i, min(i + 40, parts.length));
    final names = {for (final f in some) signedPart(f)}.toList();
    final (_, out, err) = await run('/usr/bin/codesign', ['-dvv', ...names], timeout: const Duration(seconds: 60));
    final got = parseSigns('$out\n$err');
    for (final f in some) {
      String real(String s) {
        try {
          return File(s).resolveSymbolicLinksSync();
        } catch (_) {
          return s;
        }
      }

      final part = signedPart(f);
      _known[f] = got[f] ?? got[real(f)] ?? got.entries.where((e) => part != f && e.key.startsWith('$part/')).firstOrNull?.value ?? (f.startsWith('/opt/homebrew/') || f.startsWith('/usr/local/Cellar/') ? 'ok:Homebrew' : '');
      if (_known[f]!.isEmpty && (real(f).startsWith('/opt/homebrew/') || real(f).startsWith('/usr/local/Cellar/'))) _known[f] = 'ok:Homebrew';
    }
  }
  return {for (final f in files) f: _known[f] ?? ''};
}

