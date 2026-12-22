import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import 'common.dart';
import '../dns_page.dart';

/// The tiles shown at the top of Privacy & security and reachable from Life.
final safetyTools = <(String, String, IconData, Color Function(), Widget Function())>[
  ('Link & QR check', 'Is this link safe?', Icons.link_rounded, () => AppColors.cyan, () => const LinkPage()),
  ('Authenticator', '2FA codes', Icons.pin_rounded, () => AppColors.violet, () => const AuthenticatorPage()),
  ('Private DNS', 'Encrypted DNS, ping all', Icons.dns_rounded, () => AppColors.cyan, () => const DnsPage()),
  ('Passwords', 'Encrypted vault', Icons.password_rounded, () => AppColors.green, () => const PasswordsPage()),
];

Widget _note(Color c, IconData i, String title, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(i, color: c, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.body), if (text.isNotEmpty) Text(text, style: T.small)])),
      ]),
    );
(Color, IconData) _lv(int l) => switch (l) { 0 => (AppColors.green, Icons.check_circle_rounded), 1 => (AppColors.amber, Icons.info_rounded), _ => (AppColors.red, Icons.dangerous_rounded) };

// ================================================================ links and QR

class Finding {
  final int level; // 0 good, 1 careful, 2 danger
  final String title, text;
  const Finding(this.level, this.title, [this.text = '']);
}

/// Real names of sites that are often copied, with the only addresses they use.
const _brands = <String, List<String>>{
  'facebook': ['facebook.com', 'fb.com', 'fb.me', 'fbcdn.net', 'facebookmail.com', 'facebook.net'],
  'instagram': ['instagram.com', 'cdninstagram.com'],
  'whatsapp': ['whatsapp.com', 'whatsapp.net', 'wa.me'],
  'messenger': ['messenger.com', 'facebook.com'],
  'google': ['google.com', 'google.com.bd', 'googleapis.com', 'googleusercontent.com', 'withgoogle.com', 'googlevideo.com', 'goo.gl', 'g.co'],
  'gmail': ['gmail.com', 'google.com'],
  'youtube': ['youtube.com', 'youtu.be', 'youtube-nocookie.com'],
  'microsoft': ['microsoft.com', 'microsoftonline.com', 'live.com'],
  'apple': ['apple.com', 'icloud.com'],
  'icloud': ['icloud.com', 'apple.com'],
  'samsung': ['samsung.com', 'galaxystore.samsung.com'],
  'amazon': ['amazon.com', 'amazon.in', 'amazon.co.uk', 'amazonaws.com', 'amzn.to'],
  'netflix': ['netflix.com'],
  'paypal': ['paypal.com', 'paypal.me'],
  'telegram': ['telegram.org', 't.me', 'telegram.me'],
  'tiktok': ['tiktok.com', 'tiktokcdn.com'],
  'binance': ['binance.com'],
  'bkash': ['bkash.com'],
  'nagad': ['nagad.com.bd'],
  'dutchbangla': ['dutchbanglabank.com'],
  'islamibank': ['islamibankbd.com'],
  'bracbank': ['bracbank.com'],
  'citybank': ['thecitybank.com', 'citybankplc.com'],
  'grameenphone': ['grameenphone.com'],
  'robi': ['robi.com.bd'],
  'banglalink': ['banglalink.net'],
  'daraz': ['daraz.com.bd', 'daraz.com'],
  'github': ['github.com', 'github.io', 'githubusercontent.com'],
  'steam': ['steampowered.com', 'steamcommunity.com'],
  'discord': ['discord.com', 'discord.gg', 'discordapp.com'],
};
const _short = ['bit.ly', 'tinyurl.com', 't.co', 'goo.gl', 'is.gd', 'cutt.ly', 'rb.gy', 'shorturl.at', 'ow.ly', 'tiny.cc', 's.id', 'rebrand.ly', 'bitly.ws', 'v.gd', 'lnkd.in', 'amzn.to', 'fb.me'];
const _odd = ['tk', 'ml', 'ga', 'cf', 'gq', 'top', 'xyz', 'icu', 'click', 'zip', 'mov', 'cam', 'rest', 'bond', 'sbs', 'cfd', 'quest', 'buzz', 'monster', 'lol', 'live', 'win', 'loan', 'work'];

