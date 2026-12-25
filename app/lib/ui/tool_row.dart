// The helper programs as people see them: a row with an update icon, and the question before anything is fetched.
import 'dart:async';

import 'package:flutter/material.dart';

import '../win/tools.dart';
import 'glass.dart';
import 'theme.dart';

/// One helper: what it is for, its version, and one button. Not here yet: "Get". Here: an icon that looks for a newer one.
class ToolRow extends StatefulWidget {
  final Tool tool;
  final VoidCallback? changed;
  const ToolRow(this.tool, {super.key, this.changed});
  @override
  State<ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<ToolRow> {
  Tool get t => widget.tool;
  bool looking = false;

  @override
  void initState() {
    super.initState();
    if (t.have == null && t.own) t.version().then((_) => mounted ? setState(() {}) : null);
  }

  Future<void> _update() async {
    setState(() => looking = true);
    await t.look();
    if (!mounted) return;
    setState(() => looking = false);
    if (t.error != null) return;
    if (!t.behind) return toast(context, '${t.name} is up to date${t.have == null ? '' : ' (${t.have})'}');
    if (!await _yes(context, 'Update ${t.name}?', 'Version ${t.latest} is out. You have ${t.have == '?' ? 'a copy that does not start' : t.have}.\nIt is about ${t.mb} MB, from its makers\' official page.', 'Update')) return;
    final e = await t.get();
    if (mounted && e == null) toast(context, '${t.name} is now ${t.have}');
    widget.changed?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: t,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(t.ready ? (t.behind ? Icons.system_update_alt_rounded : Icons.check_circle_rounded) : Icons.add_circle_outline_rounded, size: 20, color: t.ready ? (t.behind ? AppColors.amber : AppColors.green) : AppColors.sub),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.name, style: T.body.copyWith(fontWeight: FontWeight.w700)),
                Text(t.about, style: T.small),
                if (t.busy) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: t.part, minHeight: 4, borderRadius: BorderRadius.circular(2)),
                  const SizedBox(height: 4),
                  Text(t.say, style: T.small.copyWith(color: AppColors.cyan)),
                ],
                if (t.error != null && !t.busy) Text(t.error!, style: T.small.copyWith(color: AppColors.red)),
              ]),
            ),
            const SizedBox(width: 12),
            if (!t.ready)
              GlassButton('Get it • ${t.mb} MB', icon: Icons.download_rounded, primary: false, busy: t.busy, onPressed: t.busy ? null : () => askTools(context, [t]).then((_) => widget.changed?.call()))
            else if (!t.own)
              Text('Your own copy', style: T.sub)
            else ...[
              Text(t.have == '?' ? 'Does not start' : t.have ?? '', style: T.sub),
              const SizedBox(width: 4),
              SizedBox(
                width: 40,
                height: 40,
                child: looking || t.busy
                    ? const Padding(padding: EdgeInsets.all(11), child: CircularProgressIndicator(strokeWidth: 2.4))
                    : IconButton(tooltip: t.behind ? 'Update to ${t.latest}' : 'Look for a newer version', onPressed: _update, icon: Icon(Icons.update_rounded, size: 21, color: t.behind ? AppColors.amber : AppColors.text)),
              ),
            ],
          ]),
        ),
      );
}

Future<bool> _yes(BuildContext context, String title, String text, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 440, child: Text(text)),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes))],
      ),
    ) ==
    true;

/// Asks once, fetches what is missing of [need] and shows how far it is. True when all of it is ready.
/// The window can be put away: the download goes on, and the answer comes when it is done.
Future<bool> askTools(BuildContext context, List<Tool> need, {String? why}) async {
  final miss = Tools.missing(need);
  if (miss.isEmpty) return true;
  final done = Completer<bool>();
  await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _GetTools(miss, why, done));
  return done.future;
}

class _GetTools extends StatefulWidget {
  final List<Tool> tools;
  final String? why;
  final Completer<bool> done;
  const _GetTools(this.tools, this.why, this.done);
  @override
  State<_GetTools> createState() => _GetToolsState();
}

class _GetToolsState extends State<_GetTools> {
  bool running = false;
  String? error;

  Future<void> _go() async {
    setState(() {
      running = true;
      error = null;
    });
    final e = await Tools.getAll(Tools.missing(widget.tools));
    if (!mounted) return widget.done.isCompleted ? null : widget.done.complete(e == null); // it was put away
    if (e == null) {
      widget.done.complete(true);
      Navigator.pop(context);
    } else {
      setState(() {
        running = false;
        error = e;
      });
    }
  }

  void _no() {
    widget.done.complete(false);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(running ? 'Getting it ready…' : 'One download, only this first time'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.why != null) ...[Text(widget.why!), const SizedBox(height: 10)],
              for (final t in widget.tools)
                ListenableBuilder(
                  listenable: t,
                  builder: (_, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(t.ready && !t.busy ? Icons.check_circle_rounded : Icons.download_rounded, size: 18, color: t.ready && !t.busy ? AppColors.green : AppColors.cyan),
                        const SizedBox(width: 10),
                        Expanded(child: Text('${t.name}: ${t.about[0].toLowerCase()}${t.about.substring(1)}')),
                        Text('${t.mb} MB', style: T.sub),
                      ]),
                      if (t.busy) ...[
                        const SizedBox(height: 7),
                        LinearProgressIndicator(value: t.part, minHeight: 4, borderRadius: BorderRadius.circular(2)),
                        const SizedBox(height: 4),
                        Text(t.say, style: T.small),
                      ],
                    ]),
                  ),
                ),
              const SizedBox(height: 10),
              if (error != null)
                Text(error!, style: T.body.copyWith(color: AppColors.red))
              else
                Text(running ? 'You can put this away and go on. It starts by itself when it is ready.' : 'About ${Tools.size(widget.tools)} MB in all, free, from the makers\' official pages. It stays in Satas\'s own folder.', style: T.sub),
            ]),
          ),
          actions: running
              ? [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Put away'))]
              : [
                  TextButton(onPressed: _no, child: const Text('Not now')),
                  FilledButton(onPressed: _go, child: Text(error == null ? 'Yes, download' : 'Try again')),
                ],
        ),
      );
}
