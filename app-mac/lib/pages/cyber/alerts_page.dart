import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../ui/glass.dart';
import '../../ui/summary.dart';
import '../../ui/theme.dart';
import '../../win/cyber/people.dart';
import 'people_page.dart';
import 'watch_page.dart';

/// The newest alerts as one card. New ones are green; the ones you have read are plain.
class AlertsCard extends StatelessWidget {
  final VoidCallback? back;
  const AlertsCard({super.key, this.back});

  @override
  Widget build(BuildContext context) {
    final l = alertsNow(), fresh = l.where((a) => !a.read).length;
    Future<void> open([String? id]) async {
      await SubPage.open(context, AlertsPage(open: id));
      back?.call();
    }

    return Glass(
      onTap: open,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(fresh == 0 ? Icons.notifications_none_rounded : Icons.notifications_active_rounded, fresh == 0 ? AppColors.sub : AppColors.green, 'Latest alerts',
            subtitle: l.isEmpty ? 'Nothing has happened' : (fresh == 0 ? 'You have read them all' : '$fresh new'), trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.sub)),
        for (final a in l.take(4)) AlertRow(a, onTap: () => open(a.id)),
      ]),
    );
  }
}

class AlertRow extends StatelessWidget {
  final Alert a;
  final VoidCallback onTap;
  const AlertRow(this.a, {super.key, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(children: [
            Icon(a.read ? Icons.circle_outlined : Icons.circle, size: 11, color: a.read ? AppColors.faint : AppColors.green),
            const SizedBox(width: 12),
            Expanded(child: Text(a.title, style: a.read ? T.body.copyWith(color: AppColors.sub) : T.title.copyWith(color: AppColors.green), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (a.level == 2) const Padding(padding: EdgeInsets.only(right: 10), child: Pill('Serious', AppColors.red)),
            Text('${dayName(a.at)}, ${fmtTime(a.at)}', style: T.small),
          ]),
        ),
      );
}

/// Each alert in plain words: what happened, what it means, what to do.
class AlertsPage extends StatefulWidget {
  final String? open;
  const AlertsPage({super.key, this.open});
  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  late String? open = widget.open;
  int show = 0, rows = 40;

  @override
  void initState() {
    super.initState();
    if (open != null) markRead([open!]);
  }

  @override
  Widget build(BuildContext context) {
    final all = alertsNow(), fresh = all.where((a) => !a.read || a.id == open).toList();
    final l = switch (show) { 1 => fresh, 2 => all.where((a) => a.level == 2).toList(), _ => all };
    final unread = all.where((a) => !a.read).length;
    return GlassPage(title: 'Alerts', subtitle: unread == 0 ? 'You have read them all' : '$unread new', back: true, children: [
      Row(children: [
        Expanded(child: Segmented(options: ['All', 'New ($unread)', 'Serious'], selected: show, onChanged: (i) => setState(() => show = i))),
        if (unread > 0) GlassButton('Mark all as read', icon: Icons.done_all_rounded, primary: false, onPressed: () => setState(() => markRead(all.map((a) => a.id)))),
      ]),
      if (l.isEmpty) const EmptyHint(Icons.verified_user_rounded, 'Nothing here', 'The Wi-Fi guard looks every 2 minutes and writes here when something changes.'),
      for (final a in l.take(rows))
        Glass(
          tint: a.read ? null : AppColors.green,
          onTap: () => setState(() {
            open = open == a.id ? null : a.id;
            markRead([a.id]);
          }),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconBadge(switch (a.level) { 0 => Icons.devices_rounded, 1 => Icons.info_rounded, _ => Icons.warning_rounded }, a.level == 2 ? AppColors.red : (a.read ? AppColors.sub : AppColors.green)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.title, style: T.title.copyWith(color: a.read ? AppColors.text : AppColors.green)),
                  Text('${dayName(a.at)}, ${fmtTime(a.at)} • ${a.net}', style: T.small),
                ]),
              ),
              if (a.level == 2) const Pill('Serious', AppColors.red),
              Icon(open == a.id ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.sub),
            ]),
            if (open == a.id) ...[
              const SizedBox(height: 14),
              _part('What it means', a.means),
              _part('What to do', a.todo),
              _part('Details', a.text),
              const SizedBox(height: 4),
              Wrap(spacing: 10, runSpacing: 10, children: [
                if (a.text.startsWith('Bait'))
                  GlassButton('See the bait files', primary: false, onPressed: () => SubPage.open(context, const WatchPage(start: 6)))
                else
                  GlassButton('Who is on my Wi-Fi', icon: Icons.wifi_rounded, primary: false, onPressed: () => SubPage.open(context, const PeoplePage())),
                if (a.text.startsWith('New device'))
                  GlassButton('It is mine', icon: Icons.check_rounded, primary: false, onPressed: () {
                    final ip = RegExp(r'(\d+\.\d+\.\d+\.\d+)').firstMatch(a.text)?[1];
                    final p = peopleNow().where((p) => p.ip == ip && p.mac.isNotEmpty).firstOrNull;
                    if (p != null) setPerson(p.mac, mine: true);
                    toast(context, p == null ? 'It is not here any more' : 'Good. Satas knows it now.');
                  }),
              ]),
            ],
          ]),
        ),
      if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 60), child: Text('Show more (${l.length - rows})')),
    ]);
  }

  Widget _part(String t, String s) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t, style: T.small.copyWith(color: AppColors.cyan, fontWeight: FontWeight.w800)), const SizedBox(height: 2), Text(s, style: T.body)]),
      );
}
