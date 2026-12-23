import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'parts.dart';
import 'skin.dart';
import 'theme.dart';

/// Gradient with soft colour glows from the chosen look. Painted once, so it costs nothing while scrolling.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        // rebuild (with a fresh key) when the colours or style change, so the moving background follows at once
        valueListenable: Skin.changes,
        builder: (_, id, __) {
          final s = Skin.current;
          final look = Look.current;
          return RepaintBoundary(
            child: Stack(fit: StackFit.expand, children: [
              if (look.gradient) SilkBackground(key: ValueKey(id)) else DecoratedBox(decoration: BoxDecoration(color: Color.lerp(s.bg[1], s.bg[0], 0.35))),
              if (look.glows && !look.gradient) CustomPaint(painter: _GlowPainter(s.glows)),
            ]),
          );
        },
      );
}

class _GlowPainter extends CustomPainter {
  final List<Color> glows;
  _GlowPainter(this.glows);

  @override
  void paint(Canvas c, Size s) {
    // Radial gradients look like blurred blobs but need no blur pass, so every frame stays cheap.
    void glow(double x, double y, double r, Color col) {
      final center = Offset(s.width * x, s.height * y);
      final radius = s.width * r * 1.6;
      c.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [col, col.withValues(alpha: col.a * 0.55), col.withValues(alpha: 0)],
            stops: const [0, 0.45, 1],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    glow(0.10, 0.08, 0.50, glows[0]);
    glow(1.00, 0.30, 0.42, glows[1]);
    glow(0.05, 0.70, 0.45, glows[2]);
    glow(0.90, 0.92, 0.40, glows[3]);
  }

  @override
  bool shouldRepaint(covariant _GlowPainter old) => old.glows != glows;
}

/// Soft "jelly" press: the child squishes a little when touched and wobbles back.
class Jelly extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double depth;
  const Jelly({super.key, required this.child, this.enabled = true, this.depth = 0.035});

  @override
  State<Jelly> createState() => _JellyState();
}

class _JellyState extends State<Jelly> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController.unbounded(vsync: this, value: 0);

  // A soft spring: presses in quickly, then wobbles back like jelly.
  static const _press = SpringDescription(mass: 1, stiffness: 900, damping: 45);
  static const _release = SpringDescription(mass: 1, stiffness: 300, damping: 8.5);

  void _down(PointerDownEvent _) => c.animateWith(SpringSimulation(_press, c.value, 1, c.velocity));
  void _up(PointerEvent _) => c.animateWith(SpringSimulation(_release, c.value, 0, c.velocity));

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: AnimatedBuilder(
        animation: c,
        child: widget.child,
        builder: (_, child) {
          final v = c.value;
          // Pressed: squashed. Released: overshoots, so it bulges and wobbles back like jelly
          // (wider when short, taller when narrow).
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(1 - widget.depth * 0.7 * v, 1 - widget.depth * 1.35 * v, 1),
            child: child,
          );
        },
      ),
    );
  }
}

