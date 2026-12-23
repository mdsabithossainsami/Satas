// Reads the open FMHY list (github.com/fmhy/edit) into sections and links.
// Pure Dart: `dart run tool/fmhy_build.dart <folder with .md files>` makes the built-in copy, the app uses it to update.

import 'dart:convert';
import 'dart:io';

import 'fmhy_extra.dart';
import 'paths.dart';

class FmhyPage {
  final String id, name, icon, about;
  final int color;
  final bool own; // Satas' own list, not on fmhy.net
  const FmhyPage(this.id, this.name, this.icon, this.color, this.about, {this.own = false});
}

/// The site's own categories, with films first. Its pirate movie, torrent and cracked-app pages are not part of Satas:
/// the film category is Satas' own list of free and legal places.
const fmhyPages = [
  FmhyPage('free-video', 'Movies & TV', 'movie', 0, 'Free and legal: films, series, documentaries, anime, live', own: true),
  FmhyPage('privacy', 'Adblock & privacy', 'shield', 5, 'Ad blockers, DNS, antivirus, VPN tools'),
  FmhyPage('ai', 'AI', 'ai', 3, 'Chatbots, image, video and voice AI'),
  FmhyPage('educational', 'Learning', 'school', 6, 'Courses, science, languages, exams'),
  FmhyPage('mobile', 'Android & iPhone', 'phone', 7, 'Open-source apps, customising, tools'),
  FmhyPage('file-tools', 'File tools', 'folder', 10, 'Converters, PDF, transfer, cloud'),
  FmhyPage('internet-tools', 'Internet tools', 'social', 12, 'Search, email, browser add-ons, OSINT'),
  FmhyPage('image-tools', 'Image tools', 'image', 9, 'Editors, upscale, icons, 3D'),
  FmhyPage('video-tools', 'Video tools', 'movie', 0, 'Editors, players, recording'),
  FmhyPage('audio', 'Audio tools', 'music', 2, 'Players, editors, radio, lyrics'),
  FmhyPage('text-tools', 'Text tools', 'pen', 4, 'Notes, office, translate, fonts'),
  FmhyPage('system-tools', 'Computer tools', 'tool', 11, 'Windows, hardware, themes'),
  FmhyPage('developer-tools', 'Developer', 'code', 8, 'Code editors, hosting, cyber tools'),
  FmhyPage('gaming-tools', 'Gaming tools', 'game', 1, 'Launchers, mods, maps, tracking'),
  FmhyPage('social-media-tools', 'Social tools', 'social', 14, 'Discord, Reddit, YouTube, Telegram'),
  FmhyPage('linux-macos', 'Linux & Mac', 'code', 13, 'Distros, apps, terminal'),
  FmhyPage('reading', 'Reading', 'book', 6, 'Public-domain books, readers, reviews'),
  FmhyPage('misc', 'Everyday & fun', 'star', 2, 'News, travel, health, jobs, fun sites'),
];

class FmhyLink {
  final String name, url, about;
  final bool star;
  const FmhyLink(this.name, this.url, this.about, this.star);
  List<Object> toJson() => [name, url, about, if (star) 1];
  static FmhyLink of(Object? o) {
    final l = o as List;
    return FmhyLink('${l[0]}', '${l[1]}', '${l[2]}', l.length > 3);
  }
}

class FmhySection {
  final String name;
  final List<FmhyLink> links;
  FmhySection(this.name, this.links);
  Map<String, Object> toJson() => {'n': name, 'l': [for (final l in links) l.toJson()]};
  static FmhySection of(Object? o) {
    final m = o as Map;
    return FmhySection('${m['n']}', [for (final l in m['l'] as List) FmhyLink.of(l)]);
  }
}

final _skipSection = RegExp(
  r'captcha|modded|torrent|ripping|downloaders?$|downloading|download sites|download images|video download|activation|drm|redirect bypass|paywall|premium only|untouched apks|'
  r'patchers|ipas|sideload|jailbreak|telegram channels|telegram bots|telegram file|streaming|anime|live tv|documentaries|leaked|calibre|pdf search|'
  r'textbook|stem resources|academic|comics$|manga$|magazines|newspapers|light novels|audiobooks|^ebooks$|youtube music|youtube apps|multiplayer fixes|homebrew|porn|sexual|4chan|physical media|windows isos|spotify|android reading|programming books|history books|special interest|visual media|^courses$',
  caseSensitive: false,
);
final _keepSection = RegExp(r'^public domain$|^ebook readers$|^browser ebook readers$|^e-reader tools$|^live cameras$', caseSensitive: false);
final _skipLine = RegExp(
  r'crack|pirat|torrent|warez|nulled|modded|sci-?hub|libgen|anna.?s archive|z-?lib|keygen|activator|nsfw|porn|hentai|rutracker|deezer|rip(per|s)?\b|unlocker|\bddl\b|paywall|\bapk ?mod|revanced|debrid|jailbreak|ascendara|anker ?games|kryo\.to|kryoto|hydra ?launcher|steamrip|fitgirl|dodi-?repack',
  caseSensitive: false,
);
final _link = RegExp(r'\[([^\]]+)\]\((https?://[^)\s]+)\)');

