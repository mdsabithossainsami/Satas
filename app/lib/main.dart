import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/disk_history.dart';
import 'core/nav.dart';
import 'core/store.dart';
import 'core/tab_order.dart';
import 'core/ui_prefs.dart';
import 'pages/arrange_tabs.dart';
import 'pages/disks_page.dart';
import 'pages/downloads_page.dart';
import 'pages/explore_page.dart';
import 'pages/history_page.dart';
import 'pages/home_page.dart';
import 'pages/security_page.dart';
import 'pages/tasks_page.dart';
import 'pages/search.dart';
import 'pages/self_update_card.dart';
import 'pages/settings_page.dart';
import 'core/roots.dart';
import 'ui/glass.dart';
import 'ui/motion.dart';
import 'ui/skin.dart';
import 'ui/theme.dart';
import 'win/alerts.dart';
import 'win/disk.dart';
import 'win/native.dart';
import 'win/self_update.dart';
import 'win/tracker.dart';
import 'win/ytdlp.dart';
import 'pages/activity_page.dart';
import 'pages/battery_page.dart';
import 'pages/cyber/cyber_page.dart';
import 'pages/network_page.dart';
import 'pages/share_hub.dart';
import 'pages/updates_page.dart';

Future<void> main(List<String> args) async {
  trustRoots();
  // Background mode (Task Scheduler): add one disk reading, warn if needed, quit. No window is shown.
  if (args.contains('--record')) {
    try {
      final alerts = DiskHistory.record(readDisks());
      if (alerts.isNotEmpty && Store.flagOf('alerts', def: true)) await showToast('Satas: disk warning', alerts.join('\n'));
    } catch (_) {}
    try {
      await Tracker.revive();
    } catch (_) {}
    exit(0);
  }
  // The menu bar of older versions is gone (DockFinder does that job now): take it out of the sign-in list.
  if (args.contains('--bar')) {
    await Process.run('reg', ['delete', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run', '/v', 'Satas bar', '/f']);
    exit(0);
  }
  // Background mode (started at sign-in): screen time, no window.
  if (args.contains('--tracker')) {
    await runTracker();
    return;
  }
  WidgetsFlutterBinding.ensureInitialized();
  try {
    Look.use(Store.get('look'));
    Skin.use(Store.get('skin'));
    await UiPrefs.load();
    await loadMotionPrefs();
  } catch (_) {}
  runApp(const SatasApp());
  // Title bar in the app's colours (follows the colour theme).
  void tint([int tries = 0]) {
    final s = Skin.current;
    final c = Color.lerp(s.bg[0], s.bg[s.bg.length > 2 ? 2 : 1], 0.35)!; // match the lit top edge of the background
    if (!tintTitleBar(pid, c.toARGB32(), 0xFFE8ECF4) && tries < 20) Future.delayed(const Duration(milliseconds: 250), () => tint(tries + 1));
  }
  WidgetsBinding.instance.addPostFrameCallback((_) => tint());
  Skin.changes.addListener(tint);
  // If Satas was moved, point the background task at the new place.
  BackgroundTask.isOn().then((on) => on ? BackgroundTask.set(true) : null);
  // Screen time is on unless the user turned it off (switch in Activity).
  if (Store.get('tracker_init') == null) {
    Store.put('tracker_init', '1');
    Tracker.set(true);
  } else if (Tracker.on) {
    Tracker.set(true); // also points the sign-in entry at this copy of Satas
  }
}

class SatasApp extends StatelessWidget {
  const SatasApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Skin.changes,
        builder: (_, __, ___) => ValueListenableBuilder<double>(
          valueListenable: UiPrefs.textScale,
          builder: (_, scale, __) => MaterialApp(
            title: 'Satas',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Shell(),
          ),
        ),
      );
}

class _Tab {
  final IconData icon;
  final String label;
  final Widget Function() page;
  const _Tab(this.icon, this.label, this.page);
}

final _tabs = <_Tab>[
  _Tab(Icons.space_dashboard_rounded, 'Home', () => const HomePage()),
  _Tab(Icons.storage_rounded, 'Disks', () => const DisksPage()),
  _Tab(Icons.battery_charging_full_rounded, 'Battery', () => const BatteryPage()),
  _Tab(Icons.wifi_rounded, 'Network', () => const NetworkPage()),
  _Tab(Icons.insights_rounded, 'Activity', () => const ActivityPage()),
  _Tab(Icons.download_rounded, 'Downloads', () => const DownloadsPage()),
  _Tab(Icons.ios_share_rounded, 'Share', () => const ShareHub()),
  _Tab(Icons.checklist_rounded, 'Life', () => const TasksPage(active: true)),
  _Tab(Icons.explore_rounded, 'Explore', () => const ExplorePage()),
  _Tab(Icons.shield_rounded, 'Security', () => const SecurityPage()),
  _Tab(Icons.terminal_rounded, 'Cyber Lab', () => const CyberPage()),
  _Tab(Icons.system_update_alt_rounded, 'Updates', () => const UpdatesPage()),
  _Tab(Icons.calendar_month_rounded, 'History', () => const HistoryPage()),
  _Tab(Icons.tune_rounded, 'Settings', () => const SettingsPage()),
];

/// Every tab the user can move (all but Settings), in the usual order.
List<(IconData, String)> get movableTabs => [for (final t in _tabs.take(_tabs.length - 1)) (t.icon, t.label)];

int tabIndex(String label) => _tabs.indexWhere((t) => t.label == label);

/// Floating glass rail on the left + the open page.
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  // the first tab the user kept
  late int tab = tabIndex(TabOrder.of([for (final t in movableTabs) t.$2]).firstWhere((l) => !TabOrder.hidden.contains(l), orElse: () => 'Settings'));
  final _keys = <int, GlobalKey<NavigatorState>>{};
  late final _built = <int>{tab};
  Timer? clip, _news;
  // "Update by itself": the new Satas takes its place when this window is closed.
  late final _end = AppLifecycleListener(onExitRequested: () async {
    if (SelfUpdate.byItself && SelfUpdate.i.file != null) await SelfUpdate.i.run(open: false);
    return AppExitResponse.exit;
  });
  String? lastClip;
  bool _clipInitialized = false;

  @override
  void initState() {
    super.initState();
    goTab.addListener(_go);
    _end; // starts to listen
    TabOrder.changes.addListener(_again);
    DlManager.i.load();
    _news = Timer(const Duration(seconds: 12), _newer);
    clip = Timer.periodic(const Duration(milliseconds: 1500), (_) => _checkClip());
  }

  @override
  void dispose() {
    goTab.removeListener(_go);
    TabOrder.changes.removeListener(_again);
    clip?.cancel();
    _news?.cancel();
    _end.dispose();
    super.dispose();
  }

  void _again() => mounted ? setState(() {}) : null;

  void _arrange() => glassSheet(context, (_) => ArrangeTabs(movableTabs));

  void _go() {
    final i = tabIndex(goTab.value);
    if (i >= 0) _open(i);
    goTab.value = '';
  }

  void _open(int i) {
    if (i == tab) {
      _keys[i]?.currentState?.popUntil((r) => r.isFirst);
      return;
    }
    Reveal.arm();
    setState(() {
      tab = i;
      _built.add(i);
    });
  }

  /// Once a day: is there a newer Satas?
  Future<void> _newer() async {
    if (!await SelfUpdate.i.daily() || !mounted) return;
    final u = SelfUpdate.i, ready = u.file != null;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false, duration: const Duration(seconds: 12),
      content: Text(ready ? 'Satas ${u.next!.version} is ready. It is put in place when you close Satas.' : 'Satas ${u.next!.version} is here'),
      action: SnackBarAction(label: ready ? 'Now' : 'Update', onPressed: () => mounted ? updateSatasNow(context, tell: true) : null),
    ));
  }

  // "Offer copied links": off unless the user turns it on in Downloads settings.
  Future<void> _checkClip() async {
    if (!Store.flagOf('dl_clip')) {
      _clipInitialized = false;
      lastClip = null;
      return;
    }
    final t = (await Clipboard.getData('text/plain'))?.text?.trim();
    if (!mounted || !Store.flagOf('dl_clip')) return;
    // Even an empty clipboard is a valid baseline for the next copy.
    final changed = _clipInitialized && t != lastClip;
    _clipInitialized = true;
    lastClip = t;
    if (!changed || t == null || !looksLikeLink(t)) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false, duration: const Duration(seconds: 8),
      content: Text('Copied a link from ${Uri.tryParse(t)?.host ?? 'the web'}. Download it?'),
      action: SnackBarAction(label: 'Download', onPressed: () {
        pendingLink.value = t;
        _open(tabIndex('Downloads'));
      }),
    ));
  }

  Future<void> _search() async {
    final it = await showSatasSearch(context, searchIndex([for (final t in _tabs) (t.icon, t.label)]));
    if (it == null || !mounted) return;
    _openAt(it.tab, it.page);
  }

  void _openAt(String label, Widget Function()? page) {
    final i = tabIndex(label);
    if (i < 0) return;
    _open(i); // also closes a page that is still open there
    if (page == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[i]?.currentContext;
      if (ctx != null) SubPage.open(ctx, page());
    });
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): _search,
      },
      child: Focus(autofocus: true, child: _body()),
    );
  }

  Widget _body() {
    return Stack(children: [
      const AppBackground(),
      Scaffold(
        backgroundColor: Colors.transparent,
        body: Row(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 16, 4, 16), child: _rail()),
          Expanded(
            child: IndexedStack(index: tab, children: [
              for (var i = 0; i < _tabs.length; i++)
                _built.contains(i)
                    ? _TabFade(
                        active: i == tab,
                        child: Navigator(
                          key: _keys[i] ??= GlobalKey<NavigatorState>(),
                          observers: [RevealObserver()],
                          onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => ConstrainedPage(child: _tabs[i].page())),
                        ),
                      )
                    : const SizedBox.shrink(),
            ]),
          ),
        ]),
      ),
    ]);
  }

  static const _item = 42.0, _gap = 3.0;

  Widget _rail() {
    final off = TabOrder.hidden; // Settings always stays, at the bottom
    final order = [for (final l in TabOrder.of([for (final t in movableTabs) t.$2])) if (!off.contains(l)) tabIndex(l)];
    final main = order.isEmpty ? 1 : order.length;
    final at = order.indexOf(tab);
    return ClipRRect(
      borderRadius: BorderRadius.circular(40),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: 76,
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(40),
            color: Colors.black.withValues(alpha: 0.28),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Column(children: [
            Tooltip(
              message: 'Search (Ctrl+K)',
              child: Jelly(
                depth: 0.12,
                child: GestureDetector(
                  onTap: _search,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: LinearGradient(colors: [AppColors.cyan, AppColors.violet], begin: Alignment.topLeft, end: Alignment.bottomRight),
                    ),
                    child: const Icon(Icons.search_rounded, color: Colors.black87, size: 24),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              // Squeeze the icons a little so every tab fits without scrolling; scroll only on very short windows.
              child: LayoutBuilder(builder: (context, box) {
                final step = (box.maxHeight / main).clamp(34.0, _item + _gap);
                final size = step - _gap;
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), // a bar would lie on the icons
                  child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: SizedBox(
                    height: main * step,
                    width: _item,
                    child: Stack(alignment: Alignment.topCenter, children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOutBack,
                        top: at >= 0 ? at * step : -_item * 2,
                        left: (_item - size) / 2,
                        child: _glow(size),
                      ),
                      for (final (i, t) in order.indexed)
                        AnimatedPositioned(
                          key: ValueKey(t),
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.easeOutCubic,
                          top: i * step,
                          left: (_item - size) / 2,
                          child: _icon(t, size),
                        ),
                    ]),
                  ),
                  ),
                );
              }),
            ),
            Tooltip(
              message: 'Arrange, hide or show tabs',
              preferBelow: false,
              child: InkResponse(
                radius: 18,
                onTap: _arrange,
                child: const SizedBox(width: 42, height: 26, child: Icon(Icons.swap_vert_rounded, size: 18, color: AppColors.faint)),
              ),
            ),
            const SizedBox(height: 2),
            Stack(children: [
              AnimatedOpacity(opacity: tab == main ? 1 : 0, duration: const Duration(milliseconds: 250), child: _glow(_item)),
              _icon(main, _item),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _glow(double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [Color.lerp(AppColors.cyan, Colors.white, 0.35)!, AppColors.cyan]),
          boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.55), blurRadius: 22, spreadRadius: 1)],
        ),
      );

  Widget _icon(int i, double size) {
    final on = i == tab;
    return Tooltip(
      message: _tabs[i].label,
      preferBelow: false,
      verticalOffset: 0,
      margin: const EdgeInsets.only(left: 70),
      child: Jelly(depth: 0.12, child: GestureDetector(
          onSecondaryTap: _arrange,
          onLongPress: _arrange,
          child: _RailButton(icon: _tabs[i].icon, on: on, size: size, onTap: () => _open(i)),
        )),
    );
  }
}

