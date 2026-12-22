import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/browsers.dart';
import '../core/paths.dart' show has;
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/desktop_files.dart' show appById;
import '../win/ps.dart' show startApart;

int _stamp(List<String> e) => browserStamp(e.toSet());
(List<BrowserProfile>, int) _readAll(List<String> e) => (readBrowsers(e.toSet()), browserStamp(e.toSet()));

/// All your links: browser bookmarks and new-tab quick links, kept up to date live, plus the FMHY collection.
class LinksPage extends StatefulWidget {
  const LinksPage({super.key});
  @override
  State<LinksPage> createState() => _LinksPageState();
}

class _LinksPageState extends State<LinksPage> {
  List<BrowserProfile>? data;
  Timer? poll;
  int stamp = 0;
  String q = '';
  int view = 0; // 0 folders, 1 newest, 2 by site
  DateTime? updated;

  Set<String> get enabled => {for (final b in browserRoots.keys) if (Store.flagOf('br_$b', def: true)) b};

  @override
  void initState() {
    super.initState();
    _load();
    // Live: look every 12 s whether a browser changed its bookmarks or quick links.
    poll = Timer.periodic(const Duration(seconds: 12), (_) async {
      final e = enabled;
      final s = await compute(_stamp, e.toList());
      if (s != stamp) _load();
    });
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final e = enabled;
    final r = await compute(_readAll, e.toList());
    if (mounted) {
      setState(() {
        data = r.$1;
        stamp = r.$2;
        updated = DateTime.now();
      });
    }
  }

  void _open(BLink l) => PhoneApi.openLink(l.url);

  Future<void> _openIn(BLink l) async {
    final names = switch (l.browser) {
      'LibreWolf' => const ['librewolf', 'io.gitlab.librewolf-community'],
      'Firefox' => const ['firefox', 'firefox-esr', 'org.mozilla.firefox'],
      'Vivaldi' => const ['vivaldi-stable', 'vivaldi', 'com.vivaldi.Vivaldi'],
      'Brave' => const ['brave-browser', 'brave', 'com.brave.Browser'],
      'Chrome' => const ['google-chrome-stable', 'google-chrome', 'com.google.Chrome'],
      'Chromium' => const ['chromium', 'chromium-browser', 'org.chromium.Chromium'],
      'Opera' => const ['opera', 'com.opera.Opera'],
      'Edge' => const ['microsoft-edge-stable', 'microsoft-edge', 'com.microsoft.Edge'],
      _ => const <String>[],
    };
    if (l.url.startsWith('http://') || l.url.startsWith('https://')) {
      for (final n in names) {
        if (!n.contains('.') && has(n)) {
          if (await startApart(n, [l.url])) return;
        } else if (n.contains('.') && has('flatpak') && appById(n) != null) {
          if (await startApart('flatpak', ['run', n, l.url])) return;
        }
      }
    }
    _open(l);
  }

  static String host(String url) => Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url;

