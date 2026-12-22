import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/store.dart';
import 'bar_control.dart';
import 'bar_sys.dart';

/// Satas Bar: a slim Mac-style menu bar across the top of the screen (Satas.exe --bar).
Future<void> runBar() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!BarControl.only()) exit(0);
  FlutterError.onError = (e) => barLog('error: ${e.exceptionAsString()}\n${e.stack}');
  runZonedGuarded(() => runApp(const BarApp()), (e, s) => barLog('error: $e\n$s'));
}

/// A short log next to the settings, kept small, for when something in the bar goes wrong.
void barLog(String line) {
  try {
    final f = File('${dataDir.path}\\bar.log');
    if (f.existsSync() && f.lengthSync() > 200000) f.writeAsStringSync('');
    f.writeAsStringSync('${DateTime.now().toIso8601String().substring(0, 19)} $line\n', mode: FileMode.append);
  } catch (_) {}
}

const double kBar = 26; // same as kSatasBarHeight in windows/runner/menubar.h
const double kOpen = 660; // window height while a menu is open
const _blue = Color(0xFF0A84FF);
const _fonts = ['Segoe UI Variable Text', 'Segoe UI', 'Nirmala UI'];

class _Ink {
  final bool dark;
  final int tint; // 0 clear, 1 normal, 2 strong
  const _Ink(this.dark, [this.tint = 1]);
  Color get text => dark ? const Color(0xF2FFFFFF) : const Color(0xE0000000);
  Color get sub => dark ? const Color(0x99FFFFFF) : const Color(0x8C000000);
  Color get faint => dark ? const Color(0x59FFFFFF) : const Color(0x4D000000);
  Color get menu => dark ? const Color(0xFA262629) : const Color(0xFAF4F4F6);
  Color get line => dark ? const Color(0x24FFFFFF) : const Color(0x1C000000);
  Color get tile => dark ? const Color(0x14FFFFFF) : const Color(0x0F000000);
  Color get press => dark ? const Color(0x33FFFFFF) : const Color(0x22000000);
  Color get solidBar => dark ? const Color(0xE61D1D21) : const Color(0xEAEDEDF0);
  int get acrylic => (const [0x14, 0x52, 0xC4][tint] << 24) | (dark ? 0x1C1C20 : 0xF2F2F4);
}

TextStyle _t(Color c, {double size = 13.5, FontWeight w = FontWeight.w400}) =>
    TextStyle(fontFamily: _fonts.first, fontFamilyFallback: _fonts, fontSize: size, fontWeight: w, color: c, height: 1.15, letterSpacing: 0);

class BarApp extends StatelessWidget {
  const BarApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        color: Colors.transparent,
        theme: ThemeData(fontFamily: _fonts.first, canvasColor: Colors.transparent, scaffoldBackgroundColor: Colors.transparent, useMaterial3: true),
        home: const Material(type: MaterialType.transparency, child: BarHome()),
      );
}

class BarHome extends StatefulWidget {
  const BarHome({super.key});
  @override
  State<BarHome> createState() => _BarHomeState();
}

