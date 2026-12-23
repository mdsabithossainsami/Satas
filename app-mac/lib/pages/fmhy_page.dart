import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/bookmarks.dart';
import '../core/fmhy.dart';
import '../core/fmhy_extra.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'bookmarks_page.dart';
import 'tools/common.dart' show glassInput, niceDate;

/// Loads a category: the copy you updated last, else the one that came with the app.
class _Fmhy {
  static final _mem = <String, List<FmhySection>>{};
  static Map<String, dynamic> state = {}; // url -> [time, 1 works / 0 down, ms, message, times up, times checked]
  static final changes = ValueNotifier<int>(0);
  static File get _stateFile => File('${fmhyDir.path}/checks.json');
  static bool _read = false;

  static Future<void> _loadState() async {
    if (_read) return;
    _read = true;
    try {
      if (_stateFile.existsSync()) {
        state = asJson(jsonDecode(await _stateFile.readAsString()));
      } else {
        state = asJson(await Store.json('fmhy_state')); // where it was kept before
      }
    } catch (_) {}
  }

  static Future<void> saveState() async {
    try {
      if (!fmhyDir.existsSync()) fmhyDir.createSync(recursive: true);
      final tmp = File('${_stateFile.path}.tmp');
      await tmp.writeAsString(jsonEncode(state));
      await tmp.rename(_stateFile.path);
      if (Store.get('fmhy_state') != null) Store.put('fmhy_state', null);
    } catch (_) {}
  }

  static Future<List<FmhySection>> load(String id) async {
    if (_mem[id] case final m?) return m;
    await _loadState();
    if (id == 'free-video') return _mem[id] = freeVideo;
    List<FmhySection> parse(String s) => withMore(id, [for (final x in jsonDecode(s) as List) FmhySection.of(x)]);
    try {
      if (fmhyFile(id).existsSync()) return _mem[id] = parse(await fmhyFile(id).readAsString());
    } catch (_) {}
    return _mem[id] = parse(await rootBundle.loadString('assets/fmhy/$id.json'));
  }

  static List<FmhyLink> of(String id) => [for (final s in _mem[id] ?? const <FmhySection>[]) ...s.links];
  static Future<void> loadAll() async {
    for (final p in fmhyPages) {
      try {
        await load(p.id);
      } catch (_) {}
    }
    changes.value++;
  }

  /// Gets the newest list. Returns how many links came and went.
  static Future<(int, int)> update(String id) async {
    if (id == 'free-video') return (0, 0);
    final before = {for (final l in of(id)) l.url};
    _mem[id] = withMore(id, await downloadFmhy(id));
    final after = {for (final l in of(id)) l.url};
    changes.value++;
    return before.isEmpty ? (0, 0) : (after.difference(before).length, before.difference(after).length);
  }

  static int rank(FmhyLink l) {
    final s = state[l.url];
    return s is! List ? 1 : s[1] == 1 ? 0 : 2;
  }

  /// Links, looked at, working.
  static (int, int, int) count(Iterable<FmhyLink> l) {
    var n = 0, seen = 0, up = 0;
    for (final x in l) {
      n++;
      final r = rank(x);
      if (r != 1) seen++;
      if (r == 0) up++;
    }
    return (n, seen, up);
  }

  static DateTime? get lastCheck {
    var t = 0;
    for (final v in state.values) {
      if (v is List && v[0] is int && v[0] > t) t = v[0] as int;
    }
    return t == 0 ? null : DateTime.fromMillisecondsSinceEpoch(t * 1000);
  }

  // ---- the ping test: goes on when you open another page
  static String? what; // which category is tested now
  static int done = 0, total = 0;
  static bool _stop = false;
  static bool get busy => what != null;
  static void stop() => _stop = true;

  static Future<void> check(String name, List<FmhyLink> list) async {
    if (busy || list.isEmpty) return;
    what = name;
    done = 0;
    total = list.length;
    _stop = false;
    changes.value++;
    try {
      await InternetAddress.lookup('example.com').timeout(const Duration(seconds: 6));
      var shown = DateTime.now();
      await checkMany([for (final l in {for (final x in list) x.url: x}.values) Bm('', '', l.name, l.url, 0)], (b, r) {
        if (r.msg != 'No internet') {
          final o = state[b.url];
          final old = o is List && o.length > 5;
          state[b.url] = [r.at, r.works ? 1 : 0, r.ms ?? -1, r.msg, (old ? o[4] as int : 0) + (r.works ? 1 : 0), (old ? o[5] as int : 0) + 1];
        }
        done++;
        if (DateTime.now().difference(shown).inMilliseconds > 300) {
          shown = DateTime.now();
          changes.value++;
        }
        if (done % 200 == 0) saveState();
      }, parallel: 20, keepGoing: () => !_stop);
      await saveState();
    } catch (_) {
      // offline: the sites are not to blame
    }
    what = null;
    changes.value++;
  }
}

