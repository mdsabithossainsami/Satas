import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../ui/glass.dart';
import '../../ui/theme.dart';
import '../../win/cyber/lab.dart';
import '../../win/safe_native.dart';

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 13);

/// Offline toolkit: encode/decode, hashes, JWT, time, passwords, regex, subnets. Nothing leaves the Mac
/// (except the optional "seen in leaks" check, which sends only 5 characters of a hash).
class ToolkitPage extends StatefulWidget {
  final int start;
  const ToolkitPage({super.key, this.start = 0});
  @override
  State<ToolkitPage> createState() => _ToolkitPageState();
}

class _ToolkitPageState extends State<ToolkitPage> {
  late int view = widget.start;
  static const views = ['Encode / decode', 'Hashes', 'JWT', 'Time', 'Password', 'Regex', 'Subnet'];

  // codec
  final cin = TextEditingController(), ckey = TextEditingController();
  String op = 'Base64 decode', cout = '';
  final chain = <String>[];
  // hash
  final hin = TextEditingController(), hcmp = TextEditingController();
  Map<String, String> hashes = {};
  String? hfile;
  bool hbusy = false;
  // jwt
  final jin = TextEditingController();
  // time
  final tin = TextEditingController(text: '${DateTime.now().millisecondsSinceEpoch ~/ 1000}');
  // password
  final pin = TextEditingController();
  bool pshow = false;
  int? pwnCount;
  bool pwnBusy = false;
  // regex
  final rx = TextEditingController(text: r'\b\d{1,3}(\.\d{1,3}){3}\b'), rtext = TextEditingController(text: 'Router 192.168.0.1 and DNS 1.1.1.1');
  bool rCase = false;
  // subnet
  final sin = TextEditingController(text: '192.168.0.10/24');

  void _run() {
    final c = codecs[op]!;
    try {
      cout = c.$1(cin.text, ckey.text);
    } catch (e) {
      cout = 'Could not: ${e is FormatException ? e.message : e}';
    }
    setState(() {});
  }