String siteName(String host) {
  final p = host.split('.');
  if (p.length <= 2) return host;
  return p.sublist(p.length - (p.last.length == 2 && p[p.length - 2].length <= 3 ? 3 : 2)).join('.');
}

int _distance(String a, String b) {
  var r = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final n = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      n[j] = [r[j] + 1, n[j - 1] + 1, r[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min);
    }
    r = n;
  }
  return r.last;
}

/// What the address itself tells, without the internet.
List<Finding> checkLink(String url) {
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return [const Finding(2, 'This is not a normal web link')];
  final out = <Finding>[], h = u.host.toLowerCase(), site = siteName(h), name = site.split('.').first;
  if (u.scheme == 'http') out.add(const Finding(1, 'Not encrypted (http)', 'Never type a password or card number on such a page'));
  if (RegExp(r'^[\d.]+$').hasMatch(h) || h.contains(':')) out.add(const Finding(2, 'A number instead of a name', 'Real companies do not send links like this'));
  if (h.contains('xn--') || RegExp(r'[^\x00-\x7F]').hasMatch(Uri.decodeFull(h))) out.add(const Finding(2, 'Uses look-alike letters', 'Foreign letters can copy a real name'));
  if (u.userInfo.isNotEmpty) out.add(const Finding(2, 'Hides the real address behind @', 'Everything before @ is only there to fool you'));
  if (u.hasPort && u.port != 443 && u.port != 80) out.add(Finding(1, 'Unusual port ${u.port}'));
  String plain(String s) => s.replaceAll('0', 'o').replaceAll('1', 'l').replaceAll('3', 'e').replaceAll('5', 's').replaceAll('rn', 'm').replaceAll('vv', 'w').replaceAll('-', '');
  for (final b in _brands.entries) {
    if (b.value.any((d) => h == d || h.endsWith('.$d'))) {
      out.add(Finding(0, 'This is a real ${b.key} address'));
      break;
    }
    final p = plain(name), near = b.key.length >= 5 && p != b.key && (p.length - b.key.length).abs() <= 1 && _distance(p, b.key) == 1;
    final inside = b.key.length >= 5 ? plain(h).contains(b.key) : RegExp('(^|[.-])${b.key}([.-]|\$)').hasMatch(h);
    if (near || inside) {
      out.add(Finding(2, 'Looks like ${b.key}, but is not', 'The real one is ${b.value.first}. This link goes to $site'));
      break;
    }
  }
  if (_odd.contains(h.split('.').last)) out.add(Finding(1, 'Ends with .${h.split('.').last}', 'Cheap endings that scams use often'));
  if (h.split('.').length > 4) out.add(const Finding(1, 'Many parts in the name', 'The part that counts is at the end'));
  if (RegExp('login|verify|secure|account|update|wallet|bonus|gift|prize|free|win|otp|kyc').hasMatch(h)) out.add(const Finding(1, 'Tempting or urgent words in the address'));
  if (_short.contains(site)) out.add(const Finding(1, 'A short link', 'It hides where it really goes'));
  if (RegExp(r'\.(apk|exe|scr|bat|apks|xapk)(\?|$)', caseSensitive: false).hasMatch(url)) out.add(const Finding(2, 'Downloads a program', 'Only install apps you were looking for'));
  return out;
}

