import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'tools/common.dart' show glassInput;

const _kinds = {
  'photo': ('Photos', Icons.photo_rounded, 'image/*'),
  'video': ('Videos', Icons.movie_rounded, 'video/*'),
  'audio': ('Audio', Icons.headphones_rounded, 'audio/*'),
  'doc': ('Documents', Icons.description_rounded, '*/*'),
  'app': ('Apps', Icons.android_rounded, '*/*'),
};
Color _color(String k) => switch (k) { 'photo' => AppColors.cyan, 'video' => AppColors.pink, 'audio' => AppColors.violet, 'app' => AppColors.green, _ => AppColors.amber };

/// Secure Folder: encrypted files with their own password, and a separate space for apps.
class SecureFolderPage extends StatefulWidget {
  const SecureFolderPage({super.key});
  @override
  State<SecureFolderPage> createState() => _SecureFolderPageState();
}

class _SecureFolderPageState extends State<SecureFolderPage> with WidgetsBindingObserver {
  Json? st;
  Json space = {};
  List<Json> files = [];
  final a = TextEditingController(), b = TextEditingController();
  String? err;
  bool busy = false, askedBio = false;

  bool get open => st?['open'] == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PhoneApi.call('boxScreen', {'on': true});
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PhoneApi.call('boxScreen', {'on': false});
    PhoneApi.call('boxLock');
    a.dispose();
    b.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = asJson(await PhoneApi.call('boxStatus'));
    var l = <Json>[];
    if (s['open'] == true) l = asJsonList(await PhoneApi.call('boxList').catchError((_) => null));
    final sp = asJson(await PhoneApi.call('spaceStatus').catchError((_) => null));
    if (!mounted) return;
    setState(() {
      st = s;
      files = l;
      space = sp;
    });
    if (s['exists'] == true && !open && s['bio'] == true && !askedBio) {
      askedBio = true;
      _bio();
    }
  }

  Future<void> _bio() async {
    final ok = await PhoneApi.call<bool>('boxBio', {'on': false}) ?? false;
    if (ok) _load();
  }

  Future<void> _create() async {
    if (a.text.length < 6) return setState(() => err = 'Use at least 6 characters. Longer is safer.');
    if (a.text != b.text) return setState(() => err = 'The two passwords are not the same');
    setState(() => busy = true);
    try {
      await PhoneApi.call('boxCreate', {'pass': a.text});
      err = null;
    } catch (e) {
      err = errText(e);
    }
    a.clear();
    b.clear();
    if (mounted) setState(() => busy = false);
    _load();
  }

  Future<void> _unlock() async {
    if (a.text.isEmpty) return;
    setState(() => busy = true);
    final r = await PhoneApi.call<String>('boxUnlock', {'pass': a.text}).catchError((_) => 'wrong');
    a.clear();
    if (!mounted) return;
    final s = asJson(await PhoneApi.call('boxStatus'));
    if (!mounted) return;
    final w = ((s['wait'] as num).toInt() / 1000).ceil();
    setState(() {
      busy = false;
      err = r == 'ok' ? null : w > 0 ? 'Too many tries. Wait ${w > 90 ? '${(w / 60).ceil()} minutes' : '$w seconds'}.' : 'Wrong password';
    });
    if (r == 'ok') _load();
  }

  /// Asks for the word DELETE, so it can't happen by a wrong tap.
  Future<void> _wipe() async {
    final w = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Delete the Secure Folder?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Every file inside is destroyed and can never come back. Then you can make a new folder with a new password.\n\nType DELETE to go on.'),
          const SizedBox(height: 10),
          TextField(controller: w, autocorrect: false, autofocus: true, decoration: glassInput('Type it here')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(x, w.text.trim() == 'DELETE'), child: const Text('Delete for good', style: TextStyle(color: AppColors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await PhoneApi.call('boxWipe');
      err = null;
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    _load();
  }

  /// A second password that opens another, empty folder, for when somebody forces you to open it.
  Future<void> _decoy() async {
    final off = st?['decoy'] == true, c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text(off ? 'Remove the fake password?' : 'Fake password'),
        content: off
            ? const Text('The fake folder and everything in it are deleted for good. Your real folder stays.')
            : Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('If somebody makes you open the Secure Folder, type this password. It opens another folder that is empty. Put a few harmless photos in it so it looks real.'),
                const SizedBox(height: 10),
                TextField(controller: c, obscureText: true, decoration: glassInput('Fake password, 6 or more')),
              ]),
        actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, true), child: Text(off ? 'Remove' : 'Make it'))],
      ),
    );
    if (ok != true || (!off && c.text.isEmpty)) return;
    try {
      await PhoneApi.call('boxDecoy', {'pass': off ? '' : c.text});
      if (mounted) toast(context, off ? 'Fake password removed' : 'Fake password is ready');
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    _load();
  }

  Future<void> _menu(String v) async {
    if (v == 'wipe') return _wipe();
    if (v == 'decoy') return _decoy();
    if (v == 'lock') {
      await PhoneApi.call('boxLock');
    } else if (v == 'bio') {
      if (st?['bio'] == true) {
        await PhoneApi.call('boxBioOff');
      } else {
        final ok = await PhoneApi.call<bool>('boxBio', {'on': true}) ?? false;
        if (mounted) toast(context, ok ? 'Fingerprint turned on' : 'Fingerprint was not turned on');
      }
    } else {
      final o = TextEditingController(), n = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('Change password'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: o, obscureText: true, decoration: glassInput('Password now')),
            const SizedBox(height: 10),
            TextField(controller: n, obscureText: true, decoration: glassInput('New password, 6 or more')),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Change'))],
        ),
      );
      if (ok != true) return;
      try {
        final r = await PhoneApi.call<String>('boxChange', {'old': o.text, 'pass': n.text});
        if (mounted) toast(context, r == 'ok' ? 'Password changed' : 'The old password is wrong');
      } catch (e) {
        if (mounted) toast(context, errText(e));
      }
    }
    _load();
  }

  Future<void> _add(String kind) => addToBox(context, kind).then((_) => _load());

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Secure Folder',
        subtitle: open ? 'Open. It locks when you leave Satas' : 'Encrypted, only inside Satas',
        back: true,
        onRefresh: _load,
        actions: [
          if (open)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: AppColors.text),
              onSelected: _menu,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'lock', child: Text('Lock now')),
                PopupMenuItem(value: 'bio', child: Text(st?['bio'] == true ? 'Turn fingerprint off' : 'Use fingerprint')),
                const PopupMenuItem(value: 'pass', child: Text('Change password')),
                if (st?['canDecoy'] == true) PopupMenuItem(value: 'decoy', child: Text(st?['decoy'] == true ? 'Remove fake password' : 'Make a fake password')),
                const PopupMenuItem(value: 'wipe', child: Text('Delete the folder')),
              ],
            ),
        ],
        children: st == null
            ? [const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))]
            : open
                ? _inside()
                : [_door(), _spaceCard()],
      );

  Widget _door() {
    final made = st?['exists'] == true;
    final wait = (st?['pending'] as num?)?.toInt() ?? 0;
    return Glass(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
      child: Column(children: [
        IconBadge(Icons.lock_rounded, AppColors.cyan, size: 72),
        const SizedBox(height: 16),
        Text(made ? 'Locked' : 'Make your Secure Folder', style: T.big.copyWith(fontSize: 24)),
        const SizedBox(height: 6),
        Text(
          made
              ? (wait > 0 ? '$wait hidden downloads will be encrypted when you open it' : 'Type your password to open it')
              : 'Choose a password just for this folder. If you forget it, or uninstall Satas, the files are gone for good: nobody can open them, not even Satas.${wait > 0 ? ' $wait hidden downloads go in first.' : ''}',
          style: T.sub,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 18),
        TextField(controller: a, obscureText: true, autocorrect: false, enableSuggestions: false, onSubmitted: (_) => made ? _unlock() : null, decoration: glassInput('Password', icon: Icons.key_rounded)),
        if (!made) ...[
          const SizedBox(height: 10),
          TextField(controller: b, obscureText: true, autocorrect: false, enableSuggestions: false, decoration: glassInput('Same password again', icon: Icons.key_rounded)),
        ],
        if (err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err!, style: T.sub.copyWith(color: AppColors.red), textAlign: TextAlign.center)),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: GlassButton(made ? 'Open' : 'Create', icon: made ? Icons.lock_open_rounded : Icons.add_moderator_rounded, busy: busy, expand: true, onPressed: made ? _unlock : _create)),
          if (made && st?['bio'] == true) ...[const SizedBox(width: 10), GlassButton('', icon: Icons.fingerprint_rounded, primary: false, onPressed: _bio)],
        ]),
        if (made) TextButton(onPressed: _wipe, child: const Text('Forgot the password?', style: T.small)),
      ]),
    );
  }

  List<Widget> _inside() {
    int n(String k) => files.where((f) => f['kind'] == k).length;
    int size(String k) => files.where((f) => f['kind'] == k).fold(0, (s, f) => s + (f['size'] as num).toInt());
    return [
      LayoutBuilder(builder: (_, c) {
        final w = (c.maxWidth - 12) / 2;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final e in _kinds.entries)
            SizedBox(
              width: e.key == 'app' ? c.maxWidth : w,
              child: Glass(
                tint: _color(e.key),
                onTap: () => SubPage.open(context, BoxListPage(kind: e.key)).then((_) => _load()),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    IconBadge(e.value.$2, _color(e.key), size: 42),
                    GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _add(e.key), child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.add_circle_rounded, size: 28, color: AppColors.sub))),
                  ]),
                  const SizedBox(height: 12),
                  Text(e.value.$1, style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(n(e.key) == 0 ? (e.key == 'app' ? 'App files you keep here' : 'Empty') : '${n(e.key)} · ${fmtBytes(size(e.key))}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ),
        ]);
      }),
      _spaceCard(),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.verified_user_rounded, AppColors.green, 'How it is protected'),
          const SizedBox(height: 10),
          const Text(
            'Files, names and previews are encrypted with AES-256. The key needs both your password and this phone\'s security hardware, so a copied file can\'t be opened anywhere else. '
            'After 5 wrong tries the wait gets longer each time. Screenshots are blocked here.\n\n'
            'What it can\'t stop: someone who knows your password, or a phone that is already hacked while the folder is open.',
            style: T.sub,
          ),
        ]),
      ),
    ];
  }

  Widget _spaceCard() {
    final ready = space['ready'] == true, can = space['can'] == true;
    return Glass(
      tint: AppColors.green,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.install_mobile_rounded, AppColors.green, 'App space', trailing: ready ? const Pill('Ready', AppColors.green) : null),
        const SizedBox(height: 10),
        Text(
          ready
              ? 'Apps installed here have their own data and accounts. They are hidden and stopped while the space is locked.'
              : can
                  ? 'A separate space on this phone for apps: a second WhatsApp, a private browser, anything. Apps there can\'t see your files or your other apps. Android shows a few setup screens first.'
                  : 'This phone does not allow a new app space now. Android permits only one: if Samsung Secure Folder, Dual Messenger or a work profile is on, it may be in the way.',
          style: T.sub,
        ),
        const SizedBox(height: 14),
        if (ready)
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton('Open', icon: Icons.lock_open_rounded, onPressed: () {
              PhoneApi.onExternal?.call();
              PhoneApi.call('spaceOpen');
            }),
            GlassButton('Copy an app in', icon: Icons.copy_all_rounded, primary: false, onPressed: _clone),
          ])
        else if (can)
          GlassButton('Set it up', icon: Icons.add_rounded, onPressed: () async {
            PhoneApi.onExternal?.call();
            try {
              await PhoneApi.call('spaceSetup');
            } catch (e) {
              if (mounted) toast(context, errText(e));
            }
            await Future<void>.delayed(const Duration(seconds: 2));
            _load();
          }),
      ]),
    );
  }

  Future<void> _clone() async {
    final apps = asJsonList((await PhoneApi.appLockGet())['all']);
    if (!mounted) return;
    final p = await glassSheet<String>(
      context,
      (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Text('Install an app you already have', style: T.num),
        const Text('Only the app is copied. It starts fresh, with no data or login.', style: T.sub),
        const SizedBox(height: 10),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final x in apps)
              ListTile(contentPadding: EdgeInsets.zero, leading: AppIcon(null, '${x['name']}', size: 36), title: Text('${x['name']}', style: T.body), onTap: () => Navigator.pop(c, '${x['pkg']}')),
          ]),
        ),
      ]),
    );
    if (p == null) return;
    PhoneApi.onExternal?.call();
    try {
      await PhoneApi.call('spaceClone', {'pkg': p});
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }
}

