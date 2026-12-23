import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/bookmarks.dart';
import '../core/browsers.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'fmhy_page.dart';
import 'links_page.dart';
import 'tools/common.dart' show glassInput, confirmDelete;

// ---------------------------------------------------------------- shared state

/// Bookmarks kept in the encrypted settings (key "bookmarks"), shared by the Activity card and the page.
class Bookmarks {
  static BmData data = BmData.empty();
  static bool _loaded = false;
  static final changes = ValueNotifier<int>(0);

  /// Site check progress: null when not checking, else [done, total].
  static final progress = ValueNotifier<List<int>?>(null);
  static bool _stop = false;

  static Set<String> get _on => {for (final b in browserRoots.keys) if (Store.flagOf('br_$b', def: true)) b};

  /// The bookmarks of the browsers on this Mac, into Explore (by guessed category). Returns [added, already there].
  static Future<List<int>> importBrowsers({bool again = false}) async {
    final on = _on.toList();
    final raw = await compute(_rawBrowsers, on);
    return data.importLinks(raw, again: again);
  }

  static Timer? _sync;
  static int _stamp = 0;
  static DateTime? synced;
  static bool get autoSync => Store.flagOf('bm_browser_sync', def: true);

  /// Looks every 20 seconds whether a browser has a new bookmark. Nothing leaves the Mac.
  static void startSync() {
    _sync ??= Timer.periodic(const Duration(seconds: 20), (_) => syncNow());
    syncNow();
  }

  static bool _syncing = false;
  static Future<int> syncNow({bool force = false}) async {
    if (_syncing || (!autoSync && !force)) return 0;
    _syncing = true;
    try {
      final s = await compute(_browserStamp, _on.toList());
      if (s == _stamp && !force) return 0;
      final n = (await importBrowsers())[0];
      _stamp = s;
      synced = DateTime.now();
      n > 0 ? await save() : changes.value++;
      return n;
    } catch (_) {
      return 0;
    } finally {
      _syncing = false;
    }
  }

  static Future<BmData> load() async {
    if (!_loaded) {
      data = BmData.fromJson(await Store.json('bookmarks'));
      if (Store.get('bookmarks') == null) {
        // the first start: the starting categories, still empty
        for (final s in defaultCats) {
          data.catFor(s.key);
        }
      }
      auto = await Store.flag('bm_auto', def: true);
      _loaded = true;
      // fmhy.net has its own place now, so it leaves the movie list
      for (final l in data.links.where((l) => l.host == 'fmhy.net' && data.cat(l.cat)?.key == 'movies').toList()) {
        l.cat = data.catFor('tools').id;
      }
      changes.value++;
      startSync(); // new browser bookmarks come in by themselves
    }
    return data;
  }

  static Future<void> save() async {
    changes.value++;
    await Store.setJson('bookmarks', data.toJson());
  }

  /// Weekly check by itself, so dead links can leave the list. Can be turned off.
  static bool auto = true;
  static Future<void> setAuto(bool v) async {
    auto = v;
    changes.value++;
    await Store.setFlag('bm_auto', v);
  }

  static Future<void> autoCheck() async {
    await load();
    if (auto && data.links.isNotEmpty && nowSec() - (data.lastCheck ?? 0) > 7 * 86400) await check();
  }

  static bool get checking => progress.value != null;
  static void stop() => _stop = true;

  /// Checks [list] (all links if null). Keeps going if you leave the page.
  static Future<void> check([List<Bm>? list]) async {
    if (checking) return;
    final todo = (list ?? data.links).toList();
    if (todo.isEmpty) return;
    try {
      await InternetAddress.lookup('example.com').timeout(const Duration(seconds: 6));
    } catch (_) {
      return; // the phone is offline: the sites are not to blame
    }
    _stop = false;
    var done = 0;
    progress.value = [0, todo.length];
    await checkMany(todo, (l, r) {
      if (r.msg != 'No internet') l.record(r);
      done++;
      progress.value = [done, todo.length];
      if (done % 25 == 0) save();
    }, keepGoing: () => !_stop);
    if (list == null || list.length > 3) data.lastCheck = nowSec();
    // if almost everything fails it is this network, not the sites
    if (todo.length < 4 || todo.where((l) => l.last?.works ?? false).length * 3 > todo.length) data.dropDead();
    progress.value = null;
    await save();
  }
}

int _browserStamp(List<String> on) => browserStamp(on.toSet());
List<RawBm> _rawBrowsers(List<String> on) => [
      for (final p in readBrowsers(on.toSet()))
        for (final b in p.bookmarks)
          if (b.url.startsWith('http')) RawBm(b.url, b.title, b.folder, b.added == null ? null : b.added!.millisecondsSinceEpoch ~/ 1000),
    ];

// ---------------------------------------------------------------- look helpers

const bmIcons = <String, IconData>{
  'movie': Icons.movie_rounded,
  'tv': Icons.live_tv_rounded,
  'anime': Icons.animation_rounded,
  'ai': Icons.auto_awesome_rounded,
  'pen': Icons.edit_note_rounded,
  'shield': Icons.security_rounded,
  'school': Icons.school_rounded,
  'gov': Icons.account_balance_rounded,
  'plane': Icons.flight_takeoff_rounded,
  'cart': Icons.shopping_bag_rounded,
  'share': Icons.swap_horiz_rounded,
  'tool': Icons.handyman_rounded,
  'social': Icons.public_rounded,
  'lan': Icons.router_rounded,
  'star': Icons.star_rounded,
  'folder': Icons.folder_rounded,
  'game': Icons.sports_esports_rounded,
  'music': Icons.music_note_rounded,
  'news': Icons.newspaper_rounded,
  'work': Icons.work_rounded,
  'heart': Icons.favorite_rounded,
  'code': Icons.code_rounded,
  'book': Icons.menu_book_rounded,
  'cloud': Icons.cloud_rounded,
  'phone': Icons.smartphone_rounded,
  'image': Icons.image_rounded,
};
const bmColors = <Color>[
  Color(0xFFFF6B8B), Color(0xFFFF9F5A), Color(0xFFB78CFF), Color(0xFF4FD1FF), Color(0xFF6C8CFF), Color(0xFF3EE6A8),
  Color(0xFFFFC857), Color(0xFF5AD1B0), Color(0xFF8FB8FF), Color(0xFFFF8FC7), Color(0xFF7FE0FF), Color(0xFFC9D36B),
  Color(0xFF9AA8C7), Color(0xFF67C3A0), Color(0xFFE0B0FF),
];
IconData catIcon(BmCat c) => bmIcons[c.icon] ?? Icons.star_rounded;
Color catColor(BmCat c) => bmColors[c.color % bmColors.length];