class _BarHomeState extends State<BarHome> {
  final _keys = <String, GlobalKey>{};
  GlobalKey _k(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  Timer? _tick;
  int _n = 0;
  DateTime now = DateTime.now();
  (int, String, String, String) front = (0, 'Desktop', '', '');
  (bool, int, bool, int, bool) pw = (true, 100, false, -1, false);
  int cpu = 0, mem = 0;
  double vol = -1;
  bool muted = false, dark = true;
  bool? mic; // muted? null: there is none
  (double, double) net = (0, 0);
  String _was = '';
  Map<String, String> wifi = {};

  String? open; // which menu is showing
  String? sub; // a second page inside it: about, confirm-restart …
  Rect anchor = Rect.zero;

  _Ink get ink {
    final l = Store.get('bar_look');
    return _Ink(l == null ? dark : l == 'dark', (int.tryParse(Store.get('bar_tint') ?? '') ?? 1).clamp(0, 2));
  }


  @override
  void initState() {
    super.initState();
    dark = BarSys.dark;
    _read(full: true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _read());
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _look() => BarSys.effect(blur: open == null, argb: open == null ? ink.acrylic : 0);

  Future<void> _read({bool full = false}) async {
    _n++;
    now = DateTime.now();
    front = BarSys.front();
    if (BarItems.shown('net')) net = BarSys.net();
    final look = '${Store.get('bar_look')} ${Store.get('bar_tint')}';
    if (look != _was) {
      _was = look;
      if (!full) _look();
    }
    if (full || _n % 3 == 0) {
      pw = BarSys.power();
      cpu = BarSys.cpu();
      mem = BarSys.memory();
      vol = BarSys.volume;
      muted = BarSys.muted;
      mic = BarItems.shown('mic') ? BarSys.micMuted : null;
      if (!BarControl.on || BarControl.askedToQuit) exit(0);
    }
    if (full || _n % 15 == 0) {
      final d = BarSys.dark;
      if (d != dark) {
        dark = d;
        _look();
      }
      BarSys.wifi().then((w) => mounted ? setState(() => wifi = w) : null);
    }
    if (mounted) setState(() {});
  }

  // ---------------- opening and closing menus ----------------

  void _toggle(String id) => open == id ? _close() : _show(id);

  void _show(String id, {String? page}) {
    final box = _k(id).currentContext?.findRenderObject() as RenderBox?;
    if (box != null) anchor = box.localToGlobal(Offset.zero) & box.size;
    final wasClosed = open == null;
    if (wasClosed) BarSys.size(kOpen.toInt());
    setState(() {
      open = id;
      sub = page;
    });
    if (wasClosed) _look();
    if (id == 'wifi') _loadNetworks();
    if (id == 'cc') _loadBrightness();
  }

  void _close() {
    if (open == null) return;
    setState(() {
      open = null;
      sub = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      BarSys.size(kBar.toInt());
      _look();
    });
  }

  void _do(VoidCallback f) {
    _close();
    f();
  }

  // ---------------- the bar ----------------

  @override
  Widget build(BuildContext context) {
    final i = ink;
    return Stack(children: [
      if (open != null) Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close, onSecondaryTap: _close)),
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: kBar,
        child: Container(
          color: open == null ? Colors.transparent : i.solidBar,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            _item('logo', child: _Logo(color: i.text)),
            _item('app', child: Text(front.$2.isEmpty ? 'Desktop' : front.$2, style: _t(i.text, w: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
            _item('window', child: Text('Window', style: _t(i.text))),
            const Spacer(),
            for (final id in BarItems.order)
              if (BarItems.shown(id)) ?_right(id, i),
          ]),
        ),
      ),
      if (open != null) _menuLayer(),
    ]);
  }

  /// One thing on the right side, or nothing when this PC doesn't have it.
  Widget? _right(String id, _Ink i) => switch (id) {
        'net' => _item('net', tap: () => _do(() => BarSys.run(Platform.resolvedExecutable)), child: _netGlyph(i)),
        'stats' => _item('stats', child: Text('CPU $cpu%   RAM $mem%', style: _t(i.text, size: 12.5))),
        'eject' => _item('eject', tap: () => _do(BarSys.eject), child: Icon(Icons.eject_rounded, size: 18, color: i.text)),
        'mic' when mic != null => _item('mic',
            tap: () => setState(() => BarSys.micMuted = mic = !mic!),
            child: Icon(mic! ? Icons.mic_off_rounded : Icons.mic_rounded, size: 16.5, color: mic! ? const Color(0xFFFF9F0A) : i.text)),
        'battery' when pw.$3 => _item('battery', child: _batteryGlyph(i)),
        'wifi' => _item('wifi', child: Icon(_wifiIcon(), size: 16.5, color: i.text)),
        'volume' => _item('volume', child: Icon(muted || vol == 0 ? Icons.volume_off_rounded : vol < 0.34 ? Icons.volume_mute_rounded : vol < 0.67 ? Icons.volume_down_rounded : Icons.volume_up_rounded, size: 17, color: i.text)),
        'search' => _item('search', child: Icon(Icons.search_rounded, size: 17, color: i.text), tap: () => _do(BarSys.search)),
        'cc' => _item('cc', child: _CcGlyph(color: i.text)),
        'clock' => _item('clock', child: Text(_clock(), style: _t(i.text))),
        _ => null,
      };

  /// Two small lines, always the same width so the bar doesn't jump about.
  Widget _netGlyph(_Ink i) {
    String f(double v) => v < 1e6 ? '${(v / 1e3).toStringAsFixed(v < 1e4 ? 1 : 0)} KB/s' : '${(v / 1e6).toStringAsFixed(v < 1e7 ? 1 : 0)} MB/s';
    Widget line(String a, double v) => Row(mainAxisSize: MainAxisSize.min, children: [
          Text(a, style: _t(i.sub, size: 9, w: FontWeight.w700)),
          SizedBox(width: 50, child: Text(f(v), textAlign: TextAlign.right, maxLines: 1, style: _t(i.text, size: 9.5, w: FontWeight.w600))),
        ]);
    return MediaQuery.withNoTextScaling(child: Column(mainAxisSize: MainAxisSize.min, children: [line('↑', net.$2), line('↓', net.$1)]));
  }