/// Asks "move or copy", opens the phone's file picker and encrypts what you choose.
Future<void> addToBox(BuildContext context, String kind) async {
  final move = await glassSheet<bool>(
    context,
    (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('Add ${_kinds[kind]!.$1.toLowerCase()}', style: T.num),
      const SizedBox(height: 12),
      GlassButton('Move in', icon: Icons.drive_file_move_rounded, expand: true, onPressed: () => Navigator.pop(c, true)),
      const SizedBox(height: 4),
      const Text('The original is deleted once the encrypted copy is checked.', style: T.small),
      const SizedBox(height: 14),
      GlassButton('Copy in', icon: Icons.copy_rounded, primary: false, expand: true, onPressed: () => Navigator.pop(c, false)),
      const SizedBox(height: 4),
      const Text('The original stays where it is, so others can still see it.', style: T.small),
    ]),
  );
  if (move == null) return;
  PhoneApi.onExternal?.call();
  Json? r;
  try {
    final x = await PhoneApi.call('boxPick', {'type': _kinds[kind]!.$3, 'move': move});
    if (x == null) return;
    r = asJson(x);
  } catch (e) {
    if (context.mounted) toast(context, errText(e));
    return;
  }
  if (!context.mounted) return;
  toast(context, [
    '${r['ok']} added',
    if ((r['bad'] as num) > 0) '${r['bad']} could not be read',
    if ((r['kept'] as num) > 0) '${r['kept']} originals could not be deleted, remove them yourself',
  ].join('. '));
}

