import '../../core/nav.dart' show goTab;

import 'package:flutter/material.dart';

import '../../core/keep.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/ps.dart' show openSettings;
import '../../win/cyber/audit.dart';

/// Score from the last audit, for the Cyber Lab front page.
int? lastAuditScore() => int.tryParse(Store.get('audit_score') ?? '');

int auditScore(List<AuditCheck> l) {
  var got = 0, all = 0;
  for (final c in l) {
    if (c.ok == null) continue;
    all += c.weight;
    if (c.ok == true) got += c.weight;
  }
  return all == 0 ? 0 : (got * 100 / all).round();
}

/// Mac safety check: about 20 checks, each explained, with Fix and Undo.
class AuditPage extends StatefulWidget {
  const AuditPage({super.key});
  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage> {
  List<AuditCheck>? checks = Keep.get('audit');
  bool busy = true, fixing = false, showOk = false;
  String? err, msg;
  bool msgBad = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => busy = true);
    try {
      final l = await runAudit();
      Keep.put('audit', l);
      Store.put('audit_score', '${auditScore(l)}');
      if (mounted) setState(() { checks = l; err = null; });
    } catch (e) {
      if (mounted) setState(() => err = '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _fix(List<AuditCheck> list, {bool undo = false}) async {
    final what = list.map((c) => '• ${c.title}${c.note != null ? '  (${c.note})' : ''}').join('\n');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(undo ? 'Put back how it was?' : (list.length == 1 ? 'Fix this?' : 'Fix ${list.length} things?')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(what),
            const SizedBox(height: 12),
            if (list.any((c) => c.admin)) Text('macOS will ask for your password.', style: T.sub),
            Text(undo ? 'This only undoes what Satas changed.' : 'Satas can undo most changes here later.', style: T.small),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(undo ? 'Undo' : 'Fix')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      fixing = true;
      msg = null;
    });
    final r = await applyFixes(list, undo: undo);
    if (!mounted) return;
    setState(() {
      fixing = false;
      msgBad = !r.$1;
      msg = r.$1 ? (undo ? 'Put back. ' : 'Done. ') + (list.any((c) => (c.note ?? '').contains('restart')) ? 'Restart the Mac to finish.' : 'Checking again…') : 'Not finished: ${r.$2.isEmpty ? 'the password window was closed' : r.$2}';
    });
    _load();
  }

