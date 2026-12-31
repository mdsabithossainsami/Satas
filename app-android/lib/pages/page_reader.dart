// Opens a page in Satas's own small browser, in a window you can see, and notes the pictures and videos it shows.
// For sites that build themselves with scripts, where the plain page holds nothing.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart' show Json;
import '../core/page_look.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';

/// Streams the page has loaded; the page itself often only names a "blob:".
const pageStreams = r'''
(function(){var o=[],s={};try{performance.getEntriesByType('resource').forEach(function(r){var p=r.name.split('?')[0].toLowerCase(),h='';
 if(!/\.(m3u8|mpd)$/.test(p))return;try{h=new URL(r.name).host}catch(e){}if(s[h])return;s[h]=1;o.push({url:r.name,kind:'Video stream',main:true})})}catch(e){}
return JSON.stringify(o)})()
''';

/// What the page in [web] shows now, in the form of a "media" result.
Future<Json> lookAtPage(WebViewController web) async {
  Future<dynamic> js(String code) async {
    var r = await web.runJavaScriptReturningResult(code);
    if (r is String && r.startsWith('"')) r = jsonDecode(r); // Android hands the text back in quotes
    return jsonDecode('$r');
  }

  final d = await js(pageLook) as Map;
  final streams = (await js(pageStreams) as List).whereType<Map>().toList();
  final had = <String>{}, l = <Map<String, dynamic>>[];
  for (final e in [...streams, ...(d['items'] as List).whereType<Map>()]) {
    final u = Uri.tryParse('${e['url']}');
    if (u == null || !had.add(e['kind'] == 'Picture' ? '${u.host}${u.path}' : '$u')) continue;
    l.add({...e, 'title': pageItemName(u, '${e['kind']}', '${d['title']}', l.length)});
  }
  return pageResult(l, Uri.parse('${d['url']}'), '${d['title']}', '${d['thumb'] ?? ''}');
}

/// Shows the page while it is read. Null = closed, or nothing there.
Future<Json?> readPageInWindow(BuildContext context, String url) => showDialog<Json>(context: context, barrierDismissible: false, builder: (_) => _PageWindow(url));

class _PageWindow extends StatefulWidget {
  final String url;
  const _PageWindow(this.url);
  @override
  State<_PageWindow> createState() => _PageWindowState();
}

class _PageWindowState extends State<_PageWindow> {
  late final WebViewController web;
  final _loaded = Completer<void>();
  int found = 0;
  bool over = false;

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) => _loaded.isCompleted ? null : _loaded.complete(),
        onNavigationRequest: (r) => const {'http', 'https', 'about', 'data', 'blob'}.contains(Uri.tryParse(r.url)?.scheme) ? NavigationDecision.navigate : NavigationDecision.prevent,
      ))
      ..loadRequest(Uri.parse(widget.url));
    _run();
  }

  Future<void> _run() async {
    await _loaded.future.timeout(const Duration(seconds: 15), onTimeout: () {});
    final all = <String, Map<String, dynamic>>{}; // some pages take away what is out of sight
    Json last = {};
    var still = 0;
    for (var i = 0; i < 10 && still < 4 && mounted && !over; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final before = all.length;
      try {
        await web.runJavaScript('document.querySelectorAll("video").forEach(function(v){try{v.muted=true;v.play().catch(function(){})}catch(e){}});window.scrollBy(0,innerHeight*0.9)');
        last = await lookAtPage(web);
        for (final e in (last['entries'] as List).cast<Map<String, dynamic>>()) {
          all.putIfAbsent('${e['kind']}${e['url']}', () => e);
        }
      } catch (_) {}
      all.length == before ? still++ : still = 0;
      if (mounted) setState(() => found = all.values.where((e) => e['main'] == true).length);
    }
    if (!mounted || over) return;
    Navigator.pop(context, all.isEmpty ? null : pageResult(all.values.toList(), Uri.parse('${last['page'] ?? widget.url}'), '${last['title'] ?? ''}', '${last['thumbnail'] ?? ''}'));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(found == 0 ? 'Looking at the page…' : '$found found so far…', style: T.title),
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        content: SizedBox(
          width: 340,
          height: 380,
          child: ClipRRect(borderRadius: BorderRadius.circular(rad(16)), child: WebViewWidget(controller: web)),
        ),
        actions: [
          TextButton(
              onPressed: () {
                over = true;
                Navigator.pop(context);
              },
              child: const Text('Cancel')),
        ],
      );
}