  String _clock() {

    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12, m = now.minute.toString().padLeft(2, '0');
    final s = Store.flagOf('bar_secs') ? ':${now.second.toString().padLeft(2, '0')}' : '';
    final date = Store.flagOf('bar_date', def: true) ? '${days[now.weekday - 1]} ${now.day} ${months[now.month - 1]}' : days[now.weekday - 1];
    return '$date  $h:$m$s ${now.hour < 12 ? 'AM' : 'PM'}';
  }

  IconData _wifiIcon() {
    final state = (wifi['State'] ?? '').toLowerCase();
    if (wifi.isEmpty) return Icons.lan_rounded;
    if (!state.contains('connected') || state.contains('disconnected')) return Icons.wifi_off_rounded;
    final q = int.tryParse((wifi['Signal'] ?? '').replaceAll('%', '')) ?? 100;
    return q > 66 ? Icons.wifi_rounded : q > 33 ? Icons.wifi_2_bar_rounded : Icons.wifi_1_bar_rounded;
  }

  Widget _batteryGlyph(_Ink i) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (Store.flagOf('bar_pct', def: true)) Padding(padding: const EdgeInsets.only(right: 6), child: Text('${pw.$2}%', style: _t(i.text, size: 12.5))),
        CustomPaint(size: const Size(25, 12), painter: _BatteryPainter(pw.$2 / 100, pw.$1, i.text, pw.$2 <= 20 && !pw.$1)),
        if (Store.flagOf('bar_left') && !pw.$1 && pw.$4 > 0)
          Padding(padding: const EdgeInsets.only(left: 6), child: Text('${pw.$4 ~/ 3600}:${((pw.$4 % 3600) ~/ 60).toString().padLeft(2, '0')}', style: _t(i.text, size: 12.5))),
      ]);

  /// One clickable spot on the bar. While a menu is open, moving over another spot switches to it, like on a Mac.
  Widget _item(String id, {required Widget child, VoidCallback? tap}) {
    final on = open == id;
    return MouseRegion(
      key: _k(id),
      onEnter: (_) {
        if (open != null && open != id && tap == null) _show(id);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap ?? () => _toggle(id),
        child: Container(
          height: 22,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? ink.press : Colors.transparent, borderRadius: BorderRadius.circular(5)),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(const {'small': 0.92, 'large': 1.12}[Store.get('bar_text')] ?? 1)),
            child: child,
          ),
        ),
      ),
    );
  }

  // ---------------- menus ----------------

  Widget _menuLayer() {
    final size = MediaQuery.of(context).size;
    final w = switch (open) { 'cc' => 320.0, 'clock' => 290.0, 'wifi' => 290.0, 'volume' => 280.0, 'logo' when sub == 'about' => 300.0, _ => 250.0 };
    final left = (open == 'logo' || open == 'app' || open == 'window') ? anchor.left : anchor.right - w;
    return Positioned(
      left: left.clamp(6.0, math.max(6.0, size.width - w - 6)),
      top: kBar + 3,
      width: w,
      child: GestureDetector(onTap: () {}, child: _panel(_menu())),
    );
  }

  Widget _panel(Widget child) => Container(
        decoration: BoxDecoration(
          color: ink.menu,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ink.line, width: 0.8),
          boxShadow: const [BoxShadow(color: Color(0x47000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        padding: const EdgeInsets.all(5),
        child: child,
      );

  Widget _menu() {
    switch (open) {
      case 'logo':
        return sub == 'about' ? _about() : sub != null ? _confirm(sub!) : _logoMenu();
      case 'app':
        return _appMenu();
      case 'window':
        return _windowMenu();
      case 'battery':
        return _batteryMenu();
      case 'wifi':
        return _wifiMenu();
      case 'volume':
        return _volumeMenu();
      case 'cc':
        return _cc();
      case 'clock':
        return _calendar();
      case 'stats':
        return _statsMenu();
    }
    return const SizedBox();
  }

  Widget _col(List<Widget> c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
  Widget _sep() => Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 9, vertical: 5), color: ink.line);
  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 3), child: Text(t, style: _t(ink.sub, size: 12, w: FontWeight.w600)));
  Widget _row(String t, {String? right, VoidCallback? onTap, bool check = false, IconData? icon, bool keep = false}) =>
      _MenuRow(ink: ink, label: t, right: right, check: check, icon: icon, onTap: onTap == null ? null : () => keep ? onTap() : _do(onTap));

  Widget _logoMenu() {
    final exe = Platform.resolvedExecutable;
    return _col([
      _row('About This PC', onTap: () => _show('logo', page: 'about'), keep: true),
      _sep(),
      _row('System Settings…', onTap: () => BarSys.open('ms-settings:')),
      _row('Satas', onTap: () => BarSys.run(exe)),
      _row('Task Manager', right: 'Ctrl Shift Esc', onTap: () => BarSys.run('taskmgr.exe')),
      _sep(),
      _row('Sleep', onTap: BarSys.sleep),
      _row('Restart…', onTap: () => _show('logo', page: 'restart'), keep: true),
      _row('Shut Down…', onTap: () => _show('logo', page: 'shutdown'), keep: true),
      _sep(),
      _row('Lock Screen', right: 'Win L', onTap: BarSys.lock),
      _row('Log Out…', onTap: () => _show('logo', page: 'logout'), keep: true),
      _sep(),
      _row('Arrange This Bar…', onTap: () => BarSys.run(Platform.resolvedExecutable, ['--arrange-bar'])),
      _row('Quit Satas Bar', onTap: () async {
        await BarControl.set(false);
        exit(0);
      }),
    ]);
  }

  Widget _confirm(String what) {
    final (title, text, args) = switch (what) {
      'restart' => ('Restart now?', 'Save your work first. Open apps will be closed.', ['/r', '/t', '0']),
      'shutdown' => ('Shut down now?', 'Save your work first. Open apps will be closed.', ['/s', '/t', '0']),
      _ => ('Log out now?', 'Open apps will be closed.', ['/l']),
    };
    return Padding(
      padding: const EdgeInsets.all(10),
      child: _col([
        Text(title, style: _t(ink.text, w: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(text, style: _t(ink.sub, size: 12.5)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _Btn(ink: ink, label: 'Cancel', onTap: _close)),
          const SizedBox(width: 8),
          Expanded(child: _Btn(ink: ink, label: title.split(' ').take(2).join(' ').replaceAll('?', ''), blue: true, onTap: () => _do(() => BarSys.run('shutdown.exe', args)))),
        ]),
      ]),
    );
  }

  Map<String, String>? _aboutInfo;
  Widget _about() {
    final a = _aboutInfo ??= BarSys.about();
    Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 82, child: Text(k, textAlign: TextAlign.right, style: _t(ink.sub, size: 12))),
            const SizedBox(width: 10),
            Expanded(child: Text(v, style: _t(ink.text, size: 12))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
      child: _col([
        Center(child: Icon(Icons.laptop_mac_rounded, size: 64, color: ink.text.withValues(alpha: 0.85))),
        const SizedBox(height: 10),
        Center(child: Text(a['name'] ?? '', style: _t(ink.text, size: 17, w: FontWeight.w700))),
        Center(child: Text(a['maker'] ?? '', style: _t(ink.sub, size: 12))),
        const SizedBox(height: 14),
        kv('Processor', a['cpu'] ?? ''),
        kv('Memory', a['memory'] ?? ''),
        kv('System', a['os'] ?? ''),
        kv('Version', a['version'] ?? ''),
        const SizedBox(height: 12),
        _Btn(ink: ink, label: 'More Info…', onTap: () => _do(() => BarSys.open('ms-settings:about'))),
      ]),
    );
  }

  Widget _appMenu() {
    final (h, name, _, path) = front;
    if (h == 0) {
      return _col([
        _row('Open File Explorer', onTap: () => BarSys.run('explorer.exe')),
        _row('Desktop Settings…', onTap: () => BarSys.open('ms-settings:personalization')),
      ]);
    }
    return _col([
      _row('About $name', onTap: path.isEmpty ? null : () => BarSys.run('explorer.exe', ['/select,', path])),
      _sep(),
      _row('Hide $name', onTap: () => BarSys.window(h, 1)),
      _sep(),
      _row('Quit $name', onTap: () => BarSys.window(h, 3)),
    ]);
  }

  Widget _windowMenu() {
    final h = front.$1;
    return _col([
      _row('Minimize', right: 'Win ↓', onTap: h == 0 ? null : () => BarSys.window(h, 1)),
      _row('Zoom', onTap: h == 0 ? null : () => BarSys.window(h, 2)),
      _row('Bring to Front', onTap: h == 0 ? null : () => BarSys.window(h, 4)),
      _sep(),
      _row('Show Desktop', right: 'Win D', onTap: () => BarSys.run('explorer.exe', ['shell:::{3080F90D-D7AD-11D9-BD98-0000947B0257}'])),
      _row('Task View', right: 'Win Tab', onTap: () => BarSys.run('explorer.exe', ['shell:::{3080F90E-D7AD-11D9-BD98-0000947B0257}'])),
      _sep(),
      _row('Close Window', right: 'Alt F4', onTap: h == 0 ? null : () => BarSys.window(h, 3)),
    ]);
  }

  Widget _batteryMenu() {
    final (ac, pct, _, secs, saver) = pw;
    String left() {
      if (secs < 0) return ac ? (pct >= 100 ? 'Fully charged' : 'Charging') : 'Working out…';
      return '${secs ~/ 3600}:${((secs % 3600) ~/ 60).toString().padLeft(2, '0')} left';
    }

    return _col([
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
        child: Row(children: [Text('Battery', style: _t(ink.text, w: FontWeight.w700)), const Spacer(), Text('$pct%', style: _t(ink.sub))]),
      ),
      _head('Power Source: ${ac ? 'Power Adapter' : 'Battery'}'),
      _head(left()),
      if (saver) _head('Energy saver is on'),
      _sep(),
      _row('Battery Settings…', onTap: () => BarSys.open('ms-settings:batterysaver')),
      _row('Power Mode…', onTap: () => BarSys.open('ms-settings:powersleep')),
    ]);
  }

  List<(String, int)>? _nets;
  Set<String> _saved = {};
  Future<void> _loadNetworks() async {
    _nets = null;
    final r = await Future.wait([BarSys.networks(), BarSys.savedNetworks()]);
    if (!mounted) return;
    setState(() {
      _nets = r[0] as List<(String, int)>;
      _saved = r[1] as Set<String>;
    });
  }

  Widget _wifiMenu() {
    final ssid = wifi['SSID'] ?? '';
    final on = (wifi['State'] ?? '').toLowerCase() == 'connected';
    final others = (_nets ?? []).where((n) => n.$1 != ssid).take(8);
    IconData sig(int q) => q > 66 ? Icons.wifi_rounded : q > 33 ? Icons.wifi_2_bar_rounded : Icons.wifi_1_bar_rounded;
    return _col([
      Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 4), child: Text('Wi-Fi', style: _t(ink.text, w: FontWeight.w700))),
      if (on) ...[
        _head('Known Network'),
        _MenuRow(ink: ink, label: ssid, icon: sig(int.tryParse((wifi['Signal'] ?? '').replaceAll('%', '')) ?? 100), check: true, right: wifi['Signal'], onTap: () {}),
      ] else
        _head(wifi.isEmpty ? 'No Wi-Fi on this PC' : 'Not connected'),
      _sep(),
      _head('Other Networks'),
      if (_nets == null) _head('Looking…'),
      for (final n in others)
        _MenuRow(
          ink: ink,
          label: n.$1,
          icon: sig(n.$2),
          right: _saved.contains(n.$1) ? null : '🔒',
          onTap: () => _do(() => _saved.contains(n.$1) ? BarSys.join(n.$1) : BarSys.open('ms-settings:network-wifi')),
        ),
      _sep(),
      _row('Wi-Fi Settings…', onTap: () => BarSys.open('ms-settings:network-wifi')),
      _row('Network & Internet…', onTap: () => BarSys.open('ms-settings:network')),
    ]);
  }

  Widget _slider(IconData a, IconData b, double v, ValueChanged<double> on, {ValueChanged<double>? end}) => Row(children: [
        Icon(a, size: 15, color: ink.sub),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 22,
              activeTrackColor: ink.dark ? const Color(0xE6FFFFFF) : const Color(0xFFFFFFFF),
              inactiveTrackColor: ink.press,
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 1.5),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(value: v.clamp(0, 1), onChanged: on, onChangeEnd: end),
          ),
        ),
        Icon(b, size: 15, color: ink.sub),
      ]);

  Widget _volumeMenu() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
        child: _col([
          Text('Sound', style: _t(ink.text, w: FontWeight.w700)),
          const SizedBox(height: 8),
          _slider(Icons.volume_mute_rounded, Icons.volume_up_rounded, vol < 0 ? 0 : vol, (v) => setState(() {
                vol = v;
                BarSys.volume = v;
                if (muted && v > 0) BarSys.muted = muted = false;
              })),
          const SizedBox(height: 6),
          _MenuRow(ink: ink, label: 'Mute', check: muted, onTap: () => setState(() => BarSys.muted = muted = !muted)),
          _sep(),
          _MenuRow(ink: ink, label: 'Sound Settings…', onTap: () => _do(() => BarSys.open('ms-settings:sound'))),
        ]),
      );

  Widget _statsMenu() => _col([
        Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 4), child: Text('This PC right now', style: _t(ink.text, w: FontWeight.w700))),
        _head('Processor  $cpu%'),
        _head('Memory  $mem%'),
        _sep(),
        _row('Task Manager', onTap: () => BarSys.run('taskmgr.exe')),
        _row('Open Satas', onTap: () => BarSys.run(Platform.resolvedExecutable)),
      ]);

  // ---------------- Control Center ----------------

  int? _bright;
  Future<void> _loadBrightness() async {
    final b = await BarSys.brightness();
    if (mounted) setState(() => _bright = b);
  }

  Widget _cc() {
    final ssid = (wifi['State'] ?? '').toLowerCase() == 'connected' ? wifi['SSID'] ?? '' : 'Off';
    Widget tile(Widget child, {VoidCallback? onTap, EdgeInsets pad = const EdgeInsets.all(10)}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(padding: pad, decoration: BoxDecoration(color: ink.tile, borderRadius: BorderRadius.circular(12), border: Border.all(color: ink.line, width: 0.6)), child: child),
        );
    Widget toggle(IconData icon, String title, String subtitle, bool on, VoidCallback onTap) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(shape: BoxShape.circle, color: on ? _blue : ink.press),
                child: Icon(icon, size: 15, color: on ? Colors.white : ink.text),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: _t(ink.text, size: 12.5, w: FontWeight.w600)),
                  Text(subtitle, style: _t(ink.sub, size: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
          ),
        );
    Widget square(IconData icon, String label, VoidCallback onTap, {bool on = false}) => Expanded(
          child: tile(
            Column(children: [
              Icon(icon, size: 20, color: on ? _blue : ink.text),
              const SizedBox(height: 4),
              Text(label, style: _t(ink.text, size: 11.5, w: FontWeight.w600), textAlign: TextAlign.center, maxLines: 2),
            ]),
            onTap: onTap,
          ),
        );
    return Padding(
      padding: const EdgeInsets.all(5),
      child: _col([
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: tile(Column(children: [
              toggle(Icons.wifi_rounded, 'Wi-Fi', ssid, ssid != 'Off', () => _do(() => BarSys.open('ms-settings:network-wifi'))),
              toggle(Icons.bluetooth_rounded, 'Bluetooth', 'Devices', false, () => _do(() => BarSys.open('ms-settings:bluetooth'))),
              toggle(Icons.airplanemode_active_rounded, 'Airplane', 'Mode', false, () => _do(() => BarSys.open('ms-settings:network-airplanemode'))),
            ])),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(children: [
              tile(toggle(Icons.dark_mode_rounded, 'Dark Mode', dark ? 'On' : 'Off', dark, () async {
                await BarSys.setDark(!dark);
                setState(() => dark = !dark);
                _look();
              })),
              const SizedBox(height: 8),
              tile(toggle(Icons.nightlight_round, 'Focus', 'Notifications', false, () => _do(() => BarSys.open('ms-settings:quiethours')))),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        tile(
          _col([
            Text('Display', style: _t(ink.text, size: 12.5, w: FontWeight.w600)),
            const SizedBox(height: 6),
            if (_bright == null)
              Text('Brightness can be changed on laptop screens.', style: _t(ink.sub, size: 11.5))
            else
              _slider(Icons.brightness_low_rounded, Icons.brightness_high_rounded, _bright! / 100, (v) => setState(() => _bright = (v * 100).round()), end: (v) => BarSys.setBrightness((v * 100).round())),
          ]),
        ),
        const SizedBox(height: 8),
        tile(
          _col([
            Text('Sound', style: _t(ink.text, size: 12.5, w: FontWeight.w600)),
            const SizedBox(height: 6),
            _slider(Icons.volume_mute_rounded, Icons.volume_up_rounded, vol < 0 ? 0 : vol, (v) => setState(() {
                  vol = v;
                  BarSys.volume = v;
                  if (muted && v > 0) BarSys.muted = muted = false;
                })),
          ]),
        ),
        const SizedBox(height: 8),
        Row(children: [
          square(Icons.screenshot_monitor_rounded, 'Main\nscreen only', () => _do(() => BarSys.display('internal'))),
          const SizedBox(width: 8),
          square(Icons.screen_share_rounded, 'Mirror\nscreens', () => _do(() => BarSys.display('clone'))),
          const SizedBox(width: 8),
          square(Icons.desktop_windows_rounded, 'Extend\nscreens', () => _do(() => BarSys.display('extend'))),
          const SizedBox(width: 8),
          square(Icons.cast_rounded, 'Second\nscreen only', () => _do(() => BarSys.display('external'))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          square(Icons.wb_twilight_rounded, 'Night\nLight', () => _do(() => BarSys.open('ms-settings:nightlight'))),
          const SizedBox(width: 8),
          square(Icons.wifi_tethering_rounded, 'Mobile\nHotspot', () => _do(() => BarSys.open('ms-settings:network-mobilehotspot'))),
          const SizedBox(width: 8),
          square(Icons.keyboard_rounded, 'Typing', () => _do(() => BarSys.open('ms-settings:typing'))),
          const SizedBox(width: 8),
          square(Icons.settings_rounded, 'All\nSettings', () => _do(() => BarSys.open('ms-settings:'))),
        ]),
        if (pw.$3) ...[
          const SizedBox(height: 8),
          tile(Row(children: [
            CustomPaint(size: const Size(25, 12), painter: _BatteryPainter(pw.$2 / 100, pw.$1, ink.text, pw.$2 <= 20 && !pw.$1)),
            const SizedBox(width: 10),
            Flexible(child: Text('Battery ${pw.$2}%${pw.$1 ? ' · charging' : ''}', style: _t(ink.text, size: 12.5, w: FontWeight.w600), overflow: TextOverflow.ellipsis)),
          ]), onTap: () => _do(() => BarSys.open('ms-settings:batterysaver'))),
        ],
      ]),
    );
  }

  // ---------------- calendar ----------------

  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  Widget _calendar() {
    const names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final first = _month, lead = (first.weekday + 6) % 7; // Sunday first, like the Mac
    final count = DateTime(first.year, first.month + 1, 0).day;
    final cells = [for (var i = 0; i < lead; i++) 0, for (var d = 1; d <= count; d++) d];
    while (cells.length % 7 != 0) {
      cells.add(0);
    }
    Widget arrow(IconData i, int step) => GestureDetector(
          onTap: () => setState(() => _month = DateTime(_month.year, _month.month + step)),
          child: Padding(padding: const EdgeInsets.all(4), child: Icon(i, size: 18, color: ink.sub)),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: _col([
        Text('${days[now.weekday - 1]}, ${now.day} ${names[now.month - 1]} ${now.year}', style: _t(ink.text, w: FontWeight.w700)),
        const SizedBox(height: 10),
        Row(children: [
          Text('${names[_month.month - 1]} ${_month.year}', style: _t(ink.text, w: FontWeight.w600)),
          const Spacer(),
          arrow(Icons.chevron_left_rounded, -1),
          GestureDetector(
            onTap: () => setState(() => _month = DateTime(now.year, now.month)),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.circle, size: 7, color: ink.sub)),
          ),
          arrow(Icons.chevron_right_rounded, 1),
        ]),
        const SizedBox(height: 6),
        Row(children: [for (final d in ['S', 'M', 'T', 'W', 'T', 'F', 'S']) Expanded(child: Center(child: Text(d, style: _t(ink.faint, size: 11, w: FontWeight.w600))))]),
        const SizedBox(height: 4),
        for (var r = 0; r < cells.length; r += 7)
          Row(children: [
            for (final d in cells.sublist(r, r + 7))
              Expanded(
                child: SizedBox(
                  height: 30,
                  child: Center(
                    child: d == 0
                        ? null
                        : Container(
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: d == now.day && _month.month == now.month && _month.year == now.year ? const Color(0xFFFF453A) : null,
                            ),
                            child: Text('$d', style: _t(d == now.day && _month.month == now.month && _month.year == now.year ? Colors.white : ink.text, size: 12.5)),
                          ),
                  ),
                ),
              ),
          ]),
        _sep(),
        _MenuRow(ink: ink, label: 'Date & Time Settings…', onTap: () => _do(() => BarSys.open('ms-settings:dateandtime'))),
        _MenuRow(ink: ink, label: 'Notifications…', onTap: () => _do(() => BarSys.open('ms-settings:notifications'))),
      ]),
    );
  }
}

