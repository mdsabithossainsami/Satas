import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/lab.dart';
import '../../win/cyber/origin.dart';

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5);

// ======================================================================== File lab

/// Look inside a file without opening it: real type, packed/encrypted, strings, program header, hidden photo data.
class FileLabPage extends StatefulWidget {
  const FileLabPage({super.key});
  @override
  State<FileLabPage> createState() => _FileLabPageState();
}

class _FileLabPageState extends State<FileLabPage> {
  FileReport? r;
  String? sha, signer;
  bool busy = false;
  String q = '';

  Future<void> _pick() async {
    final f = await openFile();
    if (f == null) return;
    setState(() {
      busy = true;
      r = null;
      sha = null;
      signer = null;
    });
    try {
      final rep = analyzeFile(f.path);
      final h = (await sha256.bind(File(f.path).openRead()).first).toString();
      String? sig;
      if (rep.type.contains('ELF') || rep.type.contains('Script')) {
        final o = (await origins({f.path}))[f.path] ?? '';
        sig = o.isEmpty ? 'No signature of a known maker' : 'Signed by ${o.substring(3)}';
      }
      setState(() {
        r = rep;
        sha = h;
        signer = sig;
      });
    } catch (e) {
      if (mounted) toast(context, 'Could not read: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _strip() async {
    final src = r!.path;
    final clean = stripMeta(await File(src).readAsBytes());
    if (clean == null) return;
    final dot = src.lastIndexOf('.');
    final out = '${src.substring(0, dot)}_clean${src.substring(dot)}';
    await File(out).writeAsBytes(clean);
    if (mounted) toast(context, 'Saved without hidden data: $out');
  }

  @override
  Widget build(BuildContext context) {
    final rep = r;
    return GlassPage(
      title: 'File lab',
      subtitle: 'Look inside a file without running it',
      back: true,
      loading: busy,
      children: [
        Glass(
          child: Row(children: [
            Expanded(child: Text('Pick any file: a download you do not trust, an attachment, a CTF file or a photo before you share it.', style: T.sub)),
            const SizedBox(width: 12),
            GlassButton('Pick a file…', icon: Icons.file_open_rounded, busy: busy, onPressed: _pick),
          ]),
        ),
        if (rep != null) ...[
          Glass(
            tint: rep.warnings.isEmpty ? AppColors.green : AppColors.amber,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CardHeader(rep.warnings.isEmpty ? Icons.verified_rounded : Icons.warning_amber_rounded, rep.warnings.isEmpty ? AppColors.green : AppColors.amber, rep.path.split('/').last,
                  subtitle: '${rep.type} • ${fmtBytes(rep.size)}'),
              const SizedBox(height: 8),
              for (final w in rep.warnings) Text('• $w', style: T.body.copyWith(color: AppColors.amber)),
              if (rep.warnings.isEmpty) Text('Nothing odd in its structure. That does not prove it is safe; check VirusTotal too.', style: T.sub),
              const SizedBox(height: 10),
              InfoGrid([
                ('SHA-256', sha ?? ''),
                ('Randomness (entropy)', '${rep.entropy.toStringAsFixed(2)} of 8  ${rep.entropy > 7.5 ? '(compressed / encrypted)' : rep.entropy < 5 ? '(plain text / simple data)' : ''}'),
                if (signer != null) ('Where it comes from', signer!),
              ], minWidth: 300),
              const SizedBox(height: 10),
              Wrap(spacing: 10, runSpacing: 10, children: [
                if (sha != null) GlassButton('Check on VirusTotal', icon: Icons.travel_explore_rounded, primary: false, onPressed: () => PhoneApi.openLink('https://www.virustotal.com/gui/file/$sha')),
                if (sha != null) GlassButton('Copy SHA-256', icon: Icons.copy_rounded, primary: false, onPressed: () => copyText(context, sha!)),
                if (RegExp(r'JPEG|PNG').hasMatch(rep.type)) GlassButton('Save a copy without hidden data', icon: Icons.cleaning_services_rounded, onPressed: _strip),
              ]),
            ]),
          ),
          if (rep.blockEntropy.length > 2)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Randomness along the file', style: T.title),
                Text('Tall red parts are packed or encrypted data; low parts are text or code.', style: T.small),
                const SizedBox(height: 8),
                SizedBox(
                  height: 60,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (final e in rep.blockEntropy)
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 0.5),
                          height: 4 + 56 * e / 8,
                          decoration: BoxDecoration(color: e > 7.2 ? AppColors.red : (e > 6 ? AppColors.amber : AppColors.cyan), borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                  ]),
                ),
              ]),
            ),
          if (rep.meta.isNotEmpty)
            Glass(
              tint: rep.meta.any((m) => m.$1.startsWith('GPS')) ? AppColors.red : null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.photo_camera_rounded, AppColors.violet, 'Hidden photo data (EXIF)', subtitle: 'Anyone you send the original to can read this.'),
                const SizedBox(height: 8),
                InfoGrid(rep.meta, minWidth: 300),
              ]),
            ),
          if (rep.pe.isNotEmpty)
            Glass(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CardHeader(Icons.memory_rounded, AppColors.blue, 'Program header (PE)'),
                const SizedBox(height: 8),
                InfoGrid([for (final e in rep.pe.entries) (e.key, e.value)], minWidth: 260),
                if (rep.sections.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Sections', style: T.sub),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final s in rep.sections) Pill('${s.$1}  ${s.$2.toStringAsFixed(1)}', s.$2 > 7.2 ? AppColors.red : AppColors.cyan),
                  ]),
                ],
                if (rep.imports.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Uses these Windows parts (DLLs)', style: T.sub),
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final i in rep.imports) Pill(i, _dllColor(i))]),
                  Text('Red: network, crypto or process-injection libraries (normal for browsers, worth a look in a "PDF reader").', style: T.small),
                ],
              ]),
            ),
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('Readable text inside (${rep.strings.length})', style: T.title),
                const Spacer(),
                SizedBox(width: 240, child: TextField(decoration: const InputDecoration(hintText: 'Search', isDense: true, prefixIcon: Icon(Icons.search_rounded, size: 18)), onChanged: (v) => setState(() => q = v))),
              ]),
              const SizedBox(height: 6),
              Text('Links, IPs, registry keys and suspicious commands come first.', style: T.small),
              const SizedBox(height: 6),
              SelectableText(rep.strings.where((s) => q.isEmpty || s.toLowerCase().contains(q.toLowerCase())).take(400).join('\n'), style: _mono),
            ]),
          ),
        ],
      ],
    );
  }

  Color _dllColor(String d) =>
      RegExp(r'ws2_32|wininet|winhttp|urlmon|crypt|bcrypt|ntdll|dbghelp|psapi', caseSensitive: false).hasMatch(d) ? AppColors.red : AppColors.cyan;
}