/// Frosted-glass card: translucent gradient, thin light edge, a sheen across the top.
class Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? tint;
  final bool blur;

  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 26,
    this.onTap,
    this.tint,
    this.blur = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = tint ?? Colors.white;
    final radius = rad(this.radius);
    final br = BorderRadius.circular(radius);
    final s = Skin.current;
    final inner = BorderRadius.circular((radius - 1.2).clamp(0, 999));
    final kind = Look.current.card;
    // other styles: solid, outline and neon cards
    Widget content = kind == CardKind.solid
        ? Container(
            decoration: BoxDecoration(
              borderRadius: br,
              color: Color.lerp(Color.lerp(AppColors.bg0, AppColors.bg1, 0.55), t, tint == null ? s.glass * 0.7 : 0.13),
              border: Border.all(color: (tint ?? Colors.white).withValues(alpha: tint == null ? 0.07 : 0.18)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 14, offset: const Offset(0, 6))],
            ),
            child: Padding(padding: padding, child: child),
          )
        : kind == CardKind.outline
            ? Container(
                decoration: BoxDecoration(
                  borderRadius: br,
                  color: (tint ?? Colors.white).withValues(alpha: tint == null ? 0.025 : 0.06),
                  border: Border.all(color: (tint ?? AppColors.cyan).withValues(alpha: tint == null ? 0.28 : 0.45)),
                ),
                child: Padding(padding: padding, child: child),
              )
            : kind == CardKind.neon
                ? Container(
                    decoration: BoxDecoration(
                      borderRadius: br,
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [
                        (tint ?? AppColors.cyan).withValues(alpha: 0.95),
                        (tint == null ? AppColors.violet : tint!).withValues(alpha: 0.55),
                        AppColors.pink.withValues(alpha: 0.35),
                      ]),
                      boxShadow: [BoxShadow(color: (tint ?? AppColors.cyan).withValues(alpha: 0.22), blurRadius: 18)],
                    ),
                    padding: const EdgeInsets.all(1.4),
                    child: DecoratedBox(
                      decoration: BoxDecoration(borderRadius: inner, color: Color.lerp(AppColors.bg0, t, tint == null ? 0.04 : 0.1)!.withValues(alpha: 0.9)),
                      child: Padding(padding: padding, child: child),
                    ),
                  )
                : kind == CardKind.liquid
                    ? _liquid(t, br, inner)
                    : kind == CardKind.bigsur
                        ? _bigSur(t, br)
                        : _glass(t, br, inner, s);
    if (onTap != null) {
      content = HoverLift(
        radius: this.radius,
        child: Jelly(
        depth: 0.034,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap!();
            },
            borderRadius: br,
            splashColor: Colors.white.withValues(alpha: 0.06),
            highlightColor: Colors.white.withValues(alpha: 0.04),
            child: content,
          ),
        ),
      ));
    }
    if (!blur || !(kind == CardKind.glass || kind == CardKind.liquid || kind == CardKind.bigsur)) return content;
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22), child: content),
    );
  }

  /// Liquid glass: almost clear, a bright rim where light hits, a specular spot top-left, soft depth.
  Widget _liquid(Color t, BorderRadius br, BorderRadius inner) {
    final a = tint ?? AppColors.cyan;
    return Container(
      decoration: BoxDecoration(
        borderRadius: br,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, stops: const [0, 0.35, 0.7, 1], colors: [
          Colors.white.withValues(alpha: 0.62),
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.05),
          a.withValues(alpha: 0.45),
        ]),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 30, offset: const Offset(0, 14)),
          BoxShadow(color: a.withValues(alpha: 0.10), blurRadius: 26, spreadRadius: -4),
        ],
      ),
      padding: const EdgeInsets.all(1.3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: inner,
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
            Color.lerp(AppColors.bg0, t, tint == null ? 0.16 : 0.22)!.withValues(alpha: 0.42),
            Color.lerp(AppColors.bg0, t, 0.05)!.withValues(alpha: 0.30),
            Color.lerp(AppColors.bg0, a, 0.12)!.withValues(alpha: 0.36),
          ]),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: inner,
            gradient: RadialGradient(center: const Alignment(-0.75, -1.25), radius: 1.15, colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0)]),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }

  /// Big Sur: milky frosted panel, thin light border, big soft shadow under it.
  Widget _bigSur(Color t, BorderRadius br) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: br,
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
          Color.lerp(AppColors.bg1, t, tint == null ? 0.22 : 0.3)!.withValues(alpha: 0.62),
          Color.lerp(AppColors.bg0, t, tint == null ? 0.14 : 0.2)!.withValues(alpha: 0.58),
        ]),
        border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 0.8),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.34), blurRadius: 40, offset: const Offset(0, 18), spreadRadius: -6),
          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 6, offset: const Offset(0, 2)),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }

  Widget _glass(Color t, BorderRadius br, BorderRadius inner, Skin s) {
    // 1. light-catching edge: brighter at the top-left, fading round the card
    return Container(
      decoration: BoxDecoration(
        borderRadius: br,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: s.border * 2.6),
            Colors.white.withValues(alpha: s.border * 0.5),
            (tint ?? AppColors.cyan).withValues(alpha: s.border * 1.1),
          ],
          stops: const [0, 0.5, 1],
        ),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 26, offset: const Offset(0, 12))],
      ),
      padding: const EdgeInsets.all(1.2),
      // 2. frosted body with a hint of the theme colour
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: inner,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(AppColors.bg1, t, tint == null ? s.glass * 1.5 : 0.22)!.withValues(alpha: 0.52),
              Color.lerp(AppColors.bg0, t, tint == null ? s.glass * 0.6 : 0.08)!.withValues(alpha: 0.40),
            ],
          ),
        ),
        // 3. glossy highlight in the top-left corner, like light on glass
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: inner,
            gradient: RadialGradient(
              center: const Alignment(-0.9, -1.1),
              radius: 1.3,
              colors: [Colors.white.withValues(alpha: 0.10), Colors.white.withValues(alpha: 0.02), Colors.white.withValues(alpha: 0)],
              stops: const [0, 0.45, 1],
            ),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Page with a big title that shrinks into a frosted bar when you scroll.