class LinkPage extends StatefulWidget {
  final String? start;
  const LinkPage({super.key, this.start});
  @override
  State<LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends State<LinkPage> {
  late final c = TextEditingController(text: widget.start ?? '');
  bool online = true, busy = false;
  String url = '', raw = '';
  List<Finding> local = [];
  Json? net;

  @override
  void initState() {
    super.initState();
    Store.flag('link_online', def: true).then((v) {
      if (!mounted) return;
      setState(() => online = v);
      if (widget.start != null) _check(widget.start!);
    });
  }

  Future<void> _check(String t) async {
    FocusScope.of(context).unfocus();
    raw = t.trim();
    var u = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(raw)?.group(0) ?? '';
    if (u.isEmpty && RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(raw)) u = 'https://$raw';
    final mine = url = u;
    setState(() {
      local = u.isEmpty ? [] : checkLink(u);
      net = null;
    });
    if (u.isEmpty || !online) return;
    setState(() => busy = true);
    Json? r;
    try {
      r = asJson(await PhoneApi.call('linkTrace', {'url': u}));
    } catch (_) {}
    if (!mounted || mine != url) return;
    setState(() {
      net = r;
      busy = false;
    });
  }

  Future<void> _qr() async {
    PhoneApi.onExternal?.call();
    try {
      final t = await PhoneApi.call<String>('qrScan');
      if (t == null || !mounted) return;
      if (t.startsWith('otpauth://')) {
        SubPage.open(context, AuthenticatorPage(add: t));
        return;
      }
      c.text = t;
      _check(t);
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }

  List<Finding> get _all {
    final out = [...local], n = net;
    if (n == null) return out;
    final hops = (n['hops'] as List).cast<String>(), end = '${n['final']}';
    if (hops.length > 1 && siteName(Uri.parse(end).host) != siteName(Uri.parse(url).host)) {
      out.add(Finding(1, 'Really goes to ${siteName(Uri.parse(end).host)}', end.length > 120 ? '${end.substring(0, 120)}…' : end));
      out.addAll(checkLink(end).where((f) => !out.any((o) => o.title == f.title)));
    }
    if (n['error'] != null) out.add(Finding('${n['error']}'.contains('certificate') ? 2 : 1, '${n['error']}'));
    if ('${n['type']}'.contains('android.package')) out.add(const Finding(2, 'This link downloads an app file (APK)'));
    final b = DateTime.tryParse('${n['born']}');
    if (b != null) {
      final d = DateTime.now().difference(b).inDays;
      out.add(d < 60 ? Finding(2, 'This site is only $d days old', 'Scam sites are usually new') : d < 365 ? Finding(1, 'This site is ${d ~/ 30} months old') : Finding(0, 'This site is ${d ~/ 365} years old'));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final l = _all..sort((a, b) => b.level.compareTo(a.level));
    final worst = l.isEmpty ? 0 : l.first.level;
    final (col, icon) = _lv(worst);
    return GlassPage(title: 'Link & QR check', subtitle: 'A link is never opened by itself', back: true, children: [
      TextField(
        controller: c,
        style: T.body,
        autocorrect: false,
        keyboardType: TextInputType.url,
        onSubmitted: _check,
        decoration: glassInput('Paste a link here', icon: Icons.link_rounded).copyWith(suffixIcon: IconButton(icon: Icon(Icons.arrow_forward_rounded, color: AppColors.cyan), onPressed: () => _check(c.text))),
      ),
      GlassButton('Scan a QR code', icon: Icons.qr_code_scanner_rounded, expand: true, onPressed: _qr),
      if (raw.isNotEmpty && url.isEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(raw.startsWith('WIFI:') ? 'WI-FI CODE' : 'TEXT', style: T.label),
            const SizedBox(height: 6),
            SelectableText(raw, style: T.body),
            TextButton.icon(onPressed: () => copyText(context, raw), icon: const Icon(Icons.copy_rounded, size: 17), label: const Text('Copy')),
          ]),
        ),
      if (url.isNotEmpty)
        Glass(
          tint: col,
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, color: col, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(worst == 0 ? 'Nothing bad found' : worst == 1 ? 'Be careful' : 'Do not open this', style: T.num.copyWith(color: col)),
                  Text(siteName(Uri.tryParse(url)?.host ?? ''), style: T.sub),
                ]),
              ),
              if (busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: 10),
            for (final f in l) _note(_lv(f.level).$1, _lv(f.level).$2, f.title, f.text),
            const SizedBox(height: 8),
            const Text('No checker knows every scam. Never type an OTP or PIN because a link asks for it.', style: T.small),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: GlassButton('Copy', icon: Icons.copy_rounded, primary: false, onPressed: () => copyText(context, url))),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton('Open', icon: Icons.open_in_new_rounded, primary: worst == 0, onPressed: () => PhoneApi.openLink(url)),
              ),
            ]),
          ]),
        ),
      Glass(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(children: [
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Check online too', style: T.title),
              Text('Asks the site where the link ends, and rdap.org how old it is. The site can see that the link was visited.', style: T.small),
            ]),
          ),
          Switch(
            value: online,
            onChanged: (v) {
              setState(() => online = v);
              Store.setFlag('link_online', v);
            },
          ),
        ]),
      ),
    ]);
  }
}

