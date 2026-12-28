// "Clear CPU": the programs in the background that keep the processor busy have to wait their turn. Nothing is
// closed. What was changed is remembered, so "Put back" also works after Satas was closed in between.
//
// Linux lets every account make its own programs wait ("nice"), but only the administrator may take that back. So
// putting them back asks for the password; closing such an app and opening it again does the same without one.
import '../core/store.dart';
import 'elevate.dart';
import 'live.dart';
import 'ps.dart' as ps;
import 'sysinfo.dart';
import 'windows.dart';

/// How much of the whole processor makes an app "heavy" (shown in red).
bool heavyCpu(double percent) => percent >= 15;

bool isSatas(AppUse a) => const {'satas', 'satas-recorder'}.contains(a.exe.toLowerCase());

class Calm {
  static const _key = 'cpu_calm';

  /// The place in the queue Satas gives. An odd number, so that threads an app put there itself (10) are not mixed up.
  static const nice = 11;

  /// process key -> the number it had
  static Map<String, int> _saved() => {
        for (final e in ((Store.jsonOf(_key) as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt(),
      };

  /// How many processes still wait their turn because of us.
  static int get count {
    final s = _saved();
    if (s.isEmpty) return 0;
    return readProcs().where((p) => s.containsKey(p.key) && p.basePriority == nice).length;
  }

  /// Which of [apps] would be slowed: busy, not part of Linux, not Satas, not the app used last. When this desktop does
  /// not tell which one that was ([lastUsed] is null), every app with a window is left alone.
  static List<AppUse> candidates(List<AppUse> apps, int? lastUsed) => [
        for (final a in apps)
          if (a.busy >= 1 && !a.partOfWindows && !isSatas(a) && (lastUsed == null ? a.windows == 0 && Windows.canSeeFront : !a.procs.any((p) => p.id == lastUsed))) a,
      ];

  static Map<int, int> _threads(Iterable<int> ids) => {
        for (final l in readThreads(ids.toSet()).values)
          for (final t in l) t.tid: t.priority,
      };

  /// Returns the names of the apps that were calmed.
  static Future<List<String>> run(List<AppUse> apps) async => slow(candidates(apps, await Windows.lastUsed()));

  static Future<List<String>> slow(List<AppUse> apps) async {
    final saved = _saved(), alive = {for (final p in readProcs()) p.key};
    saved.removeWhere((k, _) => !alive.contains(k));
    final names = <String>[];
    for (final a in apps) {
      final had = <String, int>{};
      final tids = <int>[];
      for (final p in a.procs) {
        if (p.basePriority >= nice || isCritical(p) || !isSame(p)) continue; // it already waits
        final t = _threads([p.id]);
        // threads the app gave a place of their own (sound, for example) keep it
        tids.addAll([for (final e in t.entries) if (e.value == p.basePriority) e.key]);
        had[p.key] = p.basePriority;
      }
      if (tids.isEmpty) continue;
      await ps.run('renice', ['-n', '$nice', '-p', for (final t in tids) '$t']);
      final now = {for (final p in readProcs()) p.key: p.basePriority};
      had.removeWhere((k, _) => now[k] != nice); // Linux said no: another account's program
      if (had.isEmpty) continue;
      had.forEach((k, v) => saved[k] ??= v);
      names.add(a.name);
    }
    Store.setJson(_key, saved.isEmpty ? null : saved);
    return names;
  }

  /// Everything back to how it was, with one question for the password. Returns how many processes, or what went wrong.
  static Future<(int, String?)> undo() async {
    final saved = _saved();
    final mine = [for (final p in readProcs()) if (saved.containsKey(p.key) && p.basePriority == nice) p];
    if (mine.isEmpty) {
      Store.setJson(_key, null);
      return (0, null);
    }
    final to = <int, List<int>>{}; // the old number -> threads
    for (final p in mine) {
      for (final e in _threads([p.id]).entries) {
        if (e.value == nice) (to[saved[p.key]!] ??= []).add(e.key);
      }
    }
    // a thread that ended in the meantime must not make it look like a failure
    final (ok, text) = await runAdmin('${[for (final e in to.entries) 'renice -n ${e.key} -p ${e.value.join(' ')} >/dev/null 2>&1'].join('\n')}\nexit 0');
    if (!ok) return (0, text);
    final left = {for (final p in readProcs()) if (p.basePriority == nice) p.key};
    saved.removeWhere((k, _) => !left.contains(k));
    Store.setJson(_key, saved.isEmpty ? null : saved);
    return (mine.where((p) => !left.contains(p.key)).length, null);
  }
}
