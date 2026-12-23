// "Choose what this tab shows": every tab is made of named parts, and the user can take a part away or bring it back.
// Nothing is deleted: a hidden part is only not drawn.
import 'package:flutter/material.dart';

import '../core/store.dart';
import 'glass.dart';
import 'theme.dart';

class Parts {
  static final changes = ValueNotifier<int>(0);

  /// Every part a tab has shown since Satas was opened, in the order of the page.
  static final _known = <String, List<String>>{};

  static Map<String, List<String>> _saved() => {
        if (Store.jsonOf('hidden_parts') case final Map m)
          for (final e in m.entries)
            if (e.value is List) '${e.key}': [for (final x in e.value as List) '$x'],
      };

  static List<String> hidden(String tab) => _saved()[tab] ?? const [];

  /// What can be chosen on this tab, the hidden ones too.
  static List<String> all(String tab) => <String>{...?_known[tab], ...hidden(tab)}.toList();

  /// Remembers that the tab has these parts.
  static void know(String tab, Iterable<String> names) {
    final l = _known[tab] ??= [];
    for (final n in names) {
      if (!l.contains(n)) l.add(n);
    }
  }

  static bool shown(String tab, String name) => !hidden(tab).contains(name);

  static void set(String tab, String name, bool show) {
    final m = _saved(), l = {...?m[tab]};
    show ? l.remove(name) : l.add(name);
    l.isEmpty ? m.remove(tab) : m[tab] = l.toList();
    Store.setJson('hidden_parts', m.isEmpty ? null : m);
    changes.value++;
  }

  static void showAll(String tab) {
    final m = _saved()..remove(tab);
    Store.setJson('hidden_parts', m.isEmpty ? null : m);
    changes.value++;
  }

  /// The strip at the top of a tab: which of [options] is open, when some may be hidden. The last one cannot be hidden.
  static int view(String tab, List<String> options, int wanted) {
    know(tab, options);
    if (wanted < options.length && shown(tab, options[wanted])) return wanted;
    final i = options.indexWhere((o) => shown(tab, o));
    return i < 0 ? 0 : i;
  }
}

/// One named part of a tab. Two parts with the same name (a heading and its tiles) are shown and hidden together.
class Part extends StatelessWidget {
  final String name;
  final Widget child;
  const Part(this.name, this.child, {super.key});
  @override
  Widget build(BuildContext context) => child;
}

/// Like [Segmented], without the views the user has hidden.
class PartTabs extends StatelessWidget {
  final String tab;
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;

  /// What to write on each one, if that is more than its name (a count, for example).
  final List<String>? labels;
  const PartTabs(this.tab, {super.key, required this.options, required this.selected, required this.onChanged, this.labels});

  @override
  Widget build(BuildContext context) {
    Parts.know(tab, options);
    final on = [for (final (i, o) in options.indexed) if (Parts.shown(tab, o)) i];
    if (on.isEmpty) on.add(0);
    return Segmented(
      options: [for (final i in on) (labels ?? options)[i]],
      selected: on.indexOf(selected).clamp(0, on.length - 1),
      onChanged: (i) => onChanged(on[i]),
    );
  }
}

/// The button at the top of a tab.
class PartsButton extends StatelessWidget {
  final String tab;
  const PartsButton(this.tab, {super.key});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Choose what this tab shows',
        icon: const Icon(Icons.dashboard_customize_rounded, color: AppColors.text),
        onPressed: () => glassSheet(context, (_) => _PartsSheet(tab)),
      );
}

class _PartsSheet extends StatefulWidget {
  final String tab;
  const _PartsSheet(this.tab);
  @override
  State<_PartsSheet> createState() => _PartsSheetState();
}

class _PartsSheetState extends State<_PartsSheet> {
  // Fixed while the sheet is open, so that no row jumps away under the mouse.
  late final names = Parts.all(widget.tab);

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('What ${widget.tab} shows', style: T.big.copyWith(fontSize: 24))),
          GlassButton('Show everything', icon: Icons.restart_alt_rounded, primary: false, onPressed: () => setState(() => Parts.showAll(widget.tab))),
          const SizedBox(width: 10),
          GlassButton('Done', icon: Icons.check_rounded, onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 6),
        const Text('Turn off what you do not need. Nothing is deleted: turn it on again whenever you like.', style: T.sub),
        const SizedBox(height: 10),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final n in names)
              SwitchListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                title: Text(n, style: T.title),
                value: Parts.shown(widget.tab, n),
                onChanged: (v) => setState(() => Parts.set(widget.tab, n, v)),
              ),
          ]),
        ),
      ]);
}

/// For the State of a tab: draws it again when a part was hidden or brought back.
mixin PartsAware<W extends StatefulWidget> on State<W> {
  void _partsChanged() => mounted ? setState(() {}) : null;

  @override
  void initState() {
    super.initState();
    Parts.changes.addListener(_partsChanged);
  }

  @override
  void dispose() {
    Parts.changes.removeListener(_partsChanged);
    super.dispose();
  }
}

/// A heading with its tiles; gone when the user has hidden all of the tiles.
List<Widget> partTiles(String tab, String title, List<TileItem> items, {double minWidth = 250}) {
  Parts.know(tab, items.map((t) => t.title));
  if (!items.any((t) => Parts.shown(tab, t.title))) return const [];
  return [SectionLabel(title), TileGrid(items, parts: tab, minWidth: minWidth)];
}
