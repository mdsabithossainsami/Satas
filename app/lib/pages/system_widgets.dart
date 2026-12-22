// Shared parts of the Processor, Memory and Battery pages.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/crashes.dart';
import '../win/elevate.dart';
import '../win/lhm.dart';
import '../win/live.dart';
import '../win/startup.dart';
import '../win/sysinfo.dart';

/// Icon taken from the program itself, or its first letter.
class ExeIcon extends StatefulWidget {
  final String path, name;
  final double size;
  const ExeIcon(this.path, this.name, {super.key, this.size = 34});
  @override
  State<ExeIcon> createState() => _ExeIconState();
}

class _ExeIconState extends State<ExeIcon> {
  ui.Image? img;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ExeIcon old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      img = null;
      _load();
    }
  }

  Future<void> _load() async {
    final p = widget.path;
    final i = await exeIcon(p);
    if (mounted && p == widget.path && i != null) setState(() => img = i);
  }

  @override
  Widget build(BuildContext context) => img == null
      ? AppIcon(null, widget.name, size: widget.size)
      : RawImage(image: img, width: widget.size, height: widget.size, fit: BoxFit.contain, filterQuality: FilterQuality.medium);
}

/// A card with a header and content under it.
class Section extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;
  const Section(this.icon, this.color, this.title, {super.key, this.subtitle, this.trailing, required this.children});

  @override
  Widget build(BuildContext context) => Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(icon, color, title, subtitle: subtitle, trailing: trailing),
          const SizedBox(height: 14),
          ...children,
        ]),
      );
}

Color tempColor(double c) => c >= 90 ? AppColors.red : (c >= 75 ? AppColors.orange : (c >= 60 ? AppColors.amber : AppColors.green));
String tempWord(double c) => c >= 90 ? 'Very hot' : (c >= 75 ? 'Hot' : (c >= 60 ? 'Warm' : 'Cool'));
String fmtRate(double b) => b < 1024 ? '0 KB/s' : '${fmtBytes(b)}/s';

/// "Something could not be measured", with how to get it.
class NoSensor extends StatelessWidget {
  final bool ram;
  const NoSensor({super.key, this.ram = false});

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(Icons.sensors_off_rounded, color: AppColors.sub, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            ram
                ? (Temps.connected
                    ? 'The memory in this PC has no temperature sensor. Memory that is soldered to the mainboard usually has none.'
                    : 'No memory temperature yet. It needs the same sensor helper as the processor, and memory that has a sensor inside (soldered memory usually has none).')
                : 'Windows does not give the real processor temperature to apps. Satas can show it live when the free app LibreHardwareMonitor runs on this PC.',
            style: T.sub,
          ),
        ),
        if (!Temps.connected) ...[const SizedBox(width: 12), const _Connect()],
      ]);

  static void _how(BuildContext context) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Show real temperatures'),
          content: const SizedBox(
            width: 460,
            child: Text('1. Install LibreHardwareMonitor (free, open source, from github.com/LibreHardwareMonitor).\n'
                '2. Open it. Windows asks for admin, because reading the sensors needs a driver.\n'
                '3. In its Options menu turn on "Remote web server > Run" and, if you like, "Run on Windows startup".\n\n'
                'Satas finds it by itself within 10 seconds. The numbers stay on this PC (address 127.0.0.1).'),
          ),
          actions: [
            TextButton(onPressed: () => Process.run('explorer', ['https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases']), child: const Text('Open its page')),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
          ],
        ),
      );
}

/// "Connect" when LibreHardwareMonitor is already on this PC, else how to get it.
class _Connect extends StatefulWidget {
  const _Connect();
  @override
  State<_Connect> createState() => _ConnectState();
}

