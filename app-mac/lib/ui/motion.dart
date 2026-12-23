import 'dart:async';
import 'dart:io' show Directory, File;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/store.dart';
import '../win/live.dart' show readBattery;
import 'skin.dart';
import 'theme.dart';

/// Moving background on/off (off = still picture, saves battery). Saved as 'moving_bg'.
final movingBackground = ValueNotifier<bool>(true);

/// Full-window silk made by a GPU shader. Falls back to the plain gradient if the shader can't load.
class SilkBackground extends StatefulWidget {
  const SilkBackground({super.key});
  @override
  State<SilkBackground> createState() => _SilkBackgroundState();
}

class _SilkBackgroundState extends State<SilkBackground> with WidgetsBindingObserver {
  static ui.FragmentProgram? _program;
  static bool _failed = false;
  ui.FragmentShader? shader;
  Timer? ticker, plug;
  bool _front = true, _ac = readBattery().ac;
  final time = ValueNotifier<double>(37); // start mid-motion so the first frame already has folds

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    movingBackground.addListener(_sync);
    plug = Timer.periodic(const Duration(seconds: 5), (_) {
      final ac = readBattery().ac;
      if (ac == _ac) return;
      _ac = ac;
      _sync();
    });
  }

  Future<void> _load() async {
    if (_program == null && !_failed) {
      try {
        _program = await ui.FragmentProgram.fromAsset('shaders/silk.frag');
      } catch (_) {
        _failed = true;
      }
    }
    if (!mounted || _program == null) return;
    setState(() => shader = _program!.fragmentShader());
    _sync();
  }

  void _sync() {
    ticker?.cancel();
    ticker = null;
    if (!movingBackground.value || shader == null || !_front || !_ac) return; // on battery it stands still: moving costs about one processor core
    // A timer, not a Ticker: a Ticker makes Flutter redraw the whole window on every screen refresh (up to 165
    // times a second) even when nothing moved. 25 frames a second is plenty for slow silk.
    ticker = Timer.periodic(const Duration(milliseconds: 40), (_) => time.value += 0.04);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // stands still while another window is in front, or this one is minimised: saves battery
    _front = s == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    movingBackground.removeListener(_sync);
    ticker?.cancel();
    plug?.cancel();
    shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Skin.current;
    if (shader == null) {
      return DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.bg)));
    }
    return RepaintBoundary(child: CustomPaint(painter: _SilkPainter(shader!, time, s), size: Size.infinite));
  }
}

class _SilkPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final ValueNotifier<double> time;
  final Skin skin;
  _SilkPainter(this.shader, this.time, this.skin) : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) {
    final deep = skin.bg[1], mid = skin.bg[0], light = Color.lerp(skin.a1, Colors.white, 0.35)!;
    var i = 0;
    for (final v in [size.width, size.height, time.value, deep.r, deep.g, deep.b, mid.r, mid.g, mid.b, light.r, light.g, light.b]) {
      shader.setFloat(i++, v);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_SilkPainter old) => old.skin != skin;
}

/// Without a graphics chip (many virtual machines) the processor has to draw everything: then the waves stand still
/// until the user turns them on.
bool _hasGraphics() {
  try {
    return File('/dev/nvidia0').existsSync() || Directory('/dev/dri').listSync().any((f) => f.path.contains('/renderD'));
  } catch (_) {
    return false;
  }
}

Future<void> loadMotionPrefs() async {
  movingBackground.value = await Store.flag('moving_bg', def: _hasGraphics());
}

/// One timeline per tab. When the tab opens (or a segment is tapped) the cards below cascade in,
/// numbers count up and bars grow, like a dashboard settling into place.
class RevealTimeline {
  final AnimationController c;
  int after = -1;
  RevealTimeline(this.c);

  /// Replays the cascade for cards whose index is greater than [after].
  void replay({int after = -1}) {
    this.after = after;
    c.forward(from: 0);
  }