// ======================================================================== Web & network lab

class WebLabPage extends StatefulWidget {
  final int start;
  const WebLabPage({super.key, this.start = 0});
  @override
  State<WebLabPage> createState() => _WebLabPageState();
}

class _WebLabPageState extends State<WebLabPage> {
  late int view = widget.start;
  static const views = ['DNS records', 'Who owns it (WHOIS)', 'HTTPS certificate', 'Security headers', 'Port check'];
  final host = TextEditingController(text: 'example.com');
  bool busy = false;
  String? err;
  List<Map<String, dynamic>>? dns;
  Map<String, dynamic>? who;
  Map<String, String>? cert;
  (int, List<(String, String?, String)>, Map<String, String>)? heads;
  // port scan
  final ports = TextEditingController(text: '1-1024');
  final scanHost = TextEditingController(text: '192.168.0.1');
  List<(int, String)>? open;
  double prog = 0;
  bool stop = false;

  Future<void> _go() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final h = host.text.trim();
      switch (view) {
        case 0:
          dns = await dnsRecords(h);
        case 1:
          who = await rdap(h);
        case 2:
          cert = await certInfo(h);
        case 3:
          heads = await headerCheck(h);
      }
    } catch (e) {
      err = errText(e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _scan() async {
    final list = parsePorts(ports.text);
    if (list.isEmpty) return;
    setState(() {
      busy = true;
      stop = false;
      open = [];
      prog = 0;
    });
    final r = await tcpScan(scanHost.text.trim(), list, keepGoing: () => !stop && mounted, progress: (d, t) {
      if (mounted && (d % 25 == 0 || d == t)) setState(() => prog = d / t);
    });
    if (mounted) {
      setState(() {
        open = r;
        busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Web & network lab',
      subtitle: 'Check a website or a device the way an attacker would',
      back: true,
      loading: busy,
      children: [
        Segmented(options: views, selected: view, onChanged: (i) => setState(() {
              view = i;
              err = null;
            })),
        if (view < 4)
          Glass(
            child: Row(children: [
              Expanded(child: TextField(controller: host, decoration: const InputDecoration(labelText: 'Website or domain'), onSubmitted: (_) => _go())),
              const SizedBox(width: 12),
              GlassButton('Check', icon: Icons.search_rounded, busy: busy, onPressed: _go),
            ]),
          ),
        if (err != null) Text(err!, style: T.sub.copyWith(color: AppColors.red)),
        ...switch (view) { 0 => _dns(), 1 => _who(), 2 => _cert(), 3 => _heads(), _ => _ports() },
      ],
    );
  }

  List<Widget> _dns() {
    if (dns == null) return [Text('Asks the DNS server of this Mac directly. Also shows SPF and DMARC, which stop others sending email in this domain\'s name.', style: T.small)];
    final txt = dns!.where((r) => r['type'] == 'TXT').map((r) => '${r['value']}').toList();
    final spf = txt.where((t) => t.startsWith('v=spf1')).firstOrNull;
    final dmarc = dns!.where((r) => r['type'] == 'DMARC').map((r) => '${r['value']}').firstOrNull;
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.mail_lock_rounded, spf != null && dmarc != null ? AppColors.green : AppColors.amber, 'Email spoofing protection',
              subtitle: 'SPF: ${spf == null ? 'missing' : (spf.contains('-all') ? 'strict (-all)' : spf.contains('~all') ? 'soft (~all)' : 'weak')} • DMARC: ${dmarc == null ? 'missing' : (RegExp(r'p=(reject|quarantine)').hasMatch(dmarc) ? 'enforced' : 'monitor only (p=none)')}'),
        ]),
      ),
      Glass(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          for (final r in dns!)
            ListTile(
              dense: true,
              leading: SizedBox(width: 60, child: Pill('${r['type']}', AppColors.cyan)),
              title: SelectableText('${r['value']}', style: _mono),
              trailing: Text('TTL ${r['ttl']}', style: T.small),
            ),
          if (dns!.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No records found.')),
        ]),
      ),
    ];
  }

  List<Widget> _who() {
    if (who == null) return [Text('Uses RDAP (the newer WHOIS) via rdap.org. Only the domain name is sent.', style: T.small)];
    final w = who!;
    final events = [for (final e in (w['events'] as List? ?? [])) ('${e['eventAction']}', '${e['eventDate']}'.split('T').first)];
    final ents = <(String, String)>[];
    for (final e in (w['entities'] as List? ?? [])) {
      final roles = (e['roles'] as List? ?? []).join(', ');
      final v = e['vcardArray'];
      var name = '${e['handle'] ?? ''}';
      if (v is List && v.length > 1) {
        for (final f in v[1] as List) {
          if (f is List && f.isNotEmpty && f[0] == 'fn') name = '${f[3]}';
        }
      }
      ents.add((roles, name));
    }
    final created = events.where((e) => e.$1 == 'registration').map((e) => DateTime.tryParse(e.$2)).firstOrNull;
    return [
      if (created != null && DateTime.now().difference(created).inDays < 60)
        Glass(tint: AppColors.red, child: Text('This domain was registered only ${DateTime.now().difference(created).inDays} days ago. Brand-new domains are common in phishing.', style: T.title)),
      Glass(
        child: InfoGrid([
          ('Name', '${w['ldhName'] ?? w['name'] ?? ''}'),
          ('Status', (w['status'] as List? ?? []).join(', ')),
          for (final e in events) (e.$1, e.$2),
          for (final e in ents) (e.$1, e.$2),
          ('Name servers', [for (final n in (w['nameservers'] as List? ?? [])) n['ldhName']].join(', ')),
        ], minWidth: 280),
      ),
    ];
  }

  List<Widget> _cert() => cert == null
      ? [Text('Connects to the site and reads its certificate, even a bad one, so you can see who issued it and when it expires.', style: T.small)]
      : [
          Glass(
            tint: cert!['Trusted by macOS'] == 'Yes' ? AppColors.green : AppColors.red,
            child: InfoGrid([for (final e in cert!.entries) (e.key, e.value)], minWidth: 300),
          ),
        ];

  List<Widget> _heads() {
    if (heads == null) return [Text('Shows which browser protections the site turns on.', style: T.small)];
    final h = heads!;
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CardHeader(Icons.shield_moon_rounded, h.$1 >= 5 ? AppColors.green : (h.$1 >= 3 ? AppColors.amber : AppColors.red), '${h.$1} of ${h.$2.length} protections on'),
          const SizedBox(height: 8),
          for (final e in h.$2)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(e.$2 != null ? Icons.check_circle_rounded : Icons.cancel_rounded, color: e.$2 != null ? AppColors.green : AppColors.red),
              title: Text(e.$1, style: _mono),
              subtitle: Text(e.$2 == null ? e.$3 : '${e.$3}\n${e.$2}', style: T.small),
            ),
        ]),
      ),
      if (h.$3.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.info_rounded, AppColors.blue, 'What the server tells about itself', subtitle: 'Software names and versions help attackers pick an exploit.'),
            InfoGrid([for (final e in h.$3.entries) (e.key, e.value)], minWidth: 260),
          ]),
        ),
    ];
  }

  List<Widget> _ports() => [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.door_front_door_rounded, AppColors.cyan, 'Quick port check (no Nmap needed)',
                subtitle: 'Knocks on each port and reads the first words the service says. Use it on your own router, PC and devices only.'),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: scanHost, decoration: const InputDecoration(labelText: 'Device address'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: ports, decoration: const InputDecoration(labelText: 'Ports (e.g. 1-1024, 3389, 8080)'))),
              const SizedBox(width: 12),
              busy ? GlassButton('Stop', icon: Icons.stop_rounded, primary: false, onPressed: () => setState(() => stop = true)) : GlassButton('Scan', icon: Icons.play_arrow_rounded, onPressed: _scan),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              ActionChip(label: const Text('Common'), onPressed: () => ports.text = commonPorts.keys.join(',')),
              ActionChip(label: const Text('1-1024'), onPressed: () => ports.text = '1-1024'),
              ActionChip(label: const Text('All 65535'), onPressed: () => ports.text = '1-65535'),
            ]),
            if (busy) ...[const SizedBox(height: 10), GlassBar(prog, height: 8)],
          ]),
        ),
        if (open != null)
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${open!.length} open', style: T.title),
              for (final p in open!)
                ListTile(
                  dense: true,
                  leading: SizedBox(width: 70, child: Text('${p.$1}', style: T.num.copyWith(fontSize: 16))),
                  title: Text(commonPorts[p.$1] ?? 'Unknown service', style: T.body),
                  subtitle: p.$2.isEmpty ? null : SelectableText(p.$2, style: _mono),
                ),
            ]),
          ),
      ];
}

// keep the json import used (pretty output in WHOIS raw view)
String prettyJson(Object o) => const JsonEncoder.withIndent('  ').convert(o);