  String _autoGuess(String s) {
    final t = s.trim();
    if (RegExp(r'^eyJ[\w-]+\.[\w-]+').hasMatch(t)) return 'Looks like a JWT: use the JWT tab';
    if (RegExp(r'^[01\s]+$').hasMatch(t) && t.replaceAll(RegExp(r'\s'), '').length % 8 == 0) return 'Looks like binary';
    if (RegExp(r'^([0-9a-fA-F]{2}[\s:]?)+$').hasMatch(t) && t.length > 6) return 'Looks like hex';
    if (RegExp(r'^[A-Za-z0-9+/_-]+=*$').hasMatch(t) && t.length % 4 == 0 && t.length > 8) return 'Looks like Base64';
    if (RegExp(r'%[0-9A-Fa-f]{2}').hasMatch(t)) return 'Looks URL-encoded';
    if (RegExp(r'^[.\-/ ]+$').hasMatch(t)) return 'Looks like Morse';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'Toolkit',
      subtitle: 'CTF and everyday security helpers, all offline',
      back: true,
      children: [
        Segmented(options: views, selected: view, onChanged: (i) => setState(() => view = i)),
        ...switch (view) { 0 => _codec(), 1 => _hash(), 2 => _jwt(), 3 => _time(), 4 => _pass(), 5 => _regex(), _ => _subnet() },
      ],
    );
  }

  List<Widget> _codec() {
    final guess = _autoGuess(cin.text);
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: cin, maxLines: 5, minLines: 3, style: _mono, decoration: const InputDecoration(labelText: 'Input'), onChanged: (_) => _run()),
          if (guess.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(guess, style: T.small.copyWith(color: AppColors.cyan))),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in codecs.keys)
              ChoiceChip(label: Text(k), selected: op == k, onSelected: (_) {
                op = k;
                _run();
              }),
          ]),
          if (codecs[op]!.$2) ...[const SizedBox(height: 10), TextField(controller: ckey, decoration: const InputDecoration(labelText: 'Key'), onChanged: (_) => _run())],
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('Output', style: T.title),
            const Spacer(),
            TextButton.icon(
                onPressed: cout.isEmpty
                    ? null
                    : () {
                        chain.add(op);
                        cin.text = cout;
                        _run();
                      },
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                label: const Text('Use as input')),
            IconButton(tooltip: 'Copy', onPressed: () => copyText(context, cout), icon: const Icon(Icons.copy_rounded, size: 18)),
          ]),
          SelectableText(cout.isEmpty ? '—' : cout, style: _mono),
          if (chain.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Steps so far: ${chain.join(' → ')}', style: T.small)),
        ]),
      ),
    ];
  }

  Future<void> _hashFile() async {
    final f = await openFile();
    if (f == null) return;
    setState(() {
      hbusy = true;
      hfile = f.path;
    });
    final r = <String, String>{};
    for (final a in [md5, sha1, sha256, sha512]) {
      r[a == md5 ? 'MD5' : a == sha1 ? 'SHA-1' : a == sha256 ? 'SHA-256' : 'SHA-512'] = (await a.bind(File(f.path).openRead()).first).toString();
    }
    setState(() {
      hashes = r;
      hbusy = false;
    });
  }

  void _hashText() {
    final b = utf8.encode(hin.text);
    setState(() {
      hfile = null;
      hashes = {'MD5': md5.convert(b).toString(), 'SHA-1': sha1.convert(b).toString(), 'SHA-256': sha256.convert(b).toString(), 'SHA-512': sha512.convert(b).toString()};
    });
  }

  List<Widget> _hash() {
    final cmp = hcmp.text.trim().toLowerCase();
    final ids = identifyHash(hin.text);
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: hin, style: _mono, decoration: const InputDecoration(labelText: 'Text to hash, or a hash to identify'), onChanged: (_) => _hashText()),
          if (hin.text.trim().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('If this is a hash, it is probably: ${ids.join(' or ')}', style: T.small.copyWith(color: AppColors.cyan))),
          const SizedBox(height: 10),
          Row(children: [
            GlassButton('Hash a file…', icon: Icons.insert_drive_file_rounded, primary: false, busy: hbusy, onPressed: _hashFile),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: hcmp, style: _mono, decoration: const InputDecoration(labelText: 'Expected hash (from the download page) to compare'), onChanged: (_) => setState(() {}))),
          ]),
        ]),
      ),
      if (hashes.isNotEmpty)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (hfile != null) Text(hfile!, style: T.small),
            for (final e in hashes.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: cmp.isEmpty ? null : Icon(e.value == cmp ? Icons.check_circle_rounded : Icons.circle_outlined, color: e.value == cmp ? AppColors.green : AppColors.faint),
                title: Text(e.key, style: T.sub),
                subtitle: SelectableText(e.value, style: _mono),
                trailing: IconButton(icon: const Icon(Icons.copy_rounded, size: 18), onPressed: () => copyText(context, e.value)),
              ),
            if (cmp.isNotEmpty) Text(hashes.values.contains(cmp) ? 'Match: the file is exactly what the publisher made.' : 'No match: the file is different (damaged or swapped).',
                style: T.title.copyWith(color: hashes.values.contains(cmp) ? AppColors.green : AppColors.red)),
          ]),
        ),
    ];
  }

  List<Widget> _jwt() {
    (Map<String, dynamic>, Map<String, dynamic>, List<String>)? r;
    String? err;
    if (jin.text.trim().isNotEmpty) {
      try {
        r = decodeJwt(jin.text);
      } catch (e) {
        err = '$e';
      }
    }
    const enc = JsonEncoder.withIndent('  ');
    return [
      Glass(child: TextField(controller: jin, maxLines: 4, minLines: 2, style: _mono, decoration: const InputDecoration(labelText: 'Paste a JWT (eyJ…)'), onChanged: (_) => setState(() {}))),
      if (err != null) Text(err, style: T.sub.copyWith(color: AppColors.red)),
      if (r != null) ...[
        Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Header', style: T.title), SelectableText(enc.convert(r.$1), style: _mono)])),
        Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Payload (anyone can read this part)', style: T.title), SelectableText(enc.convert(r.$2), style: _mono)])),
        if (r.$3.isNotEmpty) Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final n in r.$3) Text('• $n', style: T.body)])),
      ],
      Text('Decoded on this Mac. A JWT is only signed, not encrypted: never put secrets in one.', style: T.small),
    ];
  }

  List<Widget> _time() => [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: tin, style: _mono, decoration: const InputDecoration(labelText: 'Unix time, milliseconds, Windows FILETIME or a date'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            TextButton(onPressed: () => setState(() => tin.text = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}'), child: const Text('Now')),
          ]),
        ),
        Glass(child: InfoGrid(convertTime(tin.text), minWidth: 280)),
      ];

  List<Widget> _pass() {
    final s = passwordStrength(pin.text);
    final col = s.$1 >= 70 ? AppColors.green : (s.$1 >= 45 ? AppColors.amber : AppColors.red);
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: pin,
            obscureText: !pshow,
            decoration: InputDecoration(labelText: 'Password to test', suffixIcon: IconButton(icon: Icon(pshow ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => pshow = !pshow))),
            onChanged: (_) => setState(() => pwnCount = null),
          ),
          const SizedBox(height: 14),
          if (pin.text.isNotEmpty) ...[
            GlassBar((s.$1 / 100).clamp(0, 1), colors: [col, col], height: 10),
            const SizedBox(height: 10),
            Text('${s.$1.round()} bits • a fast offline attack needs about ${s.$2}', style: T.title.copyWith(color: col)),
            if (s.$3.isNotEmpty) Text('Weak spots: ${s.$3}', style: T.sub),
            const SizedBox(height: 12),
            Row(children: [
              GlassButton('Seen in data leaks?', icon: Icons.travel_explore_rounded, primary: false, busy: pwnBusy, onPressed: () async {
                setState(() => pwnBusy = true);
                try {
                  final n = await pwned(pin.text);
                  setState(() => pwnCount = n);
                } catch (e) {
                  if (mounted) toast(context, 'Could not check: $e');
                }
                if (mounted) setState(() => pwnBusy = false);
              }),
              const SizedBox(width: 12),
              if (pwnCount != null)
                Expanded(
                    child: Text(pwnCount == 0 ? 'Not found in any known leak.' : 'Found $pwnCount times in leaks. Do not use it anywhere.',
                        style: T.title.copyWith(color: pwnCount == 0 ? AppColors.green : AppColors.red))),
            ]),
            Text('The leak check sends only the first 5 characters of the password\'s SHA-1 hash to haveibeenpwned.com (k-anonymity). The password never leaves the Mac.', style: T.small),
          ],
        ]),
      ),
      Text('Good passwords: 4 or more random words (e.g. "lamp-river-tiger-oven"), or a password manager. Length beats symbols.', style: T.sub),
    ];
  }

  List<Widget> _regex() {
    RegExp? re;
    String? err;
    try {
      re = RegExp(rx.text, caseSensitive: rCase, multiLine: true);
    } catch (e) {
      err = '$e';
    }
    final ms = re == null || rx.text.isEmpty ? <RegExpMatch>[] : re.allMatches(rtext.text).take(500).toList();
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in ms) {
      if (m.start < last || m.end == m.start) continue;
      spans.add(TextSpan(text: rtext.text.substring(last, m.start)));
      spans.add(TextSpan(text: m.group(0), style: TextStyle(backgroundColor: AppColors.cyan.withValues(alpha: 0.35), color: AppColors.text)));
      last = m.end;
    }
    spans.add(TextSpan(text: rtext.text.substring(last)));
    return [
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: rx, style: _mono, decoration: InputDecoration(labelText: 'Pattern', errorText: err), onChanged: (_) => setState(() {})),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: rCase, onChanged: (v) => setState(() => rCase = v ?? false), title: const Text('Match case')),
          TextField(controller: rtext, maxLines: 6, minLines: 3, style: _mono, decoration: const InputDecoration(labelText: 'Text'), onChanged: (_) => setState(() {})),
        ]),
      ),
      Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${ms.length} match${ms.length == 1 ? '' : 'es'}', style: T.title),
          const SizedBox(height: 6),
          SelectableText.rich(TextSpan(style: _mono.copyWith(color: AppColors.sub), children: spans)),
          for (final m in ms.take(30))
            if (m.groupCount > 0) Text('Groups: ${[for (var i = 1; i <= m.groupCount; i++) m.group(i)].join(' | ')}', style: T.small),
        ]),
      ),
    ];
  }

  List<Widget> _subnet() => [
        Glass(child: TextField(controller: sin, style: _mono, decoration: const InputDecoration(labelText: 'Address/size, e.g. 10.0.5.20/22'), onChanged: (_) => setState(() {}))),
        Glass(child: InfoGrid(subnetInfo(sin.text), minWidth: 240)),
      ];
}
