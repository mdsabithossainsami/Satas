import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// One line of a song. [at] is milliseconds from the start, -1 when the lyrics have no times.
class LyricLine {
  final int at;
  final String text;
  const LyricLine(this.at, this.text);
}

/// Timed lyrics from lrclib.net (free, no account), with Google Translate for the second language.
/// Only the song's name and the lines are sent, and only while the lyrics are open.
class LyricsService {
  static final _cache = <String, (List<LyricLine>, String)>{};
  static final _tr = <String, List<String>>{};

  static Future<String> _get(Uri u) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final q = await c.getUrl(u);
      q.headers.set('User-Agent', 'MusicPlayer/1.0');
      final r = await q.close().timeout(const Duration(seconds: 15));
      final t = await r.transform(utf8.decoder).join();
      if (r.statusCode != 200) throw HttpException('${r.statusCode}');
      return t;
    } finally {
      c.close(force: true);
    }
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'[\(\[].*?[\)\]]'), '').split(RegExp(r'\s[|]\s|\s-\s')).first.trim();

  static List<LyricLine> parse(String lrc) {
    final out = <LyricLine>[];
    for (final l in lrc.split('\n')) {
      final ts = RegExp(r'\[(\d+):(\d+)(?:[.:](\d+))?\]').allMatches(l).toList();
      if (ts.isEmpty) continue;
      final text = l.substring(ts.last.end).trim();
      for (final m in ts) {
        final f = (m.group(3) ?? '0').padRight(3, '0').substring(0, 3);
        out.add(LyricLine((int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000 + int.parse(f), text));
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  static Future<(List<LyricLine>, String)> load(String id, String title, String artist, int ms) async {
    final key = '$id|$title';
    final old = _cache[key];
    if (old != null) return old;
    final name = _clean(title), who = artist.split(RegExp(r',|&| and ')).first.trim();
    Json? plain;
    for (final q in [
      {'track_name': name, 'artist_name': who},
      {'q': '$name $who'},
      {'q': name},
    ]) {
      try {
        final l = asJsonList(jsonDecode(await _get(Uri.https('lrclib.net', '/api/search', q))));
        // the right recording has about the same length
        int off(Json j) => (((j['duration'] ?? 0) as num) * 1000 - ms).abs().round();
        l.sort((a, b) => off(a).compareTo(off(b)));
        final s = l.where((j) => '${j['syncedLyrics'] ?? ''}'.isNotEmpty && (ms <= 0 || off(j) < 6000)).firstOrNull;
        if (s != null) return _cache[key] = (parse('${s['syncedLyrics']}'), 'Timed lyrics from LRCLIB');
        plain ??= l.where((j) => '${j['plainLyrics'] ?? ''}'.isNotEmpty && (ms <= 0 || off(j) < 15000)).firstOrNull;
      } catch (_) {}
    }
    if (plain != null) return _cache[key] = (_plain('${plain['plainLyrics']}'), 'Lyrics from LRCLIB (no times for this song)');
    if (id.length == 11) {
      final y = await PhoneApi.ytmLyrics(id);
      if ('${y['text'] ?? ''}'.isNotEmpty) return _cache[key] = (_plain('${y['text']}'), '${y['source'] ?? ''}');
    }
    return (<LyricLine>[], '');
  }

  static List<LyricLine> _plain(String t) => [for (final l in t.split('\n')) LyricLine(-1, l.trim())];

  static Future<List<String>> translate(String key, List<LyricLine> lines, String to) async {
    final k = '$key|$to';
    if (_tr[k] != null) return _tr[k]!;
    final out = List.filled(lines.length, '');
    var src = [for (final l in lines) l.text], from = 'auto';
    // Hindi, Punjabi or Bangla songs are mostly written in English letters. Google can't read that well,
    // so the words are first put back into their own script.
    if (!src.any((t) => RegExp(r'[\u0900-\u0DFF\u0600-\u06FF\u3040-\u9FFF\uAC00-\uD7AF]').hasMatch(t))) {
      try {
        final j = jsonDecode(await _get(Uri.https('translate.googleapis.com', '/translate_a/single', {'client': 'gtx', 'sl': 'auto', 'tl': 'en', 'dt': 't', 'q': src.where((t) => t.isNotEmpty).take(14).join('\n')}))) as List;
        if (const ['hi', 'pa', 'ur', 'bn', 'kn', 'te', 'ta', 'ml', 'mr', 'gu', 'ne', 'sd', 'as', 'or', 'si', 'sa', 'bho', 'mai'].contains(j[2])) {
          final script = const ['bn', 'as'].contains(j[2]) ? 'bn' : j[2] == 'pa' ? 'pa' : 'hi';
          String clean(String w) => w.toLowerCase().replaceAll(RegExp(r"[^a-z']"), '');
          final words = {for (final t in src) for (final w in t.split(RegExp(r'[\s-]+'))) clean(w)}..remove('');
          final map = <String, String>{}, all = words.toList();
          for (var i = 0; i < all.length; i += 60) {
            final part = all.skip(i).take(60).toList();
            final r = jsonDecode(await _get(Uri.https('inputtools.google.com', '/request', {'text': part.join(','), 'itc': '$script-t-i0-und', 'num': '1', 'cp': '0', 'cs': '1', 'ie': 'utf-8', 'oe': 'utf-8'}))) as List;
            final l = r[1] as List;
            for (var x = 0; x < l.length && x < part.length; x++) {
              map[part[x]] = '${((l[x] as List)[1] as List).first}';
            }
          }
          src = [for (final t in src) t.split(RegExp(r'[\s-]+')).map((w) => map[clean(w)] ?? w).join(' ')];
          from = script;
        }
      } catch (_) {} // then it is translated as it is
    }
    // sent in parts, because one request can only hold a short text
    for (var i = 0; i < lines.length;) {
      var n = i, size = 0;
      while (n < lines.length && size < 1200) {
        size += src[n++].length + 1;
      }
      final text = src.sublist(i, n).map((t) => t.isEmpty ? '.' : t).join('\n');
      final j = jsonDecode(await _get(Uri.https('translate.googleapis.com', '/translate_a/single', {'client': 'gtx', 'sl': from, 'tl': to, 'dt': 't', 'q': text}))) as List;
      final got = (j[0] as List).map((e) => '${(e as List)[0] ?? ''}').join().split('\n');
      for (var x = i; x < n && x - i < got.length; x++) {
        out[x] = lines[x].text.isEmpty ? '' : got[x - i].trim();
      }
      i = n;
    }
    return _tr[k] = out;
  }
}

/// Full-screen lyrics that follow the song. Tap a line to jump there.
class LyricsPage extends StatefulWidget {
  final ValueNotifier<Json> st;
  const LyricsPage(this.st, {super.key});
  @override
  State<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends State<LyricsPage> {
  static const langs = [('', 'Original'), ('en', 'English'), ('bn', 'বাংলা')];
  List<LyricLine> lines = [];
  List<String> tr = [];
  String source = '', song = '', to = '';
  bool loading = true, allowed = true, translating = false;
  int cur = -1, shift = 0; // shift: the user's own timing fix, ms
  final keys = <int, GlobalKey>{};
  Timer? _t;
  DateTime _at = DateTime.now(), _touched = DateTime(2000);

  Json get st => widget.st.value;

  @override
  void initState() {
    super.initState();
    widget.st.addListener(_state);
    _t = Timer.periodic(const Duration(milliseconds: 150), (_) => _follow());
    Future.wait([Store.flag('lyrics_online', def: true), Store.json('lyrics_to')]).then((v) {
      allowed = v[0] as bool;
      to = '${v[1] ?? ''}';
      _state();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    widget.st.removeListener(_state);
    super.dispose();
  }

  void _state() {
    _at = DateTime.now();
    final s = '${st['id']}|${st['title']}';
    if (s == song || !mounted) return;
    song = s;
    _load();
  }

  Future<void> _load() async {
    final mine = song;
    setState(() {
      loading = true;
      lines = [];
      tr = [];
      cur = -1;
      shift = 0;
      keys.clear();
    });
    // the length is not known in the first moments of a new song
    for (var i = 0; i < 12 && ((st['dur'] ?? 0) as num) <= 0 && mine == song; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    var r = (<LyricLine>[], '');
    if (allowed && mine == song) {
      try {
        r = await LyricsService.load('${st['id']}', '${st['title']}', '${st['artist']}', ((st['dur'] ?? 0) as num).toInt());
      } catch (_) {}
    }
    if (!mounted || mine != song) return;
    setState(() {
      lines = r.$1;
      source = r.$2;
      loading = false;
    });
    if (to.isNotEmpty) _translate();
  }

  Future<void> _translate() async {
    if (to.isEmpty || lines.isEmpty) return setState(() => tr = []);
    final mine = song, want = to;
    setState(() => translating = true);
    try {
      final l = await LyricsService.translate(mine, lines, want);
      if (mounted && mine == song && want == to) setState(() => tr = l);
    } catch (_) {
      if (mounted) toast(context, 'Could not translate now');
    }
    if (mounted) setState(() => translating = false);
  }

  int get _now {
    final p = ((st['pos'] ?? 0) as num).toInt();
    final add = st['playing'] == true ? DateTime.now().difference(_at).inMilliseconds * ((st['speed'] ?? 1) as num) : 0;
    return p + add.toInt() + shift;
  }

  void _follow() {
    if (lines.isEmpty || lines.first.at < 0) return;
    final n = _now + 200;
    var i = lines.lastIndexWhere((l) => l.at <= n);
    if (i == cur) return;
    setState(() => cur = i);
    if (i < 0 || DateTime.now().difference(_touched).inSeconds < 4) return;
    final c = keys[i]?.currentContext;
    if (c != null) Scrollable.ensureVisible(c, alignment: 0.4, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final timed = lines.isNotEmpty && lines.first.at >= 0;
    return SafeArea(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
          child: Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30, color: AppColors.text)),
            Expanded(
              child: ValueListenableBuilder<Json>(
                valueListenable: widget.st,
                builder: (_, s, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s['title']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${s['artist']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ),
            IconButton(
              tooltip: allowed ? 'Online lyrics are on' : 'Online lyrics are off',
              onPressed: () {
                setState(() => allowed = !allowed);
                Store.setFlag('lyrics_online', allowed);
                toast(context, allowed ? 'Lyrics are looked up online by song name' : 'Off: nothing is sent');
                _load();
              },
              icon: Icon(allowed ? Icons.cloud_done_rounded : Icons.cloud_off_rounded, color: AppColors.sub),
            ),
          ]),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Segmented(
            options: [for (final l in langs) l.$2],
            selected: langs.indexWhere((l) => l.$1 == to).clamp(0, 2),
            onChanged: (i) {
              setState(() {
                to = langs[i].$1;
                tr = [];
              });
              Store.setJson('lyrics_to', to);
              _translate();
            },
          ),
          if (translating) const Padding(padding: EdgeInsets.only(left: 10), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
        ]),
        const SizedBox(height: 6),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : lines.isEmpty
                  ? Center(child: Padding(padding: const EdgeInsets.all(40), child: Text(allowed ? 'No lyrics found for this song.' : 'Online lyrics are off. Tap the cloud to turn them on.', style: T.sub, textAlign: TextAlign.center)))
                  : NotificationListener<UserScrollNotification>(
                      onNotification: (_) {
                        _touched = DateTime.now();
                        return false;
                      },
                      child: ShaderMask(
                        shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent], stops: [0, 0.07, 0.9, 1]).createShader(r),
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(24, 30, 24, MediaQuery.sizeOf(context).height * 0.45),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            for (var i = 0; i < lines.length; i++) _line(i, timed),
                            const SizedBox(height: 20),
                            Text(source, style: T.small),
                          ]),
                        ),
                      ),
                    ),
        ),
        if (timed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              TextButton(onPressed: () => setState(() => shift -= 500), child: const Text('Later 0.5 s')),
              Text(shift == 0 ? 'In sync' : '${shift > 0 ? '+' : ''}${shift / 1000} s', style: T.small),
              TextButton(onPressed: () => setState(() => shift += 500), child: const Text('Sooner 0.5 s')),
            ]),
          ),
      ]),
    );
  }

  Widget _line(int i, bool timed) {
    final on = !timed || i == cur;
    final t = i < tr.length ? tr[i] : '';
    return GestureDetector(
      key: keys.putIfAbsent(i, GlobalKey.new),
      behavior: HitTestBehavior.opaque,
      onTap: timed
          ? () {
              HapticFeedback.selectionClick();
              PhoneApi.musicCmd('seek', (lines[i].at - shift).clamp(0, 1 << 31));
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: AnimatedScale(
          scale: timed && on ? 1 : 0.94,
          alignment: Alignment.centerLeft,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: on ? 1 : 0.38,
            duration: const Duration(milliseconds: 260),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(lines[i].text.isEmpty ? '♪' : lines[i].text, style: T.num.copyWith(fontSize: 23, height: 1.3)),
              if (t.isNotEmpty && t != lines[i].text) Padding(padding: const EdgeInsets.only(top: 3), child: Text(t, style: T.body.copyWith(fontSize: 16, color: AppColors.cyan))),
            ]),
          ),
        ),
      ),
    );
  }
}
