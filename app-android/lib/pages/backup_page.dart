import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart';

/// Save everything to one password-locked file, and bring it back after a reinstall or on a new phone.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool busy = false;
  String? lastName;

  String _err(Object e) => e is PlatformException ? (e.message ?? 'Something went wrong') : '$e';

  /// Asks for the backup password. [twice] = make a new one (typed two times).
  Future<String?> _askPassword({required bool twice}) async {
    final a = TextEditingController(), b = TextEditingController();
    var hide = true;
    String? error;
    return glassSheet<String>(context, (ctx) => StatefulBuilder(builder: (ctx, setS) {
          Widget field(TextEditingController c, String hint) => TextField(
                controller: c,
                obscureText: hide,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                style: T.body,
                decoration: glassInput(hint, icon: Icons.key_rounded).copyWith(
                  suffixIcon: IconButton(
                    onPressed: () => setS(() => hide = !hide),
                    icon: Icon(hide ? Icons.visibility_rounded : Icons.visibility_off_rounded, color: AppColors.sub, size: 20),
                  ),
                ),
              );
          return SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(twice ? 'Lock the backup' : 'Backup password', style: T.big.copyWith(fontSize: 22)),
              const SizedBox(height: 6),
              Text(
                  twice
                      ? 'Choose a password for this file. You need it to restore. If you forget it, the backup can\'t be opened by anyone, not even you.'
                      : 'Type the password you chose when you made this backup.',
                  style: T.small),
              const SizedBox(height: 14),
              field(a, 'Password (at least 6 characters)'),
              if (twice) ...[const SizedBox(height: 10), field(b, 'Type it again')],
              if (error != null) ...[const SizedBox(height: 8), Text(error!, style: T.small.copyWith(color: AppColors.red))],
              const SizedBox(height: 14),
              GlassButton(twice ? 'Make backup' : 'Restore', icon: Icons.check_rounded, onPressed: () {
                if (a.text.length < 6) return setS(() => error = 'Use at least 6 characters');
                if (twice && a.text != b.text) return setS(() => error = 'The two passwords are not the same');
                Navigator.pop(ctx, a.text);
              }),
            ]),
          );
        }));
  }

  Future<void> _export() async {
    final pw = await _askPassword(twice: true);
    if (pw == null || !mounted) return;
    setState(() => busy = true);
    try {
      final r = await PhoneApi.backupExport(pw);
      if (!mounted) return;
      setState(() => lastName = '${r['name']}');
      toast(context, 'Backup saved in Download/Satas');
    } catch (e) {
      if (mounted) toast(context, 'Backup failed: ${_err(e)}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _restore() async {
    final uri = await PhoneApi.pickBackup();
    if (uri == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: const Text('Your saved notes, plans, budget, health logs, settings and recorded history will be replaced by the ones in the backup. '
            'Satas restarts when it is done.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    while (mounted) {
      final pw = await _askPassword(twice: false);
      if (pw == null || !mounted) return;
      setState(() => busy = true);
      try {
        final r = await PhoneApi.backupRestore(uri, pw);
        if (!mounted) return;
        final made = DateTime.fromMillisecondsSinceEpoch((r['created'] as num?)?.toInt() ?? 0);
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('Restored'),
            content: Text('Brought back ${r['prefs']} saved items and ${r['files']} history files from the backup made ${niceDate(made, year: true)}. '
                'Satas will now restart.'),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Restart'))],
          ),
        );
        await PhoneApi.restartApp();
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() => busy = false);
        toast(context, _err(e));
        // wrong password: ask again
        if (!_err(e).startsWith('Wrong password')) return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Backup',
      subtitle: 'Keep your data when you reinstall or change phone',
      back: true,
      children: [
        Glass(
          tint: AppColors.cyan,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const CardHeader(Icons.inventory_2_rounded, AppColors.green, 'What goes in the file'),
            const SizedBox(height: 10),
            for (final (icon, text) in const [
              (Icons.edit_note_rounded, 'Notes, plans, events, memories'),
              (Icons.account_balance_wallet_rounded, 'Budget, data pack and limits'),
              (Icons.favorite_rounded, 'Weight, food, gym, medicines, health info'),
              (Icons.history_rounded, 'Battery, screen time, data, music and Wi-Fi history'),
              (Icons.palette_rounded, 'Profile, look and settings'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [Icon(icon, size: 18, color: AppColors.sub), const SizedBox(width: 10), Expanded(child: Text(text, style: T.body))]),
              ),
          ]),
        ),
        Glass(
          tint: AppColors.green,
          child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.lock_rounded, color: AppColors.green),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'The file is locked with AES-256 and a password only you know. It stays on this phone (Download/Satas) until you copy it '
                'somewhere yourself. Your app-lock PIN, trusted devices and LocalSend identity are never put in it.',
                style: T.sub,
              ),
            ),
          ]),
        ),
        GlassButton('Make a backup', icon: Icons.upload_file_rounded, busy: busy, expand: true, onPressed: busy ? null : _export),
        if (lastName != null)
          Glass(
            onTap: PhoneApi.openDownloads,
            child: Row(children: [
              const IconBadge(Icons.check_circle_rounded, AppColors.green, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Saved', style: T.title),
                  Text('Download/Satas/$lastName', style: T.small),
                  Text('Copy it to a computer, pen drive or cloud you trust before you uninstall.', style: T.small),
                ]),
              ),
              Icon(Icons.folder_open_rounded, color: AppColors.sub),
            ]),
          ),
        GlassButton('Restore from a backup', icon: Icons.restore_rounded, primary: false, expand: true, onPressed: busy ? null : _restore),
        Text('Tip: make a new backup before uninstalling Satas. Android deletes the app\'s data when it is uninstalled.', style: T.small),
      ],
    );
  }
}