// ---------------- small pieces ----------------

class _MenuRow extends StatefulWidget {
  final _Ink ink;
  final String label;
  final String? right;
  final bool check;
  final IconData? icon;
  final VoidCallback? onTap;
  const _MenuRow({required this.ink, required this.label, this.right, this.check = false, this.icon, this.onTap});
  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final i = widget.ink, off = widget.onTap == null, lit = hover && !off;
    final c = off ? i.faint : lit ? Colors.white : i.text;
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 23,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(color: lit ? _blue : Colors.transparent, borderRadius: BorderRadius.circular(5)),
          child: Row(children: [
            if (widget.check || widget.icon != null)
              SizedBox(width: 20, child: Icon(widget.check && widget.icon == null ? Icons.check_rounded : widget.icon, size: 14, color: widget.check && widget.icon != null ? _blue : c)),
            Expanded(child: Text(widget.label, style: _t(c), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (widget.right != null) Text(widget.right!, style: _t(lit ? Colors.white70 : i.faint, size: 12)),
          ]),
        ),
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  final _Ink ink;
  final String label;
  final bool blue;
  final VoidCallback onTap;
  const _Btn({required this.ink, required this.label, required this.onTap, this.blue = false});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: blue ? _blue : ink.press, borderRadius: BorderRadius.circular(6)),
          child: Text(label, style: _t(blue ? Colors.white : ink.text, size: 13, w: FontWeight.w600)),
        ),
      );
}

