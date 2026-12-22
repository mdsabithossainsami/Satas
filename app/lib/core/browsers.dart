import 'dart:convert';
import 'dart:io';

import 'sqlite_read.dart';

/// A link from a browser: a bookmark or a new-tab quick link.
class BLink {
  final String title, url, folder, browser;
  final DateTime? added;
  BLink(this.title, this.url, this.folder, this.browser, this.added);
}

class BrowserProfile {
  final String browser, profile, dir;
  final List<BLink> bookmarks, quick;
  BrowserProfile(this.browser, this.profile, this.dir, this.bookmarks, this.quick);
  String get label => profile == 'Default' ? browser : '$browser • $profile';
}

/// Firefox and its relatives keep everything in one database per profile.
final _foxRoots = {
  'Firefox': r'Mozilla\Firefox\Profiles',
  'LibreWolf': r'librewolf\Profiles',
  'Zen': r'zen\Profiles',
  'Waterfox': r'Waterfox\Profiles',
};

String? foxRoot(String browser) => _foxRoots[browser];

/// Browsers that are on this PC (their switches are shown).
List<String> get browsersHere {
  final local = Platform.environment['LOCALAPPDATA'] ?? '', roam = Platform.environment['APPDATA'] ?? '';
  return [
    for (final b in browserRoots.entries)
      if (Directory(_foxRoots.containsKey(b.key) || b.key == 'Opera' ? '$roam\\${b.value}' : '$local\\${b.value}').existsSync()) b.key,
  ];
}

/// Browsers Satas can read (their files on this PC; nothing is sent anywhere).
final browserRoots = {
  'Brave': r'BraveSoftware\Brave-Browser\User Data',
  'Chrome': r'Google\Chrome\User Data',
  'Edge': r'Microsoft\Edge\User Data',
  'Vivaldi': r'Vivaldi\User Data',
  'Opera': r'Opera Software\Opera Stable',
  ..._foxRoots,
};

DateTime? _chromeTime(dynamic v) {
  final us = int.tryParse('${v ?? ''}');
  if (us == null || us == 0) return null;
  return DateTime.fromMicrosecondsSinceEpoch(us - 11644473600000000);
}

/// Last-change stamp of all bookmark files: when it changes, read again.
int browserStamp(Set<String> enabled) {
  var s = 0;
  for (final p in _profiles(enabled)) {
    for (final f in _foxRoots.containsKey(p.$1) ? const ['places.sqlite', 'places.sqlite-wal'] : const ['Bookmarks', 'Preferences']) {
      try {
        s ^= File('${p.$3}\\$f').lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}
    }
  }
  return s;
}

Iterable<(String, String, String)> _profiles(Set<String> enabled) sync* {
  final local = Platform.environment['LOCALAPPDATA'] ?? '', roam = Platform.environment['APPDATA'] ?? '';
  for (final b in browserRoots.entries) {
    if (!enabled.contains(b.key)) continue;
    if (_foxRoots.containsKey(b.key)) {
      final root = Directory('$roam\\${b.value}');
      if (!root.existsSync()) continue;
      for (final d in root.listSync().whereType<Directory>()) {
        if (File('${d.path}\\places.sqlite').existsSync()) yield (b.key, d.path.split('.').last.startsWith('default') ? 'Default' : d.path.split('.').last, d.path);
      }
      continue;
    }
    if (b.key == 'Opera') {
      for (final p in ['$roam\\${b.value}', '$roam\\${b.value}\\Default']) {
        if (File('$p\\Bookmarks').existsSync()) yield (b.key, 'Default', p);
      }
      continue;
    }
    final root = Directory('$local\\${b.value}');
    if (!root.existsSync()) continue;
    for (final d in root.listSync().whereType<Directory>()) {
      final name = d.path.split('\\').last;
      if ((name == 'Default' || name.startsWith('Profile ')) && File('${d.path}\\Bookmarks').existsSync()) yield (b.key, name, d.path);
    }
  }
}

List<BrowserProfile> readBrowsers(Set<String> enabled) {
  final out = <BrowserProfile>[];
  for (final p in _profiles(enabled)) {
    final marks = <BLink>[];
    final quick = <BLink>[];
    if (_foxRoots.containsKey(p.$1)) {
      try {
        _fox(p.$1, p.$3, marks);
      } catch (_) {}
      if (marks.isNotEmpty) out.add(BrowserProfile(p.$1, p.$2, p.$3, marks, quick));
      continue;
    }
    try {
      final j = jsonDecode(File('${p.$3}\\Bookmarks').readAsStringSync()) as Map;
      void walk(Map n, String folder) {
        if (n['type'] == 'url') {
          marks.add(BLink('${n['name']}', '${n['url']}', folder, p.$1, _chromeTime(n['date_added'])));
        } else {
          final name = '${n['name'] ?? ''}';
          final f = folder.isEmpty ? name : '$folder / $name';
          for (final c in (n['children'] as List? ?? [])) {
            if (c is Map) walk(c, f);
          }
        }
      }

      final roots = j['roots'] as Map;
      for (final r in roots.entries) {
        if (r.value is Map) {
          final m = r.value as Map;
          final top = switch (r.key) { 'bookmark_bar' => 'Bookmarks bar', 'other' => 'Other bookmarks', 'synced' => 'Mobile bookmarks', _ => '${m['name']}' };
          for (final c in (m['children'] as List? ?? [])) {
            if (c is Map) walk(c, top);
          }
        }
      }
    } catch (_) {}
    try {
      final prefs = jsonDecode(File('${p.$3}\\Preferences').readAsStringSync()) as Map;
      final list = (prefs['custom_links'] as Map?)?['list'] as List? ?? [];
      for (final l in list) {
        if (l is Map && l['url'] != null) quick.add(BLink('${l['title']}', '${l['url']}', 'Quick links', p.$1, null));
      }
    } catch (_) {}
    out.add(BrowserProfile(p.$1, p.$2, p.$3, marks, quick));
  }
  return out;
}

/// Bookmarks of a Firefox-like browser. Folder names come from walking up the tree.
void _fox(String browser, String dir, List<BLink> out) {
  final rows = sqliteRead('$dir\\places.sqlite',
      'SELECT b.id, b.parent, b.type, b.title, p.url, b.dateAdded, b.guid FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id = b.fk ORDER BY b.parent, b.position');
  const names = {'toolbar_____': 'Bookmarks toolbar', 'menu________': 'Bookmarks menu', 'unfiled_____': 'Other bookmarks', 'mobile______': 'Mobile bookmarks'};
  final folders = {for (final r in rows) if (r[2] == '2') r[0]: (r[1], names[r[6]] ?? r[3] ?? '', r[6])};
  String? path(String? id) {
    final parts = <String>[];
    for (var i = 0; i < 20 && folders[id] != null; i++) {
      final f = folders[id]!;
      if (f.$3 == 'tags________') return null; // tags repeat the same links
      if (f.$3 == 'root________') break;
      parts.insert(0, f.$2);
      id = f.$1;
    }
    return parts.join(' / ');
  }

  for (final r in rows) {
    final url = r[4] ?? '';
    if (r[2] != '1' || !url.startsWith('http')) continue;
    final f = path(r[1]);
    if (f == null) continue;
    final us = int.tryParse(r[5] ?? '');
    out.add(BLink(r[3] ?? '', url, f, browser, us == null ? null : DateTime.fromMicrosecondsSinceEpoch(us)));
  }
}