Color stateColor(BmCheck? c) => switch (c?.state) {
      'up' => AppColors.green,
      'warn' => AppColors.amber,
      'moved' => AppColors.cyan,
      'down' => AppColors.red,
      _ => AppColors.faint,
    };

String ago(int sec) {
  final d = nowSec() - sec;
  if (d < 60) return 'just now';
  if (d < 3600) return '${d ~/ 60} min ago';
  if (d < 86400) return '${d ~/ 3600} h ago';
  if (d < 60 * 86400) return '${d ~/ 86400} d ago';
  if (d < 730 * 86400) return '${d ~/ (30 * 86400)} months ago';
  return '${d ~/ (365 * 86400)} years ago';
}

/// Share of checks where the site worked, e.g. "92% up" (needs 2+ checks).
String uptimeOf(Bm l) => l.hist.length < 2 ? '' : ' · ${(l.hist.where((h) => h[1] <= 2).length * 100 / l.hist.length).round()}% up';

String statusLine(Bm l) {
  final c = l.last;
  if (c == null) return 'Not checked yet';
  final when = '${ago(c.at)}${uptimeOf(l)}';
  return switch (c.state) {
    'up' => '${c.msg == 'Working' ? 'Working' : c.msg}${c.ms != null ? ' · ${c.ms} ms' : ''} · $when',
    'moved' => '${c.msg} · $when',
    'warn' => '${c.msg} · $when',
    _ => '${c.msg} · $when${l.lastUp != null ? ' · worked ${ago(l.lastUp!)}' : ''}',
  };
}

Future<void> openBookmark(BuildContext context, Bm l) async {
  HapticFeedback.selectionClick();
  final ok = await PhoneApi.openLink(l.url);
  if (!ok && context.mounted) toast(context, 'No app on this Mac can open this link');
}

/// Small letter tile with a status dot.
class _LinkTile extends StatelessWidget {
  final Bm l;
  final Color tint;
  const _LinkTile(this.l, this.tint);
  @override
  Widget build(BuildContext context) {
    final h = l.host;
    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rad(12)),
            color: tint.withValues(alpha: 0.14),
            border: Border.all(color: tint.withValues(alpha: 0.3)),
          ),
          child: Text(h.isEmpty ? '?' : h.characters.first.toUpperCase(), style: T.title.copyWith(color: tint)),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            width: 13,
            height: 13,
            decoration: BoxDecoration(
              color: stateColor(l.last),
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.bg0, width: 2),
            ),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- small helpers

/// Working sites first, not checked next, offline last. Keeps your own order inside each group.
List<Bm> bmSorted(Iterable<Bm> l) {
  int r(Bm b) => b.last == null ? 1 : b.last!.works ? 0 : 2;
  final x = l.indexed.toList()..sort((a, b) => r(a.$2) != r(b.$2) ? r(a.$2) - r(b.$2) : a.$1 - b.$1);
  return [for (final e in x) e.$2];
}

String _countLine(List<Bm> all) {
  final up = all.where((l) => l.last?.state == 'up' || l.last?.state == 'warn').length;
  final moved = all.where((l) => l.last?.state == 'moved').length;
  final down = all.where((l) => l.last?.state == 'down').length;
  return [
    '${all.length} link${all.length == 1 ? '' : 's'}',
    if (all.any((l) => l.last != null)) '$up working',
    if (moved > 0) '$moved moved',
    if (down > 0) '$down down',
  ].join(' · ');
}

// ---------------------------------------------------------------- Explore tab

/// The Explore tab: your bookmarks, one tile per category.
class BookmarksExplore extends StatefulWidget {
  const BookmarksExplore({super.key});
  @override
  State<BookmarksExplore> createState() => _BookmarksExploreState();
}

class _BookmarksExploreState extends State<BookmarksExplore> with _BmPageMixin<BookmarksExplore>, PartsAware<BookmarksExplore> {
  @override
  void initState() {
    super.initState();
    Bookmarks.autoCheck();
  }

