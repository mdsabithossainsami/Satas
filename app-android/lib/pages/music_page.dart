import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// What you listened to: works with any music app (Samsung Music, Spotify, YouTube Music…)
/// through Android's "now playing" info. Needs Notification access.
class MusicPage extends StatefulWidget {
  final bool back;
  const MusicPage({super.key, this.back = true});
  @override
  State<MusicPage> createState() => _MusicPageState();
}

class _MusicPageState extends State<MusicPage> with WidgetsBindingObserver {
  static const ranges = [1, 7, 30];
  static const labels = ['Today', 'This week', 'This month'];
  int range = 0;
  bool? access;
  Json? report;
  Json reports = {'daily': false, 'weekly': false, 'monthly': false};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final ok = await PhoneApi.notifAccess();
    Json? r;
    if (ok) r = await PhoneApi.musicReport(ranges[range]);
    final saved = await Store.json('music_reports');
    if (!mounted) return;
    setState(() {
      access = ok;
      report = r;
      if (saved is Map) reports = asJson(saved);
    });
  }

  String _dur(num ms) => ms > 0 && ms < 60000 ? '${(ms / 1000).round()}s' : fmtDuration(Duration(milliseconds: ms.toInt()));

  @override
  Widget build(BuildContext context) {
    final r = report;
    return GlassPage(
      title: widget.back ? 'Music' : 'Listening stats',
      subtitle: 'What you listen to, and how much',
      back: widget.back,
      onRefresh: _load,
      children: [
        if (access == false)
          EmptyHint(
            Icons.headphones_rounded,
            'Allow notification access',
            'Satas reads the "now playing" info that music apps share with Android (song, artist, app). '
                'It never reads your messages, and nothing leaves your phone.',
            action: GlassButton('Open settings', icon: Icons.settings_rounded, onPressed: PhoneApi.openNotifAccess),
          ),
        if (access == true) ...[
          Segmented(
            options: labels,
            selected: range,
            onChanged: (i) {
              setState(() => range = i);
              _load();
            },
          ),
          if (r == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else ...[
            if (r['nowPlaying'] != null) _nowPlaying(asJson(r['nowPlaying'])),
            _hero(r),
            if (range > 0) _byDay(asJsonList(r['byDay'])),
            _topSongs(asJsonList(r['songs'])),
            if (asJsonList(r['artists']).isNotEmpty) _topArtists(asJsonList(r['artists'])),
            if (asJsonList(r['apps']).isNotEmpty) _apps(asJsonList(r['apps']), asJson(r['outputs'])),
            if (asJsonList(r['recent']).isNotEmpty) _recent(asJsonList(r['recent'])),
          ],
          _reportsCard(),
        ],
      ],
    );
  }

  Widget _nowPlaying(Json n) => Glass(
        tint: AppColors.pink,
        child: Row(children: [
          const _Equalizer(),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('NOW PLAYING', style: T.label),
              const SizedBox(height: 2),
              Text('${n['title']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text([if ((n['artist'] as String? ?? '').isNotEmpty) n['artist'], n['output']].join(' • '), style: T.small, maxLines: 1),
            ]),
          ),
        ]),
      );

  Widget _hero(Json r) {
    final total = (r['totalMs'] as num).toInt();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Listening time • ${labels[range].toLowerCase()}', style: T.small),
        const SizedBox(height: 4),
        Text(total < 60000 ? '0m' : _dur(total), style: T.hero),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Stat('Plays', '${r['plays']}', color: AppColors.pink)),
          Expanded(child: Stat('Different songs', '${r['uniqueSongs']}')),
          Expanded(child: Stat('Per day', range == 0 ? _dur(total) : _dur(total / ranges[range]))),
        ]),
        if (total == 0) ...[
          const SizedBox(height: 10),
          const Text('Play a song in any music app and it will show up here.', style: T.small),
        ],
      ]),
    );
  }

  Widget _byDay(List<Json> days) {
    final maxMs = days.fold<double>(1, (a, b) => math.max(a, (b['ms'] as num).toDouble()));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.bar_chart_rounded, AppColors.pink, 'Listening per day'),
        const SizedBox(height: 14),
        SizedBox(
          height: 110,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in days)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: days.length > 10 ? 1 : 4),
                  child: Tooltip(
                    message: '${d['day']}: ${_dur(d['ms'] as num)}',
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: (d['ms'] as num) / maxMs),
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeOutBack,
                      builder: (_, v, __) => Container(
                        height: math.max(3, v.clamp(0, 1.2) * 100),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          gradient: LinearGradient(
                              begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [AppColors.violet.withValues(alpha: 0.5), AppColors.pink]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _topSongs(List<Json> songs) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.queue_music_rounded, AppColors.violet, 'Most played songs', subtitle: 'A play counts after 30 seconds'),
          const SizedBox(height: 8),
          if (songs.isEmpty) const Text('No songs yet.', style: T.small),
          for (var i = 0; i < math.min(songs.length, 20); i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                SizedBox(
                  width: 28,
                  child: Text('${i + 1}', style: T.num.copyWith(fontSize: 16, color: i < 3 ? AppColors.pink : AppColors.faint)),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${songs[i]['title']}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      [if ((songs[i]['artist'] as String).isNotEmpty) songs[i]['artist'], songs[i]['app']].join(' • '),
                      style: T.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ]),
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(songs[i]['plays'] == 0 ? 'skipped' : '${songs[i]['plays']}×',
                      style: songs[i]['plays'] == 0 ? T.small : T.num.copyWith(fontSize: 15)),
                  Text(_dur(songs[i]['ms'] as num), style: T.small),
                ]),
              ]),
            ),
        ]),
      );

  Widget _topArtists(List<Json> artists) {
    final top = (artists.first['ms'] as num).toDouble();
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.mic_external_on_rounded, AppColors.cyan, 'Top artists'),
        const SizedBox(height: 8),
        for (final a in artists.take(8))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${a['artist']}', style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text('${_dur(a['ms'] as num)} • ${a['plays']} ${a['plays'] == 1 ? 'play' : 'plays'}', style: T.small),
              ]),
              const SizedBox(height: 5),
              GlassBar((a['ms'] as num) / top, height: 5, colors: [AppColors.cyan, AppColors.violet]),
            ]),
          ),
      ]),
    );
  }

  Widget _apps(List<Json> apps, Json outputs) {
    final total = outputs.values.fold<num>(0, (a, b) => a + (b as num));
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.library_music_rounded, AppColors.amber, 'Where you listen'),
        const SizedBox(height: 8),
        for (final a in apps) KV('${a['app']}', _dur(a['ms'] as num)),
        if (total > 0) ...[
          const SizedBox(height: 8),
          const Text('OUTPUT', style: T.label),
          const SizedBox(height: 4),
          for (final e in outputs.entries)
            KV(e.key, '${((e.value as num) * 100 / total).toStringAsFixed(0)}%  •  ${_dur(e.value as num)}'),
        ],
      ]),
    );
  }

  Widget _recent(List<Json> recent) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.history_rounded, AppColors.blue, 'Recently played'),
          const SizedBox(height: 8),
          for (final s in recent.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${s['title']}', style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if ((s['artist'] as String).isNotEmpty) Text('${s['artist']}', style: T.small, maxLines: 1),
                  ]),
                ),
                Text(fmtTime(DateTime.fromMillisecondsSinceEpoch((s['start'] as num).toInt())), style: T.small),
              ]),
            ),
        ]),
      );

  // ---------------- reports ----------------

  Future<void> _setReport(String key, bool v) async {
    setState(() => reports = {...reports, key: v});
    await Store.setJson('music_reports', reports);
    PhoneApi.ensureService();
  }

  Widget _reportsCard() => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.summarize_rounded, AppColors.green, 'Music reports', subtitle: 'Sent as a notification at 10 PM'),
          const SizedBox(height: 6),
          _reportSwitch('daily', 'Daily report', 'Every night'),
          _reportSwitch('weekly', 'Weekly report', 'Sunday night'),
          _reportSwitch('monthly', 'Monthly report', 'Last day of the month'),
          const SizedBox(height: 10),
          GlassButton('Instant report', icon: Icons.bolt_rounded, expand: true, onPressed: _instant),
        ]),
      );

  Widget _reportSwitch(String key, String title, String sub) => Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.body), Text(sub, style: T.small)])),
        Switch(value: reports[key] == true, onChanged: (v) => _setReport(key, v)),
      ]);

  Future<void> _instant() async {
    final r = report ?? await PhoneApi.musicReport(ranges[range]);
    final songs = asJsonList(r['songs']);
    final artists = asJsonList(r['artists']);
    final text = StringBuffer()
      ..writeln('🎧 Satas music report — ${labels[range]}')
      ..writeln('Listening time: ${_dur(r['totalMs'] as num)}')
      ..writeln('Plays: ${r['plays']} • Different songs: ${r['uniqueSongs']}')
      ..writeln();
    if (songs.isNotEmpty) {
      text.writeln('Top songs:');
      for (var i = 0; i < math.min(5, songs.length); i++) {
        final s = songs[i];
        text.writeln('${i + 1}. ${s['title']}${(s['artist'] as String).isEmpty ? '' : ' — ${s['artist']}'} (${s['plays'] == 0 ? 'skipped' : '${s['plays']}×'}, ${_dur(s['ms'] as num)})');
      }
    }
    if (artists.isNotEmpty) text.writeln('\nTop artist: ${artists.first['artist']} (${_dur(artists.first['ms'] as num)})');
    if (!mounted) return;
    await glassSheet(context, (ctx) {
      return SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Instant report', style: T.big.copyWith(fontSize: 24)),
          const SizedBox(height: 14),
          Glass(child: SelectableText(text.toString().trim(), style: T.body.copyWith(height: 1.5))),
          const SizedBox(height: 14),
          GlassButton('Copy', icon: Icons.copy_rounded, expand: true, onPressed: () {
            Clipboard.setData(ClipboardData(text: text.toString().trim()));
            Navigator.pop(ctx);
            toast(context, 'Report copied');
          }),
        ]),
      );
    });
  }
}

/// Three bouncing bars while music plays.
class _Equalizer extends StatefulWidget {
  const _Equalizer();
  @override
  State<_Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<_Equalizer> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 40,
        height: 40,
        child: AnimatedBuilder(
          animation: c,
          builder: (_, __) => Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 7,
                height: 10 + 26 * (0.5 + 0.5 * math.sin((c.value * 2 * math.pi) + i * 1.9)).abs(),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), color: AppColors.pink),
              ),
          ]),
        ),
      );
}
