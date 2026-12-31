import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/edition.dart';
import '../core/guard.dart';
import '../services/localsend.dart';
import '../ui/charts.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/safety.dart' show safetyTools;

// =====================================================================
// Phone check: one row per thing that matters for your safety
// =====================================================================

/// 0 = fine, 1 = worth fixing, 2 = just so you know
class SafetyItem {
  final IconData icon;
  final String title, detail;
  final int level;
  final String? fix; // which Android settings screen fixes it
  final List<Json> apps;
  const SafetyItem(this.icon, this.title, this.detail, this.level, {this.fix, this.apps = const []});
}

List<SafetyItem> safetyItems(Json s) {
  final out = <SafetyItem>[];
  List<Json> l(String k) => asJsonList(s[k]);

  // Satas itself
  out.add(Guard.lockOn
      ? const SafetyItem(Icons.lock_rounded, 'Satas app lock is on', 'A PIN (or fingerprint) is needed to open Satas.', 0)
      : const SafetyItem(Icons.lock_open_rounded, 'Satas app lock is off', 'Anyone holding your unlocked phone can open your notes, health and money pages.', 1));

  // the phone
  out.add(s['screenLock'] == true
      ? const SafetyItem(Icons.screen_lock_portrait_rounded, 'Screen lock is set', 'A PIN, pattern or password protects the phone.', 0)
      : const SafetyItem(Icons.no_encryption_rounded, 'No screen lock', 'Anyone who picks up your phone can open it. Set a PIN or password.', 1, fix: 'lock'));

  final days = (s['patchDays'] as num?)?.toInt() ?? -1;
  final patch = '${s['patch'] ?? ''}';
  if (days >= 0) {
    final months = (days / 30).floor();
    out.add(days <= 90
        ? SafetyItem(Icons.system_security_update_good_rounded, 'Security update is recent', 'Android ${s['android']} • patch $patch', 0)
        : SafetyItem(Icons.system_security_update_warning_rounded, 'Security update is $months months old',
            'Patch $patch. Old phones miss fixes for known attacks. Check for a software update.', 1, fix: 'update'));
  }

  out.add(s['encrypted'] == true
      ? const SafetyItem(Icons.enhanced_encryption_rounded, 'Phone storage is encrypted', 'Your files can\'t be read if the phone is taken apart.', 0)
      : const SafetyItem(Icons.no_encryption_gmailerrorred_rounded, 'Storage is not encrypted', 'Files could be read straight from the chip.', 1, fix: 'lock'));

  out.add(s['rooted'] == true
      ? const SafetyItem(Icons.gpp_bad_rounded, 'Root access found', 'Any app you give root to can read everything, including other apps\' data.', 1)
      : const SafetyItem(Icons.verified_user_rounded, 'Not rooted', 'No root tools found.', 0));

  final boot = '${s['bootState'] ?? ''}';
  if (boot.isNotEmpty) {
    out.add(s['bootLocked'] == true
        ? const SafetyItem(Icons.verified_rounded, 'Verified boot is on', 'The system is checked at every start (bootloader locked).', 0)
        : SafetyItem(Icons.lock_open_rounded, 'Bootloader is unlocked', 'Verified boot state: $boot. Someone with the phone could change the system.', 1));
  }

  if (s['usbDebug'] == true) {
    out.add(const SafetyItem(Icons.usb_rounded, 'USB debugging is on',
        'A computer you allowed can install apps and read data over USB. Turn it off when you are not developing.', 1, fix: 'dev'));
  } else {
    out.add(const SafetyItem(Icons.usb_off_rounded, 'USB debugging is off', 'Computers can\'t control the phone over USB.', 0));
  }
  if (s['wifiDebug'] == true) {
    out.add(const SafetyItem(Icons.wifi_tethering_error_rounded, 'Wireless debugging is on', 'Devices on your Wi-Fi you paired can control the phone.', 1, fix: 'dev'));
  }
  if (s['devOptions'] == true && s['usbDebug'] != true && s['wifiDebug'] != true) {
    out.add(const SafetyItem(Icons.developer_mode_rounded, 'Developer options are on', 'Fine if you need them. Debugging is off.', 2, fix: 'dev'));
  }

  final a11y = l('accessibility');
  out.add(a11y.isEmpty
      ? const SafetyItem(Icons.accessibility_new_rounded, 'No app can read your screen', 'No accessibility service is turned on.', 0)
      : SafetyItem(Icons.visibility_rounded, '${a11y.length} app${a11y.length == 1 ? '' : 's'} can read and tap your screen',
          'Accessibility services see everything on screen, including passwords. Keep only ones you trust.', 1,
          fix: 'a11y', apps: a11y));

  final install = l('unknownSources');
  out.add(install.isEmpty
      ? const SafetyItem(Icons.shop_rounded, 'Only stores install apps', 'No other app may install apps.', 0)
      : SafetyItem(Icons.install_mobile_rounded, '${install.length} app${install.length == 1 ? '' : 's'} can install other apps',
          'Apps outside the store skip Play / Galaxy checks. Turn this off when you are done.', 1,
          fix: 'install', apps: install));

  final kb = asJson(s['keyboard']);
  if ('${kb['pkg'] ?? ''}'.isNotEmpty) {
    out.add(kb['system'] == true
        ? SafetyItem(Icons.keyboard_rounded, 'Keyboard: ${kb['name']}', 'The phone\'s own keyboard.', 0)
        : SafetyItem(Icons.keyboard_alt_rounded, 'Keyboard: ${kb['name']}', 'A downloaded keyboard sees everything you type. Use one you trust.', 1, fix: 'keyboard'));
  }

  final listeners = l('listeners');
  if (listeners.isNotEmpty) {
    out.add(SafetyItem(Icons.notifications_rounded, '${listeners.length} other app${listeners.length == 1 ? '' : 's'} can read notifications',
        'They see message previews and codes from every app.', 2,
        fix: 'notif', apps: listeners));
  }
  final admins = l('admins');
  if (admins.isNotEmpty) {
    out.add(SafetyItem(Icons.admin_panel_settings_rounded, '${admins.length} device admin app${admins.length == 1 ? '' : 's'}',
        'Can lock or erase the phone (Find My Mobile and work apps use this).', 2,
        fix: 'admin', apps: admins));
  }

  out.add(s['privateDns'] == true
      ? SafetyItem(Icons.dns_rounded, 'Private DNS is on', '${s['privateDnsName'] ?? 'Automatic'} • the Wi-Fi owner can\'t see which sites you open.', 0)
      : const SafetyItem(Icons.dns_outlined, 'Private DNS is off',
          'The Wi-Fi or mobile network can see which websites you open. Turn on Private DNS (e.g. one.one.one.one or dns.adguard-dns.com).', 2,
          fix: 'dns'));
  if (s['vpn'] == true) {
    out.add(const SafetyItem(Icons.vpn_lock_rounded, 'VPN is on', 'Your traffic goes through the VPN.', 0));
  }
  return out;
}