// ================================================================ a page that opens only with the phone's lock

mixin _Locked<W extends StatefulWidget> on State<W> {
  bool opened = false, refused = false;
  DateTime _left = DateTime.now();
  late final _life = AppLifecycleListener(
    onHide: () => _left = DateTime.now(),
    onShow: () {
      if (opened && DateTime.now().difference(_left).inSeconds > 30 && mounted) {
        setState(() => opened = false);
        unlock();
      }
    },
  );
  String get lockTitle;
  void onOpen();

  @override
  void initState() {
    super.initState();
    _life;
    PhoneApi.call('boxScreen', {'on': true}); // no screenshots of secrets
    unlock();
  }

  @override
  void dispose() {
    _life.dispose();
    PhoneApi.call('boxScreen', {'on': false});
    super.dispose();
  }

  Future<void> unlock() async {
    PhoneApi.onExternal?.call();
    final ok = await PhoneApi.call<bool>('auth', {'title': lockTitle}).catchError((_) => false) ?? false;
    if (!mounted) return;
    setState(() {
      opened = ok;
      refused = !ok;
    });
    if (ok) onOpen();
  }

  Widget locked() => EmptyHint(Icons.lock_rounded, 'Locked', refused ? 'Windows Hello (PIN, face or fingerprint) is needed to open this.' : 'Waiting for Windows Hello', action: GlassButton('Unlock', icon: Icons.fingerprint_rounded, onPressed: unlock));
}

/// Copies a secret: hidden from the keyboard's clipboard preview and removed after 45 seconds.
void _copySecret(BuildContext c, String t, String what) {
  PhoneApi.call('copySecret', {'text': t});
  toast(c, '$what copied, removed in 45 s');
}

// ================================================================ 2FA codes

class AuthenticatorPage extends StatefulWidget {
  final String? add;
  const AuthenticatorPage({super.key, this.add});
  @override
  State<AuthenticatorPage> createState() => _AuthenticatorPageState();
}

class _AuthenticatorPageState extends State<AuthenticatorPage> with _Locked {
  final list = JsonList('otp_accounts');
  final codes = <String, Json>{};
  Timer? _t;

  @override
  String get lockTitle => 'Open Authenticator';

