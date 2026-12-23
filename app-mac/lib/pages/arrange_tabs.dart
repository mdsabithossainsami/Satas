import 'package:flutter/material.dart';

import '../core/tab_order.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

/// Move the tabs up and down: with the arrows, or by dragging a row.
class ArrangeTabs extends StatefulWidget {
  final List<(IconData, String)> tabs; // in their usual order
  const ArrangeTabs(this.tabs, {super.key});
  @override
  State<ArrangeTabs> createState() => _ArrangeTabsState();
}

class _ArrangeTabsState extends State<ArrangeTabs> {
  late List<String> order = TabOrder.of([for (final t in widget.tabs) t.$2]);

  void _move(int from, int to) {
    if (to < 0 || to >= order.length) return;
    setState(() => order.insert(to, order.removeAt(from)));
    TabOrder.save(order);
  }

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Your tabs', style: T.big.copyWith(fontSize: 24))),
          GlassButton('Usual order', icon: Icons.restart_alt_rounded, primary: false, onPressed: () {
            TabOrder.reset();
            setState(() => order = [for (final t in widget.tabs) t.$2]);
          }),
          const SizedBox(width: 10),
          GlassButton('Done', icon: Icons.check_rounded, onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 6),
        const Text('Drag a row or use the arrows to move a tab. The switch takes it out of the bar or brings it back; nothing is deleted. Settings always stays.', style: T.sub),
        const SizedBox(height: 10),
        Flexible(
          child: ReorderableListView.builder(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            itemCount: order.length,
            onReorder: (a, b) => _move(a, b > a ? b - 1 : b),
            itemBuilder: (_, i) {
              final t = widget.tabs.firstWhere((x) => x.$2 == order[i]);
              final on = !TabOrder.hidden.contains(t.$2);
              return ReorderableDragStartListener(
                key: ValueKey(t.$2),
                index: i,
                child: Material(
                  type: MaterialType.transparency,
                  child: SizedBox(
                    height: 48,
                    child: Row(children: [
                      const Icon(Icons.drag_indicator_rounded, size: 20, color: AppColors.faint),
                      const SizedBox(width: 10),
                      IconBadge(t.$1, on ? AppColors.cyan : AppColors.faint, size: 34),
                      const SizedBox(width: 12),
                      Expanded(child: Text(t.$2, style: on ? T.title : T.title.copyWith(color: AppColors.faint))),
                      Tooltip(message: on ? 'Hide this tab' : 'Show this tab', child: Switch(value: on, onChanged: (v) => setState(() => TabOrder.show(t.$2, v)))),
                      IconButton(tooltip: 'Move up', onPressed: i == 0 ? null : () => _move(i, i - 1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
                      IconButton(tooltip: 'Move down', onPressed: i == order.length - 1 ? null : () => _move(i, i + 1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ]);
}
