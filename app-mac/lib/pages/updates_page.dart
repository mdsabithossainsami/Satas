import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/fmhy.dart';
import '../core/format.dart';
import '../ui/glass.dart';
import '../ui/parts.dart';
import '../ui/summary.dart';
import '../ui/theme.dart';
import '../win/pc_updates.dart';
import '../win/ps.dart' show inTerminal;
import '../win/updates.dart';
import 'tools/common.dart' show glassInput;

/// Everything on this Mac that can be updated, in one place.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});
  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

// Kept while Satas is open: asking every store takes a while.
List<ToolCheck>? _tools;
List<PcApp>? _apps;
List<WinUpdate>? _win;
PcState? _pc;
DateTime? _at;

class _UpdatesPageState extends State<UpdatesPage> with PartsAware {
  int view = 0, show = 0, rows = 60;
  final asking = <String>{}, busy = <String>{};
  final errs = <String, String>{};
  String? say, noWinget, winErr;
  String q = '';
  int? listStep;
  bool stop = false;

  @override
  void initState() {
    super.initState();
    if (_at == null || DateTime.now().difference(_at!).inMinutes > 30) _check();
  }

  Future<void> _ask(String what, Future<void> Function() f) async {
    if (!mounted || asking.contains(what)) return;
    setState(() => asking.add(what));
    try {
      await f();
    } catch (e) {
      if (what == 'windows') winErr = errText(e);
    }
    if (mounted) setState(() => asking.remove(what));
  }

  Future<void> _check() async {
    _at = DateTime.now();
    winErr = noWinget = null;
    await Future.wait([
      _ask('tools', () async => _tools = await Updates.check()),
      _ask('apps', () async {
        final l = await PcUpdates.apps();
        l == null ? noWinget = 'Homebrew is not on this Mac. Apps from the App Store and from their makers update themselves; Satas looks up new versions for what Homebrew installed.' : _apps = l;
      }),
      _ask('windows', () async => _win = await PcUpdates.windows()),
      _ask('pc', () async => _pc = await PcUpdates.state()),
    ]);
  }

  // ---------------------------------------------------------------- doing it

  Future<String?> _one(String key, Future<String?> Function() f) async {
    setState(() {
      busy.add(key);
      errs.remove(key);
    });
    String? e;
    try {
      e = await f();
    } catch (x) {
      e = errText(x);
    }
    if (mounted) {
      setState(() {
        busy.remove(key);
        say = null;
        if (e != null) errs[key] = e;
      });
    }
    return e;
  }

  Future<void> _app(PcApp a) async {
    final e = await _one(a.id, () => PcUpdates.updateApp(a));
    if (e == null || e.contains('is updated')) _apps = [for (final x in _apps!) x == a ? PcApp(a.name, a.id, a.latest, '', a.source) : x];
    if (mounted) setState(() {});
  }

  Future<void> _tool(ToolCheck t) async {
    await _one(t.id, () => Updates.update(t.id, (s) => mounted ? setState(() => say = s) : null));
    await _ask('tools', () async => _tools = await Updates.check());
  }

  Future<void> _windows(List<WinUpdate> l) async {
    if (l.isEmpty) return;
    var text = '';
    await _one('windows', () async {
      final r = await PcUpdates.installWindows(l);
      text = r.$2;
      return r.$1 ? null : r.$2;
    });
    if (mounted) toast(context, text.split('\n').first);
    await _ask('windows', () async => _win = await PcUpdates.windows());
  }

  Future<void> _all() async {
    stop = false;
    for (final t in [...?_tools].where((t) => t.behind)) {
      if (stop || !mounted) return;
      await _tool(t);
    }
    for (final a in _appsBehind) {
      if (stop || !mounted) return;
      await _app(a);
    }
    if (stop || !mounted) return;
    await _windows(_winNeeded.where((u) => u.kind != 'Firmware').toList());
    if (mounted) toast(context, errs.isEmpty ? (_winNeeded.any((u) => u.kind == 'Firmware') ? 'Done. Only the firmware is left: do that with the charger in' : 'Everything is up to date') : '${errs.length} could not be updated. The list says why.');
  }