  void _showScript(AuditCheck c) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c.title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('What Fix runs (shell${c.admin ? ', as administrator' : ''}):', style: T.sub),
            const SizedBox(height: 6),
            SelectableText(c.fix ?? '—', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
            if (c.undo != null) ...[
              const SizedBox(height: 14),
              Text('What Undo runs:', style: T.sub),
              const SizedBox(height: 6),
              SelectableText(c.undo!, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
            ],
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = checks;
    final fixed = auditFixed();
    final bad = l == null ? <AuditCheck>[] : (l.where((c) => c.ok == false).toList()..sort((a, b) => b.weight.compareTo(a.weight)));
    final info = l?.where((c) => c.ok == null).toList() ?? [];
    final good = l?.where((c) => c.ok == true).toList() ?? [];
    final easy = bad.where((c) => c.fix != null && !c.careful).toList();
    final score = l == null ? null : auditScore(l);
    final col = score == null ? AppColors.sub : (score >= 85 ? AppColors.green : (score >= 65 ? AppColors.amber : AppColors.red));
    return GlassPage(
      title: 'Hardening audit',
      subtitle: 'How well this Mac is locked down, in plain words',
      back: true,
      loading: busy && l != null,
      actions: [IconButton(tooltip: 'Check again', onPressed: busy ? null : _load, icon: const Icon(Icons.refresh_rounded))],
      children: [
        if (l == null) Loader(busy: busy, error: err, retry: _load),
        if (l != null)
          Glass(
            tint: col,
            child: Row(children: [
              SizedBox(
                width: 110,
                height: 110,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: score! / 100),
                      duration: const Duration(milliseconds: 900),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, __) => CircularProgressIndicator(value: v, strokeWidth: 9, strokeCap: StrokeCap.round, color: col, backgroundColor: Colors.white.withValues(alpha: 0.08)),
                    ),
                  ),
                  Text('$score', style: T.hero.copyWith(fontSize: 36)),
                ]),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(score >= 85 ? 'Well protected' : (score >= 65 ? 'Mostly fine, a few holes' : 'Several open doors'), style: T.big.copyWith(fontSize: 24)),
                  const SizedBox(height: 4),
                  Text('${good.length} fine • ${bad.length} to fix • ${info.length} to know', style: T.sub),
                  const SizedBox(height: 12),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    if (easy.isNotEmpty) GlassButton('Fix the safe ones (${easy.length})', icon: Icons.auto_fix_high_rounded, busy: fixing, onPressed: fixing ? null : () => _fix(easy)),
                    if (fixed.isNotEmpty)
                      GlassButton('Undo all Satas changes', icon: Icons.undo_rounded, primary: false, onPressed: fixing ? null : () => _fix([for (final c in l) if (fixed.contains(c.id) && c.undo != null) c], undo: true)),
                  ]),
                ]),
              ),
            ]),
          ),
        if (msg != null) Text(msg!, style: T.title.copyWith(color: msgBad ? AppColors.red : AppColors.green)),
        if (bad.isNotEmpty) ...[const SectionLabel('To fix'), for (final c in bad) _card(c, fixed)],
        if (info.isNotEmpty) ...[const SectionLabel('Good to know'), for (final c in info) _card(c, fixed)],
        if (good.isNotEmpty)
          SectionLabel('Already fine (${good.length})', trailing: TextButton(onPressed: () => setState(() => showOk = !showOk), child: Text(showOk ? 'Hide' : 'Show'))),
        if (showOk) for (final c in good) _card(c, fixed),
        if (l != null) Text('Only reads settings. Nothing changes until you press Fix, and macOS asks for your password first for system changes.', style: T.small),
      ],
    );
  }

  Widget _card(AuditCheck c, Set<String> fixed) {
    final col = c.ok == true ? AppColors.green : (c.ok == null ? AppColors.blue : (c.weight >= 3 ? AppColors.red : AppColors.amber));
    final icon = c.ok == true ? Icons.check_circle_rounded : (c.ok == null ? Icons.info_rounded : (c.weight >= 3 ? Icons.error_rounded : Icons.warning_amber_rounded));
    return Glass(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBadge(icon, col, size: 38),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(c.title, style: T.title)),
              const SizedBox(width: 8),
              Pill(c.group, AppColors.cyan),
              if (c.ok == false && c.weight >= 3) ...[const SizedBox(width: 6), Pill('Important', AppColors.red)],
            ]),
            const SizedBox(height: 4),
            Text(c.detail, style: T.body.copyWith(color: col)),
            const SizedBox(height: 2),
            Text(c.why, style: T.sub),
            if (c.ok != true && (c.fix != null || c.open != null || fixed.contains(c.id)))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (c.fix != null) GlassButton(c.note?.startsWith('Make') == true ? c.note! : 'Fix', icon: Icons.build_rounded, busy: fixing, onPressed: fixing ? null : () => _fix([c])),
                  if (c.open != null) GlassButton(c.note ?? 'Open settings', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => c.open == 'updates' ? goTab.value = 'Updates' : openSettings(c.open!)),
                  if (c.fix != null) TextButton(onPressed: () => _showScript(c), child: const Text('What it changes')),
                  if (c.note != null && c.fix != null && !c.note!.startsWith('Make')) Text(c.note!, style: T.small),
                ]),
              ),
            if (c.ok == true && fixed.contains(c.id) && c.undo != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Text('Fixed by Satas', style: T.small),
                  TextButton(onPressed: fixing ? null : () => _fix([c], undo: true), child: const Text('Undo')),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}
