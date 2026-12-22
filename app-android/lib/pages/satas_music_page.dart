import 'dart:async';
import 'dart:convert';

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/edition.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'lyrics_page.dart';
import 'music_page.dart';

/// Satas Music: YouTube Music inside Satas. Home and suggestions come from YouTube Music itself
/// (plus "Quick picks" made from what you played), songs stream without ads and can be saved offline.
const _card = Color(0x1AFFFFFF);
const _grey = AppColors.sub;
Color get _accent => AppColors.pink;

String _time(num ms) {
  final s = (ms / 1000).floor();
  if (s <= 0) return '';
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

Widget _img(Object? url, double size, {double r = 12, bool round = false}) => ClipRRect(
      borderRadius: BorderRadius.circular(round ? size : rad(r)),
      child: '$url'.startsWith('http')
          ? Image.network('$url', width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round(), gaplessPlayback: true,
              frameBuilder: (_, ch, f, sync) => sync ? ch : AnimatedOpacity(opacity: f == null ? 0 : 1, duration: const Duration(milliseconds: 260), child: ch),
              errorBuilder: (_, __, ___) => _noImg(size))
          : _noImg(size),
    );

Widget _noImg(double size) => Container(
    width: size, height: size, color: _card, child: Icon(Icons.music_note_rounded, color: _grey, size: size * 0.45));

/// Round glass choice, used for moods, search kinds and library parts.
Widget _chip(String label, bool on, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Jelly(
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(rad(20)),
              gradient: LinearGradient(colors: on ? [_accent.withValues(alpha: 0.75), AppColors.violet.withValues(alpha: 0.65)] : const [_card, _card]),
              border: Border.all(color: Colors.white.withValues(alpha: on ? 0.35 : 0.1)),
            ),
            child: Text(label, style: T.body.copyWith(fontWeight: FontWeight.w700, color: on ? Colors.white : AppColors.sub)),
          ),
        ),
      ),
    );

Widget _chips(List<Widget> c) => SizedBox(
      height: 42,
      child: ListView(scrollDirection: Axis.horizontal, physics: const BouncingScrollPhysics(), padding: const EdgeInsets.symmetric(horizontal: 16), children: c),
    );

/// Playlists you make yourself, kept on this phone (Store key "music_lists").
class _Lists {
  static List<Json> all = [];
  static final changes = ValueNotifier<int>(0);
  static Future<void> load() async {
    all = asJsonList(await Store.json('music_lists'));
    changes.value++;
  }

  static Future<void> save() async {
    changes.value++;
    await Store.setJson('music_lists', all);
  }

  static Future<void> addTo(BuildContext context, Json s) async {
    await load();
    if (!context.mounted) return;
    final i = await glassSheet<int>(
      context,
      (c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Add to playlist', style: T.num),
        const SizedBox(height: 8),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            ListTile(contentPadding: EdgeInsets.zero, leading: IconBadge(Icons.add_rounded, _accent), title: const Text('New playlist', style: T.title), onTap: () => Navigator.pop(c, -1)),
            for (var k = 0; k < all.length; k++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _img(asJsonList(all[k]['items']).firstOrNull?['thumb'], 40),
                title: Text('${all[k]['name']}', style: T.title),
                subtitle: Text('${(all[k]['items'] as List).length} songs', style: T.small),
                onTap: () => Navigator.pop(c, k),
              ),
          ]),
        ),
      ]),
    );
    if (i == null || !context.mounted) return;
    var at = i;
    if (i < 0) {
      final n = await askName(context, 'New playlist');
      if (n == null) return;
      all.add({'name': n, 'items': <Json>[]});
      at = all.length - 1;
    }
    final items = asJsonList(all[at]['items']);
    if (items.any((e) => e['id'] == s['id'])) {
      if (context.mounted) toast(context, 'Already in this playlist');
      return;
    }
    all[at]['items'] = [...items, _Ctl.clean(s)];
    await save();
    if (context.mounted) toast(context, 'Added to ${all[at]['name']}');
  }

  static Future<String?> askName(BuildContext context, String title, [String now = '']) async {
    final c = TextEditingController(text: now);
    final n = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, maxLength: 40, decoration: const InputDecoration(hintText: 'Name')),
        actions: [TextButton(onPressed: () => Navigator.pop(x), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, c.text.trim()), child: const Text('Save'))],
      ),
    );
    return n == null || n.isEmpty ? null : n;
  }
}

/// Player state shared by the mini player, full player and lists.
class _Ctl {
  static final st = ValueNotifier<Json>({});
  static final likes = ValueNotifier<Set<String>>({});
  static List<Json> likeItems = [];
  static Timer? _t;
  static int _users = 0;

  static void start() {
    _users++;
    _t ??= Timer.periodic(const Duration(milliseconds: 800), (_) => poll());
    poll();
    loadLikes();
  }

  static Future<void> poll() async {
    // nothing to draw while Satas is in the background
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) return;
    st.value = await PhoneApi.musicState();
  }

  static Future<void> cmd(String c, [int v = 0]) async {
    HapticFeedback.selectionClick();
    await PhoneApi.musicCmd(c, v);
    await poll();
  }

  static void stop() {
    if (--_users > 0) return;
    _t?.cancel();
    _t = null;
  }

  static Future<void> loadLikes() async {
    final h = await PhoneApi.ytmHistory();
    likeItems = asJsonList(h['likes']);
    likes.value = likeItems.map((e) => '${e['id']}').toSet();
  }

  static Json clean(Json s) => {'id': s['id'], 'title': s['title'], 'artist': s['artist'], 'thumb': s['thumb'], 'ms': s['ms'] ?? 0};

  static Future<void> toggleLike(Json s) async {
    final on = !likes.value.contains('${s['id']}');
    await PhoneApi.ytmLike(clean(s), on);
    await loadLikes();
  }

  /// Plays a list from [i]. With [radio], YouTube Music's own "songs like this" follow it.
  static Future<void> play(List<Json> list, int i, {bool radio = true}) async {
    await PhoneApi.musicPlay(list.map(clean).toList(), i);
    final id = list[i]['id'];
    if (radio && id is String && id.length == 11) {
      final r = await PhoneApi.ytmRadio(id);
      await PhoneApi.ytmAddNext(r, end: true);
    }
  }

  static Future<void> save(BuildContext context, Json s) async {
    await PhoneApi.dlStart(
        url: 'https://music.youtube.com/watch?v=${s['id']}', kind: 'audio', quality: 'mp3', title: '${s['title']}', thumb: s['thumb'] as String?);
    if (context.mounted) toast(context, 'Saving "${s['title']}" for offline');
  }
}

class SatasMusicPage extends StatefulWidget {
  const SatasMusicPage({super.key});
  @override
  State<SatasMusicPage> createState() => _SatasMusicPageState();
}

class _SatasMusicPageState extends State<SatasMusicPage> {
  int tab = 0;
  final seen = <int>{0}; // a tab is built the first time you open it
  int libKey = 0;

  static const tabs = [
    (Icons.home_rounded, 'Home'),
    (Icons.search_rounded, 'Search'),
    (Icons.library_music_rounded, 'Library'),
    if (!kFamily) (Icons.insights_rounded, 'Stats'),
  ];

  @override
  void initState() {
    super.initState();
    _Ctl.start();
    _Lists.load();
  }

  @override
  void dispose() {
    _Ctl.stop();
    super.dispose();
  }

