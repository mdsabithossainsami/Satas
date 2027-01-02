import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'core/api.dart';
import 'core/edition.dart';
import 'core/format.dart';
import 'core/guard.dart';
import 'core/nav.dart';
import 'core/profile.dart';
import 'core/self_update.dart';
import 'core/store.dart';
import 'core/ui_prefs.dart';
import 'pages/downloader_page.dart' show DownloaderPage, findUrl, checkClipboardLink;
import 'pages/reels_page.dart' show ReelsPage;
import 'pages/share_popup.dart';
import 'pages/activity_page.dart';
import 'pages/data_page.dart';
import 'pages/explore_page.dart';
import 'pages/home_page.dart';
import 'pages/network_page.dart';
import 'pages/settings_page.dart';
import 'pages/satas_music_page.dart';
import 'pages/vpn_page.dart';
import 'pages/security_page.dart';
import 'pages/share_page.dart';
import 'pages/tasks_page.dart';
import 'services/localsend.dart';
import 'pages/find_page.dart';
import 'ui/glass.dart';
import 'ui/skin.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final f in const ['PROGRAMS', 'GPL-2.0', 'GPL-3.0']) {
      yield LicenseEntryWithLineBreaks(const ['Programs that come with Satas'], await rootBundle.loadString('assets/licences/$f.txt'));
    }
  });
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  try {
    Look.use(await PhoneApi.getPref('look'));
    Skin.use(await PhoneApi.getPref('skin'));
    await UiPrefs.load();
    await Profile.load();
  } catch (_) {}
  try {
    await Guard.load();
  } catch (_) {}
  try {
    await Places.init();
  } catch (_) {}
  runApp(const SatasApp());
}

/// Entry for the "Share › Download with Satas" popup (ShareActivity). Only the download choices, over the other app.
@pragma('vm:entry-point')
Future<void> shareMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  try {
    Look.use(await PhoneApi.getPref('look'));
    Skin.use(await PhoneApi.getPref('skin'));
  } catch (_) {}
  runApp(const SharePopupApp());
}

class SatasApp extends StatelessWidget {
  const SatasApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: Skin.changes,
        // A new look rebuilds every screen with its colours.
        builder: (_, id, __) => MaterialApp(
          key: ValueKey(id),
          title: 'Satas',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: UiPrefs.textScale,
            builder: (context, scale, _) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(textScaler: TextScaler.linear(mq.textScaler.scale(10) / 10 * scale)),
                child: LockGate(child: child ?? const SizedBox()),
              );
            },
          ),
          home: const Shell(),
        ),
      );
}

