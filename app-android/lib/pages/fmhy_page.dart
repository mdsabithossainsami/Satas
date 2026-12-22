import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/bookmarks.dart';
import '../core/fmhy.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'bookmarks_page.dart';
import 'tools/common.dart' show glassInput;

/// Loads a category: the copy you updated last, else the one that came with the app.
class _Fmhy {
  static final _mem = <String, List<FmhySection>>{};
  static Map<String, dynamic> state = {}; // url -> [time, 1 works / 0 down]
  static File _file(String id) => File('${Directory.systemTemp.path}/fmhy_$id.json');

  static Future<List<FmhySection>> load(String id) async {
    if (_mem[id] case final m?) return m;
    if (state.isEmpty) state = asJson(await Store.json('fmhy_state'));
    String? s;
    try {
      if (_file(id).existsSync()) s = await _file(id).readAsString();
    } catch (_) {}
    List<FmhySection> parse(String s) => [for (final x in jsonDecode(s) as List) FmhySection.of(x)];
    try {
      if (s != null) return _mem[id] = parse(s);
    } catch (_) {}
    return _mem[id] = parse(await rootBundle.loadString('assets/fmhy/$id.json'));
  }

  static Future<void> update(String id) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await (await c.getUrl(Uri.parse(fmhyUrl(id)))).close().timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw Exception('The list is not reachable (${r.statusCode})');
      final s = parseFmhy(await r.transform(utf8.decoder).join().timeout(const Duration(seconds: 30)));
      if (s.isEmpty) throw Exception('The list was empty');
      _mem[id] = s;
      await _file(id).writeAsString(jsonEncode([for (final x in s) x.toJson()]));
    } finally {
      c.close(force: true);
    }
  }

  static int rank(FmhyLink l) {
    final s = state[l.url];
    return s is! List ? 1 : s[1] == 1 ? 0 : 2;
  }
}

class FmhyHome extends StatefulWidget {
  const FmhyHome({super.key});
  @override
  State<FmhyHome> createState() => _FmhyHomeState();
}

class _FmhyHomeState extends State<FmhyHome> {
  String q = '';
  List<(FmhyPage, FmhySection, FmhyLink)>? all;

  Future<void> _search(String v) async {
    setState(() => q = v.trim().toLowerCase());
    if (q.length < 2 || all != null) return;
    final l = <(FmhyPage, FmhySection, FmhyLink)>[];
    for (final p in fmhyPages) {
      for (final s in await _Fmhy.load(p.id)) {
        l.addAll(s.links.map((x) => (p, s, x)));
      }
    }
    if (mounted) setState(() => all = l);
  }

  @override
  Widget build(BuildContext context) {
    final hits = q.length < 2 ? const <(FmhyPage, FmhySection, FmhyLink)>[] : (all ?? const []).where((e) => '${e.$3.name} ${e.$3.about}'.toLowerCase().contains(q)).take(60).toList();
    return GlassPage(
      title: 'FMHY',
      subtitle: 'Thousands of free sites and tools, by category',
      back: true,
      actions: [IconButton(tooltip: 'Open the website', icon: const Icon(Icons.open_in_new_rounded, color: AppColors.text), onPressed: () => PhoneApi.openLink('https://fmhy.net/'))],
      children: [
        TextField(onChanged: _search, style: T.body, enableIMEPersonalizedLearning: false, decoration: glassInput('Search every category', icon: Icons.search_rounded)),
        if (q.length >= 2) ...[
          if (all == null) const Center(child: CircularProgressIndicator()) else if (hits.isEmpty) const EmptyHint(Icons.search_off_rounded, 'Nothing found', 'Try a shorter word.'),
          if (hits.isNotEmpty)
            Glass(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(children: [for (final h in hits) FmhyRow(h.$3, bmColors[h.$1.color], hint: '${h.$1.name} › ${h.$2.name}')]),
            ),
        ] else
          for (var i = 0; i < fmhyPages.length; i += 2)
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _tile(fmhyPages[i])),
                const SizedBox(width: 12),
                Expanded(child: i + 1 < fmhyPages.length ? _tile(fmhyPages[i + 1]) : const SizedBox()),
              ]),
            ),
        const Text('From the community list at fmhy.net. These are other people\'s sites: Satas has not tested them.', style: T.small, textAlign: TextAlign.center),
      ],
    );
  }

  Widget _tile(FmhyPage p) => Glass(
        padding: const EdgeInsets.all(14),
        onTap: () => SubPage.open(context, _FmhyPageView(p)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconBadge(bmIcons[p.icon] ?? Icons.star_rounded, bmColors[p.color], size: 40),
          const SizedBox(height: 12),
          Text(p.name, style: T.title.copyWith(fontSize: 15)),
          const SizedBox(height: 3),
          Text(p.about, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
        ]),
      );
}