  @override
  Widget build(BuildContext context) {
    final p = Bookmarks.progress.value;
    final rest = d.cats;
    return GlassPage(
      title: 'Explore',
      parts: 'Explore',
      subtitle: 'Your sites, sorted by category',
      actions: [
        IconButton(
          tooltip: 'Search all links',
          onPressed: () => SubPage.open(context, const BookmarksPage()),
          icon: const Icon(Icons.search_rounded, color: AppColors.text),
        ),
        IconButton(tooltip: 'Add a link', onPressed: () => _editLink(), icon: const Icon(Icons.add_link_rounded, color: AppColors.text)),
        _binButton(),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, color: AppColors.text),
          onSelected: _menu,
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'all', child: ListTile(leading: Icon(Icons.list_rounded), title: Text('All links in one list'))),
            PopupMenuItem(value: 'import', child: ListTile(leading: Icon(Icons.file_open_rounded), title: Text('Import from browser'))),
                        PopupMenuItem(value: 'cats', child: ListTile(leading: Icon(Icons.category_rounded), title: Text('Edit categories'))),
          ],
        ),
      ],
      children: [
        if (d.links.isNotEmpty) Part('Site check', _summary(p, d.links)),
        const Part('Free sites (FMHY)', FmhyBar()),
        Part('Browser links', Glass(
          tint: AppColors.cyan,
          onTap: () => SubPage.open(context, const LinksPage()),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(children: [
            IconBadge(Icons.bookmarks_rounded, AppColors.blue, size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Browser links', style: T.title),
                Text(Bookmarks.autoSync && browsersHere.isNotEmpty ? 'New bookmarks from ${browsersHere.join(', ')} come in by themselves' : 'All bookmarks and quick links of your browsers', style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            GlassButton('Update now', icon: Icons.sync_rounded, primary: false, onPressed: () async {
              final n = await Bookmarks.syncNow(force: true);
              if (context.mounted) toast(context, n == 0 ? 'Nothing new in your browsers' : 'Added $n new link${n == 1 ? '' : 's'}');
            }),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
          ]),
        )),
        if (d.links.isEmpty) Part('Bring your links in', _emptyHint()),
        ...[
          Part('Categories', SectionLabel('Categories',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton.icon(onPressed: () => SubPage.open(context, const CategoriesPage()), icon: const Icon(Icons.edit_rounded, size: 16), label: const Text('Add, edit or delete')),
                TextButton.icon(onPressed: () => SubPage.open(context, const BookmarksPage()), icon: const Icon(Icons.list_rounded, size: 16), label: const Text('All links')),
              ]))),
          for (var i = 0; i < rest.length; i += 2)
            Part('Categories', IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _catTile(rest[i])),
                const SizedBox(width: 12),
                Expanded(child: i + 1 < rest.length ? _catTile(rest[i + 1]) : const SizedBox()),
              ]),
            )),
        ],
      ],
    );
  }

  void _openCat(BmCat c) => SubPage.open(context, BookmarksPage(catId: c.id));

  Widget _catTile(BmCat c) {
    final all = d.linksOf(c.id);
    final col = catColor(c);
    final checked = all.where((l) => l.last != null).toList();
    final ok = checked.where((l) => l.last!.works).length;
    return Glass(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      onTap: () => _openCat(c),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBadge(catIcon(c), col, size: 40),
          const Spacer(),
          Text('${all.length}', style: T.num.copyWith(color: col)),
        ]),
        const SizedBox(height: 12),
        Text(c.name, style: T.title.copyWith(fontSize: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
        const Spacer(),
        const SizedBox(height: 8),
        if (checked.isEmpty)
          Text(all.isEmpty ? 'Empty' : 'Not checked yet', style: T.small)
        else ...[
          Text(ok == checked.length ? 'All working' : '${checked.length - ok} not working', 
              style: T.small.copyWith(color: ok == checked.length ? AppColors.green : AppColors.red)),
          const SizedBox(height: 6),
          GlassBar(ok / checked.length, colors: [AppColors.green, col], height: 6),
        ],
      ]),
    );
  }
}

/// All categories in one list: add, rename, change the icon, delete, bring back and move.
class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key});
  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> with _BmPageMixin<CategoriesPage> {
  @override
  Widget build(BuildContext context) {
    final missing = defaultCats.where((s) => !d.cats.any((c) => c.key == s.key)).toList();
    return GlassPage(
      back: true,
      title: 'Edit categories',
      subtitle: 'Add, rename, move or delete any of them',
      actions: [
        _binButton(),
        Padding(padding: const EdgeInsets.only(right: 6), child: GlassButton('New category', icon: Icons.add_rounded, onPressed: () => _editCat())),
      ],
      children: [
        if (d.cats.isEmpty) const EmptyHint(Icons.category_rounded, 'No categories', 'Make your own with the button at the top, or bring one back below.'),
        if (d.cats.isNotEmpty)
          Glass(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: d.cats.length,
              onReorderItem: (a, b) {
                d.cats.insert(b, d.cats.removeAt(a));
                _save();
              },
              proxyDecorator: (child, _, _) => Material(type: MaterialType.transparency, child: child),
              itemBuilder: (_, i) {
                final c = d.cats[i], n = d.linksOf(c.id).length;
                return Material(
                  key: ValueKey(c.id),
                  type: MaterialType.transparency,
                  child: SizedBox(
                    height: 56,
                    child: Row(children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: const MouseRegion(cursor: SystemMouseCursors.grab, child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator_rounded, size: 20, color: AppColors.faint))),
                      ),
                      IconBadge(catIcon(c), catColor(c), size: 36),
                      const SizedBox(width: 12),
                      Expanded(child: Text(c.name, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('$n link${n == 1 ? '' : 's'}', style: T.sub),
                      const SizedBox(width: 10),
                      IconButton(tooltip: 'Rename, icon and colour', onPressed: () => _editCat(c), icon: const Icon(Icons.edit_rounded, size: 20)),
                      IconButton(tooltip: 'Delete', onPressed: () => _catMenu(c, 'del'), icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.red)),
                    ]),
                  ),
                );
              },
            ),
          ),
        if (missing.isNotEmpty) ...[
          const SectionLabel('Bring one back'),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final s in missing)
              GlassButton(s.name, icon: bmIcons[s.icon] ?? Icons.star_rounded, primary: false, onPressed: () {
                d.catFor(s.key);
                _save();
              }),
          ]),
        ],
        const Text('A deleted category waits in the bin for $binDays days, with its links. Satas does not make it again by itself.', style: T.small),
      ],
    );
  }
}

// ---------------------------------------------------------------- main page