/// Keeps a tab alive (and its scroll position) while you are on another tab.
class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive({required this.child});
  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with TickerProviderStateMixin, WidgetsBindingObserver {
  int tab = 0; // the page that is settled on screen (its live data runs)
  final navTab = ValueNotifier<int>(0); // what the bottom bar highlights, also in the middle of a swipe
  Timer? _settle;
  final ls = LocalSend.instance;
  final scrolls = List.generate(6, (_) => ScrollController());
  final pager = PageController();
  // a page that appears without sliding (tab far away) springs in like jelly
  late final AnimationController enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 620), value: 1);

  // Liquid nav pill: its front edge runs ahead, its back edge follows, so it stretches and settles like a drop of glass.
  final pill = ValueNotifier<(double, double)>((0, 0));
  double _head = 0, _tail = 0, _hv = 0, _tv = 0, _target = 0;
  late final Ticker _pillTicker = createTicker(_pillTick);
  Duration _last = Duration.zero;
  bool _dragging = false;

  static const tabs = [
    (Icons.space_dashboard_rounded, 'Home'),
    (Icons.data_usage_rounded, 'Data'),
    (Icons.wifi_rounded, 'Network'),
    (Icons.explore_rounded, 'Explore'),
    (Icons.timeline_rounded, 'Activity'),
    (Icons.event_note_rounded, 'Life'),
  ];

  @override
  void initState() {
    super.initState();
    _startup();
    WidgetsBinding.instance.addObserver(this);
    ls.incoming.addListener(_onIncoming);
    ls.textMessages.addListener(_onText);
    pager.addListener(_onPage);
    goTab.addListener(_onGoTab);
    if (SettingsPage.reopen) {
      SettingsPage.reopen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).push(PageRouteBuilder(pageBuilder: (_, __, ___) => const SubPage(child: SettingsPage())));
      });
    }
  }

  /// A link shared to Satas opens the downloader; notifications can ask for a screen.
  void _native(String method, Object? arg) {
    if (!mounted || arg == null) return;
    if (method == 'shared') _openShared('$arg');
    if (method == 'open') _openScreen('$arg');
  }

  void _openShared(String text) {
    final u = findUrl(text);
    if (u == null) return;
    SubPage.open(context, DownloaderPage(initialUrl: u));
  }

  void _openScreen(String which) {
    if (which == 'downloads') SubPage.open(context, const DownloaderPage());
    if (which == 'reels' && !kFamily) SubPage.open(context, const ReelsPage());
    if (which == 'security') SubPage.open(context, const SecurityPage());
    if (which == 'vpn') SubPage.open(context, const VpnPage());
    if (which == 'music') SubPage.open(context, const SatasMusicPage());
  }

  Future<void> _startup() async {
    PhoneApi.listen(_native);
    final shared = await PhoneApi.takeShared();
    final open = await PhoneApi.takeOpen();
    if (mounted && shared != null) _openShared(shared);
    if (mounted && open != null) _openScreen(open);
    if (shared == null && open == null) _clip();
    await PhoneApi.requestPermissions();
    await PhoneApi.ensureService();
    // LocalSend only runs when you switch it on (Share page).
    if (await Store.flag('ls_on')) ls.start();
    Future.delayed(const Duration(seconds: 8), _newer);
  }

  /// Once a day: is there a newer Satas?
  Future<void> _newer() async {
    if (!mounted || !await SelfUpdate.i.daily() || !mounted) return;
    final u = SelfUpdate.i, ready = u.file != null;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false, duration: const Duration(seconds: 10),
      content: Text('Satas ${u.next!.version} is ${ready ? 'ready' : 'here'}'),
      action: SnackBarAction(label: ready ? 'Install' : 'See', onPressed: () {
        if (ready) {
          u.install();
        } else if (mounted) {
          SubPage.open(context, const SettingsPage());
        }
      }),
    ));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _clip();
  }

  void _clip() => Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted) checkClipboardLink(context, (u) => SubPage.open(context, DownloaderPage(initialUrl: u)));
      });

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ls.incoming.removeListener(_onIncoming);
    ls.textMessages.removeListener(_onText);
    goTab.removeListener(_onGoTab);
    _settle?.cancel();
    navTab.dispose();
    pager.dispose();
    enter.dispose();
    _pillTicker.dispose();
    pill.dispose();
    for (final s in scrolls) {
      s.dispose();
    }
    super.dispose();
  }

  void _pillTick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.032);
    _last = now;
    if (dt == 0) return;
    // two springs: a quick one for the front edge, a softer one for the back edge
    _hv += ((_target - _head) * 560 - _hv * 36) * dt;
    _head += _hv * dt;
    _tv += ((_target - _tail) * 170 - _tv * 16) * dt;
    _tail += _tv * dt;
    pill.value = (_head, _tail);
    if ((_target - _head).abs() < 0.001 && (_target - _tail).abs() < 0.001 && _hv.abs() < 0.01 && _tv.abs() < 0.01) {
      _head = _tail = _target;
      _hv = _tv = 0;
      pill.value = (_head, _tail);
      _pillTicker.stop();
    }
  }

  void _movePill(double to) {
    _target = to;
    if (!_pillTicker.isActive) {
      _last = Duration.zero;
      _pillTicker.start();
    }
  }

  void _onPage() {
    final p = pager.hasClients ? pager.page : null;
    if (p == null) return;
    if (_dragging) _movePill(p);
    final i = p.round();
    if (_dragging && i != navTab.value) {
      HapticFeedback.selectionClick();
      navTab.value = i;
    }
  }

  /// Pages start and stop their live data only after the slide has finished, so a swipe never has to wait for a refresh.
  void _settleOn(int i) {
    navTab.value = i;
    _settle?.cancel();
    if (i == tab) return;
    _settle = Timer(const Duration(milliseconds: 90), () {
      if (mounted && tab != i) setState(() => tab = i);
    });
  }

  void _onGoTab() {
    final i = goTab.value;
    if (i < 0) return;
    goTab.value = -1;
    if (i != navTab.value) _select(i);
  }

  /// Tapping the tab you are on brings you to the top; another tab opens it at the top.
  void _select(int i) {
    HapticFeedback.selectionClick();
    final s = scrolls[i];
    if (i == navTab.value) {
      if (s.hasClients) s.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
      return;
    }
    final from = navTab.value;
    navTab.value = i;
    if (s.hasClients) s.jumpTo(0);
    _dragging = false;
    _movePill(i.toDouble());
    if ((i - from).abs() == 1) {
      pager.animateToPage(i, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic).whenComplete(() {
        if (navTab.value == i) _settleOn(i);
      });
    } else {
      pager.jumpToPage(i);
      enter.forward(from: 0);
      _settleOn(i);
    }
  }

  void _onIncoming() {
    final req = ls.incoming.value;
    if (req == null || !mounted) return;
    HapticFeedback.mediumImpact();
    final total = req.files.fold<int>(0, (a, f) => a + f.size);
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.download_rounded, color: AppColors.cyan, size: 32),
        title: Text('${req.from} wants to send'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${req.files.length} file${req.files.length == 1 ? '' : 's'} • ${fmtBytes(total)}', style: T.sub),
          const SizedBox(height: 10),
          for (final f in req.files.take(6))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text('• ${f.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: T.body),
            ),
          if (req.files.length > 6) Text('…and ${req.files.length - 6} more', style: T.small),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Decline')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept')),
        ],
      ),
    ).then((ok) {
      if (!req.answer.isCompleted) req.answer.complete(ok ?? false);
      if (ok == true && mounted && !SharePage.visible) SubPage.open(context, const SharePage(back: true));
    });
  }

  void _onText() {
    final m = ls.textMessages.value;
    if (m == null || !mounted) return;
    HapticFeedback.mediumImpact();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.chat_bubble_rounded, color: AppColors.green, size: 30),
        title: Text('Message from ${m.$1}'),
        content: SelectableText(m.$2, style: T.body),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: m.$2));
              Navigator.pop(ctx);
            },
            child: const Text('Copy'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(active: tab == 0),
      const DataPage(),
      NetworkPage(active: tab == 2),
      const ExplorePage(),
      ActivityPage(active: tab == 4),
      TasksPage(active: tab == 5),
    ];
    return Stack(children: [
      const AppBackground(),
      Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: ValueListenableBuilder<bool>(
          valueListenable: UiPrefs.swipeTabs,
          builder: (context, swipe, _) => NotificationListener<ScrollNotification>(
            onNotification: (n) {
              // only the pager (depth 0) tells us about finger swipes
              if (n.depth == 0 && n.metrics.axis == Axis.horizontal) {
                if (n is ScrollStartNotification && n.dragDetails != null) _dragging = true;
                if (n is ScrollEndNotification && _dragging) {
                  _dragging = false;
                  final i = pager.page?.round() ?? tab;
                  _movePill(i.toDouble());
                  _settleOn(i);
                }
              }
              return false;
            },
            child: PageView.builder(
              controller: pager,
              itemCount: pages.length,
              allowImplicitScrolling: true, // the next page is ready before you swipe to it
              physics: swipe ? const BouncingScrollPhysics(parent: PageScrollPhysics()) : const NeverScrollableScrollPhysics(),
              itemBuilder: (context, i) => _KeepAlive(
                child: AnimatedBuilder(
                  animation: Listenable.merge([pager, enter]),
                  child: RepaintBoundary(
                    child: TickerMode(
                      enabled: i == tab,
                      child: PrimaryScrollController(controller: scrolls[i], child: pages[i]),
                    ),
                  ),
                  builder: (context, child) {
                    // Pages shrink a touch while sliding, like glass sheets passing each other. Only the finished
                    // picture is moved (no fading layers), so this stays smooth.
                    var d = 0.0;
                    if (pager.hasClients && pager.position.haveDimensions) d = ((pager.page ?? tab.toDouble()) - i).abs().clamp(0.0, 1.0);
                    var scale = 1 - 0.05 * d;
                    if (i == navTab.value && enter.isAnimating) scale *= 0.94 + 0.06 * Curves.elasticOut.transform(enter.value);
                    return Transform.scale(scale: scale, child: child);
                  },
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: _navBar(),
      ),
    ]);
  }

  Widget _navBar() {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, bottom + 10),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(rad(30)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: Container(
            height: 68,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(rad(30)),
              color: Color.lerp(AppColors.bg0, AppColors.bg1, 0.7)!.withValues(alpha: Look.current.card == CardKind.glass ? 0.55 : 0.94),
              border: Border.all(
                  color: Look.current.card == CardKind.outline || Look.current.card == CardKind.neon
                      ? AppColors.cyan.withValues(alpha: 0.4)
                      : Colors.white.withValues(alpha: 0.14)),
            ),
            child: LayoutBuilder(builder: (context, c) {
              final w = c.maxWidth / tabs.length;
              return Stack(children: [
                ValueListenableBuilder<(double, double)>(
                  valueListenable: pill,
                  builder: (_, v, __) {
                    final lo = v.$1 < v.$2 ? v.$1 : v.$2;
                    final hi = v.$1 < v.$2 ? v.$2 : v.$1;
                    final stretch = (hi - lo).clamp(0.0, 3.0);
                    // stretched drops get thinner, then bulge back
                    final h = 52 - stretch * 7;
                    return Positioned(
                      left: w * lo + 4,
                      top: 8 + (52 - h) / 2,
                      width: w * (hi - lo) + w - 8,
                      height: h,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(rad(22)),
                          gradient: LinearGradient(colors: [
                            AppColors.cyan.withValues(alpha: 0.30),
                            AppColors.violet.withValues(alpha: 0.30),
                          ]),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                          boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.18), blurRadius: 16)],
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(rad(22)),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0)],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                ValueListenableBuilder<int>(
                  valueListenable: navTab,
                  builder: (_, tab, __) => Row(children: [
                  for (var i = 0; i < tabs.length; i++)
                    Expanded(
                      child: Jelly(
                        depth: 0.12,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _select(i),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            AnimatedScale(
                              scale: i == tab ? 1.1 : 1.0,
                              duration: const Duration(milliseconds: 220),
                              child: Icon(tabs[i].$1, size: 22, color: i == tab ? Colors.white : AppColors.faint),
                            ),
                            const SizedBox(height: 3),
                            AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 220),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: i == tab ? Colors.white : AppColors.faint,
                              ),
                              child: Text(tabs[i].$2),
                            ),
                          ]),
                        ),
                      ),
                    ),
                ]),
                ),
              ]);
            }),
          ),
        ),
      ),
    );
  }
}
