import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/speed_test.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

class SpeedTestPage extends StatefulWidget {
  const SpeedTestPage({super.key});
  @override
  State<SpeedTestPage> createState() => _SpeedTestPageState();
}

class _SpeedTestPageState extends State<SpeedTestPage> {
  final test = SpeedTest();
  List<Json> history = [];
  bool bytesUnit = false; // false: Mbps (megabits), true: MB/s (megabytes)
  SpeedPhase _lastPhase = SpeedPhase.idle;

  @override
  void initState() {
    super.initState();
    test.addListener(_onTest);
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final h = await Store.json('speed_history');
    final u = await Store.flag('speed_unit_bytes');
    if (!mounted) return;
    setState(() {
      history = h is List ? h.map(asJson).toList() : [];
      bytesUnit = u;
    });
  }

  /// When a test finishes, keep it in the history.
  Future<void> _onTest() async {
    final p = test.phase;
    if (p == SpeedPhase.done && _lastPhase != SpeedPhase.done && test.downMbps != null) {
      String net = '';
      try {
        final w = await PhoneApi.wifiInfo();
        net = w['activeType'] == 'Wi-Fi' ? 'Wi-Fi${w['ssid'] != null ? ' • ${w['ssid']}' : ''}' : '${w['activeType']}';
        if (w['vpn'] == true) net = '$net • VPN';
      } catch (_) {}
      final e = <String, dynamic>{
        't': DateTime.now().millisecondsSinceEpoch,
        'down': test.downMbps,
        'up': test.upMbps,
        'ping': test.pingMs,
        'jitter': test.jitterMs,
        'downBytes': test.downBytes,
        'upBytes': test.upBytes,
        'ip': test.server?.ip,
        'isp': test.server?.isp,
        'colo': test.server?.colo,
        'net': net,
      };
      history = [e, ...history].take(300).toList();
      await Store.setJson('speed_history', history);
      if (mounted) setState(() {});
    }
    _lastPhase = p;
  }

  @override
  void dispose() {
    test.removeListener(_onTest);
    test.cancel();
    test.dispose();
    super.dispose();
  }

  String get _phaseText => switch (test.phase) {
        SpeedPhase.idle => 'Tap Start to test your internet',
        SpeedPhase.connecting => 'Finding the nearest server…',
        SpeedPhase.ping => 'Measuring ping…',
        SpeedPhase.download => 'Testing download…',
        SpeedPhase.upload => 'Testing upload…',
        SpeedPhase.done => 'Done • used ${fmtBytes(test.downBytes + test.upBytes)} of data',
        SpeedPhase.error => test.error ?? 'Failed',
      };

  Color get _phaseColor => test.phase == SpeedPhase.upload ? AppColors.pink : AppColors.cyan;