  void _go(int i) {
    if (i == tab) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (i == 2) libKey++; // fresh history each time
      seen.add(i);
      tab = i;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _HomeTab(onSearch: () => _go(1)),
      const _SearchTab(),
      _LibraryTab(key: ValueKey(libKey)),
      if (!kFamily) const MusicPage(back: false),
    ];
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (did, _) => did ? null : _go(0),
      child: Column(children: [
        Expanded(
          child: Stack(children: [
            for (var i = 0; i < pages.length; i++)
              if (seen.contains(i))
                // the open tab fades and floats in; the others keep their state but draw nothing
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: i != tab,
                    child: ExcludeSemantics(
                      excluding: i != tab,
                      child: AnimatedSlide(
                        offset: i == tab ? Offset.zero : Offset(i < tab ? -0.06 : 0.06, 0),
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: i == tab ? 1 : 0,
                          duration: const Duration(milliseconds: 220),
                          child: TickerMode(enabled: i == tab, child: RepaintBoundary(child: i == 3 ? pages[i] : SafeArea(bottom: false, child: pages[i]))),
                        ),
                      ),
                    ),
                  ),
                ),
          ]),
        ),
        const _MiniPlayer(),
        _bar(context),
      ]),
    );
  }

  Widget _bar(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(14, 4, 14, 10 + MediaQuery.paddingOf(context).bottom),
        child: Glass(
          padding: const EdgeInsets.all(6),
          child: LayoutBuilder(builder: (_, c) {
            final w = c.maxWidth / tabs.length;
            return SizedBox(
              height: 52,
              child: Stack(children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutBack,
                  left: w * tab,
                  width: w,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(rad(20)),
                      gradient: LinearGradient(colors: [_accent.withValues(alpha: 0.38), AppColors.violet.withValues(alpha: 0.3)]),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    ),
                  ),
                ),
                Row(children: [
                  for (var i = 0; i < tabs.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _go(i),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          AnimatedScale(
                            scale: i == tab ? 1.12 : 1,
                            duration: const Duration(milliseconds: 360),
                            curve: Curves.easeOutBack,
                            child: Icon(tabs[i].$1, size: 23, color: i == tab ? Colors.white : AppColors.faint),
                          ),
                          const SizedBox(height: 2),
                          Text(tabs[i].$2, style: T.small.copyWith(color: i == tab ? Colors.white : AppColors.faint)),
                        ]),
                      ),
                    ),
                ]),
              ]),
            );
          }),
        ),
      );
}

// ---------------------------------------------------------------- Home

class _HomeTab extends StatefulWidget {
  final VoidCallback onSearch;
  const _HomeTab({required this.onSearch});
  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  Json? home;
  List<Json> quick = [];
  String? chip;
  String page = ''; // '' = for you, else a YouTube Music page id
  int _turn = 0;

  static const pages = [('', 'For you'), ('FEmusic_charts', 'Charts'), ('FEmusic_new_releases', 'New'), ('FEmusic_moods_and_genres', 'Moods')];

  void _open(String p) {
    if (p == page) return;
    setState(() {
      page = p;
      chip = null;
      home = null;
    });
    _load();
  }
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => failed = false);
    final turn = ++_turn; // an older, slower answer must not replace a newer one
    try {
      final f = page.isEmpty && chip == null ? PhoneApi.ytmQuick() : null;
      final h = page.isEmpty ? await PhoneApi.ytmHome(chip) : await PhoneApi.ytmPage(page);
      if (!mounted || turn != _turn) return;
      setState(() => home = h);
      final q = await f;
      if (mounted && q != null) setState(() => quick = q);
    } catch (_) {
      if (mounted && turn == _turn) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = home;
    final chips = asJsonList(h?['chips']);
    final sections = asJsonList(h?['sections']);
    final buttons = asJsonList(h?['buttons']);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.only(bottom: 24), physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 10, 8),
          child: Row(children: [
            IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.text)),
            Text('Music', style: T.big.copyWith(fontSize: 26)),
            const Spacer(),
            IconButton(onPressed: widget.onSearch, icon: const Icon(Icons.search_rounded, size: 26, color: AppColors.text)),
          ]),
        ),
        _chips([for (final p in pages) _chip(p.$2, page == p.$1, () => _open(p.$1))]),
        if (page.isEmpty && chips.isNotEmpty) ...[
          const SizedBox(height: 8),
          _chips([
            for (final c in chips)
              _chip('${c['title']}', chip == c['params'], () {
                setState(() {
                  chip = chip == c['params'] ? null : c['params'] as String?;
                  home = null;
                });
                _load();
              }),
          ]),
        ],
        if (buttons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: LayoutBuilder(
              builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
                for (final (i, b) in buttons.indexed)
                  SizedBox(
                    width: (c.maxWidth - 10) / 2,
                    child: Glass(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
                      radius: 20,
                      tint: [AppColors.cyan, AppColors.violet, AppColors.pink, AppColors.green, AppColors.amber][i % 5],
                      onTap: () => SubPage.open(context, _MoodPage('${b['title']}', '${b['id']}', '${b['params'] ?? ''}')),
                      child: Text('${b['title']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ]),
            ),
          ),
        if (h == null && !failed) const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator())),
        if (failed)
          Padding(
            padding: const EdgeInsets.all(40),
            child: Column(children: [
              const Text('Could not load. Check the internet.', style: TextStyle(color: _grey)),
              TextButton(onPressed: _load, child: const Text('Try again')),
            ]),
          ),
        if (quick.isNotEmpty && page.isEmpty && chip == null) _Shelf(title: 'Quick picks', sub: 'From what you played', items: quick, grid: true),
        for (final s in sections) _Shelf(title: '${s['title']}', items: asJsonList(s['items']), grid: s['grid'] == true),
      ]),
    );
  }
}

/// One mood or genre, e.g. "Chill" or "Bollywood".
class _MoodPage extends StatefulWidget {
  final String title, id, params;
  const _MoodPage(this.title, this.id, this.params);
  @override
  State<_MoodPage> createState() => _MoodPageState();
}

class _MoodPageState extends State<_MoodPage> {
  late Future<Json> f = PhoneApi.ytmPage(widget.id, widget.params);
  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: SafeArea(
            bottom: false,
            child: FutureBuilder<Json>(
              future: f,
              builder: (_, s) => ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                _bar(context, widget.title),
                if (s.hasError)
                  Center(child: TextButton(onPressed: () => setState(() => f = PhoneApi.ytmPage(widget.id, widget.params)), child: const Text('Could not load. Try again')))
                else if (!s.hasData)
                  const Padding(padding: EdgeInsets.all(60), child: Center(child: CircularProgressIndicator())),
                for (final x in asJsonList(s.data?['sections'])) _Shelf(title: '${x['title']}', items: asJsonList(x['items']), grid: x['grid'] == true),
              ]),
            ),
          ),
        ),
        const _MiniPlayer(bottom: true),
      ]);
}

Widget _bar(BuildContext context, String title) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 16, 0),
      child: Row(children: [
        IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.text)),
        Expanded(child: Text(title, style: T.num, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ]),
    );

class _Shelf extends StatelessWidget {
  final String title;
  final String? sub;
  final List<Json> items;
  final bool grid;
  const _Shelf({required this.title, this.sub, required this.items, this.grid = false});