  @override
  Future<void> onOpen() async {
    await list.load();
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => opened ? _tick() : null);
    await _tick();
    if (widget.add != null && mounted && !list.items.any((a) => a['uri'] == widget.add)) _link(widget.add!);
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    for (final a in list.items) {
      final id = '${a['id']}', old = codes[id];
      if (old != null && (old['left'] as int) > 1) {
        old['left'] = (old['left'] as int) - 1;
        continue;
      }
      try {
        codes[id] = asJson(await PhoneApi.call('totp', {'secret': a['secret'], 'digits': a['digits'], 'period': a['period'], 'algo': a['algo']}));
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _save(Json a) async {
    try {
      await PhoneApi.call('totp', {'secret': a['secret'], 'digits': a['digits'], 'period': a['period'], 'algo': a['algo']});
    } catch (e) {
      if (mounted) toast(context, errText(e));
      return;
    }
    list.items.add(a);
    await list.save();
    _tick();
    if (mounted) toast(context, '${a['site']} added');
  }

  void _link(String t) {
    final u = Uri.tryParse(t);
    final s = u?.queryParameters['secret'];
    if (u == null || u.scheme != 'otpauth' || s == null) return toast(context, t.startsWith('otpauth-migration') ? 'Google Authenticator export codes are not supported. Scan the code of each site' : 'This is not a 2FA code');
    if (u.host != 'totp') return toast(context, 'Counter-based codes are not supported');
    final label = Uri.decodeComponent(u.path.replaceFirst('/', '')), p = label.split(':');
    _save({
      'id': newId(),
      'uri': t,
      'site': u.queryParameters['issuer'] ?? (p.length > 1 ? p.first : label),
      'user': p.last.trim(),
      'secret': s,
      'digits': int.tryParse(u.queryParameters['digits'] ?? '') ?? 6,
      'period': int.tryParse(u.queryParameters['period'] ?? '') ?? 30,
      'algo': u.queryParameters['algorithm'] ?? 'SHA1',
    });
  }

  Future<void> _scan() async {
    PhoneApi.onExternal?.call();
    try {
      final t = await PhoneApi.call<String>('qrScan');
      if (t != null && mounted) _link(t);
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }

  Future<void> _type() async {
    final site = TextEditingController(), user = TextEditingController(), key = TextEditingController();
    final ok = await glassSheet<bool>(
      context,
      (x) => SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: site, style: T.body, decoration: glassInput('Site, like Google')),
          const SizedBox(height: 10),
          TextField(controller: user, style: T.body, decoration: glassInput('Account name')),
          const SizedBox(height: 10),
          TextField(controller: key, style: T.body, autocorrect: false, enableSuggestions: false, decoration: glassInput('Setup key the site shows')),
          const SizedBox(height: 14),
          GlassButton('Add', icon: Icons.check_rounded, expand: true, onPressed: () => Navigator.pop(x, true)),
        ]),
      ),
    );
    if (ok == true && key.text.trim().isNotEmpty) _save({'id': newId(), 'site': site.text.trim().isEmpty ? 'Account' : site.text.trim(), 'user': user.text.trim(), 'secret': key.text.trim(), 'digits': 6, 'period': 30, 'algo': 'SHA1'});
  }

  @override
  Widget build(BuildContext context) => GlassPage(title: 'Authenticator', subtitle: 'Works without the internet', back: true, children: [
        if (!opened)
          locked()
        else ...[
          Row(children: [
            Expanded(child: GlassButton('Scan QR', icon: Icons.qr_code_scanner_rounded, onPressed: _scan)),
            const SizedBox(width: 10),
            Expanded(child: GlassButton('Type key', icon: Icons.keyboard_rounded, primary: false, onPressed: _type)),
          ]),
          if (list.items.isEmpty) const EmptyHint(Icons.pin_rounded, 'No accounts yet', 'On a site, open Security › 2-step verification › Authenticator app, then scan its QR code here.'),
          for (final a in list.items)
            () {
              final c = codes['${a['id']}'], code = '${c?['code'] ?? '······'}', left = (c?['left'] ?? 30) as int;
              return Glass(
                onTap: c == null ? null : () => _copySecret(context, code, 'Code'),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${a['site']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if ('${a['user']}'.isNotEmpty) Text('${a['user']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 4),
                      Text('${code.substring(0, code.length ~/ 2)} ${code.substring(code.length ~/ 2)}', style: T.big.copyWith(letterSpacing: 2, color: left <= 5 ? AppColors.red : AppColors.text)),
                    ]),
                  ),
                  SizedBox(width: 34, height: 34, child: Stack(alignment: Alignment.center, children: [CircularProgressIndicator(value: left / ((c?['period'] ?? 30) as int), strokeWidth: 3), Text('$left', style: T.small)])),
                  IconButton(
                    onPressed: () async {
                      if (!await confirmDelete(context, '${a['site']}? Turn off 2FA on the site first, or you may be locked out')) return;
                      list.items.remove(a);
                      await list.save();
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.faint, size: 20),
                  ),
                ]),
              );
            }(),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Also keep the backup codes each site gives you. If this PC is lost, the codes are only in your Satas backup file.', style: T.small)),
        ],
      ]);
}

// ================================================================ passwords

class PasswordsPage extends StatefulWidget {
  const PasswordsPage({super.key});
  @override
  State<PasswordsPage> createState() => _PasswordsPageState();
}