  String get _unit => bytesUnit ? 'MB/s' : 'Mbps';
  String _speed(double? mbps) => mbps == null ? '—' : (bytesUnit ? fmtMbps(mbps / 8) : fmtMbps(mbps));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: test,
      builder: (context, _) {
        final showMbps = test.phase == SpeedPhase.download || test.phase == SpeedPhase.upload
            ? test.liveMbps
            : test.phase == SpeedPhase.done
                ? (test.downMbps ?? 0)
                : 0.0;
        return GlassPage(
          title: 'Speed test',
          subtitle: 'Cloudflare servers • history kept on this phone',
          back: true,
          children: [
            Glass(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: Column(children: [
                Segmented(
                  options: const ['Mbps (megabits)', 'MB/s (megabytes)'],
                  selected: bytesUnit ? 1 : 0,
                  onChanged: (i) {
                    setState(() => bytesUnit = i == 1);
                    Store.setFlag('speed_unit_bytes', bytesUnit);
                  },
                ),
                const SizedBox(height: 10),
                SpeedGauge(mbps: showMbps, color: _phaseColor, bytes: bytesUnit),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: Text(_phaseText,
                      key: ValueKey(_phaseText),
                      style: T.sub.copyWith(color: test.phase == SpeedPhase.error ? AppColors.red : null),
                      textAlign: TextAlign.center),
                ),
                if (test.phase == SpeedPhase.download || test.phase == SpeedPhase.upload) ...[
                  const SizedBox(height: 12),
                  Sparkline(series: [test.samples], colors: [_phaseColor], height: 56, capacity: 44),
                ],
                const SizedBox(height: 14),
                GlassButton(
                  test.running ? 'Stop' : (test.phase == SpeedPhase.idle ? 'Start' : 'Test again'),
                  icon: test.running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  primary: !test.running,
                  expand: true,
                  onPressed: () => test.running ? test.cancel() : test.run(),
                ),
              ]),
            ),
            Row(children: [
              Expanded(child: _result(Icons.south_rounded, 'Download', _speed(test.downMbps), _unit, AppColors.cyan)),
              const SizedBox(width: 12),
              Expanded(child: _result(Icons.north_rounded, 'Upload', _speed(test.upMbps), _unit, AppColors.pink)),
            ]),
            Row(children: [
              Expanded(child: _result(Icons.timer_outlined, 'Ping', test.pingMs?.toStringAsFixed(0) ?? '—', 'ms', AppColors.green)),
              const SizedBox(width: 12),
              Expanded(child: _result(Icons.graphic_eq_rounded, 'Jitter', test.jitterMs?.toStringAsFixed(0) ?? '—', 'ms', AppColors.amber)),
            ]),
            if (test.server != null)
              Glass(
                child: Column(children: [
                  CardHeader(Icons.public_rounded, AppColors.blue, 'Connection'),
                  const SizedBox(height: 8),
                  KV('Your public IP', test.server!.ip),
                  KV('Internet provider', test.server!.isp),
                  KV('Your location', [test.server!.city, test.server!.country].where((s) => s.isNotEmpty).join(', ')),
                  KV('Test server', 'Cloudflare ${test.server!.colo}'),
                ]),
              ),
            ..._history(),
          ],
        );
      },
    );
  }

  List<Widget> _history() {
    if (history.isEmpty) {
      return [
        const SectionLabel('History'),
        const EmptyHint(Icons.history_rounded, 'No tests yet', 'Every test you run is saved here with its speed, ping and the data it used.'),
      ];
    }
    double avg(String k) {
      final v = history.map((e) => (e[k] as num?)?.toDouble()).whereType<double>().toList();
      return v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;
    }
    final best = history.map((e) => (e['down'] as num?)?.toDouble() ?? 0).reduce(math.max);
    final used = history.fold<int>(0, (a, e) => a + ((e['downBytes'] as num?)?.toInt() ?? 0) + ((e['upBytes'] as num?)?.toInt() ?? 0));
    return [
      SectionLabel('History (${history.length} tests)',
          trailing: GestureDetector(
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Clear speed test history?'),
                  content: const Text('All saved test results will be removed.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                setState(() => history = []);
                await Store.setJson('speed_history', []);
              }
            },
            child: Text('Clear', style: T.small.copyWith(color: AppColors.red)),
          )),
      Glass(
        child: Row(children: [
          Expanded(child: Stat('Avg download', _speed(avg('down')), unit: _unit, color: AppColors.cyan)),
          Expanded(child: Stat('Avg upload', _speed(avg('up')), unit: _unit, color: AppColors.pink)),
          Expanded(child: Stat('Best', _speed(best), unit: _unit)),
        ]),
      ),
      Glass(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          for (final e in history.take(100)) _historyRow(e),
          const SizedBox(height: 6),
          Text('All tests together used ${fmtBytes(used)} of data', style: T.small),
          const SizedBox(height: 4),
        ]),
      ),
    ];
  }

  Widget _historyRow(Json e) {
    final t = DateTime.fromMillisecondsSinceEpoch((e['t'] as num).toInt());
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final usedB = ((e['downBytes'] as num?)?.toInt() ?? 0) + ((e['upBytes'] as num?)?.toInt() ?? 0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${m[t.month - 1]} ${t.day}, ${fmtTime(t)}', style: T.body.copyWith(fontWeight: FontWeight.w800)),
          const Spacer(),
          Flexible(child: Text('${e['net'] ?? ''}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          Icon(Icons.south_rounded, size: 13, color: AppColors.cyan),
          Text(' ${_speed((e['down'] as num?)?.toDouble())} ', style: T.body.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Icon(Icons.north_rounded, size: 13, color: AppColors.pink),
          Text(' ${_speed((e['up'] as num?)?.toDouble())} ', style: T.body.copyWith(fontWeight: FontWeight.w700)),
          Text(_unit, style: T.small),
          const Spacer(),
          Text('${(e['ping'] as num?)?.toStringAsFixed(0) ?? '—'} ms', style: T.small),
        ]),
        Text(
          [
            'Used ${fmtBytes(usedB)} (↓ ${fmtBytes((e['downBytes'] as num?)?.toInt() ?? 0)} ↑ ${fmtBytes((e['upBytes'] as num?)?.toInt() ?? 0)})',
            if ((e['isp'] as String? ?? '').isNotEmpty) '${e['isp']}',
            if ((e['jitter'] as num?) != null) 'jitter ${(e['jitter'] as num).toStringAsFixed(0)} ms',
          ].join(' • '),
          style: T.small,
          maxLines: 2,
        ),
      ]),
    );
  }

  Widget _result(IconData icon, String label, String v, String unit, Color c) => Glass(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 15, color: c), const SizedBox(width: 6), Text(label, style: T.small.copyWith(color: c))]),
          const SizedBox(height: 6),
          Text.rich(TextSpan(children: [
            TextSpan(text: v, style: T.big),
            TextSpan(text: ' $unit', style: T.unit),
          ])),
        ]),
      );
}