class BoxListPage extends StatefulWidget {
  final String kind;
  const BoxListPage({super.key, required this.kind});
  @override
  State<BoxListPage> createState() => _BoxListPageState();
}

class _BoxListPageState extends State<BoxListPage> with WidgetsBindingObserver {
  List<Json>? l;
  final sel = <String>{};
  String? busy;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _t = Timer.periodic(const Duration(milliseconds: 700), (_) async {
      final s = asJson(await PhoneApi.call('boxStatus'));
      if (!mounted) return;
      if (s['busy'] != busy) {
        setState(() => busy = s['busy'] as String?);
        if (busy == null) _load();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _t?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final x = asJsonList(await PhoneApi.call('boxList')).where((f) => f['kind'] == widget.kind).toList();
      if (mounted) setState(() => l = x);
    } catch (_) {
      // it locked itself: go back to the password screen
      if (!mounted) return;
      final me = ModalRoute.of(context);
      if (me == null) return;
      final nav = Navigator.of(context);
      nav.popUntil((r) => r == me); // close an open photo or PDF
      nav.pop();
    }
  }

  Future<void> _out(List<String> ids) async {
    final yes = await _sure('Take out ${ids.length == 1 ? 'this file' : '${ids.length} files'}?', 'It goes to Download › Satas, where other apps can see it.', 'Take out');
    if (!yes) return;
    sel.clear();
    try {
      await PhoneApi.call('boxOut', {'ids': ids});
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    _load();
  }

  Future<void> _del(List<String> ids) async {
    final yes = await _sure('Delete ${ids.length == 1 ? 'this file' : '${ids.length} files'}?', 'There is no trash here. This can\'t be undone.', 'Delete');
    if (!yes) return;
    sel.clear();
    await PhoneApi.call('boxDelete', {'ids': ids});
    _load();
  }

  Future<bool> _sure(String t, String s, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(t), content: Text(s), actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ]),
      ) ??
      false;