/// All links (catId null), or the links of one category.
class BookmarksPage extends StatefulWidget {
  final String? catId;
  const BookmarksPage({super.key, this.catId});
  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> with _BmPageMixin<BookmarksPage> {
  @override
  Widget build(BuildContext context) => widget.catId == null ? _allPage() : _catPage(widget.catId!);

  @override
  void _catDeleted(BmCat c) {
    if (c.id == widget.catId) Navigator.of(context).maybePop();
  }
}

/// Everything the Explore tab and the bookmark pages share.
mixin _BmPageMixin<W extends StatefulWidget> on State<W> {
  final search = TextEditingController();
  int filter = 0; // All, Working, Moved, Down, Not checked
  BmData get d => Bookmarks.data;

  @override
  void initState() {
    super.initState();
    Bookmarks.load().then((_) => mounted ? setState(() {}) : null);
    Bookmarks.changes.addListener(_changed);
    Bookmarks.progress.addListener(_changed);
  }

  @override
  void dispose() {
    Bookmarks.changes.removeListener(_changed);
    Bookmarks.progress.removeListener(_changed);
    search.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    await Bookmarks.save();
  }

  bool _passes(Bm l) {
    final s = l.last?.state;
    final okFilter = switch (filter) {
      1 => s == 'up' || s == 'warn',
      2 => s == 'moved',
      3 => s == 'down',
      4 => s == null,
      _ => true,
    };
    if (!okFilter) return false;
    final q = search.text.trim().toLowerCase();
    return q.isEmpty || l.title.toLowerCase().contains(q) || l.url.toLowerCase().contains(q);
  }

  bool get _narrowed => filter != 0 || search.text.trim().isNotEmpty;

  void _catDeleted(BmCat c) {}

  Widget _binButton() => IconButton(
        tooltip: 'Bin',
        onPressed: () => SubPage.open(context, const _BinPage()),
        icon: Badge(
          isLabelVisible: d.bin.isNotEmpty,
          label: Text('${d.bin.length}'),
          child: const Icon(Icons.delete_outline_rounded, color: AppColors.text),
        ),
      );

  Widget _emptyHint() => EmptyHint(Icons.bookmarks_rounded, 'No links yet',
      'Bring in the bookmarks of your browsers, import a bookmark file, or add a link yourself. Satas puts each site in a category, and you can change everything.',
      action: Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
        GlassButton('From my browsers', icon: Icons.travel_explore_rounded, onPressed: _importBrowsers),
        GlassButton('Import file', icon: Icons.file_open_rounded, primary: false, onPressed: _import),
        GlassButton('Add a link', icon: Icons.add_link_rounded, primary: false, onPressed: () => _editLink()),
      ]));

  /// One category on its own page.
  Widget _catPage(String id) {
    final c = d.cat(id);
    if (c == null) {
      return GlassPage(back: true, title: 'Category', children: [
        EmptyHint(Icons.folder_off_rounded, 'This category is gone', 'It may have been deleted. You can bring it back from the bin.'),
      ]);
    }
    final all = d.linksOf(c.id);
    final shown = bmSorted(all.where(_passes));
    final p = Bookmarks.progress.value;
    return GlassPage(
      back: true,
      title: c.name,
      subtitle: _countLine(all),
      actions: [
        IconButton(tooltip: 'Add link here', onPressed: () => _editLink(cat: c), icon: const Icon(Icons.add_link_rounded, color: AppColors.text)),
        _binButton(),
        _catMenuButton(c, all, Icons.more_vert_rounded),
      ],
      children: [
        if (all.isEmpty)
          EmptyHint(catIcon(c), 'No links yet', 'Add a link here, or move links in from another category.',
              action: GlassButton('Add a link', icon: Icons.add_link_rounded, onPressed: () => _editLink(cat: c)))
        else ...[
          _summary(p, all),
          _searchBar(all),
          if (shown.isEmpty)
            EmptyHint(Icons.search_off_rounded, 'Nothing here', 'No link matches this search or filter.')
          else
            Glass(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Column(children: [for (final l in shown) _linkRow(l, catColor(c))]),
            ),
        ],
      ],
    );
  }

  Widget _catMenuButton(BmCat c, List<Bm> all, IconData icon) => PopupMenuButton<String>(
        icon: Icon(icon, color: icon == Icons.more_vert_rounded ? AppColors.text : AppColors.sub),
        onSelected: (v) => _catMenu(c, v),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'add', child: ListTile(leading: Icon(Icons.add_link_rounded), title: Text('Add link here'))),
          if (all.isNotEmpty)
            const PopupMenuItem(value: 'check', child: ListTile(leading: Icon(Icons.network_check_rounded), title: Text('Check these'))),
          if (all.length > 1)
            const PopupMenuItem(value: 'order', child: ListTile(leading: Icon(Icons.swap_vert_rounded), title: Text('Reorder links'))),
          const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Edit category'))),
          const PopupMenuItem(value: 'del', child: ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('Delete category'))),
        ],
      );

  /// Every link, grouped in categories you can open and close.
  Widget _allPage() {
    final p = Bookmarks.progress.value;
    return GlassPage(
      back: true,
      title: 'All links',
      subtitle: 'Every saved site, by category',
      actions: [
        IconButton(tooltip: 'Add a link', onPressed: () => _editLink(), icon: const Icon(Icons.add_link_rounded, color: AppColors.text)),
        _binButton(),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, color: AppColors.text),
          onSelected: _menu,
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'import', child: ListTile(leading: Icon(Icons.file_open_rounded), title: Text('Import from browser'))),
            PopupMenuItem(value: 'newcat', child: ListTile(leading: Icon(Icons.create_new_folder_rounded), title: Text('New category'))),
            PopupMenuItem(value: 'order', child: ListTile(leading: Icon(Icons.swap_vert_rounded), title: Text('Reorder categories'))),
            PopupMenuItem(value: 'collapse', child: ListTile(leading: Icon(Icons.unfold_less_rounded), title: Text('Close all categories'))),
          ],
        ),
      ],
      children: [
        if (d.links.isEmpty && d.cats.isEmpty)
          _emptyHint()
        else ...[
          _summary(p, d.links),
          _searchBar(d.links),
          ..._catCards(),
          if (_narrowed && !d.links.any(_passes)) EmptyHint(Icons.search_off_rounded, 'Nothing here', 'No link matches this search or filter.'),
        ],
      ],
    );
  }

  // ---- summary + check

  Widget _summary(List<int>? p, List<Bm> scope) {
    final everything = identical(scope, d.links);
    final up = scope.where((l) => l.last?.state == 'up' || l.last?.state == 'warn').length;
    final moved = scope.where((l) => l.last?.state == 'moved').toList();
    final down = scope.where((l) => l.last?.state == 'down').toList();
    final unchecked = scope.where((l) => l.last == null).length;
    final lastAt = everything ? d.lastCheck : scope.fold<int?>(null, (m, l) => l.last == null ? m : (m == null || l.last!.at > m ? l.last!.at : m));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Stat('Links', '${scope.length}')),
          Expanded(child: Stat('Working', '$up', color: AppColors.green)),
          Expanded(child: Stat('Moved', '${moved.length}', color: AppColors.cyan)),
          Expanded(child: Stat('Down', '${down.length}', color: AppColors.red)),
        ]),
        const SizedBox(height: 14),
        if (p != null) ...[
          Row(children: [
            Expanded(child: Text('Checking ${p[0]} of ${p[1]} sites…', style: T.sub)),
            TextButton(onPressed: Bookmarks.stop, child: const Text('Stop')),
          ]),
          const SizedBox(height: 6),
          GlassBar(p[1] == 0 ? 0 : p[0] / p[1]),
        ] else ...[
          GlassButton(everything ? 'Check all sites' : 'Check these ${scope.length} sites',
              icon: Icons.network_check_rounded, expand: true, onPressed: () => Bookmarks.check(everything ? null : scope)),
          const SizedBox(height: 8),
          Text(
            [
              if (lastAt != null) 'Last checked ${ago(lastAt)}.' else if (unchecked > 0) '$unchecked not checked yet.',
              if (!Bookmarks.auto) 'Satas only contacts the sites when you tap Check.',
            ].join(' '),
            style: T.small,
          ),
          if (everything)
            Row(children: [
              const Expanded(child: Text('Check every week and bin links that are offline for a month', style: T.small)),
              Switch(value: Bookmarks.auto, onChanged: Bookmarks.setAuto),
            ]),
          if (everything)
            Row(children: [
              const Expanded(child: Text('Add new bookmarks from my browsers by themselves (read on this Mac only)', style: T.small)),
              Switch(value: Store.flagOf('bm_browser_sync', def: true), onChanged: (v) => setState(() => Store.setFlag('bm_browser_sync', v))),
            ]),
        ],
        if (p == null && (moved.isNotEmpty || down.isNotEmpty)) ...[
          const SizedBox(height: 12),
          Row(children: [
            if (moved.isNotEmpty)
              Expanded(
                child: GlassButton('Update ${moved.length}', icon: Icons.turn_right_rounded, primary: false, onPressed: () => _updateMoved(moved)),
              ),
            if (moved.isNotEmpty && down.isNotEmpty) const SizedBox(width: 10),
            if (down.isNotEmpty)
              Expanded(
                child: GlassButton('Bin ${down.length}', icon: Icons.delete_sweep_rounded, primary: false, onPressed: () => _binDown(down)),
              ),
          ]),
        ],
      ]),
    );
  }

  Future<void> _updateMoved(List<Bm> moved) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update ${moved.length} links?'),
        content: const Text('Each moved link is changed to the new address the site sent you to.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Update')),
        ],
      ),
    );
    if (ok != true) return;
    for (final l in moved) {
      _useNew(l);
    }
    await _save();
    if (mounted) toast(context, 'Updated ${moved.length} links');
  }

  void _useNew(Bm l) {
    final to = l.last?.to;
    if (to == null) return;
    d.gone.add(normUrl(l.url)); // the browser still has the old address
    l.url = to;
    l.last = BmCheck(l.last!.at, 'up', 'Working', code: l.last!.code, ms: l.last!.ms);
  }

  Future<void> _binDown(List<Bm> down) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Move ${down.length} down links to the bin?'),
        content: Text('You can bring them back from the bin for $binDays days.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Move to bin')),
        ],
      ),
    );
    if (ok != true) return;
    d.deleteLinks(down);
    await _save();
    if (mounted) toast(context, '${down.length} links moved to the bin');
  }

  Widget _searchBar(List<Bm> scope) {
    int count(bool Function(Bm) f) => scope.where(f).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: search,
        onChanged: (_) => setState(() {}),
        style: T.body,
        enableIMEPersonalizedLearning: false,
        decoration: glassInput('Search links', icon: Icons.search_rounded).copyWith(
          suffixIcon: search.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, color: AppColors.sub),
                  onPressed: () => setState(() => search.clear()),
                ),
        ),
      ),
      const SizedBox(height: 10),
      Segmented(
        options: [
          'All',
          'Working ${count((l) => l.last?.state == 'up' || l.last?.state == 'warn')}',
          'Moved ${count((l) => l.last?.state == 'moved')}',
          'Down ${count((l) => l.last?.state == 'down')}',
          'Not checked ${count((l) => l.last == null)}',
        ],
        selected: filter,
        onChanged: (i) => setState(() => filter = i),
      ),
    ]);
  }

  // ---- categories

  List<Widget> _catCards() {
    final out = <Widget>[];
    for (final c in d.cats) {
      final all = d.linksOf(c.id);
      final shown = bmSorted(all.where(_passes));
      if (_narrowed && shown.isEmpty) continue;
      out.add(_catCard(c, all, shown));
    }
    return out;
  }

  Widget _catCard(BmCat c, List<Bm> all, List<Bm> shown) {
    final open = c.open || _narrowed;
    final up = all.where((l) => l.last?.state == 'up' || l.last?.state == 'warn').length;
    final moved = all.where((l) => l.last?.state == 'moved').length;
    final down = all.where((l) => l.last?.state == 'down').length;
    final col = catColor(c);
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(rad(16)),
          onTap: _narrowed
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  setState(() => c.open = !c.open);
                  _save();
                },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              IconBadge(catIcon(c), col),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.name, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    [
                      '${all.length} link${all.length == 1 ? '' : 's'}',
                      if (all.any((l) => l.last != null)) '$up working',
                      if (moved > 0) '$moved moved',
                      if (down > 0) '$down down',
                    ].join(' · '),
                    style: T.small,
                  ),
                ]),
              ),
              _catMenuButton(c, all, Icons.more_horiz_rounded),
              if (!_narrowed)
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Icons.expand_more_rounded, color: AppColors.sub),
                ),
              const SizedBox(width: 6),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 6, right: 4),
                  child: Column(children: [
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text('No links yet. Use ⋯ › Add link here.', style: T.small),
                      ),
                    for (final l in shown) _linkRow(l, col),
                  ]),
                ),
        ),
      ]),
    );
  }

  Widget _linkRow(Bm l, Color tint) {
    final moved = l.last?.state == 'moved';
    return InkWell(
      borderRadius: BorderRadius.circular(rad(14)),
      onTap: () => openBookmark(context, l),
      onLongPress: () => _linkSheet(l),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          _LinkTile(l, tint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.title, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                '${l.host} · ${statusLine(l)}',
                style: T.small.copyWith(color: l.last == null ? AppColors.faint : stateColor(l.last).withValues(alpha: 0.9)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          if (moved)
            TextButton(
              onPressed: () {
                _useNew(l);
                _save();
                toast(context, 'Now opens ${l.host}');
              },
              child: const Text('Update'),
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _linkSheet(l),
            icon: const Icon(Icons.more_vert_rounded, size: 20, color: AppColors.sub),
          ),
        ]),
      ),
    );
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'all':
        SubPage.open(context, const BookmarksPage());
      case 'import':
        await _import();
      case 'newcat':
        await _editCat();
      case 'cats':
        await SubPage.open(context, const CategoriesPage());
      case 'order':
        final order = await SubPage.open<List<int>>(
            context, _ReorderPage('Reorder categories', [for (final c in d.cats) (catIcon(c), catColor(c), c.name)]));
        if (order != null) {
          d.cats = [for (final i in order) d.cats[i]];
          await _save();
        }
      case 'collapse':
        for (final c in d.cats) {
          c.open = false;
        }
        await _save();
    }
  }

  Future<void> _catMenu(BmCat c, String v) async {
    switch (v) {
      case 'add':
        await _editLink(cat: c);
      case 'check':
        Bookmarks.check(d.linksOf(c.id));
      case 'order':
        final ls = d.linksOf(c.id);
        final order = await SubPage.open<List<int>>(
            context, _ReorderPage('Reorder ${c.name}', [for (final l in ls) (Icons.link_rounded, catColor(c), l.title)]));
        if (order != null) {
          // Put the links of this category back in the new order, in the same slots.
          final slots = <int>[for (var i = 0; i < d.links.length; i++) if (d.links[i].cat == c.id) i];
          for (var k = 0; k < slots.length; k++) {
            d.links[slots[k]] = ls[order[k]];
          }
          await _save();
        }
      case 'edit':
        await _editCat(c);
      case 'del':
        final n = d.linksOf(c.id).length;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete "${c.name}"?'),
            content: Text('${n == 0 ? 'The category' : 'The category and its $n link${n == 1 ? '' : 's'}'} go to the bin. '
                'You can restore ${n == 0 ? 'it' : 'them'} for $binDays days.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Move to bin'),
              ),
            ],
          ),
        );
        if (ok == true) {
          d.deleteCat(c);
          await _save();
          if (mounted) {
            _undoToast('"${c.name}" moved to the bin');
            _catDeleted(c);
          }
        }
    }
  }

  void _undoToast(String msg) {
    final item = d.bin.first;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (d.bin.contains(item)) {
              d.restore(item);
              _save();
            }
          },
        ),
      ));
  }

  // ---- import

  Future<void> _importBrowsers() async {
    final r = await Bookmarks.importBrowsers(again: true);
    await _save();
    if (!mounted) return;
    toast(context, r[0] == 0 ? 'Nothing new: all ${r[1]} browser bookmarks are already here' : 'Added ${r[0]} bookmarks from your browsers, sorted into categories');
    if (r[0] > 0) Bookmarks.check(Bookmarks.data.links.reversed.take(r[0]).toList());
  }

  Future<void> _import() async {
    final uri = await PhoneApi.pickFile(['text/html', 'application/xhtml+xml', 'text/plain']);
    if (uri == null || !mounted) return;
    try {
      final html = await PhoneApi.readUriText(uri);
      final raw = parseBookmarksHtml(html);
      if (!mounted) return;
      if (raw.isEmpty) {
        toast(context, 'No bookmarks found in this file');
        return;
      }
      final before = d.cats.length;
      final r = d.importLinks(raw);
      await _save();
      if (!mounted) return;
      final check = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Imported'),
          content: Text('Added ${r[0]} link${r[0] == 1 ? '' : 's'}'
              '${d.cats.length > before ? ' into ${d.cats.length - before} new categories' : ''}.'
              '${r[1] > 0 ? ' Skipped ${r[1]} copies of links you already have.' : ''}'
              '\n\nCheck which sites still work now?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Check now')),
          ],
        ),
      );
      if (check == true) Bookmarks.check();
    } catch (e) {
      if (mounted) toast(context, 'Could not read the file');
    }
  }

  // ---- link sheet

  Future<void> _linkSheet(Bm l) async {
    final c = d.cat(l.cat);
    await glassSheet(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final last = l.last;
      final hist = l.hist;
      final worked = hist.where((h) => h[1] < 3).length;
      final msList = hist.where((h) => h[2] >= 0 && h[1] < 3).map((h) => h[2]).toList();
      final avg = msList.isEmpty ? null : msList.reduce((a, b) => a + b) ~/ msList.length;
      void close() => Navigator.pop(ctx);
      return SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            _LinkTile(l, c == null ? AppColors.cyan : catColor(c)),
            const SizedBox(width: 12),
            Expanded(child: Text(l.title, style: T.title, maxLines: 3, overflow: TextOverflow.ellipsis)),
          ]),
          const SizedBox(height: 10),
          SelectableText(l.url, style: T.sub),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (c != null) Pill(c.name, catColor(c), icon: catIcon(c)),
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(width: 10, height: 10, decoration: BoxDecoration(color: stateColor(last), shape: BoxShape.circle)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(last == null ? 'Not checked yet' : last.msg,
                  style: T.body.copyWith(color: stateColor(last), fontWeight: FontWeight.w700)),
            ),
          ]),
          if (last?.msg == 'Domain not found')
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 18),
              child: Text('The site\'s name no longer exists, or your internet provider blocks it.', style: T.small),
            ),
          const SizedBox(height: 8),
          if (last != null) ...[
            KV('Last check', ago(last.at)),
            if (last.ms != null) KV('Response time', '${last.ms} ms', color: last.ms! > 3000 ? AppColors.amber : null),
            if (avg != null && msList.length > 1) KV('Average response', '$avg ms'),
            if (last.code != null) KV('Site answered', 'Code ${last.code}'),
            if (l.lastUp != null && last.state == 'down') KV('Last worked', ago(l.lastUp!)),
            if (last.to != null) KV('New address', last.to!, color: AppColors.cyan),
          ],
          if (hist.length > 1) ...[
            const SizedBox(height: 8),
            Text('Worked $worked of the last ${hist.length} checks', style: T.small),
            const SizedBox(height: 6),
            Row(children: [
              for (final h in hist)
                Expanded(
                  child: Container(
                    height: 18,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      color: [AppColors.green, AppColors.amber, AppColors.cyan, AppColors.red][h[1].clamp(0, 3)].withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 6),
          ],
          if (l.added > 0) KV('Added', ago(l.added)),
          const SizedBox(height: 14),
          if (last?.state == 'moved') ...[
            GlassButton('Use new address', icon: Icons.turn_right_rounded, expand: true, onPressed: () {
              _useNew(l);
              _save();
              setS(() {});
            }),
            const SizedBox(height: 10),
          ],
          Row(children: [
            Expanded(child: GlassButton('Open', icon: Icons.open_in_new_rounded, onPressed: () => openBookmark(context, l))),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton('Check', icon: Icons.network_check_rounded, primary: false, busy: Bookmarks.checking, onPressed: () async {
                await Bookmarks.check([l]);
                setS(() {});
              }),
            ),
          ]),
          const SizedBox(height: 6),
          Wrap(alignment: WrapAlignment.spaceEvenly, children: [
            TextButton.icon(onPressed: () { close(); _editLink(link: l); }, icon: const Icon(Icons.edit_rounded), label: const Text('Edit')),
            TextButton.icon(onPressed: () { close(); _moveLink(l); }, icon: const Icon(Icons.drive_file_move_rounded), label: const Text('Move')),
            TextButton.icon(onPressed: () => copyText(context, l.url, 'Link copied'), icon: const Icon(Icons.copy_rounded), label: const Text('Copy')),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.red),
              onPressed: () {
                close();
                d.deleteLink(l);
                _save();
                _undoToast('Moved to the bin');
              },
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Delete'),
            ),
          ]),
        ]),
      );
    }));
  }

  Future<void> _moveLink(Bm l) async {
    final to = await _pickCat('Move to', l.cat);
    if (to == null) return;
    // Put it at the end of the new category.
    d.links.remove(l);
    l.cat = to.id;
    d.links.add(l);
    to.open = true;
    await _save();
    if (mounted) toast(context, 'Moved to ${to.name}');
  }

  /// Lists categories (and the default ones you don't have yet). Returns the chosen category.
  Future<BmCat?> _pickCat(String title, String? current) async {
    final missing = defaultCats.where((s) => !d.cats.any((c) => c.key == s.key)).toList();
    final r = await glassSheet<Object>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: T.title),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final c in d.cats)
                ListTile(
                  leading: Icon(catIcon(c), color: catColor(c)),
                  title: Text(c.name),
                  trailing: c.id == current ? const Icon(Icons.check_rounded, color: AppColors.green) : null,
                  onTap: () => Navigator.pop(ctx, c),
                ),
              for (final s in missing)
                ListTile(
                  leading: Icon(bmIcons[s.icon] ?? Icons.star_rounded, color: bmColors[s.color % bmColors.length].withValues(alpha: 0.6)),
                  title: Text(s.name, style: const TextStyle(color: AppColors.sub)),
                  trailing: const Icon(Icons.add_rounded, color: AppColors.faint),
                  onTap: () => Navigator.pop(ctx, s),
                ),
              ListTile(
                leading: Icon(Icons.create_new_folder_rounded, color: AppColors.cyan),
                title: const Text('New category…'),
                onTap: () => Navigator.pop(ctx, 'new'),
              ),
            ]),
          ),
        ]));
    if (r is BmCat) return r;
    if (r is CatSpec) return d.catFor(r.key);
    if (r == 'new') return _editCat();
    return null;
  }

  // ---- add / edit link

  Future<void> _editLink({Bm? link, BmCat? cat}) async {
    final url = TextEditingController(text: link?.url ?? '');
    final name = TextEditingController(text: link?.title ?? '');
    BmCat? chosen = cat ?? (link == null ? null : d.cat(link.cat));
    var autoCat = chosen == null;
    if (link == null && url.text.isEmpty) {
      final clip = (await Clipboard.getData('text/plain'))?.text?.trim() ?? '';
      if (fixUrl(clip) != null && clip.startsWith('http') && !d.hasUrl(clip)) url.text = clip;
    }
    if (!mounted) return;
    final saved = await glassSheet<bool>(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
          final guess = specOf(guessCat(fixUrl(url.text) ?? url.text, name.text) ?? '');
          return SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(link == null ? 'Add a link' : 'Edit link', style: T.title),
              const SizedBox(height: 12),
              TextField(
                controller: url,
                autofocus: link == null && url.text.isEmpty,
                keyboardType: TextInputType.url,
                enableIMEPersonalizedLearning: false,
                autocorrect: false,
                style: T.body,
                onChanged: (_) => setS(() {}),
                decoration: glassInput('Address, like example.com', icon: Icons.link_rounded),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: name,
                enableIMEPersonalizedLearning: false,
                style: T.body,
                onChanged: (_) => setS(() {}),
                decoration: glassInput('Name (optional)', icon: Icons.title_rounded),
              ),
              const SizedBox(height: 12),
              Text('CATEGORY', style: T.label),
              const SizedBox(height: 6),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(chosen != null ? catIcon(chosen!) : (bmIcons[guess?.icon] ?? Icons.star_rounded),
                    color: chosen != null ? catColor(chosen!) : bmColors[(guess?.color ?? 3) % bmColors.length]),
                title: Text(chosen?.name ?? guess?.name ?? unsortedName),
                subtitle: autoCat ? Text('Picked for you from the address', style: T.small) : null,
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final c = await _pickCat('Category', chosen?.id);
                  if (c != null) {
                    setS(() {
                      chosen = c;
                      autoCat = false;
                    });
                  }
                },
              ),
              const SizedBox(height: 10),
              GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () {
                final u = fixUrl(url.text);
                if (u == null) {
                  toast(ctx, 'Type a web address, like example.com');
                  return;
                }
                if ((link == null || normUrl(link.url) != normUrl(u)) && d.hasUrl(u)) {
                  toast(ctx, 'This link is already saved');
                  return;
                }
                final c = autoCat ? d.catFor(guess?.key) : chosen!;
                if (link == null) {
                  d.links.add(Bm(bmId(), c.id, cleanTitle(name.text, u), u, nowSec()));
                } else {
                  if (normUrl(link.url) != normUrl(u)) {
                    link.last = null;
                    link.hist.clear();
                  }
                  if (normUrl(link.url) != normUrl(u)) d.gone.add(normUrl(link.url));
                  link.url = u;
                  link.title = cleanTitle(name.text, u);
                  if (link.cat != c.id) {
                    d.links.remove(link);
                    link.cat = c.id;
                    d.links.add(link);
                  }
                }
                c.open = true;
                Navigator.pop(ctx, true);
              }),
            ]),
          );
        }));
    if (saved == true) {
      await _save();
      if (mounted) toast(context, link == null ? 'Link saved' : 'Link updated');
    }
  }

  // ---- add / edit category

  Future<BmCat?> _editCat([BmCat? c]) async {
    final name = TextEditingController(text: c?.name ?? '');
    var icon = c?.icon ?? 'star';
    var color = c?.color ?? 3;
    final ok = await glassSheet<bool>(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
          return SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(c == null ? 'New category' : 'Edit category', style: T.title),
              const SizedBox(height: 12),
              TextField(
                controller: name,
                autofocus: c == null,
                maxLength: 40,
                style: T.body,
                enableIMEPersonalizedLearning: false,
                decoration: glassInput('Name', icon: Icons.label_rounded),
              ),
              Text('ICON', style: T.label),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in bmIcons.entries)
                  GestureDetector(
                    onTap: () => setS(() => icon = e.key),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(rad(12)),
                        color: e.key == icon ? bmColors[color].withValues(alpha: 0.25) : Colors.white.withValues(alpha: 0.06),
                        border: Border.all(color: e.key == icon ? bmColors[color] : Colors.white12),
                      ),
                      child: Icon(e.value, color: e.key == icon ? bmColors[color] : AppColors.sub, size: 22),
                    ),
                  ),
              ]),
              const SizedBox(height: 14),
              Text('COLOUR', style: T.label),
              const SizedBox(height: 8),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (var i = 0; i < bmColors.length; i++)
                  GestureDetector(
                    onTap: () => setS(() => color = i),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: bmColors[i],
                        shape: BoxShape.circle,
                        border: Border.all(color: i == color ? Colors.white : Colors.transparent, width: 3),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 16),
              GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () {
                if (name.text.trim().isEmpty) {
                  toast(ctx, 'Give the category a name');
                  return;
                }
                Navigator.pop(ctx, true);
              }),
            ]),
          );
        }));
    if (ok != true) return null;
    final BmCat cat;
    if (c == null) {
      cat = d.newCat(name.text.trim(), icon: icon, color: color);
    } else {
      cat = c
        ..name = name.text.trim()
        ..icon = icon
        ..color = color;
    }
    await _save();
    return cat;
  }
}

