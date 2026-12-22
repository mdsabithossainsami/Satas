import 'dart:convert';
import 'dart:io';

import 'paths.dart';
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
  'Firefox': ['$configHome/mozilla/firefox', '$home/.mozilla/firefox', '$home/snap/firefox/common/.mozilla/firefox', '$home/.var/app/org.mozilla.firefox/.mozilla/firefox', '$home/.var/app/org.mozilla.firefox/config/mozilla/firefox'],
  'LibreWolf': ['$home/.librewolf', '$configHome/librewolf/librewolf', '$home/.var/app/io.gitlab.librewolf-community/.librewolf'],
  'Zen': ['$home/.zen', '$configHome/zen', '$home/.var/app/app.zen_browser.zen/.zen'],
  'Waterfox': ['$home/.waterfox', '$home/.var/app/net.waterfox.waterfox/.waterfox'],
};

/// The folder of a Firefox-like browser that holds its profiles, or null when it is another kind of browser.
String? foxRoot(String browser) => _foxRoots.containsKey(browser) ? _root(browser) : null;

String? _root(String browser) => browserRoots[browser]?.where((d) => Directory(d).existsSync()).firstOrNull;

/// Browsers that are on this PC (their switches are shown).
List<String> get browsersHere => [for (final b in browserRoots.keys) if (_root(b) != null) b];

/// Browsers Satas can read (their files on this PC; nothing is sent anywhere).
final browserRoots = <String, List<String>>{
  'Brave': ['$configHome/BraveSoftware/Brave-Browser', '$home/.var/app/com.brave.Browser/config/BraveSoftware/Brave-Browser', '$home/snap/brave/current/.config/BraveSoftware/Brave-Browser'],
  'Chrome': ['$configHome/google-chrome', '$home/.var/app/com.google.Chrome/config/google-chrome'],
  'Chromium': ['$configHome/chromium', '$home/snap/chromium/common/chromium', '$home/.var/app/org.chromium.Chromium/config/chromium'],
  'Edge': ['$configHome/microsoft-edge', '$home/.var/app/com.microsoft.Edge/config/microsoft-edge'],
  'Vivaldi': ['$configHome/vivaldi', '$home/.var/app/com.vivaldi.Vivaldi/config/vivaldi'],
  'Opera': ['$configHome/opera', '$home/snap/opera/current/.config/opera', '$home/.var/app/com.opera.Opera/config/opera'],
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
        s ^= File('${p.$3}/$f').lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}
    }
  }
  return s;
}

Iterable<(String, String, String)> _profiles(Set<String> enabled) sync* {
  for (final e in browserRoots.entries) {
    if (!enabled.contains(e.key)) continue;
    for (final root in e.value) {
      if (!Directory(root).existsSync()) continue;
      final List<Directory> l;
      try {
        l = Directory(root).listSync().whereType<Directory>().toList();
      } catch (_) {
        continue;
      }
      if (_foxRoots.containsKey(e.key)) {
        for (final d in l) {
          final last = d.path.split('.').last;
          if (File('${d.path}/places.sqlite').existsSync()) yield (e.key, last.startsWith('default') ? 'Default' : last, d.path);
        }
        continue;
      }
      if (e.key == 'Opera' && File('$root/Bookmarks').existsSync()) yield (e.key, 'Default', root);
      for (final d in l) {
        final name = baseName(d.path);
        if ((name == 'Default' || name.startsWith('Profile ')) && File('${d.path}/Bookmarks').existsSync()) yield (e.key, name, d.path);
      }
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
      final j = jsonDecode(File('${p.$3}/Bookmarks').readAsStringSync()) as Map;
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
      final prefs = jsonDecode(File('${p.$3}/Preferences').readAsStringSync()) as Map;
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
  final rows = sqliteRead('$dir/places.sqlite',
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

/// The profile folders of a Firefox-like browser, the one used last first.
List<String> foxProfiles(String browser) {
  final l = [for (final p in _profiles({browser})) p.$3];
  DateTime at(String d) {
    try {
      return File('$d/cookies.sqlite').lastModifiedSync();
    } catch (_) {
      return DateTime(0);
    }
  }

  return l..sort((a, b) => at(b).compareTo(at(a)));
}
