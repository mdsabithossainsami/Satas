import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core/api.dart' show errText;
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'tools/common.dart' show niceDate;
import '../win/backup.dart';
import '../win/ps.dart' show openThing;
import '../win/sevenzip.dart';
import 'files_tools_page.dart' show PwField;

/// Everything Satas saved, in one locked file: set it up once, after that it is one click (or no click at all).
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final pw = TextEditingController(), pw2 = TextEditingController();
  late String dir = Backup.folder ?? Backup.suggested;
  late bool setup = !Backup.hasPassword || Backup.folder == null;
  bool auto = Backup.auto || !Backup.hasPassword;
  bool busy = false;
  String? say, msg, err;

  @override
  void dispose() {
    pw.dispose();
    pw2.dispose();
    super.dispose();
  }

  Future<bool> _seven() async {
    if (SevenZip.ready) return true;
    setState(() => say = 'Getting 7-Zip once (free, 2 MB, from its official page)…');
    await SevenZip.install((s) => mounted ? setState(() => say = s) : null);
    return SevenZip.ready;
  }

  Future<void> _work(Future<void> Function() go) async {
    setState(() {
      busy = true;
      msg = err = null;
    });
    try {
      if (await _seven()) await go();
    } catch (e) {
      err = errText(e);
    }
    if (mounted) {
      setState(() {
        busy = false;
        say = null;
      });
    }
  }

  Future<void> _now() => _work(() async {
        setState(() => say = 'Packing and checking the backup…');
        final (file, e) = await Backup.make();
        err = e;
        msg = file == null ? null : 'Saved and checked: ${file.split('/').last} (${fmtBytes(File(file).lengthSync())})';
      });

  Future<void> _save() async {
    if (pw.text.length < 6) return setState(() => err = 'The password needs 6 characters or more.');
    if (pw.text != pw2.text) return setState(() => err = 'The two passwords are different.');
    Backup.setUp(dir: dir, password: pw.text, auto: auto);
    pw.clear();
    pw2.clear();
    setState(() => setup = false);
    await _now();
  }

  Future<void> _restore() async {
    final f = await openFile(initialDirectory: Directory(dir).existsSync() ? dir : null, acceptedTypeGroups: [const XTypeGroup(label: 'Satas backup', extensions: ['7z'])]);
    if (f == null || !mounted) return;
    final c = TextEditingController();
    String? wrong;
    while (mounted) {
      // The file stays chosen: after a wrong password only the password is asked again.
      final ok = await showDialog<bool>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(f.name, style: T.title),
              const SizedBox(height: 6),
              const Text('Satas goes back to how it was then. What you have now is copied to its own folder first, so nothing is lost.', style: T.sub),
              const SizedBox(height: 14),
              PwField(c, 'The backup\'s password'),
              if (wrong != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(wrong!, style: T.sub.copyWith(color: AppColors.red))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Restore')),
          ],
        ),
      );
      if (ok != true) break;
      await _work(() async {
        setState(() => say = 'Opening the backup…');
        final (safe, e) = await Backup.restore(f.path, c.text);
        wrong = e;
        msg = e == null ? 'Restored. Close Satas and open it again to see everything. Your earlier data is in $safe' : null;
      });
      if (wrong == null) break;
    }
    c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final last = Backup.last;
    return GlassPage(title: 'Backup', subtitle: 'Everything Satas saved, in one locked file', back: true, children: [
      if (setup)
        Glass(
          tint: AppColors.green,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const CardHeader(Icons.backup_rounded, AppColors.green, 'Set it up once', subtitle: 'After this it is one click, or it goes by itself'),
            const SizedBox(height: 16),
            const Text('1.  Where to keep it', style: T.title),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(dir, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 10),
              GlassButton('Change', icon: Icons.folder_open_rounded, primary: false, onPressed: () async {
                final d = await getDirectoryPath();
                if (d != null) setState(() => dir = d);
              }),
            ]),
            const SizedBox(height: 16),
            const Text('2.  A password for the file', style: T.title),
            const SizedBox(height: 8),
            Row(children: [Expanded(child: PwField(pw, 'Password (6+ characters)')), const SizedBox(width: 10), Expanded(child: PwField(pw2, 'Type it again'))]),
            const SizedBox(height: 6),
            const Text('Write it down: without it nobody can open the backup, not even you.', style: T.small),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: auto,
              onChanged: (v) => setState(() => auto = v),
              title: const Text('3.  Do it by itself every week', style: T.title),
              subtitle: const Text('Keeps the newest 5. The password stays in Satas\'s settings, locked to this account.', style: T.small),
            ),
            const SizedBox(height: 12),
            Row(children: [
              GlassButton('Save and back up now', icon: Icons.check_rounded, busy: busy, onPressed: _save),
              if (Backup.hasPassword) ...[const SizedBox(width: 10), GlassButton('Cancel', primary: false, onPressed: () => setState(() => setup = false))],
            ]),
          ]),
        )
      else
        Glass(
          tint: AppColors.green,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.backup_rounded, AppColors.green, last == null ? 'No backup yet' : 'Last backup ${niceDate(last)}, ${fmtTime(last)}', subtitle: dir),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              GlassButton('Back up now', icon: Icons.save_rounded, busy: busy, onPressed: _now),
              GlassButton('Open folder', icon: Icons.folder_open_rounded, primary: false, onPressed: () {
                Directory(dir).createSync(recursive: true);
                openThing(dir);
              }),
              GlassButton('Change folder or password', icon: Icons.edit_rounded, primary: false, onPressed: () => setState(() => setup = true)),
            ]),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: Backup.auto,
              onChanged: (v) => setState(() => Backup.setAuto(v)),
              title: const Text('Back up by itself every week', style: T.title),
              subtitle: Text(Backup.lastError == null ? 'In the background, keeps the newest 5' : 'The last try did not work: ${Backup.lastError}', style: T.small.copyWith(color: Backup.lastError == null ? null : AppColors.red)),
            ),
          ]),
        ),
      Glass(
        child: Row(children: [
          const Expanded(child: CardHeader(Icons.restore_rounded, AppColors.amber, 'Restore a backup', subtitle: 'Pick the .7z file, type its password. Older Satas backups work too.')),
          const SizedBox(width: 12),
          GlassButton('Pick a backup', icon: Icons.folder_open_rounded, primary: false, busy: busy, onPressed: _restore),
        ]),
      ),
      if (say != null) Glass(child: Text(say!, style: T.title)),
      if (msg != null || err != null) Glass(tint: err != null ? AppColors.red : AppColors.green, child: Text(err ?? msg!, style: T.title)),
      const Text('In it: settings, tasks, notes, the password vault, links, screen time, clicks, battery and disk history, Cyber Lab and share history. Downloaded tools are left out; Satas gets them again.', style: T.small),
    ]);
  }
}