  void _open(BuildContext context, Json it, List<Json> songs) {
    if (it['kind'] == 'list') {
      SubPage.open(context, _ListPage(id: '${it['browseId']}', title: '${it['title']}', thumb: it['thumb']));
    } else {
      _Ctl.play(songs, songs.indexOf(it));
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = items.where((e) => e['kind'] != 'list').toList();
    final w = MediaQuery.of(context).size.width;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (sub != null) Text(sub!.toUpperCase(), style: T.label),
            if (title.isNotEmpty) Text(title, style: T.num),
          ]),
        ),
        const SizedBox(height: 12),
        if (grid)
          SizedBox(
            height: items.length.clamp(1, 4) * 60.0,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: _Snap(w * 0.86),
              padding: const EdgeInsets.only(left: 4),
              itemCount: (items.length / 4).ceil(),
              itemBuilder: (_, c) => SizedBox(
                width: w * 0.86,
                child: Column(children: [
                  for (final it in items.skip(c * 4).take(4)) SizedBox(height: 60, child: _SongRow(it, onTap: () => _open(context, it, songs), dense: true)),
                ]),
              ),
            ),
          )
        else
          SizedBox(
            height: 216,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final it = items[i];
                return Jelly(
                  child: GestureDetector(
                  onTap: () => _open(context, it, songs),
                  onLongPress: it['kind'] == 'list' ? null : () => _songMenu(context, it),
                  child: SizedBox(
                    width: 150,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _img(it['thumb'], 150, r: 20, round: it['round'] == true),
                      const SizedBox(height: 8),
                      Text('${it['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: T.body.copyWith(fontWeight: FontWeight.w700, height: 1.2)),
                      Text('${it['sub'] ?? it['artist'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
                    ]),
                  ),
                  ),
                );
              },
            ),
          ),
      ]),
    );
  }
}

/// Columns of songs stop neatly at the left edge, like pages.
class _Snap extends ScrollPhysics {
  final double step;
  const _Snap(this.step, {super.parent});
  @override
  _Snap applyTo(ScrollPhysics? a) => _Snap(step, parent: buildParent(a));
  @override
  Simulation? createBallisticSimulation(ScrollMetrics p, double v) {
    var i = p.pixels / step;
    if (v.abs() > 120) i += v > 0 ? 0.5 : -0.5;
    final to = (i.roundToDouble() * step).clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return null;
    return ScrollSpringSimulation(const SpringDescription(mass: 1, stiffness: 180, damping: 24), p.pixels, to, v);
  }
}

// ---------------------------------------------------------------- song row + menu

void _songMenu(BuildContext context, Json s) {
  glassSheet<void>(
    context,
    (ctx) => SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: _img(s['thumb'], 48),
          title: Text('${s['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${s['artist'] ?? ''}', style: const TextStyle(color: _grey)),
        ),
        const Divider(height: 1, color: Colors.white12),
        ListTile(
            leading: const Icon(Icons.radio_rounded),
            title: const Text('Start radio'),
            onTap: () {
              Navigator.pop(ctx);
              _Ctl.play([s], 0);
            }),
        ListTile(
            leading: const Icon(Icons.playlist_play_rounded),
            title: const Text('Play next'),
            onTap: () {
              Navigator.pop(ctx);
              PhoneApi.ytmAddNext([_Ctl.clean(s)]);
            }),
        ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: const Text('Add to queue'),
            onTap: () {
              Navigator.pop(ctx);
              PhoneApi.ytmAddNext([_Ctl.clean(s)], end: true);
            }),
        ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Add to playlist'),
            onTap: () {
              Navigator.pop(ctx);
              _Lists.addTo(context, s);
            }),
        ListTile(
            leading: Icon(_Ctl.likes.value.contains('${s['id']}') ? Icons.thumb_up_rounded : Icons.thumb_up_outlined),
            title: Text(_Ctl.likes.value.contains('${s['id']}') ? 'Remove from liked songs' : 'Add to liked songs'),
            onTap: () {
              Navigator.pop(ctx);
              _Ctl.toggleLike(s);
            }),
        ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Save for offline'),
            onTap: () {
              Navigator.pop(ctx);
              _Ctl.save(context, s);
            }),
      ]),
    ),
  );
}

class _SongRow extends StatelessWidget {
  final Json s;
  final VoidCallback onTap;
  final bool dense;
  final bool selected;
  final bool selecting;
  final VoidCallback? onLongPress;
  const _SongRow(this.s, {required this.onTap, this.dense = false, this.selected = false, this.selecting = false, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final sub = ['${s['artist'] ?? ''}', _time((s['ms'] ?? 0) as num)].where((e) => e.isNotEmpty).join(' • ');
    return ValueListenableBuilder<Json>(
      valueListenable: _Ctl.st,
      builder: (_, st, __) {
        final now = st['on'] == true && (st['id'] == s['id'] || (s['uri'] != null && st['uri'] == s['uri']));
        return InkWell(
          onTap: onTap,
          onLongPress: onLongPress ?? (s['id'] is String ? () => _songMenu(context, s) : null),
          borderRadius: BorderRadius.circular(rad(16)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(rad(16)),
              color: selected ? _accent.withValues(alpha: 0.2) : now ? Colors.white.withValues(alpha: 0.07) : Colors.transparent,
            ),
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: dense ? 6 : 8),
            child: Row(children: [
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: selected ? _accent : _grey),
                ),
              Stack(alignment: Alignment.center, children: [
                _img(s['thumb'], 48),
                if (now) Container(width: 48, height: 48, color: Colors.black45, alignment: Alignment.center, child: _Bars(st['playing'] == true)),
              ]),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('${s['title']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: now ? _accent : Colors.white)),
                  if (sub.isNotEmpty)
                    Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _grey, fontSize: 13)),
                ]),
              ),
              if (!selecting && s['id'] is String)
                IconButton(icon: const Icon(Icons.more_vert_rounded, color: _grey), onPressed: () => _songMenu(context, s)),
            ]),
          ),
        );
      },
    );
  }
}

/// Small dancing bars on the song that plays now.
class _Bars extends StatefulWidget {
  final bool on;
  const _Bars(this.on);
  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  @override
  void initState() {
    super.initState();
    if (widget.on) c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_Bars o) {
    super.didUpdateWidget(o);
    if (widget.on != o.on) widget.on ? c.repeat(reverse: true) : c.animateTo(0.15);
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: c,
        builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final p in const [0.0, 0.45, 0.2])
            Container(
              width: 4,
              height: 6 + 16 * ((c.value + p) % 1.0 - 0.5).abs() * 2,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(3)),
            ),
        ]),
      );
}

// ---------------------------------------------------------------- album / playlist

class _ListPage extends StatefulWidget {
  final String id, title;
  final Object? thumb;
  const _ListPage({required this.id, required this.title, this.thumb});
  @override
  State<_ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<_ListPage> {
  Json? d;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    PhoneApi.ytmBrowse(widget.id).then((v) {
      if (mounted) setState(() => d = v);
    }).catchError((_) {
      if (mounted) setState(() => failed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final songs = asJsonList(d?['songs']);
    final shelves = asJsonList(d?['shelves']);
    return Column(children: [
      Expanded(
        child: SafeArea(
          bottom: false,
          child: d == null
              ? Column(children: [
                  _bar(context, widget.title),
                  Expanded(child: Center(child: failed ? const Text('Could not load', style: T.sub) : const CircularProgressIndicator())),
                ])
              : CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
                  SliverToBoxAdapter(
                    child: Column(children: [
                      _bar(context, ''),
                      Container(
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(rad(28)), boxShadow: [BoxShadow(color: _accent.withValues(alpha: 0.25), blurRadius: 40, offset: const Offset(0, 14))]),
                        child: _img('${d!['thumb']}'.startsWith('http') ? d!['thumb'] : widget.thumb, 210, r: 28, round: widget.id.startsWith('UC')),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 4),
                        child: Text('${d!['title']}'.isEmpty ? widget.title : '${d!['title']}', textAlign: TextAlign.center, style: T.big.copyWith(fontSize: 24)),
                      ),
                      if ('${d!['sub']}'.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text('${d!['sub']}', textAlign: TextAlign.center, style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis)),
                      Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          _round(Icons.download_rounded, 'Save all for offline', songs.isEmpty ? null : () => _saveAll(songs)),
                          const SizedBox(width: 14),
                          GlassButton('Play', icon: Icons.play_arrow_rounded, onPressed: songs.isEmpty ? null : () => _Ctl.play(songs, 0, radio: false)),
                          const SizedBox(width: 14),
                          _round(Icons.shuffle_rounded, 'Shuffle', songs.isEmpty ? null : () => PhoneApi.musicPlay(songs.map(_Ctl.clean).toList(), 0, shuffle: true)),
                        ]),
                      ),
                    ]),
                  ),
                  SliverList.builder(itemCount: songs.length, itemBuilder: (_, i) => _SongRow(songs[i], onTap: () => _Ctl.play(songs, i, radio: false))),
                  SliverToBoxAdapter(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (songs.isEmpty && shelves.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Text('No songs here', textAlign: TextAlign.center, style: T.sub)),
                      for (final s in shelves) _Shelf(title: '${s['title']}', items: asJsonList(s['items']), grid: s['grid'] == true),
                      const SizedBox(height: 24),
                    ]),
                  ),
                ]),
        ),
      ),
      const _MiniPlayer(bottom: true),
    ]);
  }

  Widget _round(IconData i, String tip, VoidCallback? onTap) => Jelly(
        child: IconButton(
          tooltip: tip,
          onPressed: onTap,
          style: IconButton.styleFrom(backgroundColor: _card, minimumSize: const Size(50, 50)),
          icon: Icon(i, color: AppColors.text),
        ),
      );

  Future<void> _saveAll(List<Json> songs) async {
    for (final s in songs) {
      await PhoneApi.dlStart(
          url: 'https://music.youtube.com/watch?v=${s['id']}', kind: 'audio', quality: 'mp3', title: '${s['title']}', thumb: s['thumb'] as String?);
    }
    if (mounted) toast(context, 'Saving ${songs.length} songs for offline');
  }
}