/// The FMHY bar in Explore: how many links and how many of them answer.
class FmhyBar extends StatefulWidget {
  const FmhyBar({super.key});
  @override
  State<FmhyBar> createState() => _FmhyBarState();
}

class _FmhyBarState extends State<FmhyBar> with _Watch<FmhyBar> {
  @override
  Widget build(BuildContext context) {
    final (n, seen, up) = _Fmhy.count([for (final p in fmhyPages) ..._Fmhy.of(p.id)]);
    return Glass(
      tint: AppColors.violet,
      onTap: () => SubPage.open(context, const FmhyHome()),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(children: [
        IconBadge(Icons.travel_explore_rounded, AppColors.violet, size: 46),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('FMHY collection', style: T.title),
            Text(
              _Fmhy.busy
                  ? 'Testing ${_Fmhy.what}: ${_Fmhy.done} of ${_Fmhy.total}'
                  : n == 0
                      ? 'Free films, tools, apps and learning sites in ${fmhyPages.length} categories'
                      : '$n free links in ${fmhyPages.length} categories • ${seen == 0 ? 'not tested yet' : '$up of $seen tested work'}',
              style: T.sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        const Icon(Icons.chevron_right_rounded, color: AppColors.faint),
      ]),
    );
  }
}

mixin _Watch<W extends StatefulWidget> on State<W> {
  void _changed() => mounted ? setState(() {}) : null;
  @override
  void initState() {
    super.initState();
    _Fmhy.changes.addListener(_changed);
    _Fmhy.loadAll();
  }

  @override
  void dispose() {
    _Fmhy.changes.removeListener(_changed);
    super.dispose();
  }

  /// "Ping test" button, or the progress while one runs.
  Widget _tester(String name, List<FmhyLink> Function() links) => _Fmhy.busy
      ? Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Testing ${_Fmhy.what}: ${_Fmhy.done} of ${_Fmhy.total}', style: T.sub),
              const SizedBox(height: 6),
              GlassBar(_Fmhy.total == 0 ? 0 : _Fmhy.done / _Fmhy.total),
            ]),
          ),
          const SizedBox(width: 12),
          GlassButton('Stop', icon: Icons.stop_rounded, primary: false, onPressed: _Fmhy.stop),
        ])
      : GlassButton('Ping test', icon: Icons.network_check_rounded, onPressed: () => _Fmhy.check(name, links()));
}

class FmhyHome extends StatefulWidget {
  const FmhyHome({super.key});
  @override
  State<FmhyHome> createState() => _FmhyHomeState();
}

class _FmhyHomeState extends State<FmhyHome> with _Watch<FmhyHome> {
  String q = '';
  int? step;

  Future<void> _update() async {
    setState(() => step = 0);
    var plus = 0, minus = 0, ok = 0;
    final l = fmhyPages.where((p) => !p.own).toList();
    for (final p in l) {
      try {
        final (a, b) = await _Fmhy.update(p.id);
        plus += a;
        minus += b;
        ok++;
      } catch (_) {}
      if (mounted) setState(() => step = step! + 1);
    }
    if (!mounted) return;
    setState(() => step = null);
    toast(context, ok == 0 ? 'Could not reach the FMHY list. Check your internet' : '$ok of ${l.length} lists updated: $plus new links, $minus gone');
  }

  DateTime? get _updated {
    DateTime? t;
    for (final p in fmhyPages) {
      final f = fmhyFile(p.id);
      if (!p.own && f.existsSync() && (t == null || f.lastModifiedSync().isAfter(t))) t = f.lastModifiedSync();
    }
    return t;
  }

