import 'package:flutter/foundation.dart';

import 'store.dart';

/// The order of the tabs in the rail, as the user arranged it. Settings always stays at the bottom.
class TabOrder {
  static final changes = ValueNotifier<int>(0);

  /// [all] in the saved order. A tab that is new since then comes at its usual place.
  static List<String> of(List<String> all) {
    final saved = [
      if (Store.jsonOf('tab_order') case final List l)
        for (final x in l)
          if (all.contains('$x')) '$x',
    ];
    final out = <String>{...saved}.toList();
    for (final (i, t) in all.indexed) {
      if (!out.contains(t)) {
        final before = i == 0 ? -1 : out.indexOf(all[i - 1]);
        out.insert(before + 1, t);
      }
    }
    return out;
  }

  /// Tabs the user took out of the rail. They keep working, and search still opens them.
  static Set<String> get hidden => {if (Store.jsonOf('tab_hidden') case final List l) for (final x in l) '$x'};

  static void show(String tab, bool on) {
    final h = hidden;
    on ? h.remove(tab) : h.add(tab);
    Store.setJson('tab_hidden', h.isEmpty ? null : h.toList());
    changes.value++;
  }

  static void save(List<String> order) {
    Store.setJson('tab_order', order);
    changes.value++;
  }

  static void reset() {
    Store.setJson('tab_order', null);
    Store.setJson('tab_hidden', null);
    changes.value++;
  }
}