  @override
  Widget build(BuildContext context) {
    final all = [for (final p in data ?? <BrowserProfile>[]) ...p.bookmarks];
    final quick = [for (final p in data ?? <BrowserProfile>[]) ...p.quick];
    final ql = q.toLowerCase();
    bool hit(BLink l) => ql.isEmpty || l.title.toLowerCase().contains(ql) || l.url.toLowerCase().contains(ql) || l.folder.toLowerCase().contains(ql);
    final shown = all.where(hit).toList();
    return GlassPage(
      title: 'Browser links',
      back: true,
      subtitle: data == null ? 'Reading your browsers…' : '${all.length} bookmarks • ${quick.length} quick links • live',
      actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Read again')],
      children: [
        TextField(
          decoration: const InputDecoration(hintText: 'Search all bookmarks and quick links', prefixIcon: Icon(Icons.search_rounded)),
          onChanged: (v) => setState(() => q = v),
        ),
        if (quick.where(hit).isNotEmpty)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(Icons.bolt_rounded, AppColors.amber, 'Quick links', subtitle: 'The shortcuts on your browser\'s new tab page'),
              const SizedBox(height: 12),
              TileGrid([for (final l in quick.where(hit)) TileItem(Icons.public_rounded, AppColors.amber, l.title.isEmpty ? host(l.url) : l.title, '${host(l.url)} • ${l.browser}', () => _openIn(l))], minWidth: 220),
            ]),
          ),
        Segmented(options: const ['Folders', 'Newest', 'By site'], selected: view, onChanged: (i) => setState(() => view = i)),
        if (data == null) const Loader(busy: true),
        if (data != null && all.isEmpty)
          const EmptyHint(Icons.bookmark_border_rounded, 'No bookmarks found', 'Satas reads Brave, Chrome, Edge, Vivaldi, Opera, LibreWolf, Firefox and Zen on this PC. Turn them on below.'),
        if (shown.isNotEmpty) ...switch (view) {
          0 => _folders(shown),
          1 => [_list('Newest first', (shown.where((l) => l.added != null).toList()..sort((a, b) => b.added!.compareTo(a.added!))).take(60).toList())],
          _ => _sites(shown),
        },
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.tune_rounded, AppColors.violet, 'Browsers to read', subtitle: 'Only read from this PC, never sent anywhere. Last update ${updated == null ? '—' : TimeOfDay.fromDateTime(updated!).format(context)}'),
            for (final b in browsersHere)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: Store.flagOf('br_$b', def: true),
                title: Text(b),
                subtitle: Text(data?.where((p) => p.browser == b).map((p) => '${p.profile}: ${p.bookmarks.length} bookmarks').join(' • ') ?? '', style: T.sub),
                onChanged: (v) {
                  Store.setFlag('br_$b', v);
                  _load();
                },
              ),
          ]),
        ),
        if (all.isNotEmpty)
          SummaryCard(numbers: [
            ('Bookmarks', '${all.length}'),
            ('Different sites', '${{for (final l in all) host(l.url)}.length}'),
            ('Folders', '${{for (final l in all) '${l.browser}${l.folder}'}.length}'),
            ('Saved twice', '${all.length - {for (final l in all) l.url}.length}'),
          ]),
      ],
    );
  }

  List<Widget> _folders(List<BLink> l) {
    final m = <String, List<BLink>>{};
    for (final x in l) {
      (m['${x.browser} › ${x.folder}'] ??= []).add(x);
    }
    return [
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final e in m.entries)
            ExpansionTile(
              initiallyExpanded: q.isNotEmpty || m.length < 4,
              leading: IconBadge(Icons.folder_rounded, AppColors.cyan, size: 34),
              title: Text(e.key, style: T.title),
              subtitle: Text('${e.value.length} links', style: T.sub),
              children: [for (final x in e.value) _tile(x)],
            ),
        ]),
      ),
    ];
  }

  List<Widget> _sites(List<BLink> l) {
    final m = <String, List<BLink>>{};
    for (final x in l) {
      (m[host(x.url)] ??= []).add(x);
    }
    final sorted = m.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    return [
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final e in sorted.take(80))
            ExpansionTile(
              leading: IconBadge(Icons.language_rounded, AppColors.green, size: 34),
              title: Text(e.key, style: T.title),
              subtitle: Text('${e.value.length} links', style: T.sub),
              children: [for (final x in e.value) _tile(x)],
            ),
        ]),
      ),
    ];
  }

  Widget _list(String title, List<BLink> l) => Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [for (final x in l) _tile(x, showFolder: true)]),
      );

  Widget _tile(BLink x, {bool showFolder = false}) => ListTile(
        dense: true,
        leading: CircleAvatar(radius: 14, backgroundColor: AppColors.cyan.withValues(alpha: 0.18), child: Text(host(x.url).isEmpty ? '?' : host(x.url)[0].toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
        title: Text(x.title.isEmpty ? x.url : x.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(showFolder ? '${x.folder} • ${host(x.url)}' : x.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
        trailing: IconButton(icon: const Icon(Icons.copy_rounded, size: 18), tooltip: 'Copy link', onPressed: () => copyText(context, x.url, 'Link copied')),
        onTap: () => _openIn(x),
      );
}
