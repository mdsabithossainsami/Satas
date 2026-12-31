import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart' show Json;
import '../ui/glass.dart';
import '../ui/skin.dart' show rad;
import '../ui/theme.dart';
import 'downloader_page.dart' show analyzeLink;
import 'page_reader.dart';

/// A small private browser: open a site, play the video you want, tap Download.
/// Links that try to open other apps are blocked. Search uses DuckDuckGo.
class WebBrowserPage extends StatefulWidget {
  final String start;
  const WebBrowserPage({super.key, required this.start});
  @override
  State<WebBrowserPage> createState() => _WebBrowserPageState();
}

class _WebBrowserPageState extends State<WebBrowserPage> {
  late final WebViewController web;
  final address = TextEditingController();
  final focus = FocusNode();
  String url = '';
  int progress = 0;
  bool canBack = false, canForward = false;
  List<Json> found = [];
  Timer? _sniffer;

  /// Looks inside the page for videos and sounds: <video>/<audio> tags, streams (m3u8/mpd) and media files
  /// the page has loaded, plus embedded players (iframes). Runs only inside this page; nothing is sent anywhere.
  static const _sniffJs = r"""
(function(){
 var out=[],seen={};
 function kind(u){var l=u.toLowerCase(),p=l.split('?')[0];
  if(/\.m3u8$/.test(p)||/[?&](format|type)=m3u8/.test(l)) return 'hls';
  if(/\.mpd$/.test(p)) return 'dash';
  if(/\.(mp4|webm|mov|mkv|m4v|3gp|flv)$/.test(p)) return 'video';
  if(/\.(mp3|m4a|aac|ogg|opus|wav|flac)$/.test(p)) return 'audio';
  return null;}
 function add(u,t){if(!u||u.indexOf('blob:')==0||u.indexOf('data:')==0)return;
  try{u=new URL(u,location.href).href}catch(e){return}
  if(seen[u])return;seen[u]=1;out.push({url:u,type:t});}
 document.querySelectorAll('video,audio,source').forEach(function(e){var u=e.currentSrc||e.src;
  if(u){add(u,kind(u)||(e.tagName=='AUDIO'?'audio':'video'));}});
 try{performance.getEntriesByType('resource').forEach(function(r){var k=kind(r.name);if(k)add(r.name,k);});}catch(e){}
 document.querySelectorAll('iframe').forEach(function(f){var u=f.src||'';
  if(/youtube\.com\/embed|player\.vimeo|dailymotion\.com\/embed|facebook\.com\/plugins\/video|streamable|ok\.ru\/videoembed|rumble\.com\/embed|player\./i.test(u))add(u,'page');});
 var rank={hls:0,dash:1,video:2,page:3,audio:4};
 out.sort(function(a,b){return rank[a.type]-rank[b.type]});
 return JSON.stringify(out.slice(0,30));
})()
""";