/// The menu at the far left: Satas' own mark, a ring with an S.
class _Logo extends StatelessWidget {
  final Color color;
  const _Logo({required this.color});
  @override
  Widget build(BuildContext context) => Container(
        width: 16,
        height: 16,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: 1.6)),
        child: Text('S', style: _t(color, size: 10, w: FontWeight.w900).copyWith(height: 1)),
      );
}

/// Control Center mark: two small switches.
class _CcGlyph extends StatelessWidget {
  final Color color;
  const _CcGlyph({required this.color});
  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size(16, 14), painter: _CcPainter(color));
}

class _CcPainter extends CustomPainter {
  final Color c;
  _CcPainter(this.c);
  @override
  void paint(Canvas canvas, Size s) {
    final line = Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final fill = Paint()..color = c;
    final top = RRect.fromRectAndRadius(Rect.fromLTWH(0.7, 0.7, s.width - 1.4, 5.6), const Radius.circular(2.8));
    final bottom = RRect.fromRectAndRadius(Rect.fromLTWH(0.7, s.height - 6.3, s.width - 1.4, 5.6), const Radius.circular(2.8));
    canvas.drawRRect(top, line);
    canvas.drawRRect(bottom, line);
    canvas.drawCircle(Offset(s.width - 3.5, 3.5), 2.6, fill);
    canvas.drawCircle(Offset(3.5, s.height - 3.5), 2.6, fill);
  }