  Future<void> _open(Json f) async {
    final id = '${f['id']}';
    switch (f['kind']) {
      case 'video' || 'audio':
        PhoneApi.onExternal?.call();
        await PhoneApi.call('boxPlay', {'id': id});
      case 'photo':
        final photos = l!;
        await Navigator.of(context).push(PageRouteBuilder<void>(
          transitionsBuilder: (_, an, _, ch) => FadeTransition(opacity: an, child: ch),
          pageBuilder: (_, _, _) => _Photos(photos, photos.indexOf(f)),
        ));
      case 'app':
        PhoneApi.onExternal?.call();
        try {
          final ok = await PhoneApi.call<bool>('spaceInstall', {'id': id}) ?? false;
          if (!ok && mounted) toast(context, 'Set up the app space first');
        } catch (e) {
          if (mounted) toast(context, errText(e));
        }
      default:
        final n = '${f['name']}'.toLowerCase();
        if (n.endsWith('.pdf')) {
          await SubPage.open(context, _PdfPage(id, '${f['name']}'));
        } else if (RegExp(r'\.(txt|md|csv|json|log|xml|html|srt|conf|ini)$').hasMatch(n)) {
          try {
            final t = await PhoneApi.call<String>('boxText', {'id': id}) ?? '';
            if (mounted) await glassSheet<void>(context, (_) => SingleChildScrollView(child: SelectableText(t, style: T.body)));
          } catch (e) {
            if (mounted) toast(context, errText(e));
          }
        } else {
          toast(context, 'Satas can\'t show this type. Take it out to open it in another app.');
        }
    }
  }

