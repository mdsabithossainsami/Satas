import 'package:flutter/foundation.dart';

import 'store.dart';

/// Look-and-feel switches that change the whole app at once.
class UiPrefs {
  /// Swipe left/right to move between the bottom tabs.
  static final swipeTabs = ValueNotifier<bool>(true);

  /// Text size: 0.92 small, 1 normal, 1.1 large (on top of the phone's own font size).
  static final textScale = ValueNotifier<double>(1);

  static Future<void> load() async {
    swipeTabs.value = await Store.flag('swipe_tabs', def: true);
    final t = await Store.json('text_scale');
    if (t is num && t >= 0.8 && t <= 1.3) textScale.value = t.toDouble();
  }

  static Future<void> setTextScale(double v) async {
    textScale.value = v;
    await Store.setJson('text_scale', v);
  }

  static Future<void> setSwipe(bool v) async {
    swipeTabs.value = v;
    await Store.setFlag('swipe_tabs', v);
  }
}
