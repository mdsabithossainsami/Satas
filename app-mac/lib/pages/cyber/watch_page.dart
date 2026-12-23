import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/keep.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/watch.dart';
import '../../win/elevate.dart' show runAdmin;
import '../../win/ps.dart';

/// Live watch: what runs, who talks to the internet, what starts by itself, security events, USB, trusted certificates, bait files.
class WatchPage extends StatefulWidget {
  final int start;
  const WatchPage({super.key, this.start = 0});
  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> {
  late int view = widget.start;
  static const views = ['Programs', 'Connections', 'Starts by itself', 'Events', 'USB history', 'Certificates & proxy', 'Bait files'];

  List<Proc>? procs = Keep.get('w_procs');
  List<Conn>? conns = Keep.get('w_conns');
  List<Map<String, dynamic>>? persist = Keep.get('w_persist'), events = Keep.get('w_events'), usb = Keep.get('w_usb');
  Map<String, dynamic>? trust = Keep.get('w_trust');
  List<Map<String, dynamic>>? secLog;
  final busy = <int>{};
  final fresh = <int>{};
  String q = '';
  bool onlyOdd = false, showMs = false;
  String? err;

  @override
  void initState() {
    super.initState();
    _ensure(view);
  }

  Future<void> _ensure(int v, {bool force = false}) async {
    if (busy.contains(v) || (fresh.contains(v) && !force)) return;
    setState(() => busy.add(v));
    try {
      switch (v) {
        case 0:
        case 1:
          final r = await readProcs();
          procs = r.$1;
          conns = r.$2;
          Keep.put('w_procs', procs);
          Keep.put('w_conns', conns);
          fresh.addAll([0, 1]);
        case 2:
          persist = await readPersistence();
          Keep.put('w_persist', persist);
        case 3:
          events = await readEvents();
          Keep.put('w_events', events);
        case 4:
          usb = await readUsb();
          Keep.put('w_usb', usb);
        case 5:
          trust = await readTrust();
          Keep.put('w_trust', trust);
      }
      fresh.add(v);
      err = null;
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => busy.remove(v));
  }

  bool _match(String s) => q.isEmpty || s.toLowerCase().contains(q.toLowerCase());

  Future<void> _vt(String path) async {
    try {
      final h = sha256.convert(await File(path).readAsBytes()).toString();
      await PhoneApi.openLink('https://www.virustotal.com/gui/file/$h');
    } catch (e) {
      if (mounted) toast(context, 'Could not read the file: $e');
    }
  }

  Future<void> _kill(Proc p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Stop ${p.name}?'),
        content: Text('Unsaved work in it is lost. If it is part of macOS, the Mac may need a restart.\n\n${p.path}'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Stop it'))],
      ),
    );
    if (ok != true) return;
    // first the friendly way, so it can save its work; a program that does not listen is stopped after 3 seconds
    var ok2 = Process.killPid(p.pid);
    if (ok2) {
      for (var i = 0; i < 12 && Directory('/proc/${p.pid}').existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (Directory('/proc/${p.pid}').existsSync()) Process.killPid(p.pid, ProcessSignal.sigkill);
    } else {
      ok2 = (await runAdmin('kill ${p.pid}; sleep 2; kill -9 ${p.pid} 2>/dev/null; exit 0')).$1;
    }
    if (mounted) toast(context, ok2 ? 'Stopped' : 'Not stopped: it belongs to macOS or another account');
    _ensure(0, force: true);
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Live watch',
      subtitle: 'What runs, who talks, what starts by itself',
      back: true,
      loading: busy.contains(view) && _has(view),
      actions: [IconButton(tooltip: 'Read again', onPressed: () => _ensure(view, force: true), icon: const Icon(Icons.refresh_rounded))],
      children: [
        Segmented(options: views, selected: view, onChanged: (i) {
          setState(() => view = i);
          _ensure(i);
        }),
        if (view <= 2 || view == 3)
          Row(children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Filter by name, path or address'),
                onChanged: (v) => setState(() => q = v),
              ),
            ),
            const SizedBox(width: 12),
            FilterChip(label: const Text('Only odd ones'), selected: onlyOdd, onSelected: (v) => setState(() => onlyOdd = v)),
            if (view == 2) ...[const SizedBox(width: 8), FilterChip(label: const Text('Show parts of macOS'), selected: showMs, onSelected: (v) => setState(() => showMs = v))],
          ]),
        if (!_has(view)) Loader(busy: busy.contains(view), error: err, retry: () => _ensure(view, force: true)),
        if (_has(view)) ...switch (view) {
          0 => _procs(),
          1 => _conns(),
          2 => _persist(),
          3 => _events(),
          4 => _usb(),
          5 => _trust(),
          _ => _bait(),
        },
      ],
    );
  }

  bool _has(int v) => switch (v) { 0 => procs != null, 1 => conns != null, 2 => persist != null, 3 => events != null, 4 => usb != null, 5 => trust != null, _ => true };

  Color _lc(int l) => l >= 2 ? AppColors.red : (l == 1 ? AppColors.amber : AppColors.green);

  // ---------------- programs
  List<Widget> _procs() {
    final byPid = {for (final p in procs!) p.pid: p};
    final net = <int, int>{};
    for (final c in conns!) {
      if (!c.listening && !c.local) net[c.pid] = (net[c.pid] ?? 0) + 1;
    }
    final list = procs!.where((p) => (!onlyOdd || p.level > 0) && _match('${p.name} ${p.path} ${p.cmd} ${p.pid}')).toList()
      ..sort((a, b) => b.level != a.level ? b.level.compareTo(a.level) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final odd = procs!.where((p) => p.level >= 2).length, look = procs!.where((p) => p.level == 1).length;
    return [
      BigStats([('Running', '${procs!.length}', AppColors.cyan), ('Suspicious', '$odd', odd > 0 ? AppColors.red : AppColors.green), ('Worth a look', '$look', AppColors.amber), ('Online now', '${net.length}', AppColors.blue)]),
      Text('Red = looks like malware tricks. Amber = unusual, often harmless (programs you put there yourself, apps in Downloads). Check where it comes from and VirusTotal before stopping anything.', style: T.small),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final p in list.take(250))
            ExpansionTile(
              leading: Icon(p.level == 0 ? Icons.memory_rounded : Icons.warning_amber_rounded, color: _lc(p.level)),
              title: Text('${p.name}  •  ${p.pid}', style: T.title),
              subtitle: Text([p.signer, if (net[p.pid] != null) '${net[p.pid]} internet connection${net[p.pid] == 1 ? '' : 's'}', ...p.flags].join('  •  '),
                  style: T.sub.copyWith(color: p.level > 0 ? _lc(p.level) : null), maxLines: 2, overflow: TextOverflow.ellipsis),
              childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InfoGrid([
                  ('File', p.path.isEmpty ? '(system / protected)' : p.path),
                  ('Comes from', p.signer),
                  ('Started by', byPid[p.ppid] == null ? 'pid ${p.ppid} (ended)' : '${byPid[p.ppid]!.name} (${p.ppid})'),
                  ('Started', p.start?.toString().substring(0, 19) ?? '—'),
                ], minWidth: 260),
                if (p.cmd.isNotEmpty) ...[const SizedBox(height: 8), SelectableText(p.cmd, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))],
                for (final c in conns!.where((c) => c.pid == p.pid && !c.listening).take(20)) Text('→ ${c.ra}:${c.rp}  (${ipKind(c.ra)})', style: T.small),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (p.path.isNotEmpty) GlassButton('Check on VirusTotal', icon: Icons.travel_explore_rounded, primary: false, onPressed: () => _vt(p.path)),
                  if (p.path.isNotEmpty) GlassButton('Show file', icon: Icons.folder_open_rounded, primary: false, onPressed: () => showInFolder(p.path)),
                  GlassButton('Stop', icon: Icons.stop_circle_outlined, primary: false, onPressed: () => _kill(p)),
                ]),
                Text('VirusTotal gets only the file\'s fingerprint (SHA-256), not the file.', style: T.small),
              ],
            ),
        ]),
      ),
    ];
  }

  // ---------------- connections
  List<Widget> _conns() {
    final names = {for (final p in procs ?? <Proc>[]) p.pid: p};
    final out = conns!.where((c) => !c.listening && c.ra.isNotEmpty && !c.local && _match('${connName(c, names)} ${c.ra} ${c.rp}')).toList();
    final listen = conns!.where((c) => c.listening && _match('${connName(c, names)} ${c.lp}')).toList()..sort((a, b) => (b.open ? 1 : 0).compareTo(a.open ? 1 : 0));
    final byApp = <String, List<Conn>>{};
    for (final c in out) {
      byApp.putIfAbsent(connName(c, names), () => []).add(c);
    }
    final bad = out.where((c) => badPorts.containsKey(c.rp)).toList();
    return [
      BigStats([
        ('Talking now', '${out.length}', AppColors.cyan),
        ('Apps', '${byApp.length}', AppColors.blue),
        ('Open to the network', '${listen.where((c) => c.open).length}', AppColors.amber),
        ('Odd ports', '${bad.length}', bad.isEmpty ? AppColors.green : AppColors.red),
      ]),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          ListTile(title: Text('Who is talking to whom', style: T.title), subtitle: Text('Outgoing connections, grouped by app', style: T.sub)),
          for (final e in (byApp.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length))))
            ExpansionTile(
              leading: Icon(Icons.apps_rounded, color: e.value.any((c) => badPorts.containsKey(c.rp)) ? AppColors.red : AppColors.cyan),
              title: Text(e.key, style: T.title),
              subtitle: Text('${e.value.length} connection${e.value.length == 1 ? '' : 's'} • ${{for (final c in e.value) ipKind(c.ra)}.join(', ')}', style: T.sub),
              childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              children: [
                for (final c in e.value)
                  ListTile(
                    dense: true,
                    title: SelectableText('${c.ra} : ${c.rp}', style: T.body),
                    subtitle: Text('${ipKind(c.ra)}${badPorts[c.rp] != null ? ' • port ${c.rp}: ${badPorts[c.rp]}' : ''} • ${c.state}', style: T.small),
                    trailing: IconButton(
                        tooltip: 'Who owns this address (opens ipinfo.io)', icon: const Icon(Icons.public_rounded, size: 18), onPressed: () => PhoneApi.openLink('https://ipinfo.io/${c.ra}')),
                  ),
              ],
            ),
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.lock_open_rounded, AppColors.amber, 'Doors open on this Mac', subtitle: 'Programs waiting for others to connect. "Network" = other devices can reach it (if the firewall allows).'),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in listen.take(150))
              Tooltip(
                message: '${c.la}:${c.lp}',
                child: Pill('${c.proto} ${c.lp} • ${connName(c, names)} • ${c.open ? 'network' : 'this Mac only'}', c.open ? AppColors.amber : AppColors.green),
              ),
          ]),
        ]),
      ),
    ];
  }

  // ---------------- autostart
  List<Widget> _persist() {
    final list = persist!.where((i) => (showMs || !isMicrosoft(i)) && (!onlyOdd || persistLevel(i) > 0) && _match('${i['name']} ${i['cmd']} ${i['kind']}')).toList()
      ..sort((a, b) => persistLevel(b).compareTo(persistLevel(a)));
    final odd = persist!.where((i) => persistLevel(i) == 2).length;
    return [
      BigStats([('Things that start', '${persist!.length}', AppColors.cyan), ('Suspicious', '$odd', odd > 0 ? AppColors.red : AppColors.green), ('No known maker', '${persist!.where((i) => !isMicrosoft(i)).length}', AppColors.blue)]),
      Text('Malware almost always adds itself here to survive a restart. Red: hidden tricks (hijacks, password traps, programs in /tmp). Amber: no signature of a known maker.', style: T.small),
      for (final i in list.take(200))
        Glass(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconBadge(persistLevel(i) == 0 ? Icons.play_circle_outline_rounded : Icons.warning_amber_rounded, _lc(persistLevel(i)), size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Flexible(child: Text('${i['name']}', style: T.title)), const SizedBox(width: 8), Pill('${i['kind']}', AppColors.cyan)]),
                const SizedBox(height: 4),
                if ('${i['cmd']}'.isNotEmpty) SelectableText('${i['cmd']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12), minLines: 1, maxLines: 3),
                Text('${'${i['sig']}'.startsWith('ok:') ? 'Signed by ${'${i['sig']}'.substring(3)}' : (i['sig'] == 'missing' ? 'File not found' : 'No signature of a known maker')} • ${i['where']}', style: T.small),
              ]),
            ),
            if (i['exists'] == true) IconButton(tooltip: 'Check on VirusTotal', icon: const Icon(Icons.travel_explore_rounded), onPressed: () => _vt('${i['file']}')),
            if (i['exists'] == true) IconButton(tooltip: 'Show file', icon: const Icon(Icons.folder_open_rounded), onPressed: () => showInFolder('${i['file']}')),
          ]),
        ),
      Text('To turn one off: Security › Starts by itself for apps, "systemctl disable --now NAME" for a service, "crontab -e" for a timed job. Satas does not delete these for you, so nothing breaks by accident.', style: T.small),
    ];
  }

  // ---------------- events
  List<Widget> _events() {
    final all = [...events!, ...?secLog]..sort((a, b) => '${b['t']}'.compareTo('${a['t']}'));
    final list = all.where((e) => (!onlyOdd || ((e['lvl'] as num?) ?? 0) >= 2) && _match('${e['what']} ${e['msg']}')).toList();
    return [
      Glass(
        child: Row(children: [
          Expanded(
            child: CardHeader(Icons.event_note_rounded, AppColors.violet, 'Last 30 days', subtitle: secLog != null ? 'Everything in the diary of macOS, with wrong sign-ins.' : (eventsOpen ? 'Administrator rights, sign-ins, new accounts, crashes. The list of all wrong sign-ins needs your password.' : 'Your macOS shows its diary only to the administrator. Press the button to read all of it.')),
          ),
          if (secLog == null)
            GlassButton('Read everything (password)', icon: Icons.admin_panel_settings_rounded, primary: false, busy: busy.contains(99), onPressed: () async {
              setState(() => busy.add(99));
              final r = await readSecurityLog();
              if (!mounted) return;
              setState(() {
                busy.remove(99);
                if (r.$1) secLog = r.$2;
              });
              if (!r.$1) toast(context, 'Not read: ${r.$3.isEmpty ? 'the password window was closed' : r.$3}');
            }),
        ]),
      ),
      if (list.isEmpty && (eventsOpen || secLog != null)) const EmptyHint(Icons.verified_user_rounded, 'Nothing worrying', 'No matching security events in the last 30 days.'),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final e in list.take(300))
            ExpansionTile(
              leading: Icon(Icons.circle, size: 12, color: _lc(((e['lvl'] as num?) ?? 0).toInt())),
              title: Text('${e['what']}', style: T.title),
              subtitle: Text(DateTime.tryParse('${e['t']}')?.toLocal().toString().substring(0, 19) ?? '', style: T.sub),
              childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              children: [SelectableText('${e['msg']}', style: T.small)],
            ),
        ]),
      ),
    ];
  }

  // ---------------- USB
  List<Widget> _usb() {
    final l = usb!.toList()..sort((a, b) => '${b['last'] ?? b['first'] ?? ''}'.compareTo('${a['last'] ?? a['first'] ?? ''}'));
    String d(Object? v) => DateTime.tryParse('$v')?.toLocal().toString().substring(0, 16) ?? '—';
    return [
      Text('Every USB drive, phone and camera seen since Satas is on this Mac, and what macOS still remembers from before. Unknown ones can mean someone plugged something in while you were away.', style: T.small),
      if (l.isEmpty) const EmptyHint(Icons.usb_off_rounded, 'No USB storage seen', 'Nothing in the device history.'),
      for (final u in l)
        Glass(
          child: Row(children: [
            IconBadge(u['kind'] == 'WPD' ? Icons.phone_android_rounded : Icons.usb_rounded, u['now'] == true ? AppColors.green : AppColors.cyan, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${u['name'] ?? 'Unknown device'}', style: T.title),
                Text('First: ${d(u['first'])}   •   Last: ${d(u['last'])}${u['now'] == true ? '   •   plugged in now' : ''}', style: T.sub),
                Text('${u['id']}', style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
    ];
  }

  // ---------------- trust
  List<Widget> _trust() {
    final t = trust!;
    final roots = listOf(t['roots']);
    final noted = [for (final r in roots) if (rootNote(r) != null) (r, rootNote(r)!)];
    final hosts = (t['hosts'] as List? ?? []).map((e) => '$e').toList();
    final proxy = t['proxyOn'] == true || '${t['pac'] ?? ''}'.isNotEmpty || '${t['env'] ?? ''}'.isNotEmpty;
    return [
      Glass(
        tint: proxy ? AppColors.amber : AppColors.green,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.alt_route_rounded, proxy ? AppColors.amber : AppColors.green, proxy ? 'A proxy is set' : 'No proxy', subtitle: 'A proxy sees (and can change) your web traffic. Malware sets one to spy.'),
          const SizedBox(height: 8),
          InfoGrid([
            ('Proxy of the desktop', t['proxyOn'] == true ? '${t['proxy']}' : 'Off'),
            ('Auto-config script', '${t['pac'] ?? ''}'.isEmpty ? 'None' : '${t['pac']}'),
            ('For command-line programs', '${t['env'] ?? ''}'.isEmpty ? 'None' : '${t['env']}'),
          ], minWidth: 260),
        ]),
      ),
      Glass(
        tint: hosts.isEmpty ? null : AppColors.amber,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.description_rounded, hosts.isEmpty ? AppColors.green : AppColors.amber, 'Hosts file: ${hosts.isEmpty ? 'clean' : '${hosts.length} entries'}',
              subtitle: 'Lines here send a website name to a chosen address. Malware uses it to fake bank sites or block antivirus updates.'),
          for (final h in hosts.take(50)) Text(h, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.verified_rounded, noted.isEmpty ? AppColors.green : AppColors.amber, 'Trusted root certificates: ${roots.length}',
              subtitle: noted.isEmpty ? 'Nothing unusual. Every HTTPS site you trust relies on this list.' : '${noted.length} worth a look: whoever owns one can read your HTTPS traffic.'),
          const SizedBox(height: 8),
          for (final n in noted)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.warning_amber_rounded, color: AppColors.amber),
              title: Text('${n.$1['subject']}', style: T.body),
              subtitle: Text('${n.$2}\nStore: ${n.$1['store']} • until ${'${n.$1['to'] ?? '?'}'.split('T').first} • ${n.$1['thumb']}', style: T.small),
            ),
          Text('Remove one only if you know what it is. You find them in the app Keychain Access, under System and login.', style: T.small),
        ]),
      ),
    ];
  }

  // ---------------- bait files
  List<Widget> _bait() {
    final b = baitFiles();
    final hits = checkBait();
    return [
      Glass(
        tint: hits.isNotEmpty ? AppColors.red : (b.isEmpty ? null : AppColors.green),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.phishing_rounded, hits.isNotEmpty ? AppColors.red : AppColors.violet, 'Bait files (honeypot)',
              subtitle: 'Fake "passwords" and "bank details" files. Nobody should ever touch them, so if one is changed, renamed or deleted, '
                  'something is going through your files (ransomware encrypts everything it finds). The background recorder checks every 2 minutes and alerts you.'),
          const SizedBox(height: 10),
          if (hits.isNotEmpty) for (final h in hits) Text('⚠ $h', style: T.title.copyWith(color: AppColors.red)),
          for (final f in b) Text('• ${f['path']}  ${hits.any((h) => h.startsWith('${f['path']}')) ? '' : '(untouched)'}', style: T.sub),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            GlassButton(b.isEmpty ? 'Place bait files' : 'Reset bait files', icon: Icons.add_moderator_rounded, onPressed: () {
              if (b.isNotEmpty) removeBait();
              placeBait();
              setState(() {});
              toast(context, 'Bait files placed. Leave them alone.');
            }),
            if (b.isNotEmpty)
              GlassButton('Remove them', icon: Icons.delete_outline_rounded, primary: false, onPressed: () {
                removeBait();
                setState(() {});
              }),
          ]),
          const SizedBox(height: 8),
          Text('They only contain made-up text and a note saying they are fake. Remove them any time.', style: T.small),
        ]),
      ),
    ];
  }
}