  @override
  Widget build(BuildContext context) {
    final everything = [for (final p in fmhyPages) ..._Fmhy.of(p.id)];
    final (n, seen, up) = _Fmhy.count(everything);
    final hits = q.length < 2
        ? const <(FmhyPage, FmhySection, FmhyLink)>[]
        : [
            for (final p in fmhyPages)
              for (final s in _Fmhy._mem[p.id] ?? const <FmhySection>[])
                for (final l in s.links)
                  if ('${l.name} ${l.about} ${l.url}'.toLowerCase().contains(q)) (p, s, l),
          ].take(80).toList();
    final at = _updated, last = _Fmhy.lastCheck;
    return GlassPage(
      title: 'FMHY collection',
      subtitle: 'Free sites and tools, by category',
      back: true,
      actions: [IconButton(tooltip: 'Open the website', icon: const Icon(Icons.open_in_new_rounded, color: AppColors.text), onPressed: () => PhoneApi.openLink('https://fmhy.net/'))],
      children: [
        BigStats([
          ('Links', '$n', AppColors.cyan),
          ('Categories', '${fmhyPages.length}', AppColors.violet),
          ('Tested', '$seen', AppColors.blue),
          ('Working', '$up', AppColors.green),
        ]),
        Glass(
          child: Row(children: [
            Expanded(
              child: Text(
                [
                  at == null ? 'The lists that came with Satas' : 'Lists updated ${niceDate(at)}',
                  'new ones come by themselves every week',
                  if (last != null) 'last ping test ${ago(last.millisecondsSinceEpoch ~/ 1000)}',
                ].join(' • '),
                style: T.sub,
              ),
            ),
            const SizedBox(width: 12),
            GlassButton(step == null ? 'Update lists' : '$step/${fmhyPages.length - 1}', icon: Icons.refresh_rounded, primary: false, busy: step != null, onPressed: step == null ? _update : null),
            const SizedBox(width: 10),
            _Fmhy.busy ? SizedBox(width: 330, child: _tester('', () => const [])) : _tester('every category', () => everything),
          ]),
        ),
        TextField(onChanged: (v) => setState(() => q = v.trim().toLowerCase()), style: T.body, enableIMEPersonalizedLearning: false, decoration: glassInput('Search every category', icon: Icons.search_rounded)),
        if (q.length >= 2) ...[
          if (hits.isEmpty) const EmptyHint(Icons.search_off_rounded, 'Nothing found', 'Try a shorter word.'),
          if (hits.isNotEmpty)
            Glass(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(children: [for (final h in hits) FmhyRow(h.$3, bmColors[h.$1.color], hint: '${h.$1.name} › ${h.$2.name}')]),
            ),
        ] else
          LayoutBuilder(builder: (_, c) {
            final cols = (c.maxWidth / 280).floor().clamp(2, 4);
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final p in fmhyPages) SizedBox(width: (c.maxWidth - 12 * (cols - 1)) / cols - 0.01, height: 172, child: _tile(p)),
            ]);
          }),
        const Text('From the community list at fmhy.net, plus Satas\' own finds. Pirate film, torrent and cracked-app pages are left out. These are other people\'s sites: Satas has only tested if they answer.', style: T.small, textAlign: TextAlign.center),
      ],
    );
  }

  Widget _tile(FmhyPage p) {
    final (n, seen, up) = _Fmhy.count(_Fmhy.of(p.id));
    final c = bmColors[p.color];
    return Glass(
      padding: const EdgeInsets.all(14),
      onTap: () => SubPage.open(context, _FmhyPageView(p)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [IconBadge(bmIcons[p.icon] ?? Icons.star_rounded, c, size: 40), const Spacer(), Text(n == 0 ? '' : '$n', style: T.num.copyWith(color: c))]),
        const SizedBox(height: 10),
        Text(p.name, style: T.title.copyWith(fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(p.about, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
        const Spacer(),
        Text(seen == 0 ? 'Not tested yet' : '$up working${seen > up ? ' • ${seen - up} down' : ''}${seen < n ? ' • ${n - seen} not tested' : ''}',
            style: T.small.copyWith(color: seen == 0 ? null : AppColors.green), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 6),
        GlassBar(n == 0 ? 0 : up / n, colors: [AppColors.green, c], height: 6),
      ]),
    );
  }
}

class _FmhyPageView extends StatefulWidget {
  final FmhyPage p;
  const _FmhyPageView(this.p);
  @override
  State<_FmhyPageView> createState() => _FmhyPageViewState();
}

class _FmhyPageViewState extends State<_FmhyPageView> with _Watch<_FmhyPageView> {
  bool busy = false;

  Future<void> _update() async {
    setState(() => busy = true);
    try {
      final (a, b) = await _Fmhy.update(widget.p.id);
      if (mounted) toast(context, 'List updated: $a new, $b gone');
    } catch (e) {
      if (mounted) toast(context, 'Could not update. Check your internet');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = bmColors[widget.p.color];
    final l = _Fmhy._mem[widget.p.id];
    final (n, seen, up) = _Fmhy.count(_Fmhy.of(widget.p.id));
    return GlassPage(
      title: widget.p.name,
      subtitle: l == null ? null : '$n links in ${l.length} groups',
      back: true,
      children: [
        if (l == null) const Center(child: CircularProgressIndicator()),
        if (l != null) ...[
          BigStats([
            ('Links', '$n', c),
            ('Working', seen == 0 ? '—' : '$up', AppColors.green),
            ('Down', seen == 0 ? '—' : '${seen - up}', seen > up ? AppColors.red : AppColors.sub),
            ('Not tested', '${n - seen}', AppColors.sub),
          ]),
          if (_Fmhy.busy)
            _tester('', () => const [])
          else
            Wrap(spacing: 10, runSpacing: 10, children: [
              _tester(widget.p.name, () => _Fmhy.of(widget.p.id)),
              if (!widget.p.own) GlassButton('Get the newest list', icon: Icons.refresh_rounded, primary: false, busy: busy, onPressed: busy ? null : _update),
            ]),
          Glass(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final s in l)
                if (_Fmhy.count(s.links) case (final n, final seen, final up))
                  ListTile(
                    title: Text(s.name, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                    subtitle: Text(s.links.take(3).map((x) => x.name).join(', '), style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (seen > 0) Text('$up working', style: T.small.copyWith(color: AppColors.green)),
                      const SizedBox(width: 14),
                      SizedBox(width: 42, child: Text('$n', textAlign: TextAlign.right, style: T.title.copyWith(color: c))),
                    ]),
                    onTap: () => SubPage.open(context, _FmhySectionView(s, c)),
                  ),
            ]),
          ),
        ],
      ],
    );
  }
}