// =====================================================================
// PIN pad, used by the lock screen and the PIN sheets
// =====================================================================

class PinPad extends StatefulWidget {
  final String title, subtitle;

  /// Returns an error text, or null when the PIN is accepted.
  final Future<String?> Function(String pin) onDone;
  final VoidCallback? onBio;
  final String button;
  const PinPad({super.key, required this.title, required this.subtitle, required this.onDone, this.onBio, this.button = 'OK'});

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with SingleTickerProviderStateMixin {
  String pin = '';
  String? error;
  bool busy = false;
  late final shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void dispose() {
    shake.dispose();
    super.dispose();
  }

  void _tap(String d) {
    if (busy || pin.length >= 8) return;
    HapticFeedback.selectionClick();
    setState(() {
      pin += d;
      error = null;
    });
  }

  void _back() {
    if (busy || pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => pin = pin.substring(0, pin.length - 1));
  }

  Future<void> _ok() async {
    if (busy) return;
    if (pin.length < 4) {
      setState(() => error = 'Use 4 to 8 digits');
      return;
    }
    setState(() => busy = true);
    final e = await widget.onDone(pin);
    if (!mounted) return;
    setState(() {
      busy = false;
      error = e;
      pin = '';
    });
    if (e != null) {
      HapticFeedback.heavyImpact();
      shake.forward(from: 0);
    }
  }

  Widget _key(Widget child, VoidCallback? f, {bool filled = true}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Jelly(
            depth: 0.1,
            child: Material(
              color: filled ? Colors.white.withValues(alpha: 0.07) : Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: f,
                child: AspectRatio(aspectRatio: 1.25, child: Center(child: child)),
              ),
            ),
          ),
        ),
      );

  Widget _digit(String d) => _key(Text(d, style: T.big.copyWith(fontSize: 26, fontWeight: FontWeight.w600)), () => _tap(d));

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.title, style: T.title.copyWith(fontSize: 20), textAlign: TextAlign.center),
      const SizedBox(height: 4),
      Text(widget.subtitle, style: T.sub, textAlign: TextAlign.center),
      const SizedBox(height: 22),
      AnimatedBuilder(
        animation: shake,
        builder: (_, child) {
          final t = shake.value;
          final dx = t == 0 || t == 1 ? 0.0 : 12 * (1 - t) * (((t * 8).floor().isEven) ? 1 : -1);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: SizedBox(
          height: 18,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < (pin.length < 4 ? 4 : pin.length); i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                margin: const EdgeInsets.symmetric(horizontal: 7),
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < pin.length ? AppColors.cyan : Colors.transparent,
                  border: Border.all(color: i < pin.length ? AppColors.cyan : AppColors.faint, width: 1.6),
                ),
              ),
          ]),
        ),
      ),
      SizedBox(
        height: 30,
        child: Center(
          child: busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(error ?? '', style: T.small.copyWith(color: AppColors.red, fontSize: 12.5)),
        ),
      ),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 330),
        child: Column(children: [
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
          ])
            Row(children: [for (final d in row) _digit(d)]),
          Row(children: [
            widget.onBio == null
                ? _key(const SizedBox(), null, filled: false)
                : _key(Icon(Icons.fingerprint_rounded, size: 32, color: AppColors.cyan), widget.onBio, filled: false),
            _digit('0'),
            _key(const Icon(Icons.backspace_outlined, color: AppColors.sub), _back, filled: false),
          ]),
        ]),
      ),
      const SizedBox(height: 8),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: GlassButton(widget.button, icon: Icons.check_rounded, expand: true, onPressed: _ok),
      ),
    ]);
  }
}