String makePassword(int n, {bool symbols = true}) {
  const a = 'abcdefghijkmnpqrstuvwxyz', b = 'ABCDEFGHJKLMNPQRSTUVWXYZ', d = '23456789', s = '!@#%&*?-_+=';
  final r = Random.secure(), all = a + b + d + (symbols ? s : '');
  final l = [for (final g in [a, b, d, if (symbols) s]) g[r.nextInt(g.length)]];
  while (l.length < n) {
    l.add(all[r.nextInt(all.length)]);
  }
  return (l..shuffle(r)).join();
}

/// 0 weak … 3 strong
int passStrength(String p) {
  final kinds = [RegExp('[a-z]'), RegExp('[A-Z]'), RegExp('[0-9]'), RegExp('[^a-zA-Z0-9]')].where((r) => r.hasMatch(p)).length;
  final bits = p.split('').toSet().length < p.length / 2 ? p.length * 2.0 : p.length * (kinds * 1.2 + 2);
  return p.length < 8 || bits < 40 ? 0 : bits < 60 ? 1 : bits < 80 ? 2 : 3;
}

class _PasswordsPageState extends State<PasswordsPage> with _Locked {
  static const _words = ['Weak', 'Fair', 'Good', 'Strong'], _cols = [AppColors.red, AppColors.amber, AppColors.green, AppColors.green];
  final list = JsonList('pass_vault');
  String q = '';
  bool busy = false;

  @override
  String get lockTitle => 'Open your passwords';
  @override
  Future<void> onOpen() async {
    await list.load();
    if (mounted) setState(() {});
  }

  bool _again(Json p) => list.items.where((x) => x['pass'] == p['pass']).length > 1;