class _RailButton extends StatefulWidget {
  final IconData icon;
  final bool on;
  final double size;
  final VoidCallback onTap;
  const _RailButton({required this.icon, required this.on, required this.size, required this.onTap});
  @override
  State<_RailButton> createState() => _RailButtonState();
}

class _RailButtonState extends State<_RailButton> {
  bool hover = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => hover = true),
        onExit: (_) => setState(() => hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: !widget.on && hover ? Colors.white.withValues(alpha: 0.08) : Colors.transparent),
            child: AnimatedScale(
              scale: hover && !widget.on ? 1.12 : 1,
              duration: const Duration(milliseconds: 200),
              child: Icon(widget.icon, size: 23, color: widget.on ? Colors.black87 : AppColors.sub),
            ),
          ),
        ),
      );
}

/// Fades and lifts a page in when its tab is chosen.
class _TabFade extends StatefulWidget {
  final bool active;
  final Widget child;
  const _TabFade({required this.active, required this.child});
  @override
  State<_TabFade> createState() => _TabFadeState();
}

class _TabFadeState extends State<_TabFade> with TickerProviderStateMixin {
  // Whole page: a quick soft fade. Cards: a slower cascade driven by the tab's timeline.
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))..forward();
  late final a = CurvedAnimation(parent: c, curve: Curves.easeOutCubic);
  late final tl = RevealTimeline(AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))..forward());

  @override
  void didUpdateWidget(_TabFade old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      c.forward(from: 0);
      tl.replay();
    }
  }

  @override
  void dispose() {
    c.dispose();
    tl.c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TickerMode(
        enabled: widget.active, // a tab nobody sees must not animate or read live numbers
        child: RevealScope(
        timeline: tl,
        child: AnimatedBuilder(
          animation: a,
          child: widget.child,
          builder: (_, child) => a.value >= 1 ? child! : Opacity(opacity: a.value, child: child),
        ),
      ));
}

/// Keeps pages a readable width on big screens.
class ConstrainedPage extends StatelessWidget {
  final Widget child;
  const ConstrainedPage({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1240), child: child)),
      );
}