/// Asks for a new PIN twice. Returns the PIN, or null if you closed the sheet.
Future<String?> askNewPin(BuildContext context) {
  String? first;
  return glassSheet<String>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: PinPad(
          key: ValueKey(first == null),
          title: first == null ? 'Choose a PIN' : 'Type it again',
          subtitle: first == null ? '4 to 8 digits. Don\'t use your phone\'s PIN or a birthday.' : 'To make sure it is right',
          onDone: (p) async {
            if (first == null) {
              setS(() => first = p);
              return null;
            }
            if (p != first) {
              setS(() => first = null);
              return 'They didn\'t match. Start again.';
            }
            Navigator.pop(ctx, p);
            return null;
          },
        ),
      ),
    ),
  );
}

/// Asks for your current PIN (fingerprint also works). True when it is right.
Future<bool> confirmPin(BuildContext context, String why) async {
  if (!Guard.lockOn) return true;
  final ok = await glassSheet<bool>(
    context,
    (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: PinPad(
        title: 'Enter your PIN',
        subtitle: why,
        onBio: Guard.bioReady
            ? () async {
                if (await Guard.tryBio() && ctx.mounted) Navigator.pop(ctx, true);
              }
            : null,
        onDone: (p) async {
          final r = await PhoneApi.pinCheck(p);
          if (r['ok'] == true) {
            if (ctx.mounted) Navigator.pop(ctx, true);
            return null;
          }
          return _wrongText(r);
        },
      ),
    ),
  );
  return ok == true;
}

String _wrongText(Json r) {
  final wait = ((r['waitMs'] as num?) ?? 0).toInt();
  if (wait > 0) return 'Too many wrong PINs. Wait ${_secs(wait)}.';
  final fails = ((r['fails'] as num?) ?? 0).toInt();
  final left = 5 - fails;
  return left > 0 ? 'Wrong PIN • $left ${left == 1 ? 'try' : 'tries'} before a wait' : 'Wrong PIN';
}

String _secs(int ms) {
  final s = (ms / 1000).ceil();
  return s >= 60 ? '${(s / 60).ceil()} min' : '$s s';
}

// =====================================================================
// Lock screen
// =====================================================================

/// Covers the whole app while [Guard.locked] is true.
class LockGate extends StatefulWidget {
  final Widget child;
  const LockGate({super.key, required this.child});
  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> {
  late final AppLifecycleListener life;

  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onHide: Guard.onLeave, onShow: Guard.onReturn);
    Guard.locked.addListener(_onLock);
    if (Guard.locked.value) PhoneApi.setTouchFilter(true);
  }

  @override
  void dispose() {
    Guard.locked.removeListener(_onLock);
    life.dispose();
    super.dispose();
  }

  void _onLock() {
    // close the keyboard so nothing typed shows above the lock screen
    if (Guard.locked.value) FocusManager.instance.primaryFocus?.unfocus();
    PhoneApi.setTouchFilter(Guard.locked.value);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final locked = Guard.locked.value;
    return Stack(children: [
      // the app keeps its place underneath but can't be seen or touched
      IgnorePointer(ignoring: locked, child: ExcludeSemantics(excluding: locked, child: widget.child)),
      if (locked) const Positioned.fill(child: _LockScreen()),
    ]);
  }
}