  void _pick(String id) => setState(() => sel.contains(id) ? sel.remove(id) : sel.add(id));

  @override
  Widget build(BuildContext context) {
    final k = _kinds[widget.kind]!;
    final x = l;
    final grid = widget.kind == 'photo' || widget.kind == 'video';
    return GlassPage(
      title: sel.isEmpty ? k.$1 : '${sel.length} selected',
      subtitle: sel.isEmpty ? 'Hold to select' : null,
      back: true,
      onRefresh: _load,
      actions: sel.isEmpty
          ? [IconButton(icon: const Icon(Icons.add_rounded, color: AppColors.text), onPressed: () => addToBox(context, widget.kind).then((_) => _load()))]
          : [
              IconButton(tooltip: 'Take out', icon: const Icon(Icons.logout_rounded, color: AppColors.text), onPressed: () => _out(sel.toList())),
              IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_rounded, color: AppColors.red), onPressed: () => _del(sel.toList())),
              IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close_rounded, color: AppColors.text), onPressed: () => setState(sel.clear)),
            ],
      children: [
        if (busy != null) Glass(child: Row(children: [const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)), const SizedBox(width: 12), Text(busy!, style: T.body)])),
        if (x == null)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
        else if (x.isEmpty)
          EmptyHint(k.$2, 'Nothing here yet', widget.kind == 'app' ? 'Keep .apk files here and install them into the app space.' : 'Add files and they are encrypted at once.',
              action: GlassButton('Add', icon: Icons.add_rounded, onPressed: () => addToBox(context, widget.kind).then((_) => _load())))
        else if (grid)
          GridView.count(
            crossAxisCount: 3,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final f in x)
                GestureDetector(
                  onTap: () => sel.isEmpty ? _open(f) : _pick('${f['id']}'),
                  onLongPress: () => _pick('${f['id']}'),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(rad(14)),
                    child: Stack(fit: StackFit.expand, children: [
                      _Thumb('${f['id']}', key: ValueKey(f['id'])),
                      if (widget.kind == 'video') const Center(child: Icon(Icons.play_circle_fill_rounded, size: 34, color: Colors.white70)),
                      if (sel.contains(f['id'])) ColoredBox(color: AppColors.cyan.withValues(alpha: 0.45), child: const Icon(Icons.check_circle_rounded, color: Colors.white)),
                    ]),
                  ),
                ),
            ],
          )
        else
          for (final f in x)
            Glass(
              tint: sel.contains(f['id']) ? AppColors.cyan : null,
              padding: const EdgeInsets.fromLTRB(14, 8, 2, 8),
              onTap: () => sel.isEmpty ? _open(f) : _pick('${f['id']}'),
              child: Row(children: [
                IconBadge(k.$2, _color(widget.kind)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${f['name']}', style: T.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    Text(fmtBytes((f['size'] as num).toInt()), style: T.small),
                  ]),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, color: AppColors.sub),
                  onSelected: (v) => switch (v) { 'sel' => _pick('${f['id']}'), 'out' => _out(['${f['id']}']), _ => _del(['${f['id']}']) },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'sel', child: Text('Select')),
                    PopupMenuItem(value: 'out', child: Text('Take out')),
                    PopupMenuItem(value: 'del', child: Text('Delete')),
                  ],
                ),
              ]),
            ),
      ],
    );
  }
}

