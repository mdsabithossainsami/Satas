import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/store.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/study.dart';

/// Study corner: cheat sheets, CTF notes, practice sites, known exploited bugs on this Mac, news.
class StudyPage extends StatefulWidget {
  final int start;
  const StudyPage({super.key, this.start = 0});
  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  late int view = widget.start;
  static const views = ['Cheat sheets', 'CTF notes', 'Practice sites', 'Known exploited bugs', 'News'];
  String sheet = cheatSheets.keys.first, q = '';
  List<Map<String, dynamic>> notes = ctfNotes();
  final ping = <String, int?>{};
  bool busy = false;
  List<(Map<String, dynamic>, List<Map<String, dynamic>>)>? kev;
  List<(String, String, String, DateTime?)>? news;
  String? msg;

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Study corner',
      subtitle: 'Learn, practise and keep notes',
      back: true,
      loading: busy,
      children: [
        Segmented(options: views, selected: view, onChanged: (i) {
          setState(() => view = i);
          if (i == 2 && ping.isEmpty) _pingAll();
          if (i == 3 && kev == null && kevDate() != null) _kev();
          if (i == 4 && news == null && Store.flagOf('news_on')) _news();
        }),
        ...switch (view) { 0 => _sheets(), 1 => _notes(), 2 => _links(), 3 => _kevView(), _ => _newsView() },
      ],
    );
  }

  // ---------------- cheat sheets
  List<Widget> _sheets() {
    final all = q.isEmpty;
    final rows = <(String, String, String)>[
      for (final e in cheatSheets.entries)
        if (all ? e.key == sheet : true)
          for (final r in e.value)
            if (all || '${r.$1} ${r.$2}'.toLowerCase().contains(q.toLowerCase())) (e.key, r.$1, r.$2),
    ];
    return [
      TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search every sheet (e.g. "port", "hash", "ssh")'), onChanged: (v) => setState(() => q = v)),
      if (all) Wrap(spacing: 8, runSpacing: 8, children: [for (final k in cheatSheets.keys) ChoiceChip(label: Text(k), selected: sheet == k, onSelected: (_) => setState(() => sheet = k))]),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final r in rows)
            ListTile(
              title: SelectableText(r.$2, style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5, fontWeight: FontWeight.w600)),
              subtitle: Text(all ? r.$3 : '${r.$3}  •  ${r.$1}', style: T.sub),
              trailing: IconButton(icon: const Icon(Icons.copy_rounded, size: 18), tooltip: 'Copy', onPressed: () => copyText(context, r.$2)),
            ),
          if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nothing found.')),
        ]),
      ),
    ];
  }

  // ---------------- CTF notes
  Future<void> _edit([Map<String, dynamic>? n]) async {
    final title = TextEditingController(text: '${n?['title'] ?? ''}');
    final cat = TextEditingController(text: '${n?['cat'] ?? ''}');
    final body = TextEditingController(text: '${n?['body'] ?? ''}');
    final flag = TextEditingController(text: '${n?['flag'] ?? ''}');
    var solved = n?['solved'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(n == null ? 'New CTF note' : 'Edit note'),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: title, autofocus: true, decoration: const InputDecoration(labelText: 'Challenge / box name')),
                TextField(controller: cat, decoration: const InputDecoration(labelText: 'Category (web, crypto, forensics, pwn, rev, OSINT…) and event')),
                TextField(controller: body, maxLines: 12, minLines: 6, style: const TextStyle(fontFamily: 'monospace', fontSize: 13), decoration: const InputDecoration(labelText: 'Notes, commands, what worked')),
                TextField(controller: flag, style: const TextStyle(fontFamily: 'monospace'), decoration: const InputDecoration(labelText: 'Flag (hidden in the list)')),
                CheckboxListTile(contentPadding: EdgeInsets.zero, value: solved, onChanged: (v) => set(() => solved = v ?? false), title: const Text('Solved')),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final m = {
      'id': n?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
      'title': title.text.trim(),
      'cat': cat.text.trim(),
      'body': body.text,
      'flag': flag.text.trim(),
      'solved': solved,
      'at': n?['at'] ?? DateTime.now().toIso8601String(),
      'edited': DateTime.now().toIso8601String(),
    };
    setState(() {
      notes.removeWhere((x) => x['id'] == m['id']);
      notes.insert(0, m);
      saveCtfNotes(notes);
    });
  }

  final shown = <String>{};

  List<Widget> _notes() {
    final list = notes.where((n) => q.isEmpty || '${n['title']} ${n['cat']} ${n['body']}'.toLowerCase().contains(q.toLowerCase())).toList();
    return [
      Row(children: [
        Expanded(child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search notes'), onChanged: (v) => setState(() => q = v))),
        const SizedBox(width: 12),
        GlassButton('New note', icon: Icons.add_rounded, onPressed: () => _edit()),
      ]),
      Text('Kept locked to your account on this Mac (same vault as your other Satas data).', style: T.small),
      BigStats([('Notes', '${notes.length}', AppColors.cyan), ('Solved', '${notes.where((n) => n['solved'] == true).length}', AppColors.green)]),
      for (final n in list)
        Glass(
          onTap: () => _edit(n),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(n['solved'] == true ? Icons.flag_rounded : Icons.outlined_flag_rounded, color: n['solved'] == true ? AppColors.green : AppColors.amber),
              const SizedBox(width: 10),
              Expanded(child: Text('${n['title']}', style: T.title)),
              if ('${n['cat']}'.isNotEmpty) Pill('${n['cat']}', AppColors.violet),
              IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(title: Text('Delete "${n['title']}"?'), actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
                            ]));
                    if (ok == true) setState(() => saveCtfNotes(notes..removeWhere((x) => x['id'] == n['id'])));
                  }),
            ]),
            if ('${n['body']}'.trim().isNotEmpty) Text('${n['body']}', maxLines: 4, overflow: TextOverflow.ellipsis, style: T.sub.copyWith(fontFamily: 'monospace')),
            if ('${n['flag']}'.isNotEmpty)
              Row(children: [
                Text(shown.contains(n['id']) ? '${n['flag']}' : '•••••••• flag', style: const TextStyle(fontFamily: 'monospace', color: AppColors.green)),
                IconButton(
                    icon: Icon(shown.contains(n['id']) ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18),
                    onPressed: () => setState(() => shown.contains(n['id']) ? shown.remove(n['id']) : shown.add('${n['id']}'))),
                IconButton(icon: const Icon(Icons.copy_rounded, size: 18), onPressed: () => copyText(context, '${n['flag']}')),
              ]),
          ]),
        ),
      if (notes.isEmpty) const EmptyHint(Icons.flag_circle_rounded, 'No notes yet', 'Write down every challenge: commands that worked, dead ends, and the flag.'),
    ];
  }

  // ---------------- practice sites
  Future<void> _pingAll() async {
    setState(() => busy = true);
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    await Future.wait([
      for (final l in learnLinks)
        () async {
          final sw = Stopwatch()..start();
          try {
            final r = await (await c.headUrl(Uri.parse(l.$2))).close().timeout(const Duration(seconds: 10));
            await r.drain<void>();
            ping[l.$2] = sw.elapsedMilliseconds;
          } catch (_) {
            ping[l.$2] = null;
          }
          if (mounted) setState(() {});
        }(),
    ]);
    c.close();
    if (mounted) setState(() => busy = false);
  }

  List<Widget> _links() => [
        Text('Legal places to practise hacking. Start with TryHackMe or OverTheWire Bandit, then PortSwigger for web.', style: T.sub),
        for (final l in learnLinks)
          Glass(
            onTap: () => PhoneApi.openLink(l.$2),
            child: Row(children: [
              IconBadge(Icons.school_rounded, AppColors.violet, size: 36),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l.$1, style: T.title), Text(l.$3, style: T.sub), Text(l.$2, style: T.small)])),
              Text(!ping.containsKey(l.$2) ? '…' : (ping[l.$2] == null ? 'No answer' : '${ping[l.$2]} ms'),
                  style: T.num.copyWith(fontSize: 15, color: !ping.containsKey(l.$2) ? AppColors.faint : (ping[l.$2] == null ? AppColors.red : AppColors.green))),
            ]),
          ),
      ];

  // ---------------- KEV
  Future<void> _kev({bool update = false}) async {
    setState(() {
      busy = true;
      msg = null;
    });
    try {
      if (update) {
        final n = await updateKev();
        msg = 'List updated: $n known exploited bugs.';
      }
      kev = await kevMatches();
    } catch (e) {
      msg = 'Could not: ${errText(e)}';
    }
    if (mounted) setState(() => busy = false);
  }

  List<Widget> _kevView() {
    final d = kevDate();
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.bug_report_rounded, AppColors.red, 'Bugs attackers are using right now',
              subtitle: 'The US agency CISA keeps a public list of security holes being actively exploited. Satas downloads the list and compares it with the programs installed here, '
                  'on this Mac. Nothing about your Mac is sent.'),
          const SizedBox(height: 10),
          Row(children: [
            GlassButton(d == null ? 'Download the list (~1.5 MB)' : 'Update the list', icon: Icons.download_rounded, busy: busy, onPressed: busy ? null : () => _kev(update: true)),
            const SizedBox(width: 12),
            if (d != null) Text('List from ${d.toString().substring(0, 16)}', style: T.small),
          ]),
          if (msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg!, style: T.sub)),
        ]),
      ),
      if (kev != null && kev!.isEmpty) const EmptyHint(Icons.verified_rounded, 'No matches', 'None of your installed programs appears in the last 3 years of the list.'),
      if (kev != null)
        for (final m in kev!)
          Glass(
            tint: AppColors.amber,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m.$1['name']}  ${m.$1['ver'] ?? ''}', style: T.title),
              Text('Check you are on the newest version: these bugs were fixed in updates.', style: T.small),
              const SizedBox(height: 6),
              for (final k in m.$2.take(8))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${k['cveID']} • ${k['vulnerabilityName']}', style: T.body),
                  subtitle: Text('Added ${k['dateAdded']} • ${k['requiredAction']}', style: T.small),
                  trailing: IconButton(icon: const Icon(Icons.open_in_new_rounded, size: 18), onPressed: () => PhoneApi.openLink('https://nvd.nist.gov/vuln/detail/${k['cveID']}')),
                ),
            ]),
          ),
    ];
  }

  // ---------------- news
  Future<void> _news() async {
    setState(() => busy = true);
    try {
      news = await readNews();
    } catch (_) {
      news = [];
    }
    if (mounted) setState(() => busy = false);
  }

  List<Widget> _newsView() {
    final on = Store.flagOf('news_on');
    return [
      Glass(
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: on,
          onChanged: (v) {
            setState(() => Store.setFlag('news_on', v));
            if (v) _news();
          },
          title: const Text('Show security news'),
          subtitle: Text('Off by default. When on, Satas reads the public feeds of ${newsFeeds.keys.join(', ')} (those sites see your IP address, like any visit).', style: T.small),
        ),
      ),
      if (on && news != null)
        for (final n in news!.take(40))
          Glass(
            onTap: () => PhoneApi.openLink(n.$2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n.$1, style: T.title),
              Text('${n.$3}${n.$4 == null ? '' : ' • ${n.$4!.toLocal().toString().substring(0, 16)}'}', style: T.small),
            ]),
          ),
    ];
  }
}
