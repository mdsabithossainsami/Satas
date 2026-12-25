// Keeps up to date: the free open-source tools Satas downloads for you, the built-in link lists, and (through
// Windows' own winget) the apps installed on this PC. Versions come from the tools' official GitHub releases.

import '../core/fmhy.dart';
import '../core/store.dart';
import 'alerts.dart' show showToast;
import 'pc_updates.dart';
import 'tools.dart';

class ToolCheck {
  final String id, name, about;
  final String? have, latest; // null: not installed / could not be checked
  final bool behind;
  const ToolCheck(this.id, this.name, this.about, {this.have, this.latest, this.behind = false});
  bool get installed => have != null;
}

class Updates {
  static bool get autoTools => Store.flagOf('upd_auto', def: true);
  static set autoTools(bool v) => Store.setFlag('upd_auto', v);
  static bool get autoApps => Store.flagOf('upd_apps');
  static set autoApps(bool v) => Store.setFlag('upd_apps', v);
  static DateTime? get lastAuto => DateTime.tryParse(Store.get('upd_last') ?? '');

  /// What each tool has now and what its makers have released.
  static Future<List<ToolCheck>> check() => Future.wait([
        for (final t in Tools.all)
          () async {
            final about = '${t.about} (${t.where})';
            if (!t.own) return ToolCheck(t.id, t.name, about);
            await t.look();
            return ToolCheck(t.id, t.name, about, have: t.have, latest: t.latest, behind: t.behind);
          }(),
      ]);

  /// Updates one tool. Returns null when it worked, else what went wrong.
  static Future<String?> update(String id) => Tools.of(id).get();

  // ------------------------------------------------------------------ link lists

  static DateTime? get listsAt {
    DateTime? t;
    for (final p in fmhyPages.where((p) => !p.own)) {
      final f = fmhyFile(p.id);
      if (f.existsSync()) {
        final m = f.lastModifiedSync();
        if (t == null || m.isAfter(t)) t = m;
      }
    }
    return t;
  }

  /// Gets every list again. Returns how many could be updated.
  static Future<int> updateLists([void Function(int done)? step]) async {
    var ok = 0, i = 0;
    for (final p in fmhyPages.where((p) => !p.own)) {
      try {
        await downloadFmhy(p.id);
        ok++;
      } catch (_) {}
      step?.call(++i);
    }
    return ok;
  }

  // ------------------------------------------------------------------ in the background

  /// Called by the background recorder every hour; does its work at most once a day.
  static Future<void> auto() async {
    final last = lastAuto;
    if (last != null && DateTime.now().difference(last).inHours < 20) return;
    Store.put('upd_last', DateTime.now().toIso8601String());
    final done = <String>[];
    if (autoTools) {
      for (final t in await check()) {
        if (t.behind && await update(t.id) == null) done.add(t.name);
      }
      final at = listsAt;
      if (at == null || DateTime.now().difference(at).inDays >= 7) {
        if (await updateLists() > 0) done.add('link lists');
      }
    }
    final left = PcUpdates.left;
    final apps = [...?await PcUpdates.apps()].where((a) => a.behind && !left.contains(a.id)).toList();
    if (apps.isNotEmpty) {
      final names = apps.map((a) => '${a.id} ${a.latest}').join(',');
      if (autoApps) {
        for (final a in apps) {
          if (await PcUpdates.updateApp(a) == null) done.add(a.name);
        }
      } else if (Store.get('upd_told') != names) {
        Store.put('upd_told', names);
        showToast('Satas: app updates', '${apps.length} apps on this PC have a new version. Open Satas > Updates.').catchError((_) {});
      }
    }
    if (done.isNotEmpty) showToast('Satas updated', done.join(', ')).catchError((_) {});
  }
}