class GlassPage extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final List<Widget>? actions;
  final Future<void> Function()? onRefresh;
  final bool back;

  /// Shows a small "Updating" spinner at the top while fresh data loads behind the old one.
  final bool loading;

  /// The name of the tab whose [Part]s the user can hide. Adds the "Choose what this tab shows" button.
  final String? parts;

  const GlassPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
    this.actions,
    this.onRefresh,
    this.back = false,
    this.loading = false,
    this.parts,
  });

  @override
  Widget build(BuildContext context) {
    if (parts == null) return _page(context, children);
    Parts.know(parts!, children.whereType<Part>().map((p) => p.name));
    return _page(context, [for (final c in children) if (c is! Part || Parts.shown(parts!, c.name)) c]);
  }

  Widget _page(BuildContext context, List<Widget> children) {
    final top = MediaQuery.paddingOf(context).top;
    final scroll = CustomScrollView(
      primary: !back,
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        SliverAppBar(
          pinned: true,
          stretch: true,
          expandedHeight: subtitle == null ? 104 : 124,
          toolbarHeight: 58,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          actions: [UpdatingDot(on: loading), ...?actions, if (parts != null) PartsButton(parts!), const SizedBox(width: 10)],
          flexibleSpace: LayoutBuilder(builder: (context, c) {
            final collapsed = ((c.maxHeight - top - 58) / (subtitle == null ? 46 : 66)).clamp(0.0, 1.0);
            return ClipRect(
              child: BackdropFilter(
                enabled: collapsed < 0.97, // nothing behind the open title: skip the costly blur
                filter: ImageFilter.blur(sigmaX: 24 * (1 - collapsed), sigmaY: 24 * (1 - collapsed)),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.bg0.withValues(alpha: 0.35 * (1 - collapsed)),
                    border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06 * (1 - collapsed)))),
                  ),
                  child: Stack(children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(back ? 22 + 36 * (1 - collapsed) : 22, top, 22, 10),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 22 + 10 * collapsed,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                                color: AppColors.text,
                              )),
                          if (subtitle != null && collapsed > 0.4)
                            Opacity(opacity: ((collapsed - 0.4) / 0.6).clamp(0, 1), child: Text(subtitle!, style: T.sub)),
                        ]),
                      ),
                    ),
                    if (back)
                      Positioned(
                        left: 6,
                        top: top + 5,
                        child: IconButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.text),
                        ),
                      ),
                  ]),
                ),
              ),
            );
          }),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 6, 16, back ? 40 : 130),
          sliver: SliverList.separated(
            itemCount: children.length,
            itemBuilder: (c, i) => Reveal(index: i, child: children[i]),
            separatorBuilder: (c, i) => const SizedBox(height: 14),
          ),
        ),
      ],
    );
    if (onRefresh == null) return scroll;
    return RefreshIndicator(
      onRefresh: onRefresh!,
      edgeOffset: top + 60,
      color: AppColors.cyan,
      backgroundColor: Color.lerp(AppColors.bg0, AppColors.bg1, 0.6),
      child: scroll,
    );
  }
}