// ---------------------------------------------------------------- reorder

class _ReorderPage extends StatefulWidget {
  final String title;
  final List<(IconData, Color, String)> items;
  const _ReorderPage(this.title, this.items);
  @override
  State<_ReorderPage> createState() => _ReorderPageState();
}

class _ReorderPageState extends State<_ReorderPage> {
  late final order = List<int>.generate(widget.items.length, (i) => i);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(6, top + 6, 12, 6),
        child: Row(children: [
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: AppColors.text)),
          const SizedBox(width: 4),
          Expanded(child: Text(widget.title, style: T.title.copyWith(fontSize: 20), maxLines: 1, overflow: TextOverflow.ellipsis)),
          FilledButton(onPressed: () => Navigator.pop(context, order), child: const Text('Done')),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
        child: Align(alignment: Alignment.centerLeft, child: Text('Hold ≡ and drag to move.', style: T.small)),
      ),
      Expanded(
        child: ReorderableListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          buildDefaultDragHandles: false,
          itemCount: order.length,
          proxyDecorator: (child, _, _) => Material(color: Colors.transparent, elevation: 8, child: child),
          onReorderItem: (a, b) {
            HapticFeedback.selectionClick();
            setState(() => order.insert(b, order.removeAt(a)));
          },
          itemBuilder: (_, i) {
            final it = widget.items[order[i]];
            return Container(
              key: ValueKey(order[i]),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: Color.lerp(AppColors.bg0, Colors.white, 0.07),
                borderRadius: BorderRadius.circular(rad(16)),
                border: Border.all(color: Colors.white12),
              ),
              child: ListTile(
                leading: Icon(it.$1, color: it.$2),
                title: Text(it.$3, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: ReorderableDragStartListener(
                  index: i,
                  child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle_rounded, color: AppColors.sub)),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- bin

class _BinPage extends StatefulWidget {
  const _BinPage();
  @override
  State<_BinPage> createState() => _BinPageState();
}

class _BinPageState extends State<_BinPage> {
  BmData get d => Bookmarks.data;

  Future<void> _save() async {
    await Bookmarks.save();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      back: true,
      title: 'Bin',
      subtitle: 'Deleted links stay here for $binDays days',
      actions: [
        if (d.bin.isNotEmpty)
          TextButton(
            onPressed: () async {
              if (await confirmDelete(context, 'everything in the bin')) {
                d.bin.clear();
                await _save();
              }
            },
            child: const Text('Empty bin', style: TextStyle(color: AppColors.red)),
          ),
      ],
      children: [
        if (d.bin.isEmpty)
          const EmptyHint(Icons.delete_outline_rounded, 'The bin is empty', 'When you delete a link or a category it waits here, so you can bring it back.')
        else ...[
          if (d.bin.length > 1)
            GlassButton('Restore all ${d.bin.length}', icon: Icons.restore_rounded, primary: false, expand: true, onPressed: () async {
              for (final b in d.bin.reversed.toList()) {
                d.restore(b);
              }
              await _save();
              if (context.mounted) toast(context, 'Everything is back');
            }),
          for (final b in d.bin) _row(b),
        ],
      ],
    );
  }

  Widget _row(BinItem b) {
    final isCat = b.cat != null;
    final left = binDays - (nowSec() - b.at) ~/ 86400;
    final title = isCat ? b.cat!.name : (b.links.isEmpty ? 'Link' : b.links.first.title);
    final sub = isCat
        ? 'Category · ${b.links.length} link${b.links.length == 1 ? '' : 's'}'
        : '${b.links.isEmpty ? '' : b.links.first.host}${b.fromCat != null ? ' · from ${b.fromCat}' : ''}';
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(children: [
        IconBadge(isCat ? catIcon(b.cat!) : Icons.link_rounded, isCat ? catColor(b.cat!) : AppColors.sub),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('Deleted ${ago(b.at)} · gone for good in $left day${left == 1 ? '' : 's'}', style: T.small),
          ]),
        ),
        IconButton(
          tooltip: 'Restore',
          onPressed: () async {
            d.restore(b);
            await _save();
            if (mounted) toast(context, '"${title.length > 40 ? '${title.substring(0, 38)}…' : title}" is back');
          },
          icon: const Icon(Icons.restore_rounded, color: AppColors.green),
        ),
        IconButton(
          tooltip: 'Delete for good',
          onPressed: () async {
            if (await confirmDelete(context, '"$title" for good')) {
              d.bin.remove(b);
              await _save();
            }
          },
          icon: const Icon(Icons.delete_forever_rounded, color: AppColors.red),
        ),
      ]),
    );
  }
}