class _ConnectState extends State<_Connect> {
  String? dir;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    findLhm().then((d) => mounted ? setState(() => dir = d) : null);
  }

  Future<void> _go() async {
    var always = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Connect the temperature'),
          content: SizedBox(
            width: 470,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Satas found LibreHardwareMonitor in\n$dir\n\n'
                  'It will be closed for a moment, copied to Program Files, told to share its readings with Satas, and started again next to the clock. A firewall rule keeps other devices out.\n\n'
                  'Windows asks once for admin, because it reads the sensors with a driver.'),
              const SizedBox(height: 8),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: always, onChanged: (v) => set(() => always = v!), title: const Text('Start it with Windows'), subtitle: const Text('So the temperature history has no gaps', style: T.sub)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Connect')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    final m = ScaffoldMessenger.of(context);
    final e = await connectLhm(dir!, always: always);
    m.showSnackBar(SnackBar(content: Text(e ?? 'Connected. The temperature shows up in a few seconds.'), duration: const Duration(seconds: 8)));
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => dir == null
      ? GlassButton('How to', icon: Icons.help_outline_rounded, primary: false, onPressed: () => NoSensor._how(context))
      : GlassButton(busy ? 'Connecting…' : 'Connect', icon: Icons.link_rounded, busy: busy, onPressed: busy ? null : _go);
}

/// Asks before ending an app, then does it. "Close" lets the app save first; "End now" does not.
Future<void> endApp(BuildContext context, AppUse a) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String s) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s), duration: const Duration(seconds: 3)));
  final hasWindow = a.windows > 0;
  final how = await showDialog<int>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Turn off ${a.name}?'),
      content: SizedBox(
        width: 420,
        child: Text([
          if (a.procs.length > 1) 'This ends all ${a.procs.length} of its processes.',
          if (hasWindow) '"Close" asks the app nicely, so it can save first. "End now" stops it at once and unsaved work in it is lost.' else 'It has no window, so it stops at once. Unsaved work in it is lost.',
          if (a.exe.toLowerCase() == 'explorer.exe') 'The taskbar and desktop disappear until Windows starts them again.',
        ].join('\n\n')),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        if (hasWindow) TextButton(onPressed: () => Navigator.pop(c, 2), child: const Text('End now')),
        FilledButton(onPressed: () => Navigator.pop(c, hasWindow ? 1 : 2), child: Text(hasWindow ? 'Close' : 'End now')),
      ],
    ),
  );
  if (how == null) return;
  if (how == 1) {
    askClose(a.procs);
    say('Asked ${a.name} to close');
    return;
  }
  final r = endNow(a.procs);
  say(r.$1 == 0 ? 'Windows did not allow ending ${a.name}. It may run as admin.' : '${a.name} ended${r.$2 > 0 ? ' (${r.$2} part${r.$2 == 1 ? '' : 's'} refused)' : ''}');
}

/// One app in a list: icon, name, a bar, numbers, and the off button.
class AppRow extends StatelessWidget {
  final AppUse app;
  final String value, sub;
  final double part; // 0..1 of the biggest one
  final Color color;
  final VoidCallback onTap;
  const AppRow(this.app, {super.key, required this.value, required this.sub, required this.part, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
          child: Row(children: [
            ExeIcon(app.path, app.name),
            const SizedBox(width: 12),
            Expanded(
              flex: 5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(app.name, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(flex: 4, child: GlassBar(part, colors: [color, color], height: 6)),
            SizedBox(width: 92, child: Text(value, textAlign: TextAlign.right, style: T.body.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]))),
            const SizedBox(width: 6),
            SizedBox(
              width: 40,
              child: app.critical || app.exe.toLowerCase() == 'satas.exe'
                  ? Tooltip(message: app.critical ? 'Windows needs this one' : 'This is Satas', child: Icon(Icons.lock_outline_rounded, size: 17, color: AppColors.faint))
                  : IconButton(tooltip: 'Turn off', icon: const Icon(Icons.power_settings_new_rounded, size: 20, color: AppColors.red), onPressed: () => endApp(context, app)),
            ),
          ]),
        ),
      );
}