  /// 0..1 progress of card [index]; [lag] delays children inside the card a touch more.
  double at(int index, {double lag = 0}) {
    if (index <= after || c.value >= 1) return 1;
    final k = (index - after - 1).clamp(0, 9);
    final start = k * 0.065 + lag;
    return Curves.easeOutQuart.transform(((c.value - start) / 0.5).clamp(0.0, 1.0));
  }
}

class RevealScope extends InheritedWidget {
  final RevealTimeline timeline;
  const RevealScope({super.key, required this.timeline, required super.child});
  static RevealTimeline? of(BuildContext context) => context.getInheritedWidgetOfExactType<RevealScope>()?.timeline;
  @override
  bool updateShouldNotify(RevealScope old) => old.timeline != timeline;
}

/// Lets widgets inside a card know which card they are in.
class RevealIndex extends InheritedWidget {
  final int index;
  const RevealIndex({super.key, required this.index, required super.child});
  static int? of(BuildContext context) => context.getInheritedWidgetOfExactType<RevealIndex>()?.index;
  @override
  bool updateShouldNotify(RevealIndex old) => old.index != index;
}

/// Gives [builder] a 0..1 entrance value: from the tab timeline, or (on a freshly pushed page) its own short timeline.
class Entrance extends StatefulWidget {
  final int? index;
  final double lag;
  final Widget? child;
  final Widget Function(BuildContext context, double t, Widget? child) builder;
  const Entrance({super.key, this.index, this.lag = 0, this.child, required this.builder});
  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  RevealTimeline? tl;
  late int index;

  @override
  void initState() {
    super.initState();
    if (DateTime.now().isAfter(Reveal._until)) {
      c.value = 1;
    } else {
      c.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    tl = RevealScope.of(context);
    index = widget.index ?? RevealIndex.of(context) ?? 0;
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  double _own() {
    if (c.value >= 1) return 1;
    final k = index.clamp(0, 9);
    final start = k * 0.06 + widget.lag;
    return Curves.easeOutQuart.transform(((c.value - start) / 0.55).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final t = tl;
    return AnimatedBuilder(
      animation: t == null ? c : Listenable.merge([c, t.c]),
      child: widget.child,
      builder: (ctx, child) => widget.builder(ctx, _own() * (t?.at(index, lag: widget.lag) ?? 1), child),
    );
  }
}

/// Fades, lifts and gently scales a card in, a little after the one above it.
class Reveal extends StatelessWidget {
  /// Cards only animate for a moment after a page opens, not when scrolled back into view.
  static DateTime _until = DateTime.now().add(const Duration(seconds: 2));
  static void arm() => _until = DateTime.now().add(const Duration(milliseconds: 1400));

  final int index;
  final Widget child;
  const Reveal({super.key, required this.index, required this.child});

  @override
  Widget build(BuildContext context) => RevealIndex(
        index: index,
        child: Entrance(
          index: index,
          child: child,
          builder: (_, t, child) => t >= 1
              ? child!
              : Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, 22 * (1 - t)),
                    child: Transform.scale(scale: 0.985 + 0.015 * t, child: child),
                  ),
                ),
        ),
      );
}