String _plain(String s) => s
    .replaceAllMapped(_link, (m) => m.group(1)!)
    .replaceAll(RegExp(r'[*`⭐🌐↪️⁠​️►▷]', unicode: true), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<FmhySection> parseFmhy(String md) {
  final out = <FmhySection>[];
  var skipMain = false, skip = false;
  FmhySection? cur;
  for (final raw in md.split('\n')) {
    final line = raw.trim();
    final h = RegExp(r'^(#{1,3}) +(.*)$').firstMatch(line);
    if (h != null) {
      final name = _plain(h.group(2)!);
      final top = h.group(1)!.length == 1;
      final bad = _skipSection.hasMatch(name);
      if (top) {
        skipMain = bad;
      }
      skip = !_keepSection.hasMatch(name) && (bad || (!top && skipMain));
      cur = null;
      if (!skip && !h.group(2)!.contains('](')) out.add(cur = FmhySection(name, []));
      continue;
    }
    if (skip || cur == null || !line.startsWith('* ') || line.contains('↪') || line.contains('**Note**') || _skipLine.hasMatch(line)) continue;
    final m = _link.firstMatch(line);
    if (m == null) continue;
    final url = m.group(2)!;
    if (url.contains('reddit.com/r/FREEMEDIAHECKYEAH') || url.contains('github.com/fmhy/')) continue;
    final before = _plain(line.substring(1, m.start)).replaceAll(RegExp(r'[-–:/ ]+$'), '');
    // the description is the text after " - ", without the extra links behind it
    final dash = line.indexOf(' - ', before.isEmpty ? m.end : 0);
    var about = dash < 0 ? '' : line.substring(dash + 3);
    if (before.isNotEmpty) about = about.split(' / ').map(_plain).join(', ');
    about = _plain(about.split(RegExp(r' / (?=\[|\*\*)')).first);
    final name = before.isNotEmpty ? before : _plain(m.group(1)!);
    if (name.isEmpty) continue;
    cur.links.add(FmhyLink(name.length > 70 ? '${name.substring(0, 68)}…' : name, url, about.length > 140 ? '${about.substring(0, 138)}…' : about, line.contains('⭐')));
  }
  out.removeWhere((s) => s.links.isEmpty);
  return out;
}

String fmhyUrl(String id) => 'https://raw.githubusercontent.com/fmhy/edit/main/docs/$id.md';

/// The copy of a list that was downloaded last (the app falls back to its built-in copy).
Directory get fmhyDir => Directory('${dataDir.path}/fmhy');
File fmhyFile(String id) => File('${fmhyDir.path}/$id.json');

/// Adds Satas' own finds to a list, without the ones that are on it already.
List<FmhySection> withMore(String id, List<FmhySection> l) {
  String key(String u) => u.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceAll(RegExp(r'/+$'), '').toLowerCase();
  final have = {for (final s in l) for (final x in s.links) key(x.url)};
  final names = {for (final s in l) for (final x in s.links) x.name.toLowerCase()};
  final more = [for (final x in moreLinks[id] ?? const <FmhyLink>[]) if (!have.contains(key(x.url)) && !names.contains(x.name.toLowerCase())) x];
  return more.isEmpty ? l : [FmhySection('Picked by Satas', more), ...l];
}

/// Gets the newest list from the FMHY project on GitHub and keeps it.
Future<List<FmhySection>> downloadFmhy(String id) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final r = await (await c.getUrl(Uri.parse(fmhyUrl(id)))).close().timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('The list is not reachable (${r.statusCode})');
    final s = parseFmhy(await r.transform(utf8.decoder).join().timeout(const Duration(seconds: 30)));
    if (s.isEmpty) throw Exception('The list was empty');
    if (!fmhyDir.existsSync()) fmhyDir.createSync(recursive: true);
    await fmhyFile(id).writeAsString(jsonEncode([for (final x in s) x.toJson()]));
    return s;
  } finally {
    c.close(force: true);
  }
}