/// Everything about one app: numbers, its processes and threads, priority, folder, off.
class AppSheet extends StatefulWidget {
  final String appKey;
  const AppSheet(this.appKey, {super.key});
  static Future<void> open(BuildContext context, AppUse a) => glassSheet(context, (_) => AppSheet(a.key));
  @override
  State<AppSheet> createState() => _AppSheetState();
}

class _AppSheetState extends State<AppSheet> with LiveState {
  AppUse? last;
  int view = 0;
  final _before = <int, int>{};

  @override
  Widget build(BuildContext context) {
    final now = live.apps.where((a) => a.key == widget.appKey).firstOrNull;
    if (now != null) last = now;
    final a = last;
    if (a == null) return const SizedBox(height: 80, child: Center(child: Text('This app has ended.', style: T.sub)));
    final main = a.procs.reduce((x, y) => x.memory >= y.memory ? x : y);
    final pr = priorityOf(main);
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ExeIcon(a.path, a.name, size: 46),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.name, style: T.num),
              Text(a.path.isEmpty ? '${a.exe} • Windows keeps its place private' : a.path, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (now == null) const Pill('Ended', AppColors.red),
        ]),
        const SizedBox(height: 14),
        InfoGrid([
          ('Processor now', '${a.cpu.toStringAsFixed(1)}%'),
          ('Memory', fmtBytes(a.memory)),
          ('Processes', '${a.procs.length}'),
          ('Threads', '${a.threads}'),
          ('Handles (open things)', '${a.handles}'),
          ('Windows', '${a.windows}'),
          ('Reading from files', fmtRate(a.diskRead)),
          ('Writing to files', fmtRate(a.diskWrite)),
          ('Processor time used', _long(a.cpuTime)),
          ('Started', a.critical && a.procs.first.id <= 4 ? 'With Windows' : fmtTime(a.started!)),
        ], minWidth: 170),
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (!a.critical && a.exe.toLowerCase() != 'satas.exe') GlassButton('Turn off', icon: Icons.power_settings_new_rounded, onPressed: now == null ? null : () => endApp(context, a)),
          if (a.path.isNotEmpty) GlassButton('Open its folder', icon: Icons.folder_open_rounded, primary: false, onPressed: () => Process.run('explorer', ['/select,', a.path])),
          if (!a.critical)
            GlassButton('Free its memory', icon: Icons.memory_rounded, primary: false, onPressed: () async {
              final r = await freeMemory(only: {for (final p in a.procs) p.id});
              if (context.mounted) toast(context, r.$2 == 0 ? 'Windows did not allow it' : 'Freed ${fmtBytes(r.$1)}');
            }),
        ]),
        if (!a.critical) ...[
          const SizedBox(height: 16),
          const Text('Priority: who gets the processor first when it is busy', style: T.sub),
          const SizedBox(height: 8),
          Segmented(
            options: [for (final p in priorities) p.$2],
            selected: priorities.indexWhere((p) => p.$1 == pr),
            onChanged: (i) {
              final ok = a.procs.where((p) => setPriority(p, priorities[i].$1)).length;
              toast(context, ok == 0 ? 'Windows did not allow it' : 'Priority: ${priorities[i].$2}');
              setState(() {});
            },
          ),
        ],
        const SizedBox(height: 16),
        Segmented(options: ['Processes (${a.procs.length})', 'Threads (${a.threads})'], selected: view, onChanged: (i) => setState(() => view = i)),
        const SizedBox(height: 10),
        if (view == 0)
          for (final p in ([...a.procs]..sort((x, y) => y.memory.compareTo(x.memory))).take(60))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(width: 90, child: Text('PID ${p.id}', style: T.sub)),
                Expanded(child: Text('${p.threads} threads • ${p.handles} handles • started ${p.id <= 4 ? 'with Windows' : fmtTime(p.started)}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text(fmtBytes(p.memory), style: T.sub),
                if (!a.critical && a.procs.length > 1 && a.exe.toLowerCase() != 'satas.exe')
                  IconButton(
                    tooltip: 'End only this process',
                    icon: const Icon(Icons.close_rounded, size: 17),
                    onPressed: () => endApp(context, AppUse('${a.name} (PID ${p.id})', a.path, a.exe, [p], a.critical)),
                  ),
              ]),
            )
        else
          ..._threads(a),
      ]),
    );
  }

  List<Widget> _threads(AppUse a) {
    final all = [for (final e in readThreads({for (final p in a.procs) p.id}).entries) for (final t in e.value) (e.key, t)];
    final rows = [for (final t in all) (t.$1, t.$2, (t.$2.cpu - (_before[t.$2.tid] ?? t.$2.cpu)) / 1e5)]; // % of one processor thread, per second
    _before
      ..clear()
      ..addAll({for (final t in all) t.$2.tid: t.$2.cpu});
    rows.sort((x, y) => y.$3 != x.$3 ? y.$3.compareTo(x.$3) : y.$2.cpu.compareTo(x.$2.cpu));
    return [
      for (final r in rows.take(60))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(width: 120, child: Text('Thread ${r.$2.tid}', style: T.sub)),
            Expanded(child: Text('${r.$2.stateText} • priority ${r.$2.priority} • process ${r.$1}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
            Text('${r.$3.clamp(0, 100).toStringAsFixed(0)}%', style: T.sub.copyWith(color: r.$3 > 20 ? AppColors.amber : null)),
            SizedBox(width: 90, child: Text(_long(Duration(microseconds: r.$2.cpu ~/ 10)), textAlign: TextAlign.right, style: T.small)),
          ]),
        ),
      if (rows.length > 60) Text('${rows.length - 60} more quiet threads', style: T.small),
    ];
  }

  static String _long(Duration d) => d.inHours > 0 ? '${d.inHours} h ${d.inMinutes % 60} m' : (d.inMinutes > 0 ? '${d.inMinutes} m ${d.inSeconds % 60} s' : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s');
}

