import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';

const monthsShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const monthsLong = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const weekdaysShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String dKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

String niceDate(DateTime d, {bool year = false}) {
  final now = DateTime.now();
  final diff = dayOnly(d).difference(dayOnly(now)).inDays;
  if (diff == 0) return 'Today';
  if (diff == -1) return 'Yesterday';
  if (diff == 1) return 'Tomorrow';
  return '${weekdaysShort[d.weekday - 1]}, ${monthsShort[d.month - 1]} ${d.day}${year || d.year != now.year ? ' ${d.year}' : ''}';
}

/// Reads a typed number. Accepts Bangla (০-৯) or Arabic digits, spaces, a currency sign and thousands
/// commas ("10,000", "1,00,000"). A single comma with 1–2 digits after it is a decimal comma ("72,5").
double? parseNum(String text) {
  const bn = '০১২৩৪৫৬৭৮৯', ar = '٠١٢٣٤٥٦٧٨٩';
  final b = StringBuffer();
  for (final ch in text.trim().split('')) {
    var i = bn.indexOf(ch);
    if (i < 0) i = ar.indexOf(ch);
    b.write(i >= 0 ? '$i' : ch);
  }
  var t = b.toString().replaceAll(RegExp(r'[\s_৳$₹€£]|Tk|tk|Rs|rs'), '');
  if (!t.contains('.') && RegExp(r'^-?\d+,\d{1,2}$').hasMatch(t)) {
    t = t.replaceAll(',', '.');
  } else {
    t = t.replaceAll(',', '');
  }
  final v = double.tryParse(t);
  return v == null || v.isNaN || v.isInfinite ? null : v;
}

/// A number without a pointless ".0" (1500.0 → "1500", 72.50 → "72.5").
String plainNum(num v, {int digits = 2}) {
  var s = v.toStringAsFixed(digits);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s == '-0' ? '0' : s;
}

String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

InputDecoration glassInput(String hint, {IconData? icon, String? suffix}) => InputDecoration(
      hintText: hint,
      hintStyle: T.sub,
      prefixIcon: icon == null ? null : Icon(icon, size: 19, color: AppColors.sub),
      suffixText: suffix,
      suffixStyle: T.sub,
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.06),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );

/// A list of JSON items saved under one key.
class JsonList {
  final String key;
  List<Json> items = [];
  JsonList(this.key);

  Future<List<Json>> load() async {
    final raw = await Store.json(key);
    items = raw is List ? raw.map(asJson).toList() : [];
    return items;
  }

  Future<void> save() => Store.setJson(key, items);
}

/// Asks before deleting something.
Future<bool> confirmDelete(BuildContext context, String what) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $what?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ==
    true;

Future<DateTime?> pickDate(BuildContext context, DateTime initial, {DateTime? first, DateTime? last}) => showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first ?? DateTime(1950),
      lastDate: last ?? DateTime(2100),
    );

/// Simple line chart for numbers over time.
class MiniLine extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double height;
  final double? target;
  const MiniLine(this.values, {super.key, required this.color, this.height = 120, this.target});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _LinePainter(values, color, target)),
      );
}

class _LinePainter extends CustomPainter {
  final List<double> v;
  final Color c;
  final double? target;
  _LinePainter(this.v, this.c, this.target);

  @override
  void paint(Canvas canvas, Size s) {
    if (v.isEmpty) return;
    var lo = v.reduce((a, b) => a < b ? a : b), hi = v.reduce((a, b) => a > b ? a : b);
    if (target != null) {
      lo = lo < target! ? lo : target!;
      hi = hi > target! ? hi : target!;
    }
    if (hi - lo < 1) {
      hi += 0.5;
      lo -= 0.5;
    }
    final pad = (hi - lo) * 0.15;
    lo -= pad;
    hi += pad;
    double y(double x) => s.height - (x - lo) / (hi - lo) * s.height;
    double x(int i) => v.length == 1 ? s.width / 2 : i * s.width / (v.length - 1);
    if (target != null) {
      final ty = y(target!);
      final dash = Paint()
        ..color = AppColors.green.withValues(alpha: 0.6)
        ..strokeWidth = 1.2;
      for (double xx = 0; xx < s.width; xx += 10) {
        canvas.drawLine(Offset(xx, ty), Offset(xx + 5, ty), dash);
      }
    }
    final path = Path()..moveTo(x(0), y(v[0]));
    for (var i = 1; i < v.length; i++) {
      final px = x(i - 1), py = y(v[i - 1]), cx = x(i), cy = y(v[i]);
      path.cubicTo((px + cx) / 2, py, (px + cx) / 2, cy, cx, cy);
    }
    final fill = Path.from(path)
      ..lineTo(x(v.length - 1), s.height)
      ..lineTo(x(0), s.height)
      ..close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.withValues(alpha: 0.35), c.withValues(alpha: 0)])
              .createShader(Offset.zero & s));
    canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round);
    for (var i = 0; i < v.length; i++) {
      canvas.drawCircle(Offset(x(i), y(v[i])), 3.2, Paint()..color = c);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.v != v || old.c != c || old.target != target;
}

