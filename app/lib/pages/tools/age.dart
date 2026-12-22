import 'package:flutter/material.dart';

import '../../core/profile.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';

/// Exact years, months and days between two dates.
(int, int, int) ageBetween(DateTime from, DateTime to) {
  // whole calendar days in UTC, so a clock change can never lose a day
  final f = DateTime.utc(from.year, from.month, from.day), t = DateTime.utc(to.year, to.month, to.day);
  if (t.isBefore(f)) return (0, 0, 0);
  DateTime plusMonths(int m) {
    final y = f.year + (f.month - 1 + m) ~/ 12, mo = (f.month - 1 + m) % 12 + 1;
    final last = DateTime.utc(y, mo + 1, 0).day; // born on the 31st: use the month's last day
    return DateTime.utc(y, mo, f.day > last ? last : f.day);
  }

  var months = (t.year - f.year) * 12 + t.month - f.month;
  if (plusMonths(months).isAfter(t)) months--;
  return (months ~/ 12, months % 12, t.difference(plusMonths(months)).inDays);
}

/// Whole days between two dates (time of day and clock changes ignored).
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

class AgePage extends StatefulWidget {
  const AgePage({super.key});
  @override
  State<AgePage> createState() => _AgePageState();
}

class _AgePageState extends State<AgePage> {
  DateTime? born;
  DateTime at = dayOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    born = DateTime.tryParse(Profile.current.value.birthday ?? '');
  }

  @override
  Widget build(BuildContext context) {
    final b = born;
    final valid = b != null && !b.isAfter(at);
    final age = valid ? ageBetween(b, at) : null;
    final days = valid ? daysBetween(b, at) : 0;
    DateTime? next;
    if (b != null) {
      next = DateTime(at.year, b.month, b.day);
      if (next.isBefore(at)) next = DateTime(at.year + 1, b.month, b.day);
    }
    final toNext = next == null ? null : ageBetween(at, next);
    final isProfile = b != null && Profile.current.value.birthday == dKey(b);
    return GlassPage(
      title: 'Age calculator',
      subtitle: 'Exact age between two dates',
      back: true,
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Date of birth', style: T.small),
            const SizedBox(height: 6),
            GlassButton(b == null ? 'Pick a date' : niceDate(b, year: true), icon: Icons.cake_rounded, primary: b == null, onPressed: () async {
              final d = await pickDate(context, b ?? DateTime(2000), first: DateTime(1900), last: DateTime(2100));
              if (d != null) setState(() => born = d);
            }),
            const SizedBox(height: 12),
            const Text('Age on', style: T.small),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: GlassButton(niceDate(at, year: true), icon: Icons.event_rounded, primary: false, onPressed: () async {
                  final d = await pickDate(context, at, first: DateTime(1900), last: DateTime(2200));
                  if (d != null) setState(() => at = d);
                }),
              ),
              if (at != dayOnly(DateTime.now())) ...[
                const SizedBox(width: 8),
                TextButton(onPressed: () => setState(() => at = dayOnly(DateTime.now())), child: Text('Today', style: T.small.copyWith(color: AppColors.cyan))),
              ],
            ]),
          ]),
        ),
        if (b != null && !valid) const EmptyHint(Icons.error_outline_rounded, 'Check the dates', 'The birth date is after the "age on" date.'),
        if (age != null)
          Glass(
            tint: AppColors.violet,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Age', style: T.small),
              const SizedBox(height: 4),
              Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: 6, children: [
                Text('${age.$1}', style: T.hero),
                const Padding(padding: EdgeInsets.only(bottom: 6), child: Text('years', style: T.unit)),
                Text('${age.$2}', style: T.big),
                const Padding(padding: EdgeInsets.only(bottom: 4), child: Text('months', style: T.unit)),
                Text('${age.$3}', style: T.big),
                const Padding(padding: EdgeInsets.only(bottom: 4), child: Text('days', style: T.unit)),
              ]),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: Stat('Total months', '${age.$1 * 12 + age.$2}')),
                Expanded(child: Stat('Total weeks', '${days ~/ 7}')),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Stat('Total days', '$days')),
                Expanded(child: Stat('Total hours', '${days * 24}')),
              ]),
              const SizedBox(height: 12),
              KV('Born on a', weekdaysLong[b!.weekday - 1]),
            ]),
          ),
        if (b != null && toNext != null && next != null)
          Glass(
            child: Row(children: [
              IconBadge(Icons.cake_rounded, AppColors.pink, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Next birthday', style: T.title),
                  Text(
                    toNext.$1 == 0 && toNext.$2 == 0 && toNext.$3 == 0
                        ? 'Today! Happy birthday 🎉'
                        : '${toNext.$2 > 0 ? '${toNext.$2} months ' : ''}${toNext.$3} days left • ${niceDate(next, year: true)}',
                    style: T.small,
                  ),
                  Text('Turning ${next.year - b.year}', style: T.small.copyWith(color: AppColors.pink)),
                ]),
              ),
            ]),
          ),
        if (b != null && !isProfile)
          GlassButton('Save as my birthday', icon: Icons.person_rounded, primary: false, expand: true, onPressed: () async {
            await Profile.save(Profile.current.value.copy(birthday: dKey(b)));
            if (context.mounted) {
              toast(context, 'Saved to your profile');
              setState(() {});
            }
          }),
      ],
    );
  }
}

const weekdaysLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