class _FmhyPageView extends StatefulWidget {
  final FmhyPage p;
  const _FmhyPageView(this.p);
  @override
  State<_FmhyPageView> createState() => _FmhyPageViewState();
}

class _FmhyPageViewState extends State<_FmhyPageView> {
  List<FmhySection>? l;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _Fmhy.load(widget.p.id).then((v) => mounted ? setState(() => l = v) : null);
  }

  Future<void> _update() async {
    setState(() => busy = true);
    try {
      await _Fmhy.update(widget.p.id);
      final v = await _Fmhy.load(widget.p.id);
      if (mounted) {
        setState(() => l = v);
        toast(context, 'List updated');
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not update. Check your internet');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = bmColors[widget.p.color];
    return GlassPage(
      title: widget.p.name,
      subtitle: l == null ? null : '${l!.fold(0, (n, s) => n + s.links.length)} sites in ${l!.length} groups',
      back: true,
      actions: [
        busy
            ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            : IconButton(tooltip: 'Get the newest list', icon: const Icon(Icons.refresh_rounded, color: AppColors.text), onPressed: _update),
      ],
      children: [
        if (l == null) const Center(child: CircularProgressIndicator()),
        if (l != null)
          Glass(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final s in l!)
                ListTile(
                  title: Text(s.name, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                  subtitle: Text(s.links.take(3).map((x) => x.name).join(', '), style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Text('${s.links.length}', style: T.title.copyWith(color: c)),
                  onTap: () => SubPage.open(context, _FmhySectionView(s, c)),
                ),
            ]),
          ),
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

class _FmhySectionViewState extends State<_FmhySectionView> {
  int? done;

  @override
  void dispose() {
    done = null;
    super.dispose();
  }

  Future<void> _check() async {
    setState(() => done = 0);
    await checkMany([for (final l in widget.s.links) Bm('', '', l.name, l.url, 0)], (b, r) {
      if (r.msg != 'No internet') _Fmhy.state[b.url] = [r.at, r.works ? 1 : 0];
      if (mounted) setState(() => done = (done ?? 0) + 1);
    }, keepGoing: () => mounted);
    await Store.setJson('fmhy_state', _Fmhy.state);
    if (mounted) setState(() => done = null);
  }

  @override
  Widget build(BuildContext context) {
    // working first, then not checked, then offline; starred ones lead inside each group
    final l = widget.s.links.indexed.toList()
      ..sort((a, b) {
        final r = done != null ? 0 : _Fmhy.rank(a.$2).compareTo(_Fmhy.rank(b.$2));
        if (r != 0) return r;
        if (a.$2.star != b.$2.star) return a.$2.star ? -1 : 1;
        return a.$1.compareTo(b.$1);
      });
    return GlassPage(
      title: widget.s.name,
      subtitle: '${l.length} sites · hold one to save it',
      back: true,
      children: [
        GlassButton(done == null ? 'Check which ones work' : 'Checked $done of ${l.length}', icon: Icons.network_check_rounded, primary: false, expand: true, busy: done != null, onPressed: _check),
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
              if (l.about.isNotEmpty) Text(l.about, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(hint ?? (Uri.tryParse(l.url)?.host ?? ''), style: T.small.copyWith(color: c.withValues(alpha: 0.85)), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      ),
    );
  }
}
