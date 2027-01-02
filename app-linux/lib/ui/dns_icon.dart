import 'dart:math';

import 'package:flutter/material.dart';

/// A small mark for each DNS provider, drawn by Satas itself (no picture files), so a server is found at a glance.
class DnsIcon extends StatelessWidget {
  final String name;
  final double size;
  const DnsIcon(this.name, {super.key, this.size = 40});

  /// The colour and the mark of a provider: an icon, a letter, or a drawing.
  static (Color, Object) of(String name) {
    final n = name.toLowerCase();
    bool has(String s) => n.startsWith(s);
    if (has('cloudflare')) return (const Color(0xFFF6821F), Icons.cloud_rounded);
    if (has('google')) return (const Color(0xFF4285F4), _Mark.google);
    if (has('quad9')) return (const Color(0xFFE05AA8), _Mark.dots);
    if (has('opendns')) return (const Color(0xFF35B6E6), _Mark.bars);
    if (has('adguard')) return (const Color(0xFF68BC71), Icons.verified_user_rounded);
    if (has('nextdns')) return (const Color(0xFF2E8BFF), Icons.shield_rounded);
    if (has('control d')) return (const Color(0xFF9B7BFF), Icons.all_inclusive_rounded);
    if (has('cleanbrowsing')) return (const Color(0xFFFF8A2A), _Mark.disc);
    if (has('comodo')) return (const Color(0xFFF0453A), _Mark.openRing);
    if (has('verisign')) return (const Color(0xFF3FA9E0), _Mark.check);
    if (has('alidns')) return (const Color(0xFFFF7A1A), 'a');
    if (has('yandex')) return (const Color(0xFFFF4433), 'Y');
    if (has('dns.sb')) return (const Color(0xFF4AA3FF), Icons.layers_rounded);
    if (has('alternate')) return (const Color(0xFF9C6BFF), _Mark.peak);
    if (has('gcore')) return (const Color(0xFFFF5A1F), _Mark.gcore);
    if (has('mullvad')) return (const Color(0xFFFFD524), 'M');
    if (has('dns4eu')) return (const Color(0xFFFFD84A), _Mark.stars);
    if (has('cira')) return (const Color(0xFFFF5A5F), Icons.eco_rounded);
    if (has('wikimedia')) return (const Color(0xFFB9C4D0), 'W');
    if (has('libredns')) return (const Color(0xFF5FD39A), Icons.lock_open_rounded);
    if (has('digitale')) return (const Color(0xFF39C6B4), Icons.groups_rounded);
    if (has('uncensored')) return (const Color(0xFFE8C15A), Icons.campaign_rounded);
    if (has('tiarap')) return (const Color(0xFF52C7E8), Icons.waves_rounded);
    return (const Color(0xFF8FA6B8), n.isEmpty ? Icons.dns_rounded : name[0].toUpperCase());
  }

  @override
  Widget build(BuildContext context) {
    final (c, mark) = of(name);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .3),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.withValues(alpha: .26), c.withValues(alpha: .1)]),
          border: Border.all(color: c.withValues(alpha: .34)),
        ),
        child: switch (mark) {
          IconData i => Icon(i, size: size * .6, color: c),
          String s => Text(s, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * .56, height: 1, fontWeight: FontWeight.w900, color: c)),
          _Mark m => CustomPaint(size: Size.square(size * .56), painter: _MarkPainter(m, c)),
          _ => const SizedBox.shrink(),
        },
      ),
    );
  }
}

enum _Mark { google, dots, bars, disc, openRing, check, peak, gcore, stars }

class _MarkPainter extends CustomPainter {
  final _Mark mark;
  final Color color;
  const _MarkPainter(this.mark, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width, m = Offset(s / 2, s / 2);
    final fill = Paint()..color = color;
    Paint line(Color c, double w, [StrokeCap cap = StrokeCap.butt]) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = cap
      ..strokeJoin = StrokeJoin.round;
    void arc(double w, double fromDeg, double deg, Color c, [StrokeCap cap = StrokeCap.butt]) => //
        canvas.drawArc(Rect.fromCircle(center: m, radius: (s - w) / 2), fromDeg * pi / 180, deg * pi / 180, false, line(c, w, cap));
    switch (mark) {
      case _Mark.google:
        final w = s * .21;
        arc(w, 0, 48, const Color(0xFF4285F4));
        arc(w, 47, 88, const Color(0xFF34A853));
        arc(w, 134, 70, const Color(0xFFFBBC05));
        arc(w, 203, 113, const Color(0xFFEA4335));
        canvas.drawRect(Rect.fromLTWH(s * .5, s * .5 - w / 2, s * .5, w), Paint()..color = const Color(0xFF4285F4));
      case _Mark.gcore:
        final w = s * .22;
        arc(w, 0, 315, color);
        canvas.drawRect(Rect.fromLTWH(s * .52, s * .5 - w / 2, s * .48, w), fill);
      case _Mark.openRing:
        arc(s * .25, 48, 264, color);
      case _Mark.disc:
        canvas.drawCircle(m, s / 2, fill);
        canvas.drawArc(Rect.fromCircle(center: m, radius: s * .24), 50 * pi / 180, 260 * pi / 180, false, line(Colors.white, s * .13, StrokeCap.round));
      case _Mark.check:
        canvas.drawCircle(m, s * .45, line(color, s * .1));
        canvas.drawPath(
            Path()
              ..moveTo(s * .3, s * .36)
              ..lineTo(s * .49, s * .7)
              ..lineTo(s * .72, s * .26),
            line(color, s * .13, StrokeCap.round));
      case _Mark.peak:
        canvas.drawPath(
            Path()
              ..moveTo(s * .08, s * .9)
              ..lineTo(s * .5, s * .12)
              ..lineTo(s * .92, s * .9),
            line(color, s * .2, StrokeCap.round));
        canvas.drawCircle(Offset(s * .5, s * .78), s * .1, fill);
      case _Mark.dots:
        for (var x = 0; x < 3; x++) {
          for (var y = 0; y < 2; y++) {
            canvas.drawCircle(Offset(s * (.16 + x * .34), s * (.33 + y * .34)), s * .13, Paint()..color = y == 0 ? color : Color.lerp(color, const Color(0xFF8F6BFF), .55)!);
          }
        }
      case _Mark.bars:
        const h = [.34, .66, 1.0, .5, .82];
        for (var i = 0; i < h.length; i++) {
          final x = s * (.08 + i * .21), half = s * .42 * h[i];
          canvas.drawLine(Offset(x, s / 2 - half), Offset(x, s / 2 + half), line(color, s * .11, StrokeCap.round));
        }
      case _Mark.stars:
        for (var i = 0; i < 12; i++) {
          final a = i * pi / 6 - pi / 2, o = m + Offset(cos(a), sin(a)) * s * .42;
          final star = Path();
          for (var k = 0; k < 10; k++) {
            final r = k.isEven ? s * .09 : s * .04, b = k * pi / 5 - pi / 2, p = o + Offset(cos(b), sin(b)) * r;
            k == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
          }
          canvas.drawPath(star..close(), fill);
        }
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark || old.color != color;
}