/// Header card used at the top of each tool.
class ToolHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String text;
  const ToolHeader(this.icon, this.color, this.title, this.text, {super.key});

  @override
  Widget build(BuildContext context) => Glass(
        tint: color,
        child: Row(children: [
          IconBadge(icon, color, size: 48),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(text, style: T.small)])),
        ]),
      );
}

/// Month calendar: arrows or a sideways swipe change the month, each day is drawn by [day].
class MonthGrid extends StatelessWidget {
  final DateTime month;
  final ValueChanged<DateTime> onMonth;
  final Widget Function(DateTime d) day;
  final DateTime? last; // can't go past this month
  final double spacing;
  final Widget? trailing;
  const MonthGrid({super.key, required this.month, required this.onMonth, required this.day, this.last, this.spacing = 6, this.trailing});

  void _shift(int by) {
    final next = DateTime(month.year, month.month + by);
    if (last != null && next.isAfter(DateTime(last!.year, last!.month))) return;
    onMonth(next);
  }

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday - 1;
    final count = DateTime(month.year, month.month + 1, 0).day;
    final canNext = last == null || DateTime(month.year, month.month + 1).isBefore(DateTime(last!.year, last!.month + 1));
    return Column(children: [
      Row(children: [
        IconButton(onPressed: () => _shift(-1), icon: Icon(Icons.chevron_left_rounded, color: AppColors.text)),
        Expanded(
          child: GestureDetector(
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: first,
                firstDate: DateTime(1950),
                lastDate: last ?? DateTime(2100),
                initialDatePickerMode: DatePickerMode.year,
              );
              if (d != null) onMonth(DateTime(d.year, d.month));
            },
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${monthsLong[month.month - 1]} ${month.year}', style: T.title),
              Icon(Icons.arrow_drop_down_rounded, color: AppColors.sub),
            ]),
          ),
        ),
        ?trailing,
        IconButton(onPressed: canNext ? () => _shift(1) : null, icon: Icon(Icons.chevron_right_rounded, color: canNext ? AppColors.text : AppColors.faint)),
      ]),
      const SizedBox(height: 6),
      Row(children: [for (final w in weekdaysShort) Expanded(child: Center(child: Text(w.substring(0, 2), style: T.small)))]),
      const SizedBox(height: 6),
      GestureDetector(
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v.abs() > 200) _shift(v < 0 ? 1 : -1);
        },
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: c)),
          child: GridView.count(
            key: ValueKey(first),
            crossAxisCount: 7,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            children: [
              for (var i = 0; i < lead; i++) const SizedBox.shrink(),
              for (var d = 1; d <= count; d++) day(DateTime(month.year, month.month, d)),
            ],
          ),
        ),
      ),
    ]);
  }
}

/// A round-cornered day cell with an optional colour fill and dots.
class DayCell extends StatelessWidget {
  final DateTime date;
  final bool selected;
  final Color? fill;
  final List<Color> dots;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const DayCell(this.date, {super.key, this.selected = false, this.fill, this.dots = const [], this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final today = dayOnly(DateTime.now()) == dayOnly(date);
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: selected ? LinearGradient(colors: [AppColors.cyan, AppColors.violet]) : null,
          color: selected ? null : (fill ?? Colors.white.withValues(alpha: 0.04)),
          border: Border.all(color: today && !selected ? AppColors.cyan : Colors.white.withValues(alpha: 0.06), width: today ? 1.5 : 1),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${date.day}',
              style: T.body.copyWith(fontWeight: FontWeight.w800, color: selected ? const Color(0xFF07101F) : AppColors.text, fontSize: 13.5)),
          const SizedBox(height: 2),
          SizedBox(
            height: 5,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final c in dots.take(3))
                Container(
                  width: 5,
                  height: 5,
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? const Color(0xFF07101F) : c),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
