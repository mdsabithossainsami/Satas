import 'package:flutter/material.dart';

import '../bar/bar_control.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// Makes the Mac-style bar the user's own: what stands on it, in which order, and how it looks.
class BarPage extends StatefulWidget {
  const BarPage({super.key});
  @override
  State<BarPage> createState() => _BarPageState();
}

class _BarPageState extends State<BarPage> {
  late List<String> order = BarItems.order;

  static const _icons = {
    'net': Icons.swap_vert_rounded,
    'stats': Icons.memory_rounded,
    'eject': Icons.eject_rounded,
    'mic': Icons.mic_rounded,
    'battery': Icons.battery_std_rounded,
    'wifi': Icons.wifi_rounded,
    'volume': Icons.volume_up_rounded,
    'search': Icons.search_rounded,
    'cc': Icons.toggle_on_rounded,
    'clock': Icons.schedule_rounded,
  };

  void _move(int from, int to) {
    if (to < 0 || to >= order.length) return;
    setState(() => order.insert(to, order.removeAt(from)));
    BarItems.save(order);
  }

  Widget _choice(String title, String key, List<(String?, String)> options) {
    final now = Store.get(key);
    final i = options.indexWhere((o) => o.$1 == now);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: T.title),
      const SizedBox(height: 8),
      Segmented(options: [for (final o in options) o.$2], selected: i < 0 ? options.indexWhere((o) => o.$1 == null) : i, onChanged: (n) => setState(() => Store.put(key, options[n].$1))),
    ]);
  }

  Widget _flag(String title, String sub, String key, {bool def = false}) => SizedBox(
        height: 52,
        child: Row(children: [
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: T.title),
              Text(sub, style: T.small),
            ]),
          ),
          Switch(value: Store.flagOf(key, def: def), onChanged: (v) => setState(() => Store.setFlag(key, v))),
        ]),
      );

  @override
  Widget build(BuildContext context) => GlassPage(
        title: 'Arrange the bar',
        subtitle: 'The bar changes a second or two after you do',
        back: true,
        children: [
          Glass(
            child: Column(children: [
              Row(children: [
                const Expanded(child: CardHeader(Icons.view_week_rounded, AppColors.green, 'What is on the bar', subtitle: 'The top one stands on the left')),
                GlassButton('Usual', icon: Icons.restart_alt_rounded, primary: false, onPressed: () {
                  BarItems.reset();
                  setState(() => order = BarItems.order);
                }),
              ]),
              const SizedBox(height: 6),
              for (final (i, id) in order.indexed)
                SizedBox(
                  height: 50,
                  child: Row(children: [
                    IconBadge(_icons[id]!, BarItems.shown(id) ? AppColors.cyan : AppColors.faint, size: 34),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(BarItems.all.firstWhere((a) => a.$1 == id).$2, style: T.title),
                        Text(BarItems.all.firstWhere((a) => a.$1 == id).$3, style: T.small),
                      ]),
                    ),
                    IconButton(tooltip: 'Move left on the bar', onPressed: i == 0 ? null : () => _move(i, i - 1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
                    IconButton(tooltip: 'Move right on the bar', onPressed: i == order.length - 1 ? null : () => _move(i, i + 1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
                    const SizedBox(width: 8),
                    Switch(value: BarItems.shown(id), onChanged: (v) => setState(() => BarItems.show(id, v))),
                  ]),
                ),
            ]),
          ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _choice('Colour', 'bar_look', const [(null, 'Like Windows'), ('dark', 'Dark'), ('light', 'Light')]),
              const SizedBox(height: 16),
              _choice('Glass', 'bar_tint', const [('0', 'Clear'), (null, 'Normal'), ('2', 'Strong')]),
              const SizedBox(height: 16),
              _choice('Text', 'bar_text', const [('small', 'Small'), (null, 'Normal'), ('large', 'Large')]),
            ]),
          ),
          Glass(
            child: Column(children: [
              _flag('Battery percentage', 'The number next to the battery', 'bar_pct', def: true),
              _flag('Battery time left', 'Hours and minutes, while on battery', 'bar_left'),
              _flag('Date in the clock', 'Mon 22 Dec 1:45 AM', 'bar_date', def: true),
              _flag('Seconds in the clock', '1:45:09 AM', 'bar_secs'),
            ]),
          ),
        ],
      );
}