/// Speedometer-style gauge with a log-like scale up to 1000 Mbps.
class SpeedGauge extends StatelessWidget {
  final double mbps;
  final Color color;
  final bool bytes; // show MB/s instead of Mbps
  const SpeedGauge({super.key, required this.mbps, required this.color, this.bytes = false});

  static const marks = [0, 5, 10, 25, 50, 100, 250, 500, 1000];

  static double frac(double v) {
    if (v <= 0) return 0;
    for (var i = 1; i < marks.length; i++) {
      if (v <= marks[i]) {
        final f = (v - marks[i - 1]) / (marks[i] - marks[i - 1]);
        return (i - 1 + f) / (marks.length - 1);
      }
    }
    return 1;
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: mbps),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (_, v, __) => SizedBox(
          width: 270,
          height: 210,
          child: CustomPaint(
            painter: _GaugePainter(frac(v), color, bytes),
            child: Padding(
              padding: const EdgeInsets.only(top: 74),
              child: Column(children: [
                Text(fmtMbps(bytes ? v / 8 : v), style: T.hero.copyWith(fontSize: 52)),
                Text(bytes ? 'MB/s' : 'Mbps', style: T.unit),
              ]),
            ),
          ),
        ),
      );
}

class _GaugePainter extends CustomPainter {
  final double f;
  final Color color;
  final bool bytes;
  _GaugePainter(this.f, this.color, this.bytes);

  @override
  void paint(Canvas canvas, Size size) {
    const start = math.pi * 0.8, sweep = math.pi * 1.4;
    final c = Offset(size.width / 2, size.width / 2);
    final r = size.width / 2 - 16;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawArc(rect, start, sweep, false,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.08)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14
          ..strokeCap = StrokeCap.round);
    if (f > 0.002) {
      canvas.drawArc(rect, start, sweep * f, false,
          Paint()
            ..shader = SweepGradient(startAngle: start, endAngle: start + sweep, colors: [AppColors.violet, color]).createShader(rect)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 14
            ..strokeCap = StrokeCap.round);
      canvas.drawArc(rect, start, sweep * f, false,
          Paint()
            ..color = color.withValues(alpha: 0.3)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 22
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    }
    // scale labels
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i < SpeedGauge.marks.length; i++) {
      final a = start + sweep * i / (SpeedGauge.marks.length - 1);
      final p = c + Offset(math.cos(a), math.sin(a)) * (r - 26);
      final mk = SpeedGauge.marks[i];
      final label = bytes ? (mk / 8 >= 10 || mk == 0 ? (mk / 8).toStringAsFixed(0) : (mk / 8).toStringAsFixed(1)) : '$mk';
      tp.text = TextSpan(text: label, style: T.small.copyWith(fontSize: 10));
      tp.layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter old) => old.f != f || old.color != color || old.bytes != bytes;
}