  Future<void> _lists() async {
    setState(() => listStep = 0);
    final ok = await Updates.updateLists((i) => mounted ? setState(() => listStep = i) : null);
    if (!mounted) return;
    setState(() => listStep = null);
    toast(context, ok == 0 ? 'Could not update. Check your internet' : '$ok of ${fmhyPages.where((p) => !p.own).length} lists updated');
  }

  List<PcApp> get _appsBehind {
    final left = PcUpdates.left;
    return [for (final a in [...?_apps]) if (a.behind && !left.contains(a.id)) a];
  }

  List<WinUpdate> get _winNeeded => [for (final u in [...?_win]) if (u.needed) u];

  // ---------------------------------------------------------------- the page

  @override
  Widget build(BuildContext context) {
    final tools = [...?_tools].where((t) => t.behind).toList(), apps = _appsBehind, win = _winNeeded;
    final n = tools.length + apps.length + win.length, known = (_apps != null || _win != null) && (n > 0 || asking.isEmpty), working = busy.isNotEmpty;
    const views = ['To update', 'All programs', 'macOS & drivers', 'Satas tools', 'History'];
    final view = Parts.view('Updates', views, this.view);
    return GlassPage(
      title: 'Updates',
      parts: 'Updates',
      subtitle: 'Everything on this Mac, from A to Z',
      loading: asking.isNotEmpty,
      actions: [IconButton(tooltip: 'Check again', icon: const Icon(Icons.refresh_rounded, color: AppColors.text), onPressed: asking.isEmpty && !working ? _check : null)],
      children: [
        Glass(
          tint: !known ? null : (n == 0 ? AppColors.green : AppColors.amber),
          child: Row(children: [
            IconBadge(!known ? Icons.hourglass_top_rounded : (n == 0 ? Icons.check_circle_rounded : Icons.system_update_alt_rounded), !known ? AppColors.cyan : (n == 0 ? AppColors.green : AppColors.amber), size: 48),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(!known ? 'Looking at everything on this Mac…' : (n == 0 ? 'Everything is up to date' : '$n thing${n == 1 ? '' : 's'} to update'), style: T.num),
                Text(
                    asking.isNotEmpty
                        ? 'Still asking about: ${asking.map((a) => const {'tools': 'tools', 'apps': 'programs', 'windows': 'macOS itself', 'pc': 'drivers'}[a]).join(', ')}'
                        : '${_apps?.length ?? 0} programs, ${_pc?.drivers.length ?? 0} drivers and macOS were checked${_at == null ? '' : ' at ${fmtTime(_at!)}'}',
                    style: T.sub),
              ]),
            ),
            if (working)
              GlassButton('Stop after this', icon: Icons.stop_rounded, primary: false, onPressed: () => setState(() => stop = true))
            else if (n > 0)
              GlassButton('Update everything', icon: Icons.system_update_alt_rounded, onPressed: _all),
          ]),
        ),
        if (_pc?.restart == true) Glass(tint: AppColors.amber, child: const CardHeader(Icons.restart_alt_rounded, AppColors.amber, 'macOS waits for a restart', subtitle: 'Some updates only finish then.')),
        PartTabs('Updates', options: views, labels: ['To update${n == 0 ? '' : ' ($n)'}', ...views.skip(1)], selected: view, onChanged: (i) => setState(() => this.view = i)),
        ...switch (view) { 0 => _todo(tools, apps, win), 1 => _everything(), 2 => _windowsView(), 3 => _toolsView(), _ => _history() },
        Part('Summary', SummaryCard(numbers: [
          if (_apps != null) ('Programs up to date', '${_apps!.where((a) => a.tracked && !a.behind).length} of ${_apps!.where((a) => a.tracked).length}'),
          if (_apps != null) ('Update themselves', '${_apps!.where((a) => !a.tracked).length}'),
          if (_win != null) ('macOS updates', '${win.length}'),
          if (_pc?.virusAt != null) ('List of new versions', dayName(_pc!.virusAt!)),
          ('Automatic', Updates.autoTools ? (Updates.autoApps ? 'Tools and programs' : 'Tools only') : 'Off'),
        ])),
      ],
    );
  }

  static String _day(DateTime d) => '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]} ${d.year}';

  Widget _row(IconData icon, Color c, String title, String sub, {String? key, Widget? right}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          IconBadge(icon, c),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: T.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(sub, style: T.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (key != null && errs[key] != null) Text(errs[key]!, style: T.small.copyWith(color: AppColors.red)),
              if (key != null && busy.contains(key) && say != null) Text(say!, style: T.small.copyWith(color: AppColors.cyan)),
            ]),
          ),
          if (right != null) ...[const SizedBox(width: 12), right],
        ]),
      );

  Widget _btn(String key, VoidCallback f, {String label = 'Update'}) => GlassButton(label, primary: false, busy: busy.contains(key), onPressed: busy.isEmpty ? f : null);

  (IconData, Color) _wi(String kind) => switch (kind) {
        'Firmware' => (Icons.developer_board_rounded, AppColors.orange),
        'Driver' => (Icons.usb_rounded, AppColors.violet),
        'Security' => (Icons.gpp_good_rounded, AppColors.red),
        _ => (Icons.terminal_rounded, AppColors.blue),
      };

  Widget _winRow(WinUpdate u) {
    final (i, c) = _wi(u.kind);
    return _row(i, c, u.title, '${u.kind}${u.size > 0 ? ' • up to ${fmtBytes(u.size)}' : ''}',
        right: switch (u.kind) {
          'Firmware' => GlassButton('Do it', icon: Icons.terminal_rounded, primary: false, onPressed: () async {
              final e = await inTerminal(['fwupdmgr', 'update']);
              if (mounted) toast(context, e ?? 'A terminal shows every step. Keep the charger in and do not switch the Mac off');
            }),
          _ => _btn('windows', () => _windows([u])),
        });
  }

  List<Widget> _todo(List<ToolCheck> tools, List<PcApp> apps, List<WinUpdate> win) {
    final opt = [...?_win].where((u) => !u.needed).toList();
    return [
      if (tools.isEmpty && apps.isEmpty && win.isEmpty && asking.isEmpty)
        const EmptyHint(Icons.verified_rounded, 'Nothing to do', 'Every program, macOS itself and the tools in Satas are up to date.'),
      if (apps.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.apps_rounded, AppColors.amber, 'Programs (${apps.length})', subtitle: 'From the store each one came from. Your files and settings stay.'),
            const SizedBox(height: 6),
            for (final a in apps)
              _row(Icons.apps_rounded, AppColors.amber, a.name, '${a.have}  →  ${a.latest}', key: a.id, right: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(onPressed: () => setState(() => PcUpdates.leave(a.id, true)), child: const Text('Leave it')),
                const SizedBox(width: 6),
                _btn(a.id, () => _app(a)),
              ])),
          ]),
        ),
      if (tools.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.build_circle_rounded, AppColors.cyan, 'Tools inside Satas (${tools.length})'),
            const SizedBox(height: 6),
            for (final t in tools) _row(Icons.build_rounded, AppColors.cyan, t.name, '${t.have}  →  ${t.latest}', key: t.id, right: _btn(t.id, () => _tool(t))),
          ]),
        ),
      if (win.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.terminal_rounded, AppColors.blue, 'macOS (${win.length})', subtitle: 'macOS may ask for your password. Do it with the charger in.', trailing: win.where((u) => u.kind != 'Firmware').length > 1 ? _btn('windows', () => _windows(win.where((u) => u.kind != 'Firmware').toList()), label: 'Update all of these') : null),
            const SizedBox(height: 6),
            for (final u in win.take(rows)) _winRow(u),
            if (win.length > rows) TextButton(onPressed: () => setState(() => rows += 100), child: Text('Show more (${win.length - rows})')),
            if (errs['windows'] != null) Text(errs['windows']!, style: T.small.copyWith(color: AppColors.red)),
          ]),
        ),
      if (winErr != null) Glass(tint: AppColors.red, child: Text('Apple did not answer: $winErr', style: T.sub)),
      if (noWinget != null) Glass(tint: AppColors.amber, child: Text(noWinget!, style: T.sub)),
      if (opt.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.usb_rounded, AppColors.violet, 'Optional drivers (${opt.length})', subtitle: 'Not counted above. Only take one when that device does not work well: a newer driver is not always better.'),
            const SizedBox(height: 6),
            for (final u in opt) _winRow(u),
          ]),
        ),
    ];
  }

  List<Widget> _everything() {
    if (_apps == null) return [Loader(busy: asking.contains('apps'), error: noWinget, retry: _check)];
    final left = PcUpdates.left;
    bool ok(PcApp a) => switch (show) { 1 => a.behind, 2 => a.tracked && !a.behind, 3 => !a.tracked, _ => true };
    final l = _apps!.where((a) => ok(a) && (q.isEmpty || '${a.name} ${a.id}'.toLowerCase().contains(q))).toList();
    return [
      TextField(enableIMEPersonalizedLearning: false, decoration: glassInput('Search ${_apps!.length} programs', icon: Icons.search_rounded), onChanged: (v) => setState(() => q = v.trim().toLowerCase())),
      Segmented(options: const ['All', 'New version', 'Up to date', 'Update themselves'], selected: show, onChanged: (i) => setState(() => show = i)),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (show == 3) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('These did not come from a store Satas can ask, such as an AppImage. Most update themselves.', style: T.sub)),
          for (final a in l.take(rows))
            _row(
              a.store ? Icons.storefront_rounded : Icons.apps_rounded,
              a.behind ? AppColors.amber : (a.tracked ? AppColors.green : AppColors.faint),
              a.name,
              a.behind ? '${a.have}  →  ${a.latest}${left.contains(a.id) ? '  •  you left this one out' : ''}' : a.have,
              key: a.id,
              right: a.behind
                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                      if (left.contains(a.id)) TextButton(onPressed: () => setState(() => PcUpdates.leave(a.id, false)), child: const Text('Include again')),
                      _btn(a.id, () => _app(a)),
                    ])
                  : Text(a.tracked ? 'Up to date' : 'Updates itself', style: T.sub),
            ),
          if (l.isEmpty) const Text('Nothing here.', style: T.sub),
          if (l.length > rows) TextButton(onPressed: () => setState(() => rows += 100), child: Text('Show more (${l.length - rows})')),
        ]),
      ),
    ];
  }

  List<Widget> _windowsView() {
    final p = _pc;
    if (p == null) return [Loader(busy: asking.contains('pc'), error: asking.contains('pc') ? null : 'macOS did not answer', retry: _check)];
    int? age(DateTime? d) => d == null ? null : DateTime.now().difference(d).inDays;
    return [
      InfoGrid([
        ('macOS', p.windows),
        ('Last macOS update', p.windowsAt == null ? 'Not known' : '${_day(p.windowsAt!)} (${age(p.windowsAt)} days ago)'),
        ('List of new versions, last asked', p.virusAt == null ? 'Not known' : '${dayName(p.virusAt!)}, ${fmtTime(p.virusAt!)}'),
        ('BIOS', '${p.bios}${p.biosDate == null ? '' : ' • ${_day(p.biosDate!)}'}'),
        ('This Mac', p.model),
      ], minWidth: 260),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.terminal_rounded, AppColors.blue, 'Updates of macOS', subtitle: _win == null ? 'Asking…' : (_win!.isEmpty ? 'Nothing is waiting' : '${_win!.length} waiting')),
          const SizedBox(height: 6),
          for (final u in [...?_win].take(rows)) _winRow(u),
          if ((_win?.length ?? 0) > rows) TextButton(onPressed: () => setState(() => rows += 100), child: Text('Show more (${_win!.length - rows})')),
          if (errs['virus'] != null) Text(errs['virus']!, style: T.small.copyWith(color: AppColors.red)),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 10, children: [
            _btn('virus', () async {
              await _one('virus', PcUpdates.virusList);
              await _check();
            }, label: 'Ask the store for new versions'),
            GlassButton('Maker\'s page for this Mac', icon: Icons.developer_board_rounded, primary: false, onPressed: () => PhoneApi.openLink(p.model.toLowerCase().contains('lenovo')
                ? 'https://pcsupport.lenovo.com/search?query=${Uri.encodeQueryComponent('${p.model.split(' ').last} BIOS')}'
                : 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent('${p.model} BIOS driver download')}')),
          ]),
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.usb_rounded, AppColors.violet, 'Drivers (${p.drivers.length})', subtitle: 'On a Mac all drivers of Apple come with macOS. These were added by other makers'),
          const SizedBox(height: 6),
          for (final d in p.drivers)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(flex: 5, child: Text(d.name, style: T.body, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Expanded(flex: 2, child: Text(d.maker, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Expanded(flex: 2, child: Text(d.version, style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis)),
                SizedBox(width: 100, child: Text(d.date == null ? '' : _day(d.date!), style: T.small, textAlign: TextAlign.right)),
              ]),
            ),
        ]),
      ),
    ];
  }

  List<Widget> _toolsView() {
    final listsAt = Updates.listsAt, last = Updates.lastAuto;
    return [
      Glass(
        child: Column(children: [
          _switch('Update Satas\' tools by themselves', 'Once a day in the background, and the link lists once a week. You get a notification.', Updates.autoTools, (v) => setState(() => Updates.autoTools = v)),
          const Divider(height: 24),
          _switch('Update the programs on this Mac too', 'Only Flatpak apps can be updated without your password. When off, you only hear that there is something new. What you left out stays as it is.', Updates.autoApps, (v) => setState(() => Updates.autoApps = v)),
          if (last != null) ...[
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: Text('Last automatic check: ${dayName(last)}, ${fmtTime(last)}', style: T.small)),
          ],
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const CardHeader(Icons.build_circle_rounded, AppColors.green, 'Tools inside Satas', subtitle: 'Each comes from its makers\' official GitHub page, the first time you need it'),
          const SizedBox(height: 6),
          if (_tools == null) const LinearProgressIndicator(),
          for (final t in [...?_tools])
            _row(t.behind ? Icons.system_update_alt_rounded : (t.installed ? Icons.check_rounded : Icons.remove_rounded), t.behind ? AppColors.amber : (t.installed ? AppColors.green : AppColors.faint), t.name, t.about,
                key: t.id,
                right: t.behind
                    ? _btn(t.id, () => _tool(t), label: 'Update to ${t.latest!.replaceFirst('built ', '')}')
                    : Text(!t.installed ? 'Not got yet' : '${t.have}${t.latest == null ? ' • could not check' : ''}', style: T.sub)),
          const Divider(height: 24),
          _row(Icons.travel_explore_rounded, AppColors.violet, 'Link lists (${fmhyPages.where((p) => !p.own).length})', listsAt == null ? 'The copy that came with Satas' : 'Updated ${dayName(listsAt).toLowerCase()}',
              right: GlassButton(listStep == null ? 'Update now' : '$listStep', icon: Icons.refresh_rounded, primary: false, busy: listStep != null, onPressed: listStep == null ? _lists : null)),
        ]),
      ),
      const Glass(child: Text('Satas itself: put the newest Satas AppImage in place of the old one. Your data is kept.', style: T.sub)),
    ];
  }

  List<Widget> _history() {
    final h = PcUpdates.history();
    if (h.isEmpty) return const [EmptyHint(Icons.history_rounded, 'Nothing yet', 'What you update from here is written down: what, when, and from which version to which.')];
    return [
      Glass(
        child: Column(children: [
          for (final e in h)
            _row(Icons.check_rounded, AppColors.green, '${e['what']}', [if ('${e['from']}'.isNotEmpty) '${e['from']}  →  ${e['to']}' else '${e['to']}'].join(),
                right: Text(DateTime.tryParse('${e['t']}') == null ? '' : '${dayName(DateTime.parse('${e['t']}'))}, ${fmtTime(DateTime.parse('${e['t']}'))}', style: T.small)),
        ]),
      ),
    ];
  }

  Widget _switch(String title, String sub, bool v, ValueChanged<bool> on) => Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.title), const SizedBox(height: 2), Text(sub, style: T.sub)])),
        const SizedBox(width: 12),
        Switch(value: v, onChanged: on),
      ]);
}