  @override
  bool shouldRepaint(_CcPainter o) => o.c != c;
}

/// A Mac-like battery: outline, level, and a bolt while charging.
class _BatteryPainter extends CustomPainter {
  final double level;
  final bool charging, low;
  final Color c;
  _BatteryPainter(this.level, this.charging, this.c, this.low);
  @override
  void paint(Canvas canvas, Size s) {
    final body = Rect.fromLTWH(0.6, 0.6, s.width - 3.6, s.height - 1.2);
    canvas.drawRRect(RRect.fromRectAndRadius(body, const Radius.circular(3.2)), Paint()
      ..color = c.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(s.width - 2.2, s.height / 2 - 2, 1.8, 4), const Radius.circular(1)),
      Paint()..color = c.withValues(alpha: 0.45),
    );
    final inner = Rect.fromLTWH(body.left + 1.6, body.top + 1.6, (body.width - 3.2) * level.clamp(0.04, 1.0), body.height - 3.2);
    canvas.drawRRect(RRect.fromRectAndRadius(inner, const Radius.circular(1.6)), Paint()..color = low ? const Color(0xFFFF453A) : charging ? const Color(0xFF32D74B) : c);
    if (charging) {
      final cx = body.center.dx, cy = body.center.dy;
      final bolt = Path()
        ..moveTo(cx + 1.2, cy - 5)
        ..lineTo(cx - 2.6, cy + 0.6)
        ..lineTo(cx - 0.2, cy + 0.6)
        ..lineTo(cx - 1.2, cy + 5)
        ..lineTo(cx + 2.6, cy - 0.6)
        ..lineTo(cx + 0.2, cy - 0.6)
        ..close();
      canvas.drawPath(bolt, Paint()..color = Colors.white);
      canvas.drawPath(bolt, Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6);
    }
  }

  @override
  bool shouldRepaint(_BatteryPainter o) => o.level != level || o.charging != charging || o.c != c || o.low != low;
}