/// A pushed full page (settings, music, ...) with the app background behind it.
class SubPage extends StatelessWidget {
  final Widget child;
  const SubPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        const AppBackground(),
        Scaffold(backgroundColor: Colors.transparent, body: child),
      ]);

  /// Told about every page that opens (Find uses it to learn the most used pages, only on this Mac).
  static void Function(Widget page)? onOpen;

  static Future<T?> open<T>(BuildContext context, Widget page) {
    onOpen?.call(page);
    return _push<T>(context, page);
  }

  static Future<T?> _push<T>(BuildContext context, Widget page) => Navigator.of(context).push<T>(PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 460),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, a, __) => SubPage(child: page),
        transitionsBuilder: (_, a, __, child) {
          final curved = CurvedAnimation(parent: a, curve: Curves.easeOutQuart, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(begin: const Offset(0.035, 0), end: Offset.zero).animate(curved),
              child: ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(curved), child: child),
            ),
          );
        },
      ));
}

class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
        child: Row(children: [
          Text(text.toUpperCase(), style: T.label),
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
      );
}

class IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const IconBadge(this.icon, this.color, {super.key, this.size = 38});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(rad(size * 0.34)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0.12)],
          ),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Icon(icon, color: color, size: size * 0.52),
      );
}

class CardHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  const CardHeader(this.icon, this.color, this.title, {super.key, this.subtitle, this.trailing});

  @override
  Widget build(BuildContext context) => Row(children: [
        IconBadge(icon, color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.title),
            if (subtitle != null) Text(subtitle!, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        if (trailing != null) trailing!,
      ]);
}

class Pill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const Pill(this.text, this.color, {super.key, this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ]),
      );
}

/// Label/value row.
class KV extends StatelessWidget {
  final String k;
  final String v;
  final Color? color;
  const KV(this.k, this.v, {super.key, this.color});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 4, child: Text(k, style: T.sub)),
          const SizedBox(width: 10),
          Expanded(
            flex: 6,
            child: Text(v,
                textAlign: TextAlign.right,
                style: T.body.copyWith(fontWeight: FontWeight.w700, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ]),
      );
}

/// Small stat: label above, value below.
class Stat extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final Color? color;
  final CrossAxisAlignment align;
  const Stat(this.label, this.value, {super.key, this.unit, this.color, this.align = CrossAxisAlignment.start});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: align, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: T.small),
        const SizedBox(height: 3),
        Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          CountText(value, style: T.num.copyWith(color: color)),
          if (unit != null) Text(' $unit', style: T.unit.copyWith(fontSize: 12)),
        ]),
      ]);
}

/// Number that glides to its new value instead of jumping.
class AnimatedNumber extends StatelessWidget {
  final double value;
  final String Function(double) format;
  final TextStyle style;
  const AnimatedNumber(this.value, {super.key, required this.format, required this.style});

  @override
  Widget build(BuildContext context) => Entrance(
        lag: 0.04,
        builder: (_, t, __) => TweenAnimationBuilder<double>(
          tween: Tween(end: value),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (_, v, __) => Text(format(v * t), style: style.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      );
}

/// Rounded progress bar with a gradient fill that animates.
class GlassBar extends StatelessWidget {
  final double value; // 0..1
  final List<Color>? colorList;
  final double height;
  const GlassBar(this.value, {super.key, List<Color>? colors, this.height = 8}) : colorList = colors;
  List<Color> get colors => colorList ?? [AppColors.cyan, AppColors.violet];

  @override
  Widget build(BuildContext context) => Entrance(
        lag: 0.06,
        builder: (_, t, __) => TweenAnimationBuilder<double>(
        tween: Tween(end: value.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (_, v0, __) { final v = v0 * t; return Container(
          height: height,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(height)),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: v,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height),
                gradient: LinearGradient(colors: colors.length == 1 ? [colors.first, colors.first] : colors),
                boxShadow: [BoxShadow(color: colors.first.withValues(alpha: 0.35), blurRadius: 8)],
              ),
            ),
          ),
        ); },
      ),
      );
}

class GlassButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool busy;
  final bool expand;
  const GlassButton(this.label, {super.key, this.icon, this.onPressed, this.primary = true, this.busy = false, this.expand = false});

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final child = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      height: 44, // every button the same height, so rows line up
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(rad(16)),
        gradient: primary
            ? LinearGradient(colors: [
                AppColors.cyan.withValues(alpha: enabled ? 0.95 : 0.4),
                AppColors.violet.withValues(alpha: enabled ? 0.95 : 0.4),
              ])
            : null,
        color: primary ? null : Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: Colors.white.withValues(alpha: primary ? 0.25 : 0.14)),
        boxShadow:
            primary && enabled ? [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.25), blurRadius: 18, offset: const Offset(0, 6))] : null,
      ),
      child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
        if (busy)
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
        else if (icon != null)
          Icon(icon, size: 18, color: primary ? const Color(0xFF07101F) : AppColors.text),
        if (busy || icon != null) const SizedBox(width: 8),
        Flexible(
          child: Text(label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: primary ? const Color(0xFF07101F) : AppColors.text)),
        ),
      ]),
    );
    return Jelly(
      enabled: enabled,
      depth: 0.05,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(rad(16)),
          onTap: enabled
              ? () {
                  HapticFeedback.lightImpact();
                  onPressed!();
                }
              : null,
          child: child,
        ),
      ),
    );
  }
}

/// Row of choice chips.
class Segmented extends StatelessWidget {
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  const Segmented({super.key, required this.options, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(children: [
        for (var i = 0; i < options.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Jelly(
              depth: 0.07,
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  if (i != selected) RevealScope.of(context)?.replay(after: RevealIndex.of(context) ?? -1);
                  onChanged(i);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  height: 40, // every row of choices is equally high, on every page
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(rad(30)),
                    gradient: i == selected
                        ? LinearGradient(colors: [AppColors.cyan.withValues(alpha: 0.9), AppColors.violet.withValues(alpha: 0.9)])
                        : null,
                    color: i == selected ? null : Colors.white.withValues(alpha: 0.07),
                    border: Border.all(color: Colors.white.withValues(alpha: i == selected ? 0.3 : 0.12)),
                  ),
                  child: Text(options[i],
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: i == selected ? const Color(0xFF07101F) : AppColors.sub,
                      )),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class EmptyHint extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;
  const EmptyHint(this.icon, this.title, this.text, {super.key, this.action});

  @override
  Widget build(BuildContext context) => Glass(
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
        child: Column(children: [
          IconBadge(icon, AppColors.cyan, size: 54),
          const SizedBox(height: 14),
          Text(title, style: T.title, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(text, style: T.sub, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}

/// Shows a short message at the bottom.
void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
}

/// Copies text and confirms.
void copyText(BuildContext context, String text, [String what = 'Copied']) {
  Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.lightImpact();
  toast(context, '$what: $text');
}

/// Glass bottom sheet used for pickers and details.
Future<T?> glassSheet<T>(BuildContext context, Widget Function(BuildContext) builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: BorderRadius.vertical(top: Radius.circular(rad(28))),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + MediaQuery.viewInsetsOf(ctx).bottom),
            decoration: BoxDecoration(
              color: Color.lerp(AppColors.bg0, AppColors.bg1, 0.55)!.withValues(alpha: 0.9),
              border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                    width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4))),
              ),
              const SizedBox(height: 14),
              Flexible(child: builder(ctx)),
            ]),
          ),
        ),
      ),
    );

/// App icon from PNG bytes, or a letter tile.
class AppIcon extends StatelessWidget {
  final Object? bytes;
  final String name;
  final double size;
  const AppIcon(this.bytes, this.name, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    if (bytes is Uint8List) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.memory(bytes as Uint8List, width: size, height: size, gaplessPlayback: true, filterQuality: FilterQuality.medium),
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        color: Colors.white.withValues(alpha: 0.09),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: T.title.copyWith(color: AppColors.sub)),
    );
  }
}


/// Same-size tiles in a tidy grid: icon, title, one line under it.
class TileItem {
  final IconData icon;
  final Color color;
  final String title;
  final String sub;
  final VoidCallback? onTap;
  const TileItem(this.icon, this.color, this.title, this.sub, [this.onTap]);
}

class TileGrid extends StatelessWidget {
  final List<TileItem> items;
  final double minWidth;

  /// The name of the tab: each tile can then be hidden by the user.
  final String? parts;
  const TileGrid(this.items, {super.key, this.minWidth = 250, this.parts});

