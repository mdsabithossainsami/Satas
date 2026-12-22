import 'dart:io';

import 'package:flutter/material.dart';

import '../bar/bar_control.dart';
import '../core/store.dart';
import '../core/ui_prefs.dart';
import '../ui/glass.dart';
import '../ui/motion.dart';
import '../ui/skin.dart';
import '../ui/theme.dart';
import '../main.dart' show movableTabs;
import '../win/alerts.dart';
import '../win/backup.dart';
import 'arrange_tabs.dart';
import 'backup_page.dart';
import 'bar_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool? task; // null while checking
  bool busy = false;

  @override
  void initState() {
    super.initState();
    BackgroundTask.isOn().then((v) => mounted ? setState(() => task = v) : null);
  }

  Future<void> _setTask(bool on) async {
    setState(() => busy = true);
    final err = await BackgroundTask.set(on);
    final now = await BackgroundTask.isOn();
    if (!mounted) return;
    setState(() {
      busy = false;
      task = now;
    });
    if (err != null) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Could not change it: $err')));
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(title: 'Settings', subtitle: 'Look, background work and privacy', children: [
      const SectionLabel('Colour theme'),
      LayoutBuilder(builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
        for (final s in Skin.all)
          SizedBox(
            width: _cell(c.maxWidth, 170, Skin.all.length),
            child: Glass(
              onTap: () {
                Skin.use(s.id);
                Store.put('skin', s.id);
                setState(() {});
              },
              tint: s.id == Skin.current.id ? s.a1 : null,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Container(width: 22, height: 22, decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [s.a1, s.a2]))),
                const SizedBox(width: 10),
                Expanded(child: Text(s.name, style: T.body)),
                if (s.id == Skin.current.id) Icon(Icons.check_rounded, size: 18, color: s.a1),
              ]),
            ),
          ),
      ])),
      const SectionLabel('Style'),
      LayoutBuilder(builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
        for (final l in Look.all)
          SizedBox(
            width: _cell(c.maxWidth, 230, Look.all.length),
            height: 86,
            child: Glass(
              onTap: () {
                Look.use(l.id);
                Store.put('look', l.id);
                // the two Apple-like styles look best on their own colours
                final pair = {'liquid': 'lagoon', 'bigsur': 'dusk'}[l.id];
                if (pair != null && Store.get('skin_auto') != '0') {
                  Skin.use(pair);
                  Store.put('skin', pair);
                }
                setState(() {});
              },
              tint: l.id == Look.current.id ? AppColors.cyan : null,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: T.title),
                    Text(l.mood, style: T.small, maxLines: 2),
                  ]),
                ),
                if (l.id == Look.current.id) Icon(Icons.check_rounded, size: 18, color: AppColors.cyan),
              ]),
            ),
          ),
      ])),
      Text('Liquid glass picks the Lagoon colours and Big Sur picks Dusk; you can change the colours after.', style: T.small),
      Glass(
        child: ValueListenableBuilder<bool>(
          valueListenable: movingBackground,
          builder: (_, v, __) => _switch(Icons.waves_rounded, AppColors.cyan, 'Moving background', 'Slow silk waves behind the cards (needs the Glass style\'s colour fade). It stands still on battery, to save power.', v, (x) {
            movingBackground.value = x;
            Store.setFlag('moving_bg', x);
          }),
        ),
      ),
      const SectionLabel('Tabs'),
      TileGrid([
        TileItem(Icons.swap_vert_rounded, AppColors.cyan, 'Your tabs', 'Move, hide or bring them back', () => glassSheet(context, (_) => ArrangeTabs(movableTabs))),
      ], minWidth: 380),
      const SectionLabel('Text size'),
      ValueListenableBuilder<double>(
        valueListenable: UiPrefs.textScale,
        builder: (_, v, __) => Segmented(
          options: const ['Small', 'Normal', 'Large', 'Larger'],
          selected: v < 0.97 ? 0 : v < 1.05 ? 1 : v < 1.15 ? 2 : 3,
          onChanged: (i) => UiPrefs.setTextScale(const [0.92, 1.0, 1.1, 1.2][i]),
        ),
      ),
      const SectionLabel('Mac-style menu bar'),
      Glass(
        tint: AppColors.blue,
        child: Column(children: [
          _switch(Icons.web_asset_rounded, AppColors.blue, 'Satas Bar at the top of the screen',
              'A slim bar like on a Mac: app menu, internet speed, Wi-Fi, sound, battery, Control Center and the clock with a calendar. Big windows open below it. Starts when you sign in. Hides itself when a video or game is full screen.',
              BarControl.on, (v) async {
            await BarControl.set(v);
            if (mounted) setState(() {});
          }),
          if (BarControl.on) ...[
            const Divider(height: 24),
            Row(children: [
              const Expanded(child: Text('Choose what stands on it, in which order, and its colour, glass and text size.', style: T.sub)),
              const SizedBox(width: 12),
              GlassButton('Arrange the bar', icon: Icons.tune_rounded, primary: false, onPressed: () => SubPage.open(context, const BarPage())),
            ]),
          ],
        ]),
      ),
      const SectionLabel('Background'),
      Glass(
        child: Column(children: [
          _switch(Icons.history_rounded, AppColors.cyan, 'Keep disk history when Satas is closed',
              'Windows Task Scheduler runs Satas for a second every 15 minutes to add one reading. No window opens. Off removes the task.', task ?? false,
              task == null || busy ? null : _setTask),
          const Divider(height: 24),
          _switch(Icons.notifications_active_rounded, AppColors.pink, 'Disk warnings', 'A Windows notification when a drive gets too hot, gets new errors or loses health.',
              Store.flagOf('alerts', def: true), (v) {
            Store.setFlag('alerts', v);
            setState(() {});
          }),
        ]),
      ),
      const SectionLabel('Privacy'),
      Glass(
        tint: AppColors.green,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.verified_user_rounded, AppColors.green, 'Your data stays on this PC', subtitle: 'No account, no ads, no tracking, no Satas server'),
          const SizedBox(height: 12),
          for (final (i, t) in const [
            (Icons.lock_rounded, 'Notes, passwords and settings are encrypted with your Windows account. Another account cannot open them.'),
            (Icons.keyboard_rounded, 'Keys are only counted. What you type, and in which order, is never saved.'),
            (Icons.cloud_off_rounded, 'Satas goes online only for what you use: downloads, links, updates, sharing, bills. Those sites see your request, as they would in a browser.'),
            (Icons.visibility_rounded, 'Do not take our word for it: open the folder and look, or watch Satas in Cyber Lab › Who talks outside.'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 18, color: AppColors.green), const SizedBox(width: 10), Expanded(child: Text(t, style: T.sub))]),
            ),
          const SizedBox(height: 10),
          Text(dataDir.path, style: T.small),
          const SizedBox(height: 12),
          Wrap(spacing: 10, children: [
            GlassButton('Open folder', icon: Icons.folder_open_rounded, primary: false, onPressed: () => Process.run('explorer', [dataDir.path])),
            GlassButton('Delete all Satas data', icon: Icons.delete_forever_rounded, primary: false, onPressed: _wipe),
          ]),
        ]),
      ),
      const SectionLabel('Backup'),
      Glass(
        onTap: () => SubPage.open(context, const BackupPage()).then((_) => mounted ? setState(() {}) : null),
        child: CardHeader(Icons.backup_rounded, AppColors.green, 'Backup Satas',
            subtitle: Backup.last == null ? 'Not set up yet. It takes a minute.' : 'Last one: ${Backup.last!.day}/${Backup.last!.month}/${Backup.last!.year}${Backup.auto ? ' • by itself every week' : ''}',
            trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.faint)),
      ),
    ]);
  }

  /// Boxes that fill the whole width, all the same size.
  static double _cell(double w, double min, int n) {
    final cols = evenCols(w ~/ min, n);
    return (w - 10 * (cols - 1)) / cols - 0.01;
  }

  Future<void> _wipe() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete all Satas data?'),
        content: const Text('Disk history, settings and warnings are deleted for good and the background task is removed. Satas closes after this.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await BackgroundTask.set(false);
    try {
      dataDir.deleteSync(recursive: true);
    } catch (_) {}
    exit(0);
  }

  Widget _switch(IconData i, Color c, String title, String sub, bool v, ValueChanged<bool>? on) => Row(children: [
        IconBadge(i, c, size: 36),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.title),
            const SizedBox(height: 2),
            Text(sub, style: T.small),
          ]),
        ),
        const SizedBox(width: 12),
        Switch(value: v, onChanged: on),
      ]);
}