// ---------------------------------------------------------------- Search

class _SearchTab extends StatefulWidget {
  const _SearchTab();
  @override
  State<_SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<_SearchTab> {
  final c = TextEditingController();
  final focus = FocusNode();
  List<Json> found = [];
  List<String> sugg = [], recent = [];
  String kind = 'songs', last = '';
  bool busy = false;
  Timer? _deb;

  static const kinds = [('songs', 'Songs'), ('videos', 'Videos'), ('albums', 'Albums'), ('artists', 'Artists'), ('playlists', 'Playlists')];

  @override
  void initState() {
    super.initState();
    _recent();
  }

  @override
  void dispose() {
    _deb?.cancel();
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _recent() async {
    final r = await PhoneApi.ytmSearches();
    if (mounted) setState(() => recent = r);
  }

  void _typed(String v) {
    setState(() {});
    _deb?.cancel();
    if (v.trim().isEmpty) {
      setState(() => sugg = []);
      return;
    }
    _deb = Timer(const Duration(milliseconds: 220), () async {
      final r = await PhoneApi.ytmSuggest(v.trim());
      if (mounted && c.text.trim() == v.trim()) setState(() => sugg = r);
    });
  }

  Future<void> _go([String? q]) async {
    final v = (q ?? c.text).trim();
    if (v.isEmpty) return;
    c.text = v;
    focus.unfocus();
    setState(() {
      busy = true;
      sugg = [];
      last = v;
    });
    try {
      final r = v.contains('list=') ? await PhoneApi.ytmPlaylist(v) : await PhoneApi.ytmSearchKind(v, kind);
      if (!mounted || last != v) return;
      setState(() => found = r);
      if (r.isEmpty) toast(context, 'Nothing found');
    } catch (_) {
      if (mounted) toast(context, 'Search failed. Check the internet.');
    } finally {
      if (mounted) setState(() => busy = false);
      _recent();
    }
  }

  @override
  Widget build(BuildContext context) {
    final typing = focus.hasFocus || found.isEmpty;
    final q = c.text.trim();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: TextField(
          controller: c,
          focusNode: focus,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _go(),
          onTap: () => setState(() {}),
          onChanged: _typed,
          decoration: InputDecoration(
            hintText: 'Search songs, artists, albums',
            filled: true,
            fillColor: _card,
            hintStyle: T.sub,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                          c.clear();
                          sugg = [];
                          found = [];
                          focus.requestFocus();
                        })),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
          ),
        ),
      ),
      if (found.isNotEmpty && !focus.hasFocus)
        _chips([
          for (final k in kinds)
            _chip(k.$2, kind == k.$1, () {
              setState(() => kind = k.$1);
              _go(last);
            }),
        ]),
      AnimatedOpacity(opacity: busy ? 1 : 0, duration: const Duration(milliseconds: 200), child: LinearProgressIndicator(minHeight: 2, color: _accent, backgroundColor: Colors.transparent)),
      Expanded(
        child: typing && (q.isNotEmpty ? sugg.isNotEmpty : recent.isNotEmpty)
            ? ListView(children: [
                if (q.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
                    child: Row(children: [
                      const Text('Recent searches', style: TextStyle(color: _grey, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      TextButton(
                          onPressed: () async {
                            await PhoneApi.ytmForgetSearch();
                            _recent();
                          },
                          child: const Text('Clear all')),
                    ]),
                  ),
                for (final t in q.isEmpty ? recent : sugg)
                  ListTile(
                    leading: Icon(q.isEmpty ? Icons.history_rounded : Icons.search_rounded, color: _grey),
                    title: Text(t),
                    trailing: q.isEmpty
                        ? IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.close_rounded, color: _grey, size: 20),
                            onPressed: () async {
                              await PhoneApi.ytmForgetSearch(t);
                              _recent();
                            })
                        : IconButton(
                            tooltip: 'Edit',
                            icon: const Icon(Icons.north_west_rounded, color: _grey, size: 20),
                            onPressed: () {
                              c.text = t;
                              c.selection = TextSelection.collapsed(offset: t.length);
                              _typed(t);
                            }),
                    onTap: () => _go(t),
                  ),
              ])
            : found.isEmpty
                ? const Center(
                    child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('Plays without ads, also with the screen off.\nLong-press a song for radio, queue, like or save.',
                        textAlign: TextAlign.center, style: TextStyle(color: _grey)),
                  ))
                : ListView.builder(
                    itemCount: found.length,
                    itemBuilder: (_, i) {
                      final it = found[i];
                      if (it['kind'] == 'list') {
                        return ListTile(
                          leading: _img(it['thumb'], 52, round: it['round'] == true),
                          title: Text('${it['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${it['sub'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _grey)),
                          onTap: () => SubPage.open(context, _ListPage(id: '${it['browseId']}', title: '${it['title']}', thumb: it['thumb'])),
                        );
                      }
                      final songs = found.where((e) => e['kind'] != 'list').toList();
                      return _SongRow(it, onTap: () => _Ctl.play(songs, songs.indexOf(it)));
                    },
                  ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- Library (history, liked, downloads, auto-download)

class _LibraryTab extends StatefulWidget {
  const _LibraryTab({super.key});
  @override
  State<_LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<_LibraryTab> {
  String part = 'history';
  List<Json> hist = [], saved = [];
  bool histOn = true;
  bool readAll = true;
  List<Map<String, dynamic>> follow = [];
  final sel = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _key(Json s) => part == 'saved' ? '${s['uri']}' : '${s['id']}';

  Future<void> _load() async {
    final h = await PhoneApi.ytmHistory();
    final s = await PhoneApi.musicSongs();
    final f = jsonDecode(await PhoneApi.musicFollowList()) as List;
    final ra = await PhoneApi.musicCanReadAll();
    await _Ctl.loadLikes();
    if (!mounted) return;
    setState(() {
      hist = asJsonList(h['items']);
      histOn = h['on'] != false;
      readAll = ra;
      saved = s;
      follow = f.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      sel.clear();
    });
  }

  List<Json> get _items => part == 'history' ? hist : part == 'liked' ? _Ctl.likeItems : part == 'saved' ? saved : const [];

  Future<void> _deleteSel() async {
    final n = sel.length;
    final what = part == 'saved' ? 'Delete $n saved song${n == 1 ? '' : 's'} from the phone?' : 'Remove $n song${n == 1 ? '' : 's'}?';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(what),
        content: Text(part == 'saved' ? 'The files are deleted. This cannot be undone.' : 'Only the list changes. Songs are not deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(part == 'saved' ? 'Delete' : 'Remove')),
        ],
      ),
    );
    if (ok != true) return;
    if (part == 'saved') {
      await PhoneApi.musicDelete(sel.toList());
    } else {
      await PhoneApi.ytmForget(sel.toList(), likes: part == 'liked');
    }
    await _load();
  }

  Widget _lists() => ValueListenableBuilder<int>(
        valueListenable: _Lists.changes,
        builder: (context, _, _) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            GlassButton('New playlist', icon: Icons.add_rounded, primary: false, expand: true, onPressed: () async {
              final n = await _Lists.askName(context, 'New playlist');
              if (n == null) return;
              _Lists.all.add({'name': n, 'items': <Json>[]});
              _Lists.save();
            }),
            const SizedBox(height: 12),
            if (_Lists.all.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Make a playlist, then hold any song › Add to playlist.', style: T.sub, textAlign: TextAlign.center)),
            for (final l in _Lists.all)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Glass(
                  padding: const EdgeInsets.all(10),
                  radius: 20,
                  onTap: () => SubPage.open(context, _MyListPage(l)),
                  child: Row(children: [
                    _img(asJsonList(l['items']).firstOrNull?['thumb'], 54, r: 14),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${l['name']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text('${(l['items'] as List).length} songs', style: T.small),
                      ]),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
                  ]),
                ),
              ),
          ]),
        ),
      );

  Future<void> _addFollow() async {
    final c = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Follow a playlist'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('New songs in this playlist are saved as MP3, only on Wi-Fi.', style: TextStyle(color: _grey)),
          const SizedBox(height: 10),
          TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'https://music.youtube.com/playlist?list=…')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Follow')),
        ],
      ),
    );
    if (url == null) return;
    if (!url.contains('list=')) {
      if (mounted) toast(context, 'That is not a playlist link');
      return;
    }
    await PhoneApi.musicFollowAdd(url, '');
    await _load();
    _sync();
  }

  Future<void> _sync() async {
    if (mounted) toast(context, 'Checking your playlists…');
    final n = await PhoneApi.musicSyncNow();
    await _load();
    if (mounted) toast(context, n == 0 ? 'No new songs' : '$n new songs are downloading');
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final selecting = sel.isNotEmpty;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: selecting
              ? Row(children: [
                  IconButton(onPressed: () => setState(sel.clear), icon: const Icon(Icons.close_rounded)),
                  Text('${sel.length} selected', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  TextButton(
                      onPressed: () => setState(() => sel.length == items.length ? sel.clear() : sel.addAll(items.map(_key))),
                      child: Text(sel.length == items.length ? 'None' : 'All')),
                  IconButton(tooltip: 'Delete', onPressed: _deleteSel, icon: Icon(Icons.delete_outline_rounded, color: _accent)),
                ])
              : Row(children: [
                  Padding(padding: const EdgeInsets.fromLTRB(4, 10, 0, 8), child: Text('Library', style: T.big.copyWith(fontSize: 26))),
                ]),
        ),
        _chips([
          for (final p in const [('history', 'History'), ('liked', 'Liked'), ('lists', 'Playlists'), ('saved', 'Downloads & phone'), ('auto', 'Auto-download')])
            _chip(p.$2, part == p.$1, () => setState(() {
                  part = p.$1;
                  sel.clear();
                })),
        ]),
        const SizedBox(height: 6),
        if (part == 'lists') _lists(),
        if (part == 'saved' && !readAll)
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: const Text('Show songs already on this phone'),
            subtitle: const Text('Needs "Music and audio" access. Call and voice recordings stay hidden.', style: TextStyle(color: _grey)),
            trailing: FilledButton.tonal(
                onPressed: () async {
                  await PhoneApi.musicAskRead();
                  await Future.delayed(const Duration(seconds: 4));
                  _load();
                },
                child: const Text('Allow')),
          ),
        if (part == 'history')
          SwitchListTile(
            value: histOn,
            title: const Text('Remember what I play'),
            subtitle: const Text('Only on this phone. Used for Quick picks. Turning it off clears it.', style: TextStyle(color: _grey)),
            onChanged: (v) async {
              await PhoneApi.ytmHistOn(v);
              _load();
            },
          ),
        if (part != 'auto' && part != 'lists') ...[
          if (items.isNotEmpty && !selecting)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
              child: Row(children: [
                Text('${items.length} songs · long-press to select', style: const TextStyle(color: _grey, fontSize: 12.5)),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => part == 'saved' ? PhoneApi.musicPlay(items, 0, shuffle: true) : PhoneApi.musicPlay(items.map(_Ctl.clean).toList(), 0, shuffle: true),
                  icon: const Icon(Icons.shuffle_rounded, size: 18),
                  label: const Text('Shuffle'),
                ),
              ]),
            ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Text(
                  part == 'history'
                      ? 'Songs you play show up here.'
                      : part == 'liked'
                          ? 'Long-press a song › Add to liked songs.'
                          : 'Songs you save for offline show up here.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _grey)),
            ),
          for (var i = 0; i < items.length; i++)
            _SongRow(
              items[i],
              selecting: selecting,
              selected: sel.contains(_key(items[i])),
              onLongPress: () => setState(() => sel.add(_key(items[i]))),
              onTap: () {
                if (selecting) {
                  setState(() => sel.contains(_key(items[i])) ? sel.remove(_key(items[i])) : sel.add(_key(items[i])));
                } else if (part == 'saved') {
                  PhoneApi.musicPlay(items, i);
                } else {
                  _Ctl.play(items, i, radio: part == 'history');
                }
              },
            ),
        ] else if (part == 'auto') ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text('Follow a playlist and Satas saves every new song in it as MP3, only on Wi-Fi. Nothing runs while this list is empty.',
                style: TextStyle(color: _grey)),
          ),
          for (final f in follow)
            ListTile(
              leading: Icon(Icons.playlist_play_rounded, color: _accent),
              title: Text('${f['name']}'.isEmpty ? '${f['url']}' : '${f['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${(f['done'] as List?)?.length ?? 0} songs saved', style: const TextStyle(color: _grey)),
              trailing: IconButton(
                tooltip: 'Stop following',
                icon: const Icon(Icons.close_rounded),
                onPressed: () async {
                  await PhoneApi.musicFollowRemove('${f['url']}');
                  _load();
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _addFollow, icon: const Icon(Icons.add_rounded), label: const Text('Follow playlist'))),
              if (follow.isNotEmpty) ...[
                const SizedBox(width: 10),
                Expanded(child: OutlinedButton.icon(onPressed: _sync, icon: const Icon(Icons.sync_rounded), label: const Text('Check now'))),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}

/// A playlist you made: play, reorder by holding, swipe a song away.
class _MyListPage extends StatefulWidget {
  final Json l;
  const _MyListPage(this.l);
  @override
  State<_MyListPage> createState() => _MyListPageState();
}

class _MyListPageState extends State<_MyListPage> {
  late List<Json> items = asJsonList(widget.l['items']);

  void _save() {
    widget.l['items'] = items;
    _Lists.save();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Row(children: [
                Expanded(child: _bar(context, '${widget.l['name']}')),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, color: AppColors.text),
                  onSelected: (v) async {
                    if (v == 'name') {
                      final n = await _Lists.askName(context, 'Rename', '${widget.l['name']}');
                      if (n != null) setState(() => widget.l['name'] = n);
                      _Lists.save();
                    } else if (v == 'save') {
                      for (final s in items.where((e) => '${e['id']}'.length == 11)) {
                        await PhoneApi.dlStart(url: 'https://music.youtube.com/watch?v=${s['id']}', kind: 'audio', quality: 'mp3', title: '${s['title']}', thumb: s['thumb'] as String?);
                      }
                      if (context.mounted) toast(context, 'Saving for offline');
                    } else {
                      _Lists.all.remove(widget.l);
                      _Lists.save();
                      if (context.mounted) Navigator.of(context).pop();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'name', child: Text('Rename')),
                    PopupMenuItem(value: 'save', child: Text('Save all for offline')),
                    PopupMenuItem(value: 'del', child: Text('Delete playlist')),
                  ],
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(children: [
                  Expanded(child: GlassButton('Play', icon: Icons.play_arrow_rounded, expand: true, onPressed: items.isEmpty ? null : () => _Ctl.play(items, 0, radio: false))),
                  const SizedBox(width: 10),
                  Expanded(child: GlassButton('Shuffle', icon: Icons.shuffle_rounded, primary: false, expand: true, onPressed: items.isEmpty ? null : () => PhoneApi.musicPlay(items, 0, shuffle: true))),
                ]),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  itemCount: items.length,
                  proxyDecorator: (c, _, _) => Material(color: Colors.transparent, child: c),
                  onReorderItem: (a, b) {
                    setState(() => items.insert(b, items.removeAt(a)));
                    _save();
                  },
                  itemBuilder: (_, i) => Dismissible(
                    key: ValueKey(items[i]['id']),
                    direction: DismissDirection.endToStart,
                    background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 24), child: const Icon(Icons.delete_rounded, color: AppColors.red)),
                    onDismissed: (_) {
                      setState(() => items.removeAt(i));
                      _save();
                    },
                    child: _SongRow(items[i], onLongPress: () {}, onTap: () => _Ctl.play(items, i, radio: false)),
                  ),
                ),
              ),
            ]),
          ),
        ),
        const _MiniPlayer(bottom: true),
      ]);
}