class _FmhySectionView extends StatefulWidget {
  final FmhySection s;
  final Color c;
  const _FmhySectionView(this.s, this.c);
  @override
  State<_FmhySectionView> createState() => _FmhySectionViewState();
}

class _FmhySectionViewState extends State<_FmhySectionView> with _Watch<_FmhySectionView> {
  @override
  Widget build(BuildContext context) {
    // working first, then not checked, then offline; starred ones lead inside each group
    final l = widget.s.links.indexed.toList()
      ..sort((a, b) {
        final r = _Fmhy.busy ? 0 : _Fmhy.rank(a.$2).compareTo(_Fmhy.rank(b.$2));
        if (r != 0) return r;
        if (a.$2.star != b.$2.star) return a.$2.star ? -1 : 1;
        return a.$1.compareTo(b.$1);
      });
    return GlassPage(
      title: widget.s.name,
      subtitle: '${l.length} links • ${l.where((x) => _Fmhy.rank(x.$2) == 0).length} working • + saves one to your links',
      back: true,
      children: [
        Align(alignment: Alignment.centerLeft, child: _tester(widget.s.name, () => widget.s.links)),
        Glass(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(children: [for (final x in l) FmhyRow(x.$2, widget.c)]),
        ),
      ],
    );
  }
}

class FmhyRow extends StatelessWidget {
  final FmhyLink l;
  final Color c;
  final String? hint;
  const FmhyRow(this.l, this.c, {super.key, this.hint});

  Future<void> _save(BuildContext context) async {
    await Bookmarks.load();
    if (!context.mounted) return;
    if (Bookmarks.data.hasUrl(l.url)) return toast(context, 'Already in your links');
    final cat = Bookmarks.data.catFor(guessCat(l.url, '${l.name} ${l.about}'));
    Bookmarks.data.links.add(Bm(bmId(), cat.id, l.name, l.url, nowSec()));
    await Bookmarks.save();
    if (context.mounted) toast(context, 'Saved in ${cat.name}');
  }

  /// Status, response time and how often it worked.
  Widget _status() {
    final st = _Fmhy.state[l.url];
    if (st is! List) return const SizedBox(width: 8);
    final ok = st[1] == 1;
    final ms = st.length > 2 ? st[2] as int : -1;
    final at = DateTime.fromMillisecondsSinceEpoch((st[0] as int) * 1000);
    final mins = DateTime.now().difference(at).inMinutes;
    final when = mins < 1 ? 'just now' : mins < 60 ? '$mins m ago' : (mins < 1440 ? '${mins ~/ 60} h ago' : '${mins ~/ 1440} d ago');
    final up = st.length > 5 && (st[5] as int) > 1 ? ' • ${((st[4] as int) * 100 / (st[5] as int)).round()}% up' : '';
    return Padding(
      padding: const EdgeInsets.only(left: 10, top: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(ok ? (ms >= 0 ? '$ms ms' : 'Working') : 'Down', style: T.num.copyWith(fontSize: 14, color: ok ? (ms >= 0 && ms > 1500 ? AppColors.amber : AppColors.green) : AppColors.red)),
        Text('${st.length > 3 && !ok ? '${st[3]} • ' : ''}$when$up', style: T.small),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _Fmhy.rank(l);
    return InkWell(
      onTap: () => PhoneApi.openLink(l.url),
      onLongPress: () => _save(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 12),
            child: Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: [AppColors.green, AppColors.faint, AppColors.red][r])),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(l.name, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (l.star) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.star_rounded, size: 15, color: AppColors.amber)),
              ]),
              if (l.about.isNotEmpty) Text(l.about, style: T.sub, maxLines: 3, overflow: TextOverflow.ellipsis),
              Text(hint ?? (Uri.tryParse(l.url)?.host ?? ''), style: T.small.copyWith(color: c.withValues(alpha: 0.85)), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          _status(),
          IconButton(tooltip: 'Save to my links', visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_rounded, size: 20), onPressed: () => _save(context)),
        ]),
      ),
    );
  }
}
