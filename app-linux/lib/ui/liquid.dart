// Liquid glass: real refraction made by the GPU (shaders/liquid.frag), the smooth light under the mouse, and the
// one clock that the moving background and every glass card share.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'skin.dart';
import 'theme.dart';

/// Time for the silk and for the glass over it, so both always show the same fold at the same place.
/// It runs only while at least one background wants it to.
class SilkClock {
  static final time = ValueNotifier<double>(37); // start mid-motion so the first frame already has folds
  static final _users = <Object>{};
  static Timer? _t;

  static void want(Object who, bool on) {
    on ? _users.add(who) : _users.remove(who);
    if (_users.isEmpty) {
      _t?.cancel();
      _t = null;
    } else {
      // A timer, not a Ticker: a Ticker makes Flutter redraw the whole window on every screen refresh (up to 165
      // times a second) even when nothing moved. 25 frames a second is plenty for slow silk.
      _t ??= Timer.periodic(const Duration(milliseconds: 40), (_) => time.value += 0.04);
    }
  }
}

class LiquidShader {
  static ui.FragmentProgram? program;
  static final ready = ValueNotifier<bool>(false);
  static bool _asked = false;

  static Future<void> load() async {
    if (_asked) return;
    _asked = true;
    try {
      program = await ui.FragmentProgram.fromAsset('shaders/liquid.frag');
      ready.value = true;
    } catch (_) {} // the drawn glass stays
  }
}

/// Marks everything inside a glass card or a sheet: glass on glass is drawn lighter, without its own lens.
class InGlass extends InheritedWidget {
  const InGlass({super.key, required super.child});
  static bool of(BuildContext c) => c.getElementForInheritedWidgetOfExactType<InGlass>() != null;
  @override
  bool updateShouldNotify(InGlass old) => false;
}

/// The lens behind the content of a card.
class LiquidPane extends StatefulWidget {
  final Widget child;
  final double radius;
  final Color? tint;
  const LiquidPane({super.key, required this.child, required this.radius, this.tint});
  @override
  State<LiquidPane> createState() => _LiquidPaneState();
}

class _LiquidPaneState extends State<LiquidPane> with SingleTickerProviderStateMixin {
  late final light = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  final mouse = ValueNotifier<Offset>(Offset.zero);

  @override
  void dispose() {
    light.dispose();
    mouse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        opaque: false,
        onEnter: (e) {
          mouse.value = e.localPosition;
          light.forward();
        },
        onHover: (e) => mouse.value = e.localPosition,
        onExit: (_) => light.reverse(),
        child: Stack(children: [
          Positioned.fill(
            child: RepaintBoundary(
              // only this picture is drawn again when the silk moves, not the text over it
              child: _Lens(
                radius: widget.radius,
                tint: widget.tint,
                skin: Skin.current,
                win: MediaQuery.sizeOf(context),
                scroll: Scrollable.maybeOf(context)?.position,
                light: light,
                mouse: mouse,
              ),
            ),
          ),
          InGlass(child: widget.child),
        ]),
      );
}

class _Lens extends LeafRenderObjectWidget {
  final double radius;
  final Color? tint;
  final Skin skin;
  final Size win;
  final ScrollPosition? scroll;
  final Animation<double> light;
  final ValueNotifier<Offset> mouse;
  const _Lens({required this.radius, required this.tint, required this.skin, required this.win, required this.scroll, required this.light, required this.mouse});

  @override
  _RenderLens createRenderObject(BuildContext context) => _RenderLens(this);
  @override
  void updateRenderObject(BuildContext context, _RenderLens r) => r.widget = this;
}

class _RenderLens extends RenderBox {
  _Lens _w;
  final ui.FragmentShader _shader = LiquidShader.program!.fragmentShader();
  _RenderLens(this._w);

  Listenable _of(_Lens w) => Listenable.merge([SilkClock.time, w.scroll, w.light, w.mouse]);
  late Listenable _repaint = _of(_w);

  set widget(_Lens w) {
    if (attached) _repaint.removeListener(markNeedsPaint);
    _w = w;
    _repaint = _of(w);
    if (attached) _repaint.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _repaint.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  bool get sizedByParent => true;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final s = _w.skin, deep = s.bg[1], mid = s.bg[0], light = Color.lerp(s.a1, Colors.white, 0.35)!;
    final t = _w.tint ?? s.a1, at = localToGlobal(Offset.zero), m = _w.mouse.value;
    var i = 0;
    for (final v in [
      size.width, size.height, at.dx, at.dy, _w.win.width, _w.win.height, //
      _w.radius.clamp(0.0, size.shortestSide / 2), SilkClock.time.value,
      deep.r, deep.g, deep.b, mid.r, mid.g, mid.b, light.r, light.g, light.b,
      t.r, t.g, t.b, _w.tint == null ? 0.12 : 0.55, m.dx, m.dy, _w.light.value,
    ]) {
      _shader.setFloat(i++, v);
    }
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawRect(Offset.zero & size, Paint()..shader = _shader)
      ..restore();
  }
}

/// A bright glass edge for things that float over the page: menus, sheets, the side rail, the search box.
class LiquidRim extends StatelessWidget {
  final Widget child;
  final double radius;
  const LiquidRim({super.key, required this.child, required this.radius});

  @override
  Widget build(BuildContext context) => Look.current.card == CardKind.liquid ? CustomPaint(foregroundPainter: _RimPainter(radius, AppColors.cyan), child: child) : child;
}

class _RimPainter extends CustomPainter {
  final double radius;
  final Color tint;
  _RimPainter(this.radius, this.tint);

  @override
  void paint(Canvas c, Size s) {
    final all = Offset.zero & s;
    RRect at(double inset) => RRect.fromRectAndRadius(all.deflate(inset), Radius.circular((radius - inset).clamp(0, 999)));
    // a soft wide light inside the edge, then the thin bright line on it
    for (final (w, a) in const [(9.0, 0.05), (5.0, 0.07), (1.2, 0.60)]) {
      c.drawRRect(
        at(w / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, stops: const [0, 0.35, 0.65, 1], colors: [
            Colors.white.withValues(alpha: a),
            Colors.white.withValues(alpha: a * 0.22),
            Colors.white.withValues(alpha: a * 0.14),
            Color.lerp(Colors.white, tint, 0.5)!.withValues(alpha: a * 0.75),
          ]).createShader(all),
      );
    }
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.radius != radius || old.tint != tint;
}