class _LockScreen extends StatefulWidget {
  const _LockScreen();
  @override
  State<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<_LockScreen> {
  int waitMs = 0;
  Timer? tick;

  bool get _bio => Guard.bioReady;
  String? note;

  @override
  void initState() {
    super.initState();
    _checkWait();
    WidgetsBinding.instance.addPostFrameCallback((_) => _auto());
  }

  /// Your watch (or another trusted device) is connected: open at once. Otherwise offer face / fingerprint.
  Future<void> _auto() async {
    if (Guard.trustedBt.isNotEmpty) {
      setState(() => note = 'Looking for your trusted device…');
      if (await Guard.trustedNearby()) {
        Guard.unlock();
        return;
      }
      if (mounted) setState(() => note = null);
    }
    if (_bio) _tryBio();
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  Future<void> _checkWait() async {
    final w = await PhoneApi.pinWait();
    if (!mounted) return;
    setState(() => waitMs = w);
    tick?.cancel();
    if (w > 0) {
      tick = Timer.periodic(const Duration(seconds: 1), (t) {
        setState(() => waitMs = (waitMs - 1000).clamp(0, 1 << 31));
        if (waitMs <= 0) t.cancel();
      });
    }
  }

  Future<void> _tryBio() async {
    if (!mounted || !Guard.locked.value) return;
    if (await Guard.tryBio()) Guard.unlock();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        const AppBackground(),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 74,
                  height: 74,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [AppColors.cyan, AppColors.violet]),
                    boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.35), blurRadius: 24)],
                  ),
                  child: const Icon(Icons.lock_rounded, color: Colors.white, size: 34),
                ),
                const SizedBox(height: 18),
                PinPad(
                  title: 'Unlock Satas',
                  button: 'Unlock',
                  subtitle: waitMs > 0 ? 'Too many wrong PINs • wait ${_secs(waitMs)}' : (note ?? 'Enter your PIN'),
                  onBio: _bio ? _tryBio : null,
                  onDone: (p) async {
                    final r = await PhoneApi.pinCheck(p);
                    if (r['ok'] == true) {
                      Guard.unlock();
                      return null;
                    }
                    if (((r['waitMs'] as num?) ?? 0) > 0) _checkWait();
                    return _wrongText(r);
                  },
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

// =====================================================================
// Security page
// =====================================================================

class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key});
  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> with WidgetsBindingObserver {
  Json? safety;
  Json? vault;
  Json? audit;
  bool auditSystem = false;
  bool showOk = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Guard.changes.addListener(_redraw);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Guard.changes.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final r = await Future.wait<Json>([PhoneApi.phoneSafety(), PhoneApi.vaultStatus(), PhoneApi.permissionAudit(system: auditSystem)]);
    await Guard.refreshBio();
    if (!mounted) return;
    setState(() {
      safety = r[0];
      vault = r[1];
      audit = r[2];
    });
  }

  Future<void> _toggleLock(bool on) async {
    if (on) {
      final p = await askNewPin(context);
      if (p == null) return;
      await Guard.setPin(p);
      if (mounted) toast(context, 'App lock is on');
    } else {
      if (!await confirmPin(context, 'To turn off the app lock')) return;
      await Guard.removePin();
      if (mounted) toast(context, 'App lock is off');
    }
  }

  Future<void> _changePin() async {
    if (!await confirmPin(context, 'To change your PIN')) return;
    if (!mounted) return;
    final p = await askNewPin(context);
    if (p == null) return;
    await Guard.setPin(p);
    if (mounted) toast(context, 'PIN changed');
  }

  Future<void> _erase() async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          icon: const Icon(Icons.delete_forever_rounded, color: AppColors.red, size: 34),
          title: const Text('Erase everything in Satas?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'Notes, tasks, events, what older versions saved (health, budget, study), Wi-Fi passwords, history, settings and your profile will be deleted '
              'and the encryption key destroyed. This can\'t be undone. Satas will close.',
              style: T.sub,
            ),
            const SizedBox(height: 14),
            const Text('Type ERASE to confirm', style: T.small),
            const SizedBox(height: 6),
            TextField(enableIMEPersonalizedLearning: false, 
              controller: ctl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setS(() {}),
              decoration: const InputDecoration(hintText: 'ERASE'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              onPressed: ctl.text.trim().toUpperCase() == 'ERASE' ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Erase'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (!await confirmPin(context, 'To erase everything')) return;
    await PhoneApi.eraseAll();
  }

  @override
  Widget build(BuildContext context) {
    final s = safety;
    final items = s == null ? <SafetyItem>[] : safetyItems(s);
    final good = items.where((e) => e.level == 0).length;
    final bad = items.where((e) => e.level == 1).length;
    return GlassPage(
      title: 'Privacy & security',
      subtitle: 'Checked on this phone • nothing is sent anywhere',
      back: true,
      onRefresh: _load,
      children: [
        if (s == null)
          const Padding(padding: EdgeInsets.all(50), child: Center(child: CircularProgressIndicator()))
        else
          _scoreCard(good, bad),
        const SectionLabel('Safety tools'),
        LayoutBuilder(
          builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
            for (final t in safetyTools)
              SizedBox(
                width: (c.maxWidth - 20) / 3,
                height: 112,
                child: Glass(
                  radius: 20,
                  tint: t.$4(),
                  padding: const EdgeInsets.all(10),
                  onTap: () => SubPage.open(context, t.$5()),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconBadge(t.$3, t.$4(), size: 36),
                    const SizedBox(height: 8),
                    Text(t.$1, style: T.small.copyWith(color: AppColors.text), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ),
          ]),
        ),
        const SectionLabel('Protect Satas'),
        _appCard(),
        if (!kFamily) ...[
          const SectionLabel('Lock other apps'),
          const OtherAppsLock(),
        ],
        const SectionLabel('Internet use'),
        _netCard(),
        if (s != null) ...[
          SectionLabel('Phone check',
              trailing: TextButton(
                onPressed: () => setState(() => showOk = !showOk),
                child: Text(showOk ? 'Only problems' : 'Show all', style: T.small.copyWith(color: AppColors.cyan)),
              )),
          _checkCard(items),
        ],
        if (audit != null) ...[
          SectionLabel('Who can access what',
              trailing: TextButton(
                onPressed: () {
                  setState(() => auditSystem = !auditSystem);
                  PhoneApi.permissionAudit(system: auditSystem).then((a) {
                    if (mounted) setState(() => audit = a);
                  });
                },
                child: Text(auditSystem ? 'Hide system apps' : 'Add system apps', style: T.small.copyWith(color: AppColors.cyan)),
              )),
          _auditGrid(audit!),
        ],
        const SectionLabel('Danger zone'),
        Glass(
          tint: AppColors.red,
          child: Row(children: [
            const IconBadge(Icons.delete_forever_rounded, AppColors.red, size: 36),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Erase everything in Satas', style: T.title),
                Text('Deletes all your data and the encryption key, then closes the app', style: T.small),
              ]),
            ),
            GlassButton('Erase', primary: false, onPressed: _erase),
          ]),
        ),
      ],
    );
  }

  Widget _scoreCard(int good, int bad) {
    final total = good + bad;
    final frac = total == 0 ? 1.0 : good / total;
    final c = bad == 0 ? AppColors.green : bad <= 2 ? AppColors.amber : AppColors.red;
    return Glass(
      tint: c,
      child: Row(children: [
        RingGauge(
          value: frac,
          size: 86,
          stroke: 9,
          colors: bad == 0 ? const [AppColors.green, AppColors.green] : const [AppColors.red, AppColors.amber, AppColors.green],
          center: Text('$good/$total', style: T.num.copyWith(fontSize: 18)),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(bad == 0 ? 'All good' : '$bad thing${bad == 1 ? '' : 's'} to fix', style: T.title.copyWith(fontSize: 19, color: c)),
            const SizedBox(height: 4),
            Text(
              bad == 0 ? 'Your phone and Satas are set up safely.' : 'Fix the orange items below. Each one has a button that opens the right setting.',
              style: T.sub,
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _divider() => Divider(color: Colors.white.withValues(alpha: 0.07), height: 22);

  Widget _switch(IconData icon, Color c, String title, String sub, bool v, ValueChanged<bool>? on) => Row(children: [
        IconBadge(icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(sub, style: T.small)])),
        Switch(value: v, onChanged: on),
      ]);

  Widget _info(IconData icon, Color c, String title, String sub, String pill, Color pc) => Row(children: [
        IconBadge(icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), Text(sub, style: T.small)])),
        const SizedBox(width: 8),
        Pill(pill, pc, icon: pc == AppColors.green ? Icons.check_rounded : null),
      ]);

  Widget _appCard() {
    final v = vault;
    const delays = [0, 30, 60, 300];
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _switch(Icons.lock_rounded, AppColors.cyan, 'App lock', Guard.lockOn ? 'PIN needed to open Satas' : 'Ask for a PIN when Satas opens', Guard.lockOn,
            _toggleLock),
        if (Guard.lockOn) ...[
          _divider(),
          if (Guard.bioStrong)
            _switch(Icons.fingerprint_rounded, AppColors.violet, 'Unlock with fingerprint', 'Strong (Class 3) biometric', Guard.bio, (x) => Guard.setBio(x))
          else
            Row(children: [
              const IconBadge(Icons.fingerprint_rounded, AppColors.faint, size: 34),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Fingerprint unlock', style: T.title),
                  Text('No fingerprint saved on this phone. Add one in phone Settings to use it.', style: T.small),
                ]),
              ),
              const SizedBox(width: 8),
              GlassButton('Add', primary: false, onPressed: () => PhoneApi.openSecuritySettings('lock')),
            ]),
          if (Guard.bioWeak) ...[
            _divider(),
            _switch(Icons.face_rounded, AppColors.pink, 'Unlock with face',
                'Uses your phone\'s face unlock. Android rates it weaker than a fingerprint: a look-alike or a good photo may fool it.', Guard.face,
                (x) => Guard.setFace(x)),
          ],
          _divider(),
          _trustedRow(),
          _divider(),
          const Text('Lock again after leaving for', style: T.small),
          const SizedBox(height: 8),
          Segmented(
            options: const ['Right away', '30 s', '1 min', '5 min'],
            selected: delays.indexOf(Guard.delaySec).clamp(0, 3),
            onChanged: (i) => Guard.setDelay(delays[i]),
          ),
          const SizedBox(height: 10),
          GlassButton('Change PIN', icon: Icons.password_rounded, primary: false, onPressed: _changePin),
        ],
        _divider(),
        _switch(Icons.visibility_off_rounded, AppColors.blue, 'Hide in recent apps', 'The app switcher shows a blank card instead of your data',
            Guard.hideRecents || Guard.blockShots, Guard.blockShots ? null : (x) => Guard.setRecents(x)),
        _divider(),
        _switch(Icons.screenshot_monitor_rounded, AppColors.pink, 'Block screenshots', 'No screenshots or screen recording of Satas (also hides it in recents)',
            Guard.blockShots, (x) => Guard.setShots(x)),
        _divider(),
        _info(
          Icons.enhanced_encryption_rounded,
          AppColors.green,
          'Encrypted storage',
          v == null
              ? 'Checking…'
              : '${v['sealed']} saved items and ${v['files'] ?? 0} history files locked with AES-256-GCM. The master key stays in the phone\'s ${v['hardware'] == true ? 'secure hardware' : 'keystore'} and can\'t be copied out.',
          v?['ready'] == true ? 'On' : '…',
          v?['ready'] == true ? AppColors.green : AppColors.amber,
        ),
        _divider(),
        _info(Icons.keyboard_hide_rounded, AppColors.amber, 'Private keyboard', 'Your keyboard is told not to learn or remember what you type in Satas',
            'Always', AppColors.green),
        _divider(),
        _info(Icons.cloud_off_rounded, AppColors.violet, 'No cloud backup', 'Satas data is never copied to Google or Samsung backups or a new phone',
            'Off', AppColors.green),
        _divider(),
        _info(Icons.notifications_paused_rounded, AppColors.orange, 'Private reminders', 'On the lock screen, task and event alerts only say "Satas"',
            'On', AppColors.green),
      ]),
    );
  }

  Widget _trustedRow() {
    final names = Guard.trustedBt.map((d) => '${d['name']}').join(', ');
    return Row(children: [
      const IconBadge(Icons.watch_rounded, AppColors.green, size: 34),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Trusted Bluetooth devices', style: T.title),
          Text(
            Guard.trustedBt.isEmpty
                ? 'Open without a PIN while your watch (or another paired device) is connected'
                : 'No PIN while connected: $names',
            style: T.small,
          ),
        ]),
      ),
      const SizedBox(width: 8),
      GlassButton(Guard.trustedBt.isEmpty ? 'Add' : 'Edit', primary: false, onPressed: _pickTrusted),
    ]);
  }

  Future<void> _pickTrusted() async {
    final bt = await PhoneApi.bluetooth();
    if (!mounted) return;
    if (bt['permission'] == false) {
      toast(context, 'Allow "Nearby devices" for Satas first');
      await PhoneApi.requestPermissions();
      return;
    }
    if (bt['enabled'] == false) {
      toast(context, 'Bluetooth is off. Turn it on, then choose your watch.');
      return;
    }
    final paired = asJsonList(bt['bonded']);
    final chosen = {for (final d in Guard.trustedBt) '${d['address']}'.toUpperCase()};
    final saved = await glassSheet<List<Json>>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setS) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Text('Trusted devices', style: T.title.copyWith(fontSize: 18)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'While one of these is connected, Satas opens without a PIN, like Android\'s Smart Lock. Pick only devices you always keep with you, '
                'like your watch. If it is lost or stolen together with the phone, someone could open Satas.',
                style: T.small,
              ),
            ),
            Flexible(
              child: paired.isEmpty
                  ? const Padding(padding: EdgeInsets.all(24), child: Text('No paired Bluetooth devices. Pair your watch in phone Settings first.', style: T.sub))
                  : ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 0), children: [
                      for (final d in paired)
                        CheckboxListTile(
                          value: chosen.contains('${d['address']}'.toUpperCase()),
                          onChanged: (v) => setS(() => v == true ? chosen.add('${d['address']}'.toUpperCase()) : chosen.remove('${d['address']}'.toUpperCase())),
                          title: Text('${d['name']}', style: T.title.copyWith(fontSize: 14.5)),
                          subtitle: Text('${d['kind'] ?? 'Device'}${d['connected'] == true ? ' • connected now' : ''}', style: T.small),
                          secondary: Icon(
                            '${d['kind']}'.toLowerCase().contains('watch') ? Icons.watch_rounded : Icons.bluetooth_rounded,
                            color: d['connected'] == true ? AppColors.green : AppColors.sub,
                          ),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                    ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () {
                Navigator.pop(ctx, [
                  for (final d in paired)
                    if (chosen.contains('${d['address']}'.toUpperCase())) {'address': '${d['address']}'.toUpperCase(), 'name': '${d['name']}'},
                ]);
              }),
            ),
          ]),
        ),
      ),
    );
    if (saved == null) return;
    if (saved.isNotEmpty && !Guard.trustedBt.any((d) => saved.any((s) => s['address'] == d['address'])) && (!mounted || !await confirmPin(context, 'To add a trusted device'))) {
      return;
    }
    await Guard.setTrustedBt(saved);
    if (mounted) toast(context, saved.isEmpty ? 'No trusted devices' : 'Trusted: ${saved.map((e) => e['name']).join(', ')}');
  }

  Widget _netCard() {
    final ls = LocalSend.instance;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _switch(Icons.public_rounded, AppColors.cyan, 'Check public IP by itself', 'When Network opens, ask Cloudflare for your public IP. Off: only when you tap ↻',
            Guard.autoIp, (x) => Guard.setAutoIp(x)),
        _divider(),
        _switch(Icons.location_city_rounded, AppColors.amber, 'Look up provider and city', 'Sends your public IP to ipinfo.io to get the internet provider and city',
            Guard.ispLookup, (x) => Guard.setIsp(x)),
        _divider(),
        _info(Icons.send_rounded, AppColors.green, 'LocalSend', ls.started ? 'Running • files are encrypted on the Wi-Fi (HTTPS)' : 'Off • turn it on from the Share page only when you need it',
            ls.started ? 'On' : 'Off', ls.started ? AppColors.amber : AppColors.green),
        _divider(),
        _switch(Icons.no_encryption_rounded, AppColors.red, 'Allow unencrypted LocalSend devices', 'Old devices that only speak plain HTTP. Anyone on the Wi-Fi could see those files.',
            LocalSend.allowPlain, (x) => Guard.setPlainLocalSend(x)),
        _divider(),
        const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.https_rounded, color: AppColors.green, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Satas only makes HTTPS connections and only trusts the phone\'s built-in certificates, so a certificate someone installs '
              'can\'t be used to read its traffic. No ads, no analytics, no account. The only servers it ever contacts are '
              'speed.cloudflare.com (speed test, public IP) and ipinfo.io (provider and city).',
              style: T.small,
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _checkCard(List<SafetyItem> items) {
    final shown = showOk ? items : items.where((e) => e.level != 0).toList();
    if (shown.isEmpty) {
      return const Glass(child: Row(children: [
        Icon(Icons.verified_user_rounded, color: AppColors.green),
        SizedBox(width: 12),
        Expanded(child: Text('Nothing to fix. Tap "Show all" to see every check.', style: T.sub)),
      ]));
    }
    return Glass(
      child: Column(children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) _divider(),
          _checkRow(shown[i]),
        ],
      ]),
    );
  }

  Widget _checkRow(SafetyItem e) {
    final c = e.level == 0 ? AppColors.green : e.level == 1 ? AppColors.amber : AppColors.blue;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: e.apps.isEmpty ? null : () => _appsSheet(e.title, e.apps, e.fix),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBadge(e.icon, c, size: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.title, style: T.title.copyWith(fontSize: 14.5)),
            const SizedBox(height: 2),
            Text(e.detail, style: T.small),
            if (e.apps.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(e.apps.map((a) => a['name']).take(4).join(', ') + (e.apps.length > 4 ? '…' : ''),
                  style: T.small.copyWith(color: AppColors.sub), maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ]),
        ),
        if (e.fix != null && e.level != 0)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: GlassButton('Fix', primary: e.level == 1, onPressed: () => PhoneApi.openSecuritySettings(e.fix!)),
          ),
      ]),
    );
  }

  void _appsSheet(String title, List<Json> apps, String? fix, {Map<String, Uint8List?> icons = const {}}) {
    glassSheet<void>(
      context,
      (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Text(title, style: T.title.copyWith(fontSize: 18)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Tap an app to open its Android settings, where you can turn this off.', style: T.small),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
              for (final a in apps)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  leading: AppIcon(icons['${a['pkg']}'], '${a['name']}', size: 36),
                  title: Text('${a['name']}', style: T.title.copyWith(fontSize: 14.5)),
                  subtitle: Text('${a['pkg']}${a['system'] == true ? ' • system' : ''}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18, color: AppColors.sub),
                  onTap: () => PhoneApi.openAppInfo('${a['pkg']}'),
                ),
            ]),
          ),
          if (fix != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: GlassButton('Open the setting', icon: Icons.settings_rounded, primary: false, expand: true,
                  onPressed: () => PhoneApi.openSecuritySettings(fix)),
            ),
        ]),
      ),
    );
  }

  static final _groupIcons = {
    'camera': (Icons.photo_camera_rounded, AppColors.pink),
    'mic': (Icons.mic_rounded, AppColors.red),
    'location': (Icons.location_on_rounded, AppColors.green),
    'bglocation': (Icons.share_location_rounded, AppColors.orange),
    'contacts': (Icons.contacts_rounded, AppColors.amber),
    'sms': (Icons.sms_rounded, AppColors.amber),
    'calls': (Icons.call_rounded, AppColors.green),
    'photos': (Icons.photo_library_rounded, AppColors.pink),
    'allfiles': (Icons.folder_open_rounded, AppColors.orange),
    'calendar': (Icons.event_rounded, AppColors.amber),
    'body': (Icons.monitor_heart_rounded, AppColors.red),
    'nearby': (Icons.bluetooth_searching_rounded, AppColors.green),
    'overlay': (Icons.layers_rounded, AppColors.orange),
    'usage': (Icons.query_stats_rounded, AppColors.amber),
    'install': (Icons.install_mobile_rounded, AppColors.red),
  };

  Widget _auditGrid(Json a) {
    final groups = asJsonList(a['groups']);
    final icons = <String, Uint8List?>{};
    asJson(a['icons']).forEach((k, v) => icons[k] = v is Uint8List ? v : null);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.98,
        children: [
          for (final g in groups)
            Builder(builder: (_) {
              final apps = asJsonList(g['apps']);
              final ic = _groupIcons['${g['id']}'] ?? (Icons.shield_rounded, AppColors.cyan);
              return Glass(
                radius: 20,
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                onTap: apps.isEmpty ? null : () => _appsSheet('${g['name']} • ${apps.length} app${apps.length == 1 ? '' : 's'}', apps, null, icons: icons),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconBadge(ic.$1, apps.isEmpty ? AppColors.faint : ic.$2, size: 34),
                  const SizedBox(height: 6),
                  Text('${apps.length}', style: T.num.copyWith(fontSize: 18, color: apps.isEmpty ? AppColors.faint : AppColors.text)),
                  Text('${g['name']}', style: T.small.copyWith(fontSize: 10.5), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
                ]),
              );
            }),
        ],
      ),
      const SizedBox(height: 8),
      Text('Apps that have each permission turned on right now (${a['userApps']} of your apps checked). Tap a box to see them.', style: T.small),
    ]);
  }
}