class _Thumb extends StatefulWidget {
  final String id;
  const _Thumb(this.id, {super.key});
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late final f = PhoneApi.call<Uint8List>('boxThumb', {'id': widget.id});
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: f,
        builder: (_, s) => s.data == null
            ? ColoredBox(color: Colors.white.withValues(alpha: 0.06), child: const Icon(Icons.image_rounded, color: AppColors.faint))
            : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 320),
      );
}

class _Photos extends StatelessWidget {
  final List<Json> l;
  final int at;
  const _Photos(this.l, this.at);
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white),
        extendBodyBehindAppBar: true,
        body: PageView.builder(
          controller: PageController(initialPage: at),
          itemCount: l.length,
          itemBuilder: (_, i) => _Full('boxImage', {'id': l[i]['id']}, key: ValueKey(l[i]['id'])),
        ),
      );
}

class _Full extends StatefulWidget {
  final String method;
  final Json args;
  const _Full(this.method, this.args, {super.key});
  @override
  State<_Full> createState() => _FullState();
}

class _FullState extends State<_Full> {
  late final f = PhoneApi.call<Uint8List>(widget.method, widget.args);
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: f,
        builder: (_, s) => s.hasError
            ? Center(child: Text(errText(s.error!), style: T.sub))
            : s.data == null
                ? const Center(child: CircularProgressIndicator())
                : InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(s.data!))),
      );
}

class _PdfPage extends StatefulWidget {
  final String id, name;
  const _PdfPage(this.id, this.name);
  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  int page = 0, pages = 1;
  Uint8List? img;
  String? err;

  @override
  void initState() {
    super.initState();
    _go(0);
  }

  Future<void> _go(int p) async {
    if (p < 0 || p >= pages) return;
    try {
      final r = asJson(await PhoneApi.call('boxPdf', {'id': widget.id, 'page': p}));
      if (mounted) {
        setState(() {
          page = p;
          pages = r['pages'] as int;
          img = r['image'] as Uint8List;
        });
      }
    } catch (e) {
      if (mounted) setState(() => err = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) => GlassPage(
        title: widget.name,
        subtitle: 'Page ${page + 1} of $pages',
        back: true,
        children: [
          if (err != null) Text(err!, style: T.sub),
          if (img == null && err == null) const Center(child: CircularProgressIndicator()),
          if (img != null) InteractiveViewer(maxScale: 5, child: Image.memory(img!, gaplessPlayback: true)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            GlassButton('Back', icon: Icons.chevron_left_rounded, primary: false, onPressed: page == 0 ? null : () => _go(page - 1)),
            GlassButton('Next', icon: Icons.chevron_right_rounded, onPressed: page >= pages - 1 ? null : () => _go(page + 1)),
          ]),
        ],
      );
}