// ---------------------------------------------------------------- players

void _openPlayer(BuildContext context) => Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 460),
      reverseTransitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => const _FullPlayer(),
      transitionsBuilder: (_, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(c), child: child);
      },
    ));

class _MiniPlayer extends StatelessWidget {
  final bool bottom; // it is the last thing on the page, so it clears the phone's gesture bar
  const _MiniPlayer({this.bottom = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Json>(
      valueListenable: _Ctl.st,
      builder: (context, st, _) {
        final on = st['on'] == true;
        final dur = ((st['dur'] ?? 0) as num).toDouble(), pos = ((st['pos'] ?? 0) as num).toDouble();
        return AnimatedSize(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          child: !on
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: EdgeInsets.fromLTRB(14, 4, 14, bottom ? 10 + MediaQuery.paddingOf(context).bottom : 4),
                  child: GestureDetector(
                    onHorizontalDragEnd: (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() > 250) _Ctl.cmd(v < 0 ? 'next' : 'prev');
                    },
                    onVerticalDragEnd: (d) {
                      if ((d.primaryVelocity ?? 0) < -250) _openPlayer(context);
                    },
                    child: Glass(
                      padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                      radius: 22,
                      tint: _accent,
                      onTap: () => _openPlayer(context),
                      child: Row(children: [
                        _img(st['thumb'], 46, r: 14),
                        const SizedBox(width: 12),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            layoutBuilder: (c, p) => Stack(alignment: Alignment.centerLeft, children: [...p, ?c]),
                            child: Column(key: ValueKey('${st['id']}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${st['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                              Text('${st['artist']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.small),
                            ]),
                          ),
                        ),
                        Stack(alignment: Alignment.center, children: [
                          SizedBox(
                            width: 42,
                            height: 42,
                            child: CircularProgressIndicator(
                              value: st['loading'] == true ? null : (dur > 0 ? (pos / dur).clamp(0, 1) : 0),
                              strokeWidth: 2.5,
                              color: _accent,
                              backgroundColor: Colors.white12,
                            ),
                          ),
                          IconButton(onPressed: () => _Ctl.cmd('toggle'), icon: _playIcon(st['playing'] == true, 26)),
                        ]),
                        IconButton(onPressed: () => _Ctl.cmd('next'), icon: const Icon(Icons.skip_next_rounded, size: 28, color: AppColors.text)),
                      ]),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

Widget _playIcon(bool playing, double size) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: FadeTransition(opacity: a, child: c)),
      child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey(playing), size: size, color: Colors.white),
    );

class _FullPlayer extends StatefulWidget {
  const _FullPlayer();
  @override
  State<_FullPlayer> createState() => _FullPlayerState();
}

class _FullPlayerState extends State<_FullPlayer> {
  double? drag;

  @override
  void initState() {
    super.initState();
    _Ctl.start();
  }

  @override
  void dispose() {
    _Ctl.stop();
    super.dispose();
  }

  void _skip(int d) => _Ctl.cmd(d > 0 ? 'next' : 'prevsong');

  Future<void> _trash(Json st) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move this song to trash?'),
        content: Text('"${st['title']}" goes to the phone\'s trash. You can bring it back from there for 30 days.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Move to trash')),
        ],
      ),
    );
    if (ok != true) return;
    final idx = (st['index'] ?? 0) as int;
    final count = (st['count'] ?? 1) as int;
    if (!await PhoneApi.musicTrash('${st['uri']}')) {
      if (mounted) toast(context, 'Could not move it to trash');
      return;
    }
    if (count <= 1) {
      await PhoneApi.musicCmd('stop');
      if (mounted) Navigator.pop(context);
    } else {
      await PhoneApi.musicCmd('remove', idx); // the next song starts
    }
    if (mounted) toast(context, 'Moved to trash');
  }

  void _lyrics() => SubPage.open(context, LyricsPage(_Ctl.st));

  Future<void> _queue() async {
    var q = await PhoneApi.musicQueue();
    if (!mounted) return;
    await glassSheet<void>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final cur = (_Ctl.st.value['index'] ?? 0) as int;
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.7,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Up next', style: T.num),
              const Text('Swipe a song left to remove it', style: T.small),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: (q.length - cur).clamp(0, q.length),
                  itemBuilder: (_, k) {
                    final i = cur + k;
                    return Dismissible(
                      key: ValueKey('${q[i]['id']}$i${q.length}'),
                      direction: k == 0 ? DismissDirection.none : DismissDirection.endToStart,
                      background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 20), child: const Icon(Icons.playlist_remove_rounded, color: AppColors.red)),
                      onDismissed: (_) {
                        _Ctl.cmd('remove', i);
                        set(() => q = [...q]..removeAt(i));
                      },
                      child: _SongRow(q[i], onTap: () {
                        _Ctl.cmd('jump', i);
                        Navigator.pop(ctx);
                      }),
                    );
                  },
                ),
              ),
            ]),
          );
        },
      ),
    );
  }

  /// Speed, skip silence, equaliser, autoplay and the sleep timer.
  Future<void> _sound() async {
    await glassSheet<void>(
      context,
      (ctx) => ValueListenableBuilder<Json>(
        valueListenable: _Ctl.st,
        builder: (_, st, _) {
          final speed = ((st['speed'] ?? 1.0) as num).toDouble();
          final sleep = ((st['sleepLeft'] ?? 0) as num).toInt();
          Widget sec(String t, List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 16),
                Text(t.toUpperCase(), style: T.label),
                const SizedBox(height: 8),
                SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: c)),
              ]);
          return SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Sound', style: T.num),
              sec('Speed', [for (final v in const [50, 75, 100, 125, 150, 200]) _chip('${v / 100}×', (speed * 100).round() == v, () => _Ctl.cmd('speed', v))]),
              const _Mixer(),
              sec(sleep > 0 ? 'Sleep timer · ${(sleep / 60000).ceil()} min left' : 'Sleep timer', [
                _chip('Off', sleep <= 0, () => _Ctl.cmd('sleep', 0)),
                for (final m in const [10, 15, 30, 45, 60, 90]) _chip('$m min', false, () => _Ctl.cmd('sleep', m * 60000)),
              ]),
              const SizedBox(height: 10),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: st['auto'] != false, onChanged: (v) => _Ctl.cmd('auto', v ? 1 : 0),
                  title: const Text('Keep playing similar songs', style: T.body), subtitle: const Text('Adds more when the list is nearly over', style: T.small)),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: st['skip'] == true, onChanged: (v) => _Ctl.cmd('skip', v ? 1 : 0),
                  title: const Text('Skip silence', style: T.body), subtitle: const Text('Jumps over quiet gaps', style: T.small)),
            ]),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final cover = (size.width - 64).clamp(120.0, size.height * 0.42);
    return Scaffold(
      backgroundColor: AppColors.bg0,
      body: ValueListenableBuilder<Json>(
        valueListenable: _Ctl.st,
        builder: (context, st, _) {
          final dur = ((st['dur'] ?? 0) as num).toDouble(), pos = ((st['pos'] ?? 0) as num).toDouble();
          final rep = (st['repeat'] ?? 0) as int;
          final id = '${st['id']}';
          final online = id.length == 11;
          final playing = st['playing'] == true;
          final item = {'id': id, 'title': st['title'], 'artist': st['artist'], 'thumb': st['thumb'], 'ms': dur.toInt()};
          return Stack(fit: StackFit.expand, children: [
            const AppBackground(),
            _Backdrop('${st['thumb']}'),
            SafeArea(
              child: GestureDetector(
                onVerticalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v > 300) Navigator.pop(context);
                  if (v < -300) _queue();
                },
                child: Column(children: [
                  Row(children: [
                    IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: AppColors.text)),
                    Expanded(child: Text('NOW PLAYING', style: T.label, textAlign: TextAlign.center)),
                    IconButton(
                      tooltip: 'Stop',
                      onPressed: () {
                        PhoneApi.musicCmd('stop');
                        Navigator.pop(context);
                      },
                      icon: const Icon(Icons.close_rounded, color: AppColors.text),
                    ),
                  ]),
                  const Spacer(),
                  _CoverSwipe(
                    size: cover.toDouble(),
                    width: size.width,
                    playing: playing,
                    song: '$id|${st['index']}',
                    now: st['thumb'],
                    next: st['nextThumb'],
                    prev: st['prevThumb'],
                    onSkip: _skip,
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Glass(
                      padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
                      radius: 30,
                      child: Column(children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${st['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.num),
                                '${st['problem'] ?? ''}'.isNotEmpty
                                    ? Text('${st['problem']}', maxLines: 3, style: T.small.copyWith(color: AppColors.amber))
                                    : Text('${st['artist']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub),
                              ]),
                            ),
                            if (online)
                              ValueListenableBuilder<Set<String>>(
                                valueListenable: _Ctl.likes,
                                builder: (_, l, _) => IconButton(
                                  tooltip: 'Like',
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    _Ctl.toggleLike(item);
                                  },
                                  icon: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 320),
                                    transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.elasticOut), child: c),
                                    child: Icon(l.contains(id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, key: ValueKey(l.contains(id)), color: l.contains(id) ? _accent : AppColors.text),
                                  ),
                                ),
                              ),
                            if (online)
                              PopupMenuButton<String>(
                                icon: const Icon(Icons.more_vert_rounded, color: AppColors.text),
                                onSelected: (v) => v == 'save' ? _Ctl.save(context, item) : v == 'list' ? _Lists.addTo(context, item) : _Ctl.play([item], 0),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'save', child: Text('Save for offline')),
                                  PopupMenuItem(value: 'list', child: Text('Add to playlist')),
                                  PopupMenuItem(value: 'radio', child: Text('Start radio')),
                                ],
                              ),
                            if (!online && '${st['uri']}'.startsWith('content://'))
                              IconButton(tooltip: 'Move to trash', onPressed: () => _trash(st), icon: const Icon(Icons.delete_outline_rounded, color: AppColors.text)),
                          ]),
                        ),
                        SliderTheme(
                          data: SliderThemeData(
                            trackHeight: 5,
                            thumbShape: RoundSliderThumbShape(enabledThumbRadius: drag == null ? 6 : 9),
                            activeTrackColor: _accent,
                            inactiveTrackColor: Colors.white12,
                            thumbColor: Colors.white,
                            overlayColor: _accent.withValues(alpha: 0.2),
                          ),
                          child: Slider(
                            value: (drag ?? pos).clamp(0, dur > 0 ? dur : 1),
                            max: dur > 0 ? dur : 1,
                            onChanged: dur > 0 ? (v) => setState(() => drag = v) : null,
                            onChangeEnd: (v) async {
                              await _Ctl.cmd('seek', v.toInt());
                              if (mounted) setState(() => drag = null);
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(children: [
                            Text(_time(drag ?? pos).isEmpty ? '0:00' : _time(drag ?? pos), style: T.small),
                            const Spacer(),
                            Text(_time(dur), style: T.small),
                          ]),
                        ),
                        const SizedBox(height: 6),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                          IconButton(onPressed: () => _Ctl.cmd('shuffle'), icon: Icon(Icons.shuffle_rounded, color: st['shuffle'] == true ? _accent : AppColors.sub)),
                          IconButton(onPressed: () => _Ctl.cmd('prev'), icon: const Icon(Icons.skip_previous_rounded, size: 40, color: AppColors.text)),
                          Jelly(
                            child: GestureDetector(
                              onTap: () => _Ctl.cmd('toggle'),
                              child: Container(
                                width: 72,
                                height: 72,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_accent, AppColors.violet]),
                                  boxShadow: [BoxShadow(color: _accent.withValues(alpha: 0.45), blurRadius: 26, offset: const Offset(0, 8))],
                                ),
                                child: st['loading'] == true ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 3) : _playIcon(playing, 42),
                              ),
                            ),
                          ),
                          IconButton(onPressed: () => _skip(1), icon: const Icon(Icons.skip_next_rounded, size: 40, color: AppColors.text)),
                          IconButton(onPressed: () => _Ctl.cmd('repeat'), icon: Icon(rep == 1 ? Icons.repeat_one_rounded : Icons.repeat_rounded, color: rep == 0 ? AppColors.sub : _accent)),
                        ]),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    TextButton.icon(onPressed: _queue, icon: const Icon(Icons.queue_music_rounded), label: const Text('Up next')),
                    TextButton.icon(onPressed: _lyrics, icon: const Icon(Icons.lyrics_rounded), label: const Text('Lyrics')),
                    TextButton.icon(onPressed: _sound, icon: const Icon(Icons.tune_rounded), label: const Text('Sound')),
                  ]),
                  const SizedBox(height: 8),
                ]),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