/// Apps that start with Windows, each with its own switch.
class StartupCard extends StatefulWidget {
  const StartupCard({super.key});
  @override
  State<StartupCard> createState() => _StartupCardState();
}

class _StartupCardState extends State<StartupCard> {
  List<StartupApp>? apps;
  String? busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await startupApps().catchError((_) => <StartupApp>[]);
    if (mounted) setState(() => apps = l);
  }

  @override
  Widget build(BuildContext context) => Section(
        Icons.rocket_launch_rounded,
        AppColors.amber,
        'Starts with Windows',
        subtitle: apps == null ? 'Reading…' : '${apps!.where((a) => a.on).length} on, ${apps!.where((a) => !a.on).length} off. Fewer means a faster start.',
        children: [
          if (apps != null && apps!.isEmpty) const Text('Nothing starts with Windows.', style: T.sub),
          for (final a in apps ?? const <StartupApp>[])
            SwitchListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              value: a.on,
              onChanged: busy != null
                  ? null
                  : (v) async {
                      setState(() => busy = a.name);
                      final err = await setStartup(a, v);
                      busy = null;
                      if (err != null && context.mounted) toast(context, err);
                      await _load();
                    },
              title: Text(a.name.replaceFirst(RegExp(r'\.lnk$'), ''), style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${a.needsAdmin ? 'Asks for admin • ' : ''}${a.command}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
      );
}

/// Crashes, freezes, blue screens and "out of memory", newest first.
class CrashPage extends StatefulWidget {
  final int start;
  const CrashPage({super.key, this.start = 0});
  @override
  State<CrashPage> createState() => _CrashPageState();
}

class _CrashPageState extends State<CrashPage> {
  List<Crash>? all;
  late int view = widget.start;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await readCrashes().catchError((_) => <Crash>[]);
    if (mounted) setState(() => all = l);
  }

  @override
  Widget build(BuildContext context) {
    final l = (all ?? []).where((c) => view == 0 || c.kind.index == view - 1).toList();
    final names = <String, int>{};
    for (final c in l) {
      names[c.title] = (names[c.title] ?? 0) + 1;
    }
    final top = names.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    int n(CrashKind k) => (all ?? []).where((c) => c.kind == k).length;
    return GlassPage(
      title: 'Crash history',
      subtitle: 'Last 90 days, from Windows\' own log',
      back: true,
      children: [
        if (all == null)
          const Loader(busy: true)
        else ...[
          BigStats([
            ('App crashes', '${n(CrashKind.app)}', AppColors.red),
            ('Apps that froze', '${n(CrashKind.hang)}', AppColors.amber),
            ('PC crashes', '${n(CrashKind.pc)}', AppColors.violet),
            ('Low memory', '${n(CrashKind.memory)}', AppColors.cyan),
          ]),
          Segmented(options: const ['All', 'App crashes', 'Froze', 'PC', 'Memory'], selected: view, onChanged: (i) => setState(() => view = i)),
          if (l.isEmpty) const EmptyHint(Icons.verified_rounded, 'Nothing here', 'Windows has no such problem in its log. The log starts again after Windows is reinstalled.'),
          if (top.length > 1 || (top.isNotEmpty && top.first.value > 1))
            Section(Icons.leaderboard_rounded, AppColors.amber, 'Most often', children: [
              for (final e in top.take(6)) KV(e.key, '${e.value} time${e.value == 1 ? '' : 's'}'),
            ]),
          if (l.isNotEmpty)
            Section(Icons.history_rounded, AppColors.red, 'What happened', children: [
              for (final c in l.take(200))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(children: [
                    Icon(
                        switch (c.kind) { CrashKind.app => Icons.error_outline_rounded, CrashKind.hang => Icons.hourglass_disabled_rounded, CrashKind.pc => Icons.desktop_access_disabled_rounded, _ => Icons.memory_rounded },
                        color: switch (c.kind) { CrashKind.app => AppColors.red, CrashKind.hang => AppColors.amber, CrashKind.pc => AppColors.violet, _ => AppColors.cyan }),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.title, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                        if (c.detail.isNotEmpty) Text(c.detail, style: T.small, maxLines: 3, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                    Text('${c.at.day}/${c.at.month}  ${fmtTime(c.at)}', style: T.sub),
                  ]),
                ),
            ]),
        ],
      ],
    );
  }
}

