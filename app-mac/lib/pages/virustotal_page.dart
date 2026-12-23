import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';

Future<String> _hashFile(String path) async => (await sha256.bind(File(path).openRead()).first).toString();

/// VirusTotal: checks files (by fingerprint only) and links. Nothing is sent until you press a button.
class VirusTotalPage extends StatefulWidget {
  final bool back;
  const VirusTotalPage({super.key, this.back = true});
  @override
  State<VirusTotalPage> createState() => _VirusTotalPageState();
}

class _VirusTotalPageState extends State<VirusTotalPage> {
  static const _web = 'https://www.virustotal.com';
  final link = TextEditingController();
  final keyC = TextEditingController();
  String? path, hash, err, linkErr;
  int size = 0;
  bool hashing = false, fBusy = false, lBusy = false;
  Map? fRes, lRes;
  bool fUnknown = false, lUnknown = false;

  String? get _key => Store.get('vt_key');

  Future<(int, Map?)> _api(String method, String p, {String? form}) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final r = await c.openUrl(method, Uri.parse('$_web/api/v3$p'));
      r.headers.set('x-apikey', _key!);
      r.headers.set('accept', 'application/json');
      if (form != null) {
        r.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
        r.write(form);
      }
      final res = await r.close().timeout(const Duration(seconds: 30));
      final t = await utf8.decodeStream(res);
      Map? j;
      try {
        j = jsonDecode(t) as Map;
      } catch (_) {}
      return (res.statusCode, j);
    } finally {
      c.close();
    }
  }

  String _why(int code, Map? j) => switch (code) {
        401 => 'The API key was not accepted',
        429 => 'Too many checks — the free key allows 4 a minute. Wait a bit.',
        _ => '${(j?['error'] as Map?)?['message'] ?? 'VirusTotal answered $code'}',
      };

  Future<void> _pick() async {
    final f = await openFile();
    if (f == null) return;
    setState(() {
      path = f.path;
      hash = null;
      fRes = null;
      fUnknown = false;
      err = null;
      hashing = true;
    });
    size = await File(f.path).length();
    final h = await compute(_hashFile, f.path);
    if (!mounted) return;
    setState(() {
      hash = h;
      hashing = false;
    });
    if (_key != null) _checkFile();
  }

  Future<void> _checkFile() async {
    setState(() {
      fBusy = true;
      err = null;
    });
    try {
      final (code, j) = await _api('GET', '/files/$hash');
      fUnknown = code == 404;
      if (code == 200) {
        fRes = j?['data']?['attributes'] as Map?;
      } else if (code != 404) {
        err = _why(code, j);
      }
    } catch (e) {
      err = 'Could not reach VirusTotal';
    }
    if (mounted) setState(() => fBusy = false);
  }

  String _urlId(String u) => base64Url.encode(utf8.encode(u)).replaceAll('=', '');

  Future<void> _checkLink({bool submit = false}) async {
    final u = link.text.trim();
    if (u.isEmpty) return;
    setState(() {
      lBusy = true;
      linkErr = null;
    });
    try {
      if (submit) {
        final (code, j) = await _api('POST', '/urls', form: 'url=${Uri.encodeQueryComponent(u)}');
        if (code >= 400) {
          linkErr = _why(code, j);
        } else {
          linkErr = 'Sent for scanning. Check again in about a minute.';
          lUnknown = false;
        }
      } else {
        final (code, j) = await _api('GET', '/urls/${_urlId(u)}');
        lUnknown = code == 404;
        lRes = code == 200 ? j?['data']?['attributes'] as Map? : null;
        if (code != 200 && code != 404) linkErr = _why(code, j);
      }
    } catch (e) {
      linkErr = 'Could not reach VirusTotal';
    }
    if (mounted) setState(() => lBusy = false);
  }

  Widget _verdict(Map a) {
    final s = (a['last_analysis_stats'] as Map?) ?? {};
    int n(String k) => (s[k] as num?)?.toInt() ?? 0;
    final bad = n('malicious'), sus = n('suspicious');
    final total = s.values.whereType<num>().fold<num>(0, (x, y) => x + y);
    final color = bad > 0 ? AppColors.red : (sus > 0 ? AppColors.amber : AppColors.green);
    final label = (a['popular_threat_classification'] as Map?)?['suggested_threat_label'];
    final when = (a['last_analysis_date'] as num?)?.toInt();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 12),
      BigStats([
        ('Flagged as harmful', '$bad / $total', color),
        ('Suspicious', '$sus', AppColors.amber),
        ('Clean', '${n('harmless') + n('undetected')}', AppColors.green),
      ]),
      const SizedBox(height: 8),
      Text(
          bad > 0
              ? 'Careful: $bad virus scanners think this is harmful${label != null ? ' ($label)' : ''}. Don\'t open it.'
              : sus > 0
                  ? 'Mostly fine, but $sus scanners find it suspicious. Only open it if you trust where it came from.'
                  : 'No scanner found anything harmful.',
          style: T.title.copyWith(color: color)),
      if (when != null) Text('Last scanned ${DateTime.fromMillisecondsSinceEpoch(when * 1000).toString().substring(0, 16)}', style: T.sub),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = _key != null;
    return GlassPage(
      title: 'VirusTotal',
      subtitle: 'Check a file or link with 70+ virus scanners',
      back: widget.back,
      children: [
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.insert_drive_file_rounded, AppColors.cyan, 'Check a file',
                subtitle: 'Satas makes a fingerprint (SHA-256) of the file. Only the fingerprint is looked up, the file itself never leaves your Mac.'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              GlassButton(hashing ? 'Reading file…' : 'Pick a file', icon: Icons.folder_open_rounded, busy: hashing, onPressed: hashing ? null : _pick),
              if (hash != null) GlassButton('Open on VirusTotal', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink('$_web/gui/file/$hash')),
              if (hash != null && hasKey) GlassButton('Check again', icon: Icons.refresh_rounded, primary: false, busy: fBusy, onPressed: fBusy ? null : _checkFile),
            ]),
            if (path != null) ...[
              const SizedBox(height: 12),
              Text(path!.split('/').last, style: T.title),
              Text('${fmtBytes(size)}${hash != null ? ' • $hash' : ''}', style: T.small),
            ],
            if (fRes != null) _verdict(fRes!),
            if (fUnknown) ...[
              const SizedBox(height: 10),
              Text('VirusTotal has never seen this file. You can upload it on their website to scan it — only do that if it holds nothing private, because uploaded files can be seen by security companies.', style: T.sub),
              const SizedBox(height: 8),
              GlassButton('Upload on website', icon: Icons.upload_rounded, primary: false, onPressed: () => PhoneApi.openLink('$_web/gui/home/upload')),
            ],
            if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: T.sub.copyWith(color: AppColors.red))),
            if (hash != null && !hasKey) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Add a free API key below to see the result here instead of in the browser.', style: T.small)),
          ]),
        ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.link_rounded, AppColors.violet, 'Check a link, website or IP', subtitle: 'Paste it here. Nothing is sent until you press a button.'),
            const SizedBox(height: 12),
            TextField(controller: link, decoration: const InputDecoration(hintText: 'https://example.com/…', prefixIcon: Icon(Icons.public_rounded)), onSubmitted: (_) => hasKey ? _checkLink() : null),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (hasKey) GlassButton('Check here', icon: Icons.shield_rounded, busy: lBusy, onPressed: lBusy ? null : _checkLink),
              GlassButton('Open on VirusTotal', icon: Icons.open_in_new_rounded, primary: !hasKey, onPressed: () {
                final u = link.text.trim();
                if (u.isNotEmpty) PhoneApi.openLink('$_web/gui/search/${Uri.encodeComponent(Uri.encodeComponent(u))}');
              }),
              if (lUnknown) GlassButton('Scan this link now', icon: Icons.send_rounded, primary: false, busy: lBusy, onPressed: lBusy ? null : () => _checkLink(submit: true)),
            ]),
            if (lRes != null) _verdict(lRes!),
            if (lUnknown) Padding(padding: const EdgeInsets.only(top: 8), child: Text('VirusTotal has not checked this link yet.', style: T.sub)),
            if (linkErr != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(linkErr!, style: T.sub)),
          ]),
        ),
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardHeader(Icons.key_rounded, AppColors.amber, hasKey ? 'API key saved' : 'API key (optional)',
                subtitle: hasKey
                    ? 'Results show right here. The key is kept locked to this account.'
                    : 'Without a key, buttons open the VirusTotal website. With a free key, results show inside Satas.'),
            const SizedBox(height: 12),
            if (!hasKey) ...[
              TextField(controller: keyC, obscureText: true, decoration: const InputDecoration(hintText: 'Paste your VirusTotal API key')),
              const SizedBox(height: 12),
            ],
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (!hasKey)
                GlassButton('Save key', icon: Icons.save_rounded, onPressed: () {
                  if (keyC.text.trim().length < 20) return;
                  Store.put('vt_key', keyC.text.trim());
                  keyC.clear();
                  setState(() {});
                }),
              if (!hasKey) GlassButton('Get a free key', icon: Icons.open_in_new_rounded, primary: false, onPressed: () => PhoneApi.openLink('$_web/gui/my-apikey')),
              if (hasKey)
                GlassButton('Remove key', icon: Icons.delete_rounded, primary: false, onPressed: () {
                  Store.put('vt_key', null);
                  setState(() {
                    fRes = null;
                    lRes = null;
                  });
                }),
            ]),
          ]),
        ),
      ],
    );
  }
}