/// The cover you can pull: the next or previous cover comes in with your finger, and only then the song changes.
class _CoverSwipe extends StatefulWidget {
  final double size, width;
  final bool playing;
  final String song;
  final dynamic now, next, prev;
  final void Function(int) onSkip;
  const _CoverSwipe({required this.size, required this.width, required this.playing, required this.song, this.now, this.next, this.prev, required this.onSkip});
  @override
  State<_CoverSwipe> createState() => _CoverSwipeState();
}

class _CoverSwipeState extends State<_CoverSwipe> with SingleTickerProviderStateMixin {
  late final c = AnimationController.unbounded(vsync: this); // -1 = next is in the middle, 1 = previous
  bool waiting = false;

  @override
  void didUpdateWidget(_CoverSwipe o) {
    super.didUpdateWidget(o);
    // the new song is here, so the cover that slid in is now the middle one
    if (o.song != widget.song) {
      waiting = false;
      c.stop();
      c.value = 0;
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _end(double v) async {
    final d = c.value < 0 ? 1 : -1;
    final can = d > 0 ? widget.next != null : widget.prev != null;
    if (can && (c.value.abs() > 0.28 || (v.abs() > 450 && v.sign == c.value.sign))) {
      waiting = true;
      HapticFeedback.selectionClick();
      await c.animateTo(-d.toDouble(), duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
      widget.onSkip(d);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (!mounted || !waiting) return;
      waiting = false; // the song did not change (end of the list)
    }
    c.animateTo(0, duration: const Duration(milliseconds: 420), curve: Curves.easeOutBack);
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.size + 26;
    Widget card(dynamic url) => Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rad(34)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 34, offset: const Offset(0, 18))],
          ),
          child: _img(url, widget.size, r: 34),
        );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => c.stop(),
      onHorizontalDragUpdate: (d) {
        if (waiting) return;
        final none = d.delta.dx < 0 ? widget.next == null && c.value <= 0 : widget.prev == null && c.value >= 0;
        c.value = (c.value + d.delta.dx / step * (none ? 0.25 : 1)).clamp(-1.0, 1.0);
      },
      onHorizontalDragEnd: (d) => waiting ? null : _end(d.primaryVelocity ?? 0),
      child: SizedBox(
        width: widget.width,
        height: widget.size + 20,
        child: AnimatedScale(
          scale: widget.playing ? 1 : 0.92,
          duration: const Duration(milliseconds: 460),
          curve: Curves.easeOutBack,
          child: AnimatedBuilder(
            animation: c,
            builder: (_, _) => Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
              for (final (k, url) in [(1, widget.next), (-1, widget.prev), (0, widget.now)])
                if (k == 0 || (url != null && c.value.sign == -k))
                  Transform.translate(
                    offset: Offset((k + c.value) * step, 0),
                    child: Transform.scale(scale: 1 - 0.12 * (k + c.value).abs().clamp(0, 1), child: RepaintBoundary(child: card(url))),
                  ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Equaliser bands, bass, surround, volume boost and room, changed while the song plays.
class _Mixer extends StatefulWidget {
  const _Mixer();
  @override
  State<_Mixer> createState() => _MixerState();
}

class _MixerState extends State<_Mixer> {
  Json m = {};
  static const rooms = ['Off', 'Small room', 'Medium room', 'Large room', 'Medium hall', 'Large hall', 'Plate'];
  // gains in dB from low to high notes, spread over the phone's own bands
  static const styles = <(String, List<double>, int, int)>[
    ('Flat', [0, 0, 0, 0, 0], 0, 0),
    ('Bass', [7, 4, 0, 0, 1], 700, 0),
    ('Vocal', [-2, 0, 4, 4, 1], 0, 0),
    ('Party', [5, 2, 0, 3, 5], 500, 400),
    ('Soft', [2, 1, 0, -2, -3], 150, 0),
    ('Bright', [-1, 0, 1, 4, 6], 0, 200),
    ('Night', [-3, 0, 3, 1, -2], 0, 0),
  ];

  @override
  void initState() {
    super.initState();
    _set(null);
  }

  Future<void> _set(Json? s) async {
    final r = asJson(await PhoneApi.call('musicMixer', {'set': s == null ? null : jsonEncode(s)}));
    if (mounted) setState(() => m = r);
  }

  List<int> get levels => ((m['levels'] as List?) ?? const []).map((e) => (e as num).toInt()).toList();

  Widget _bar(String k, String label, IconData i, int max) {
    final v = ((m[k] ?? 0) as num).toDouble();
    return Row(children: [
      Icon(i, size: 20, color: v > 0 ? _accent : AppColors.faint),
      const SizedBox(width: 10),
      SizedBox(width: 78, child: Text(label, style: T.body)),
      Expanded(
        child: Slider(
          value: v.clamp(0, max.toDouble()),
          max: max.toDouble(),
          activeColor: _accent,
          onChanged: (x) => setState(() => m = {...m, k: x.round()}),
          onChangeEnd: (x) => _set({k: x.round(), 'mix': true}),
        ),
      ),
      SizedBox(width: 38, child: Text('${(v * 100 / max).round()}%', style: T.small, textAlign: TextAlign.end)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = levels, hz = ((m['hz'] as List?) ?? const []).cast<num>();
    final lo = ((m['min'] ?? -1500) as num).toDouble(), hi = ((m['max'] ?? 1500) as num).toDouble();
    final on = m['on'] != false;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: Text('MIXER', style: T.label)),
        Switch(value: on, onChanged: (v) => _set({'mix': v})),
      ]),
      SizedBox(
        height: 40,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final s in styles)
            _chip(s.$1, false, () {
              final n = l.length;
              _set({
                'mix': true,
                'bass': s.$3,
                'wide': s.$4,
                'bands': [for (var i = 0; i < n; i++) ((s.$2[(n == 1 ? 0 : i * 4 / (n - 1)).round()]) * 100).clamp(lo, hi).round()],
              });
            }),
        ]),
      ),
      AnimatedOpacity(
        opacity: on ? 1 : 0.4,
        duration: const Duration(milliseconds: 200),
        child: Column(children: [
          if (l.isNotEmpty)
            SizedBox(
              height: 190,
              child: Row(children: [
                for (var i = 0; i < l.length; i++)
                  Expanded(
                    child: Column(children: [
                      const SizedBox(height: 8),
                      Text('${l[i] >= 0 ? '+' : ''}${(l[i] / 100).round()}', style: T.small),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            value: l[i].toDouble().clamp(lo, hi),
                            min: lo,
                            max: hi,
                            activeColor: _accent,
                            onChanged: (x) => setState(() => m = {...m, 'levels': [...l]..[i] = x.round()}),
                            onChangeEnd: (_) => _set({'bands': levels, 'mix': true}),
                          ),
                        ),
                      ),
                      Text(hz[i] >= 1000 ? '${(hz[i] / 1000).toStringAsFixed(hz[i] % 1000 == 0 ? 0 : 1)}k' : '${hz[i]}', style: T.small),
                    ]),
                  ),
              ]),
            ),
          _bar('bass', 'Bass', Icons.speaker_rounded, 1000),
          _bar('wide', 'Surround', Icons.surround_sound_rounded, 1000),
          _bar('loud', 'Louder', Icons.volume_up_rounded, 1500),
        ]),
      ),
      const SizedBox(height: 8),
      Text('ROOM', style: T.label),
      const SizedBox(height: 8),
      SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [for (var i = 0; i < rooms.length; i++) _chip(rooms[i], (m['room'] ?? 0) == i, () => _set({'room': i, 'mix': true}))])),
    ]);
  }
}

/// The cover, tiny and blurred, behind the whole player. Drawn once per song, so it costs nothing while playing.
class _Backdrop extends StatelessWidget {
  final String url;
  const _Backdrop(this.url);
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 700),
        child: !url.startsWith('http')
            ? const SizedBox.expand()
            : RepaintBoundary(
                key: ValueKey(url),
                child: Opacity(
                  opacity: 0.5,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 50, sigmaY: 50),
                    child: Image.network(url, fit: BoxFit.cover, width: double.infinity, height: double.infinity, cacheWidth: 60, errorBuilder: (_, _, _) => const SizedBox.expand()),
                  ),
                ),
              ),
      );
}