/// Lock chosen apps (WhatsApp, Gallery…) with the phone's fingerprint / face / screen lock.
class OtherAppsLock extends StatefulWidget {
  const OtherAppsLock({super.key});
  @override
  State<OtherAppsLock> createState() => _OtherAppsLockState();
}

class _OtherAppsLockState extends State<OtherAppsLock> {
  Json? d;
  bool on = false;
  Map<String, String> apps = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await PhoneApi.appLockGet();
    if (!mounted) return;
    setState(() {
      d = r;
      on = r['on'] == true;
      apps = r['apps'] is Map ? (r['apps'] as Map).map((k, v) => MapEntry('$k', '$v')) : {};
    });
  }

  Future<void> _save() async {
    await PhoneApi.appLockSet(on, apps);
    if (mounted) setState(() {});
  }

  void _pick() {
    final all = (d?['all'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    var q = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101A2E),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final shown = all.where((a) => q.isEmpty || '${a['name']}'.toLowerCase().contains(q)).toList();
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search apps'),
                onChanged: (v) => setS(() => q = v.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: ListView(children: [
                for (final a in shown)
                  CheckboxListTile(
                    title: Text('${a['name']}', style: T.body),
                    value: apps.containsKey('${a['pkg']}'),
                    onChanged: (v) {
                      setS(() => v == true ? apps['${a['pkg']}'] = '${a['name']}' : apps.remove('${a['pkg']}'));
                      _save();
                    },
                  ),
              ]),
            ),
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = d;
    return Glass(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.app_blocking_rounded, AppColors.red, size: 34),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Lock chosen apps', style: T.title),
              Text('Fingerprint, face or phone PIN to open them', style: T.small),
            ]),
          ),
          Switch(value: on, onChanged: r == null ? null : (v) { on = v; _save(); }),
        ]),
        if (r != null && on) ...[
          const SizedBox(height: 10),
          if (r['watcher'] != true)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('Needs the "Satas reel counter" in Accessibility to be on. Turn it on from the Reels page.', style: TextStyle(color: AppColors.amber, fontSize: 12.5)),
            ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in apps.entries)
              InputChip(label: Text(e.value), onDeleted: () { apps.remove(e.key); _save(); }),
            ActionChip(avatar: const Icon(Icons.add_rounded, size: 16), label: const Text('Choose apps'), onPressed: _pick),
          ]),
          const SizedBox(height: 8),
          const Text('An app locks again when the screen turns off, or 30 s after you leave it.', style: T.small),
        ],
      ]),
    );
  }
}
