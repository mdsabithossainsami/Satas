import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import '../win/self_update.dart';
import '../win/ytdlp.dart';

/// Satas itself: which version this is, whether there is a newer one, and the button that brings it.
class SelfUpdateCard extends StatefulWidget {
  const SelfUpdateCard({super.key});
  @override
  State<SelfUpdateCard> createState() => _SelfUpdateCardState();
}

class _SelfUpdateCardState extends State<SelfUpdateCard> {
  // kept while Satas is open, so that another visit to the page does not forget it
  static NewSatas? _next;
  static bool _asked = false, _done = false, _busy = false;
  static String? _say, _err;

  void _set(void Function() f) => mounted ? setState(f) : f();

  @override
  void initState() {
    super.initState();
    if (!_asked && !_busy && !_done) _check();
  }

  Future<void> _check() async {
    _set(() {
      _busy = true;
      _err = null;
      _say = SelfUpdate.online ? 'Asking GitHub…' : null;
    });
    try {
      if (SelfUpdate.online) {
        _next = await SelfUpdate.check();
      } else {
        final l = SelfUpdate.nearby();
        _next = l.isEmpty ? null : (await SelfUpdate.look(l.first)).$1;
      }
      _asked = true;
    } catch (e) {
      _err = '$e'.replaceFirst('Exception: ', '');
    }
    _set(() {
      _busy = false;
      _say = null;
    });
  }

  Future<void> _choose() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Satas', extensions: ['deb', 'AppImage', 'gz']), XTypeGroup(label: 'All files')]);
    if (f == null) return;
    _set(() => _err = null);
    final (n, why) = await SelfUpdate.look(f.path);
    if (n == null) return _set(() => _err = why);
    if (!mounted) return;
    final c = SelfUpdate.compare(n.version, SelfUpdate.version);
    final yes = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text('Install Satas ${n.version}?'),
        content: SizedBox(
          width: 420,
          child: Text('${c > 0 ? 'It is newer than this one (${SelfUpdate.version}).' : c == 0 ? 'It is the same version as this one.' : 'It is OLDER than this one (${SelfUpdate.version}).'} '
              'Only choose a file from a place you trust: Satas cannot tell who made it. Your data stays as it is.'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Install'))],
      ),
    );
    if (yes == true) _install(n);
  }

  Future<void> _install(NewSatas n) async {
    if (_busy) return;
    _set(() {
      _busy = true;
      _err = null;
      _say = 'Starting…';
    });
    final e = await SelfUpdate.install(n, (s) => _set(() => _say = s));
    _set(() {
      _busy = false;
      _say = null;
      _err = e;
      if (e == null) {
        _done = true;
        _next = n;
      }
    });
  }

  Future<void> _restart() async {
    final loading = DlManager.i.active;
    if (loading > 0) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('Restart now?'),
          content: Text('$loading download${loading == 1 ? ' is' : 's are'} still running and would stop.'),
          actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Later')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Restart'))],
        ),
      );
      if (yes != true) return;
    }
    if (!await SelfUpdate.restart()) _set(() => _err = 'Close Satas and open it again to use the new one.');
  }

  @override
  Widget build(BuildContext context) {
    final n = _next, v = SelfUpdate.version;
    final sub = _done
        ? 'Satas ${n!.version} is in place. It opens with the next start.'
        : _busy
            ? _say ?? 'Looking…'
            : n != null
                ? 'Satas ${n.version} is here${n.size > 0 ? ' (${fmtBytes(n.size)})' : ''}${n.file.isEmpty ? '' : ', in ${n.file}'}'
                : SelfUpdate.online
                    ? (_asked ? 'This is the newest one' : 'Not checked yet')
                    : 'Your own version. Put a newer file in Downloads or choose it here';
    return Glass(
      tint: _done || n == null ? null : AppColors.cyan,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardHeader(Icons.auto_awesome_rounded, _done ? AppColors.green : AppColors.cyan, 'Satas${v.isEmpty ? '' : ' $v'}', subtitle: sub),
        if (_busy) ...[const SizedBox(height: 12), const LinearProgressIndicator()],
        if (_err != null) ...[const SizedBox(height: 10), Text(_err!, style: T.sub.copyWith(color: AppColors.red))],
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (_done)
            GlassButton('Restart Satas', icon: Icons.restart_alt_rounded, onPressed: _restart)
          else ...[
            if (n != null) GlassButton('Update to ${n.version}', icon: Icons.system_update_alt_rounded, busy: _busy, onPressed: _busy ? null : () => _install(n)),
            GlassButton('Check again', icon: Icons.refresh_rounded, primary: false, onPressed: _busy ? null : _check),
            if (SelfUpdate.kind != Kind.other) GlassButton('Update from a file', icon: Icons.folder_open_rounded, primary: false, onPressed: _busy ? null : _choose),
            if (n != null && n.page.isNotEmpty) GlassButton('What is new', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink(n.page)),
          ],
        ]),
        const SizedBox(height: 10),
        Text(
            '${SelfUpdate.online ? 'It comes from the GitHub page of Satas and is checked before it is used.' : 'This version is not on GitHub.'} Installed as ${SelfUpdate.kindText}. Your data stays as it is.',
            style: T.small),
      ]),
    );
  }
}