  Future<void> _leaks() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Check for leaks?'),
        content: const Text('Satas asks haveibeenpwned.com. Only the first 5 characters of a scrambled copy (SHA-1) are sent, never a password, its site or your name.'),
        actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Check'))],
      ),
    );
    if (ok != true) return;
    setState(() => busy = true);
    var bad = 0;
    try {
      for (final p in list.items) {
        p['leak'] = await PhoneApi.call<int>('pwned', {'pass': '${p['pass']}'}) ?? 0;
        if (p['leak'] > 0) bad++;
      }
      await list.save();
      if (mounted) toast(context, bad == 0 ? 'None of them is in a known leak' : '$bad are in known leaks. Change them');
    } catch (_) {
      if (mounted) toast(context, 'Could not check. Is the internet on?');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _edit(Json? old) async {
    final site = TextEditingController(text: '${old?['site'] ?? ''}'), user = TextEditingController(text: '${old?['user'] ?? ''}'), pass = TextEditingController(text: '${old?['pass'] ?? ''}'), note = TextEditingController(text: '${old?['note'] ?? ''}');
    var len = 18.0, sym = true, show = old == null;
    await glassSheet<void>(
      context,
      (x) => StatefulBuilder(builder: (x, set) {
        final s = passStrength(pass.text);
        return SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: site, style: T.body, decoration: glassInput('Site or app', icon: Icons.public_rounded)),
            const SizedBox(height: 10),
            TextField(controller: user, style: T.body, autocorrect: false, decoration: glassInput('Email, number or username', icon: Icons.person_rounded)),
            const SizedBox(height: 10),
            TextField(
              controller: pass,
              style: T.body,
              obscureText: !show,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => set(() {}),
              decoration: glassInput('Password', icon: Icons.key_rounded).copyWith(suffixIcon: IconButton(onPressed: () => set(() => show = !show), icon: Icon(show ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 19, color: AppColors.sub))),
            ),
            if (pass.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8, left: 4), child: Text('${_words[s]} password', style: T.small.copyWith(color: _cols[s]))),
            Row(children: [
              Text('${len.round()}', style: T.body),
              Expanded(child: Slider(value: len, min: 8, max: 40, onChanged: (v) => set(() => len = v))),
              const Text('!@#', style: T.small),
              Switch(value: sym, onChanged: (v) => set(() => sym = v)),
            ]),
            GlassButton('Make a strong one', icon: Icons.casino_rounded, primary: false, expand: true, onPressed: () => set(() {
                  pass.text = makePassword(len.round(), symbols: sym);
                  show = true;
                })),
            const SizedBox(height: 10),
            TextField(controller: note, style: T.body, maxLines: 3, minLines: 1, decoration: glassInput('Note')),
            const SizedBox(height: 14),
            Row(children: [
              if (old != null)
                IconButton(
                  onPressed: () async {
                    if (!await confirmDelete(x, 'this password')) return;
                    list.items.remove(old);
                    await list.save();
                    if (x.mounted) Navigator.pop(x);
                  },
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                ),
              Expanded(
                child: GlassButton('Save', icon: Icons.check_rounded, expand: true, onPressed: () {
                  if (site.text.trim().isEmpty || pass.text.isEmpty) return toast(x, 'Type the site and the password');
                  final b = {'site': site.text.trim(), 'user': user.text.trim(), 'pass': pass.text, 'note': note.text.trim(), 'at': DateTime.now().millisecondsSinceEpoch};
                  if (old != null) {
                    if (old['pass'] != pass.text) old.remove('leak');
                    old.addAll(b);
                  } else {
                    list.items.add({...b, 'id': newId()});
                  }
                  list.save();
                  Navigator.pop(x);
                }),
              ),
            ]),
          ]),
        );
      }),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = list.items.where((p) => q.isEmpty || '${p['site']} ${p['user']}'.toLowerCase().contains(q)).toList()..sort((a, b) => '${a['site']}'.toLowerCase().compareTo('${b['site']}'.toLowerCase()));
    final weak = list.items.where((p) => passStrength('${p['pass']}') == 0).length, twice = list.items.where(_again).length, leak = list.items.where((p) => (p['leak'] ?? 0) > 0).length;
    return GlassPage(title: 'Passwords', subtitle: 'Encrypted, only on this PC', back: true, children: [
      if (!opened)
        locked()
      else ...[
        if (list.items.isNotEmpty)
          Glass(
            child: Column(children: [
              Row(children: [
                Expanded(child: Stat('Saved', '${list.items.length}')),
                Expanded(child: Stat('Weak', '$weak', color: weak > 0 ? AppColors.red : AppColors.green)),
                Expanded(child: Stat('Used twice', '$twice', color: twice > 0 ? AppColors.amber : AppColors.green)),
                Expanded(child: Stat('Leaked', '$leak', color: leak > 0 ? AppColors.red : AppColors.green)),
              ]),
              const SizedBox(height: 12),
              GlassButton('Check for leaks', icon: Icons.travel_explore_rounded, primary: false, expand: true, busy: busy, onPressed: _leaks),
            ]),
          ),
        TextField(style: T.body, decoration: glassInput('Search', icon: Icons.search_rounded), onChanged: (v) => setState(() => q = v.trim().toLowerCase())),
        GlassButton('Add a password', icon: Icons.add_rounded, expand: true, onPressed: () => _edit(null)),
        if (list.items.isEmpty) const EmptyHint(Icons.password_rounded, 'Nothing saved', 'Use a different, strong password for each site. Satas remembers them for you.'),
        for (final p in l)
          Glass(
            onTap: () => _edit(p),
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            child: Row(children: [
              AppIcon(null, '${p['site']}'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${p['site']}', style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${p['user']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if ((p['leak'] ?? 0) > 0)
                    Text('In ${p['leak']} leaks, change it', style: T.small.copyWith(color: AppColors.red))
                  else if (passStrength('${p['pass']}') == 0)
                    Text('Weak', style: T.small.copyWith(color: AppColors.red))
                  else if (_again(p))
                    Text('Used for another site too', style: T.small.copyWith(color: AppColors.amber)),
                ]),
              ),
              IconButton(tooltip: 'Copy name', onPressed: () => copyText(context, '${p['user']}'), icon: const Icon(Icons.person_rounded, size: 20, color: AppColors.sub)),
              IconButton(tooltip: 'Copy password', onPressed: () => _copySecret(context, '${p['pass']}', 'Password'), icon: Icon(Icons.key_rounded, size: 20, color: AppColors.cyan)),
            ]),
          ),
      ],
    ]);
  }
}

// ================================================================ hidden info in photos
