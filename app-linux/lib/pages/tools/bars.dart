import 'package:flutter/material.dart';

import '../../ui/theme.dart';

/// Simple bars for days or months. Tap or slide over a bar to read it.
class Bars extends StatefulWidget {
  final List<double?> values;
  final List<String> labels; // under the chart
  final List<String> names; // shown when a bar is touched
  final String Function(double) format;
  final Color color;
  final double height;
  const Bars({super.key, required this.values, required this.labels, required this.names, required this.format, required this.color, this.height = 150});
  @override
  State<Bars> createState() => _BarsState();
}

class _BarsState extends State<Bars> {
  int? sel;

  @override
  void didUpdateWidget(Bars o) {
    super.didUpdateWidget(o);
    if (o.values.length != widget.values.length) sel = null;
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.values, n = v.length;
    if (n == 0) return const SizedBox(height: 60, child: Center(child: Text('No readings yet', style: T.sub)));
    final top = v.fold<double>(0, (a, b) => (b ?? 0) > a ? b! : a);
    final i = (sel ?? n - 1).clamp(0, n - 1);
    final every = (n / 6).ceil();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(v[i] == null ? 'No reading' : widget.format(v[i]!), style: T.num),
        const SizedBox(width: 8),
        Expanded(child: Text(widget.names[i], style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ]),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (_, c) {
        void pick(double x) => setState(() => sel = (x / c.maxWidth * n).floor().clamp(0, n - 1));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
          child: SizedBox(
            height: widget.height,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var k = 0; k < n; k++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: n > 20 ? 1 : 3),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: top <= 0 ? 0 : (v[k] ?? 0).clamp(0, top) / top),
                      duration: const Duration(milliseconds: 420),
                      curve: Curves.easeOutCubic,
                      builder: (_, f, _) => Container(
                        height: 3 + (widget.height - 3) * f,
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                          color: widget.color.withValues(alpha: v[k] == null ? 0.12 : k == i ? 1 : 0.5),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        );
      }),
      const SizedBox(height: 6),
      Row(children: [
        for (var k = 0; k < n; k += every)
          Expanded(flex: (n - k) < every ? n - k : every, child: Text(widget.labels[k], style: T.small, maxLines: 1, overflow: TextOverflow.clip, softWrap: false)),
      ]),
    ]);
  }
}