/// Frees unused memory and says how much came back.
Future<void> clearRam(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final r = await freeMemory();
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(r.$1 == 0 ? 'Memory is already tidy' : 'Freed ${fmtBytes(r.$1)} from ${r.$2} processes'), duration: const Duration(seconds: 3)));
}

/// Empties Windows' standby list (old file copies in memory). Needs the admin question.
Future<(bool, String)> clearStandby() => runAdmin(r'''
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class SatasMem {
  [StructLayout(LayoutKind.Sequential, Pack = 1)] struct TP { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, int a, out IntPtr t);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string s, string n, out long l);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr t, bool d, ref TP n, int l, IntPtr p, IntPtr r);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("ntdll.dll")] static extern int NtSetSystemInformation(int c, ref int v, int l);
  public static int Purge() {
    IntPtr t; OpenProcessToken(GetCurrentProcess(), 0x28, out t);
    TP p = new TP(); p.Count = 1; p.Attr = 2; LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out p.Luid);
    AdjustTokenPrivileges(t, false, ref p, 0, IntPtr.Zero, IntPtr.Zero);
    int cmd = 4; return NtSetSystemInformation(80, ref cmd, 4);
  }
}
"@
$r = [SatasMem]::Purge(); if ($r -ne 0) { throw "Windows error $r" }
''');

/// A live line chart with the current value on the right.
class LiveChart extends StatelessWidget {
  final String label, value;
  final List<double> hist;
  final Color color;
  final double? maxY;
  final double height;
  const LiveChart(this.label, this.value, this.hist, this.color, {super.key, this.maxY, this.height = 64});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(label, style: T.sub)), Text(value, style: T.body.copyWith(fontWeight: FontWeight.w800, color: color))]),
        const SizedBox(height: 6),
        Sparkline(series: [hist], colors: [color], height: height, maxY: maxY),
      ]);
}
