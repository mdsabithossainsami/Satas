// One encrypted file with everything Satas saved. Made by hand, or by itself once a week.
import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/store.dart';
import 'sevenzip.dart';

class Backup {
  static const _folders = ['usage', 'cyber', 'datause', 'transfers'];
  static const _files = ['disks.json'];
  static const _keepOut = {'backup_pw', 'backup_dir', 'backup_auto', 'backup_last', 'backup_error'}; // this Mac's own backup settings

  static String? get folder => Store.get('backup_dir');
  static bool get auto => Store.flagOf('backup_auto');
  static bool get hasPassword => (Store.get('backup_pw') ?? '').isNotEmpty;
  static DateTime? get last => DateTime.tryParse(Store.get('backup_last') ?? '');
  static String? get lastError => Store.get('backup_error');

  static String get suggested => '$documentsDir/Satas backups';

  /// Where to save, the password, and whether it goes on by itself. The password stays in the settings file,
  /// which only this account can open.
  static void setUp({required String dir, required String password, required bool auto}) {
    Store.put('backup_dir', dir);
    Store.put('backup_pw', password);
    Store.put('backup_auto', auto ? '1' : '0');
  }

  static void setAuto(bool v) => Store.put('backup_auto', v ? '1' : '0');

  static void forget() {
    for (final k in _keepOut) {
      Store.put(k, null);
    }
  }

  static String _stamp() {
    final n = DateTime.now();
    String t(int v) => '$v'.padLeft(2, '0');
    return '${n.year}-${t(n.month)}-${t(n.day)} ${t(n.hour)}${t(n.minute)}${t(n.second)}';
  }

  /// Makes a backup in [dir]. Returns (the file, null) or (null, what went wrong).
  static Future<(String?, String?)> make({String? dir, String? password, bool byItself = false}) async {
    final to = Directory(dir ?? folder ?? suggested), pw = password ?? Store.get('backup_pw') ?? '';
    if (pw.length < 6) return (null, 'The password needs 6 characters or more.');
    if (!SevenZip.ready) return (null, '7-Zip is not there yet.');
    final tmp = Directory('${dataDir.path}/backup_tmp_$pid');
    final out = '${to.path}/Satas ${byItself ? 'auto ' : ''}backup ${_stamp()}.7z';
    try {
      to.createSync(recursive: true);
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      tmp.createSync(recursive: true);
      final s = Store.all()..removeWhere((k, _) => _keepOut.contains(k));
      final json = File('${tmp.path}/settings.json')..writeAsStringSync(jsonEncode(s));
      final e = await SevenZip.make(
          out,
          [
            json.path,
            for (final f in _files)
              if (File('${dataDir.path}/$f').existsSync()) '${dataDir.path}/$f',
            for (final f in _folders)
              if (Directory('${dataDir.path}/$f').existsSync()) '${dataDir.path}/$f',
          ],
          password: pw,
          seven: true);
      if (e != null) {
        if (File(out).existsSync()) File(out).deleteSync(); // half made
        return (null, e);
      }
      final bad = await SevenZip.test(out, pw); // can it really be opened again?
      if (bad != null) return (null, 'The backup was made but could not be opened again: $bad');
      Store.put('backup_last', DateTime.now().toIso8601String());
      Store.put('backup_error', null);
      return (out, null);
    } catch (e) {
      return (null, '$e');
    } finally {
      try {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// Is the folder on a drive that is not here now? Drives that come and go live in /run/media, /media or /mnt.
  static bool _away(String dir) {
    if (Directory(dir).existsSync()) return false;
    final p = dir.split('/');
    final n = dir.startsWith('/run/media/') ? 5 : (dir.startsWith('/media/') ? 4 : (dir.startsWith('/mnt/') ? 3 : 0));
    return n > 0 && !Directory(p.take(n).join('/')).existsSync();
  }

  /// Called by the recorder now and then: a week since the last one? Then make one, and keep the newest 5.
  static Future<void> autoRun() async {
    if (!auto || !hasPassword || folder == null) return;
    final l = last;
    if (l != null && DateTime.now().difference(l).inDays < 7) return;
    if (!SevenZip.ready) return;
    if (_away(folder!)) return; // the drive is not plugged in: try again later
    final (_, e) = await make(byItself: true);
    if (e != null) return Store.put('backup_error', e);
    final mine = [
      for (final f in Directory(folder!).listSync().whereType<File>())
        if (RegExp(r'Satas auto backup \d{4}-\d\d-\d\d \d{6}\.7z$').hasMatch(f.path)) f,
    ]..sort((a, b) => b.path.compareTo(a.path));
    for (final f in mine.skip(5)) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }

  /// Puts a backup back. What is there now is first copied to a folder of its own, so nothing can be lost.
  /// Returns (where that copy is, null) or (null, what went wrong).
  static Future<(String?, String?)> restore(String file, String password) async {
    final tmp = Directory('${dataDir.path}/restore_tmp_$pid');
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      final e = await SevenZip.extract(file, tmp.path, password: password);
      if (e != null) return (null, e);
      final f = File('${tmp.path}/settings.json');
      if (!f.existsSync()) return (null, 'This is not a Satas backup.');
      final Map<String, String> m;
      try {
        m = (jsonDecode(f.readAsStringSync()) as Map).map((k, v) => MapEntry('$k', '$v'));
      } catch (_) {
        return (null, 'This is not a Satas backup.');
      }
      final safe = Directory('${dataDir.path}/before_restore ${_stamp()}')..createSync();
      for (final n in ['settings.bin', ..._files]) {
        final x = File('${dataDir.path}/$n');
        if (x.existsSync()) x.copySync('${safe.path}/$n');
      }
      for (final n in _folders) {
        copyFolder(Directory('${dataDir.path}/$n'), Directory('${safe.path}/$n'));
      }
      final own = Store.all()..removeWhere((k, _) => !_keepOut.contains(k));
      Store.replaceAll({...m, ...own});
      for (final n in _files) {
        final x = File('${tmp.path}/$n');
        if (x.existsSync()) x.copySync('${dataDir.path}/$n');
      }
      for (final n in _folders) {
        copyFolder(Directory('${tmp.path}/$n'), Directory('${dataDir.path}/$n'));
      }
      return (safe.path, null);
    } catch (e) {
      return (null, '$e');
    } finally {
      try {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// Copies all but the small on/off and lock files, which belong to the moment.
  static void copyFolder(Directory from, Directory to) {
    if (!from.existsSync()) return;
    to.createSync(recursive: true);
    for (final e in from.listSync()) {
      final n = e.path.split('/').last;
      if (e is Directory) copyFolder(e, Directory('${to.path}/$n'));
      if (e is File && !n.startsWith('.') && !n.endsWith('.tmp') && !n.endsWith('.lock')) e.copySync('${to.path}/$n');
    }
  }
}