  @override
  void initState() {
    super.initState();
    url = widget.start;
    address.text = _pretty(url);
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) => setState(() => progress = p),
        onPageStarted: _changed,
        onPageFinished: _changed,
        onUrlChange: (c) => _changed(c.url),
        onNavigationRequest: (r) {
          final s = Uri.tryParse(r.url)?.scheme ?? '';
          // intent://, market://, fb:// … would open other apps; stay inside Satas
          return s == 'http' || s == 'https' || s == 'about' || s == 'data' || s == 'blob' ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
      ))
      ..loadRequest(Uri.parse(url));
    _sniffer = Timer.periodic(const Duration(seconds: 3), (_) => _sniff());
  }

  Future<List<Json>> _sniff() async {
    try {
      var r = await web.runJavaScriptReturningResult(_sniffJs);
      // Android hands back the JSON text as a quoted string
      if (r is String && r.startsWith('"')) r = jsonDecode(r);
      final l = (jsonDecode('$r') as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      if (mounted && l.length != found.length) setState(() => found = l);
      return l;
    } catch (_) {
      return found;
    }
  }

  @override
  void dispose() {
    _sniffer?.cancel();
    address.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _changed(String? u) async {
    if (u == null || !mounted) return;
    if (u != url && found.isNotEmpty) setState(() => found = []);
    final b = await web.canGoBack();
    final f = await web.canGoForward();
    if (!mounted) return;
    setState(() {
      url = u;
      canBack = b;
      canForward = f;
      if (!focus.hasFocus) address.text = _pretty(u);
    });
  }

  String _pretty(String u) {
    final p = Uri.tryParse(u);
    if (p == null) return u;
    return '${p.host.replaceFirst('www.', '')}${p.path == '/' ? '' : p.path}';
  }

  void _go(String text) {
    focus.unfocus();
    final t = text.trim();
    if (t.isEmpty) return;
    Uri target;
    if (RegExp(r'^https?://').hasMatch(t)) {
      target = Uri.parse(t);
    } else if (!t.contains(' ') && RegExp(r'^[\w-]+(\.[\w-]+)+(/.*)?$').hasMatch(t)) {
      target = Uri.parse('https://$t');
    } else {
      target = Uri.https('duckduckgo.com', '/', {'q': t});
    }
    web.loadRequest(target);
  }

  Future<void> _download() async {
    final u = await web.currentUrl() ?? url;
    if (!mounted) return;
    if (u.startsWith('https://duckduckgo.com') || u == widget.start) {
      toast(context, 'Open a video first, then tap Download');
      return;
    }
    Json? items;
    String? ua;
    try {
      items = await lookAtPage(web);
    } catch (_) {}
    try {
      final r = await web.runJavaScriptReturningResult('navigator.userAgent');
      ua = r is String && r.startsWith('"') ? jsonDecode(r) as String : '$r';
    } catch (_) {}
    if (!mounted) return;
    analyzeLink(context, u, fromBrowser: true, found: items, ua: ua);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !canBack,
      onPopInvokedWithResult: (did, _) {
        if (!did && canBack) web.goBack();
      },
      child: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
            child: Row(children: [
              IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: AppColors.text)),
              Expanded(
                child: TextField(
                  controller: address,
                  focusNode: focus,
                  style: T.body,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  enableIMEPersonalizedLearning: false,
                  onTap: () {
                    address.text = url;
                    address.selection = TextSelection(baseOffset: 0, extentOffset: url.length);
                  },
                  onSubmitted: _go,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search or type a site',
                    prefixIcon: Icon(url.startsWith('https') ? Icons.lock_rounded : Icons.public_rounded, size: 16, color: AppColors.sub),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.07),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(rad(18)), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
              IconButton(tooltip: 'Reload', onPressed: web.reload, icon: const Icon(Icons.refresh_rounded, color: AppColors.text)),
            ]),
          ),
          SizedBox(
            height: 2,
            child: progress < 100 ? LinearProgressIndicator(value: progress / 100, color: AppColors.cyan, backgroundColor: Colors.transparent) : null,
          ),
          Expanded(child: WebViewWidget(controller: web)),
          Container(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            decoration: BoxDecoration(color: AppColors.bg0.withValues(alpha: 0.95), border: const Border(top: BorderSide(color: AppColors.line))),
            child: Row(children: [
              IconButton(onPressed: canBack ? web.goBack : null, icon: const Icon(Icons.arrow_back_rounded), color: AppColors.text),
              IconButton(onPressed: canForward ? web.goForward : null, icon: const Icon(Icons.arrow_forward_rounded), color: AppColors.text),
              IconButton(onPressed: () => web.loadRequest(Uri.parse(widget.start)), icon: const Icon(Icons.home_rounded), color: AppColors.text),
              const Spacer(),
              GlassButton(found.isEmpty ? 'Download' : 'Download · ${found.length}', icon: Icons.download_rounded, onPressed: _download),
            ]),
          ),
        ]),
      ),
    );
  }
}