  @override
  Widget build(BuildContext context) {
    var items = this.items;
    if (parts != null) {
      Parts.know(parts!, items.map((t) => t.title));
      items = [for (final t in items) if (Parts.shown(parts!, t.title)) t];
    }
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / minWidth).floor().clamp(1, 6);
      final w = (c.maxWidth - (cols - 1) * 12) / cols;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (final t in items)
          SizedBox(
            width: w,
            height: 78,
            child: Glass(
              onTap: t.onTap,
              radius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                IconBadge(t.icon, t.color),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(t.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.sub, fontSize: 12.5)),
                  ]),
                ),
              ]),
            ),
          ),
      ]);
    });
  }
}

/// How many boxes in a row, so that the rows fill the page and no box stands alone in the last one.
int evenCols(int fit, int n, {int atLeast = 1}) {
  if (n <= 0 || fit <= 1) return 1;
  if (n <= fit) return n < atLeast && atLeast <= fit ? atLeast : n;
  var best = fit, gap = (fit - n % fit) % fit;
  for (var c = fit - 1; c >= 2 && c >= fit - 2; c--) {
    final g = (c - n % c) % c;
    if (g < gap) (best, gap) = (c, g);
  }
  return best;
}

/// Equal cells of label + value (for detailed info). Long values wrap.
class InfoGrid extends StatelessWidget {
  final List<(String, String)> items;
  final double minWidth;
  const InfoGrid(this.items, {super.key, this.minWidth = 210});

  @override
  Widget build(BuildContext context) {
    final shown = items.where((e) => e.$2.trim().isNotEmpty).toList();
    return LayoutBuilder(builder: (context, c) {
      final cols = evenCols((c.maxWidth / minWidth).floor().clamp(1, 8), shown.length, atLeast: 3);
      final w = (c.maxWidth - (cols - 1) * 10) / cols;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final e in shown)
          Container(
            width: w,
            constraints: const BoxConstraints(minHeight: 62),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(e.$1, style: TextStyle(color: AppColors.sub, fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              SelectableText(e.$2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            ]),
          ),
      ]);
    });
  }
}

/// Big number cards in one row (same size), e.g. "Today 3 h 20 m".
class BigStats extends StatelessWidget {
  final List<(String, String, Color)> items;
  const BigStats(this.items, {super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = evenCols((c.maxWidth / (items.length > 4 && c.maxWidth / items.length > 165 ? 165 : 200)).floor(), items.length);
      final w = (c.maxWidth - (cols - 1) * 12) / cols;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (final e in items)
          SizedBox(
            width: w,
            child: Glass(
              radius: 22,
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.$1, style: TextStyle(color: AppColors.sub, fontSize: 12.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: CountText(e.$2, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: e.$3, height: 1.1)),
                ),
              ]),
            ),
          ),
      ]);
    });
  }
}

/// Loading / error / content in one place for pages that read from Windows.
class Loader extends StatelessWidget {
  final bool busy;
  final String? error;
  final VoidCallback? retry;
  const Loader({super.key, required this.busy, this.error, this.retry});

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const Skeleton();
    }
    if (error != null) {
      return Glass(
        child: Row(children: [
          Icon(Icons.error_outline_rounded, color: AppColors.red),
          const SizedBox(width: 12),
          Expanded(child: Text(error!)),
          if (retry != null) GlassButton('Try again', icon: Icons.refresh_rounded, primary: false, onPressed: retry),
        ]),
      );
    }
    return const SizedBox.shrink();
  }
}


/// Small "Updating" pill: the page keeps showing its last numbers while new ones load.
class UpdatingDot extends StatelessWidget {
  final bool on;
  const UpdatingDot({super.key, required this.on});
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (c, a) => FadeTransition(opacity: a, child: SizeTransition(sizeFactor: a, axis: Axis.horizontal, child: c)),
        child: !on
            ? const SizedBox.shrink()
            : Container(
                key: const ValueKey(1),
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: Colors.white.withValues(alpha: 0.07),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.cyan)),
                  const SizedBox(width: 8),
                  Text('Updating', style: T.small),
                ]),
              ),
      );
}