/// Counts the first number in [text] up from zero when it appears, and glides between values after that.
class CountText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;
  const CountText(this.text, {super.key, this.style, this.maxLines});

  static final _num = RegExp(r'-?\d{1,3}(?:,\d{3})+(?:\.\d+)?|-?\d+(?:\.\d+)?');

  static String _fmt(double v, int decimals, bool commas) {
    var s = v.toStringAsFixed(decimals);
    if (!commas) return s;
    final neg = s.startsWith('-');
    if (neg) s = s.substring(1);
    final parts = s.split('.');
    final b = StringBuffer();
    final w = parts[0];
    for (var i = 0; i < w.length; i++) {
      if (i > 0 && (w.length - i) % 3 == 0) b.write(',');
      b.write(w[i]);
    }
    return '${neg ? '-' : ''}$b${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final st = (style ?? DefaultTextStyle.of(context).style).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final m = _num.firstMatch(text);
    // Addresses, dates and versions are not counted.
    if (m == null || RegExp(r'\d+[.:/-]\d+[.:/-]\d+').hasMatch(text)) return Text(text, style: st, maxLines: maxLines);
    final raw = m[0]!;
    final target = double.tryParse(raw.replaceAll(',', '')) ?? 0;
    final dot = raw.indexOf('.');
    final decimals = dot < 0 ? 0 : raw.length - dot - 1;
    final commas = raw.contains(',');
    return Entrance(
      lag: 0.04,
      builder: (_, t, __) => TweenAnimationBuilder<double>(
        tween: Tween(end: target),
        duration: const Duration(milliseconds: 240), // short: live numbers change every second and each frame redraws the window
        curve: Curves.easeOutCubic,
        builder: (_, v, __) => Text(text.replaceRange(m.start, m.end, _fmt(v * t, decimals, commas)), style: st, maxLines: maxLines),
      ),
    );
  }
}

/// Soft placeholder cards with a slow light sweep, shown while a page loads for the first time.
class Skeleton extends StatefulWidget {
  final List<double> heights;
  const Skeleton({super.key, this.heights = const [96, 170, 130]});
  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700))..repeat();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: c,
        builder: (_, __) {
          final v = Curves.easeInOutSine.transform(c.value);
          return Column(children: [
            for (var i = 0; i < widget.heights.length; i++)
              Container(
                height: widget.heights[i],
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(rad(24)),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  gradient: LinearGradient(
                    begin: Alignment(-2.2 + 3.4 * v - i * 0.25, -0.4),
                    end: Alignment(-0.6 + 3.4 * v - i * 0.25, 0.4),
                    colors: [Colors.white.withValues(alpha: 0.035), Colors.white.withValues(alpha: 0.085), Colors.white.withValues(alpha: 0.035)],
                  ),
                ),
              ),
          ]);
        },
      );
}

/// Draws a chart in from left to right on entrance.
class DrawIn extends StatelessWidget {
  final Widget child;
  const DrawIn({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Entrance(
        lag: 0.08,
        child: child,
        builder: (_, t, child) => t >= 1 ? child! : ClipRect(clipper: _WidthClip(t), child: Opacity(opacity: (t * 1.6).clamp(0.0, 1.0), child: child)),
      );
}

class _WidthClip extends CustomClipper<Rect> {
  final double t;
  _WidthClip(this.t);
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, -20, size.width * t, size.height + 40);
  @override
  bool shouldReclip(_WidthClip old) => old.t != t;
}

/// Lifts a card a few pixels and brightens its edge while the mouse is over it.
class HoverLift extends StatefulWidget {
  final Widget child;
  final double radius;
  const HoverLift({super.key, required this.child, this.radius = 26});
  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool on = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => on = true),
        onExit: (_) => setState(() => on = false),
        cursor: SystemMouseCursors.click,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: on ? 1 : 0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: widget.child,
          builder: (_, v, child) => Transform.translate(
            offset: Offset(0, -4 * v),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(rad(widget.radius)),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.35 * v), width: 1.2),
                boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.10 * v), blurRadius: 24)],
              ),
              child: child,
            ),
          ),
        ),
      );
}

/// Big number that counts up on entrance and glides between values (was an odometer roll).
class RollingText extends StatelessWidget {
  final String text;
  final TextStyle style;
  const RollingText(this.text, {super.key, required this.style});
  @override
  Widget build(BuildContext context) => CountText(text, style: style.copyWith(height: 1.15));
}

/// Arms [Reveal] whenever a page is pushed.
class RevealObserver extends NavigatorObserver {
  @override
  void didPush(Route route, Route? previousRoute) => Reveal.arm();
}
