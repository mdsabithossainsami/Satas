// "Web eye": opens a page in a browser that is already on this computer (Brave, Chrome, Edge…), in a separate, empty
// profile that belongs to Satas, and notes the pictures, videos and streams the page loads. For sites that build
// themselves with scripts, where the plain page holds nothing. The user's own browser profile is never touched.
// The same file is in Satas for Windows and Linux.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'page_look.dart';

const _win = [
  r'BraveSoftware\Brave-Browser\Application\brave.exe', r'Google\Chrome\Application\chrome.exe', r'Microsoft\Edge\Application\msedge.exe', //
  r'Vivaldi\Application\vivaldi.exe', r'Chromium\Application\chrome.exe', r'Yandex\YandexBrowser\Application\browser.exe',
];
const _linux = ['brave-browser', 'brave', 'google-chrome-stable', 'google-chrome', 'chromium', 'chromium-browser', 'microsoft-edge-stable', 'vivaldi-stable'];

class WebEye {
  final Process _p;
  final WebSocket _ws;
  final bool visible;
  int _id = 0, _users = 1;
  final _wait = <int, Completer<Map>>{};
  final _pages = <String, EyePage>{}; // by session
  final _late = <String, List<Map>>{};
  final gone = Completer<void>();

  /// Something new was seen (for the window the user looks at).
  void Function()? onSeen;

  WebEye._(this._p, this._ws, this.visible) {
    _ws.listen((d) => _got(jsonDecode('$d') as Map), onDone: _end, onError: (_) => _end());
  }

  static WebEye? _now;
  static Future<WebEye>? _opening;
  static WebEye? get window => _now != null && _now!.visible ? _now : null;

  /// The browser it can use, or null.
  static String? browser() {
    if (Platform.isWindows) {
      for (final p in _win) {
        for (final v in const ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA']) {
          final f = '${Platform.environment[v] ?? ''}\\$p';
          if (File(f).existsSync()) return f;
        }
      }
      return null;
    }
    for (final n in _linux) {
      for (final d in {...(Platform.environment['PATH'] ?? '').split(':'), '/usr/bin', '/snap/bin'}) {
        if (d.isNotEmpty && File('$d/$n').existsSync()) return '$d/$n';
      }
    }
    return null;
  }

  static bool get ready => browser() != null;

  /// Opens it, or joins the one that is open. Give it back with [leave].
  static Future<WebEye> open(Directory profile, {bool show = false}) async {
    if (_opening != null) await _opening!.then((_) {}, onError: (_) {});
    if (_now != null && (_now!.visible || !show)) {
      _now!._users++;
      return _now!;
    }
    if (_now != null) await _now!._close();
    _opening = _start(profile, show);
    try {
      return _now = await _opening!;
    } finally {
      _opening = null;
    }
  }

  static Future<WebEye> _start(Directory profile, bool show) async {
    final exe = browser();
    if (exe == null) throw Exception('No browser of the Chrome family (Brave, Chrome, Edge) is on this computer.');
    profile.createSync(recursive: true);
    final port = File('${profile.path}${Platform.pathSeparator}DevToolsActivePort');
    // one that was left over when Satas was closed in the middle
    if (port.existsSync()) {
      try {
        final l = port.readAsLinesSync();
        final w = await WebSocket.connect('ws://127.0.0.1:${l[0]}${l[1]}').timeout(const Duration(seconds: 2));
        w.add(jsonEncode({'id': 1, 'method': 'Browser.close'}));
        await w.done.timeout(const Duration(seconds: 4), onTimeout: () {});
        await Future<void>.delayed(const Duration(milliseconds: 500));
      } catch (_) {}
      try {
        port.deleteSync();
      } catch (_) {}
    }
    // the control port is on this computer only, with a new number and a secret address each time
    final p = await Process.start(exe, [
      if (!show) ...['--headless=new', '--window-size=1280,1600', '--mute-audio'],
      '--remote-debugging-port=0', '--remote-debugging-address=127.0.0.1', '--user-data-dir=${profile.path}', '--no-first-run', '--no-default-browser-check', //
      '--disable-extensions', '--disable-sync', '--autoplay-policy=no-user-gesture-required', '--disable-features=Translate', '--lang=en-US', 'about:blank',
    ]);
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    try {
      for (var i = 0; ; i++) {
        if (port.existsSync() && port.lengthSync() > 8) break;
        if (i > 100) throw Exception('The browser did not start.');
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      final l = port.readAsLinesSync();
      final e = WebEye._(p, await WebSocket.connect('ws://127.0.0.1:${l[0]}${l[1].trim()}').timeout(const Duration(seconds: 8)), show);
      e._agent = '${(await e._call('Browser.getVersion'))['userAgent']}'.replaceFirst('Headless', '');
      await e._call('Target.setAutoAttach', {'autoAttach': true, 'waitForDebuggerOnStart': false, 'flatten': true});
      return e;
    } catch (_) {
      p.kill();
      rethrow;
    }
  }

  String _agent = '';

  Future<Map> _call(String method, [Map params = const {}, String? session]) {
    final i = ++_id, c = Completer<Map>();
    if (gone.isCompleted) return Future.error(Exception('The browser was closed.'));
    _wait[i] = c;
    _ws.add(jsonEncode({'id': i, 'method': method, 'params': params, 'sessionId': ?session}));
    return c.future.timeout(const Duration(seconds: 20), onTimeout: () {
      _wait.remove(i);
      throw Exception('The page did not answer.');
    });
  }

  void _got(Map m) {
    if (m['id'] != null) {
      final c = _wait.remove(m['id']);
      if (c == null) return;
      m['error'] == null ? c.complete(m['result'] as Map? ?? const {}) : c.completeError(Exception('${(m['error'] as Map)['message']}'));
      return;
    }
    final a = m['params'] as Map? ?? const {};
    if (m['method'] == 'Target.attachedToTarget') {
      final s = '${a['sessionId']}', t = a['targetInfo'] as Map;
      if (t['type'] != 'page' && t['type'] != 'iframe') return;
      // an embedded player reports to the page it is in
      final page = t['type'] == 'iframe' ? _pages[m['sessionId']] : null;
      _pages[s] = page ?? EyePage._(this, '${t['targetId']}', s);
      for (final (c, p) in [
        ('Network.enable', const {}), ('Page.enable', const {}), //
        if (!visible) ('Network.setUserAgentOverride', {'userAgent': _agent}),
        ('Target.setAutoAttach', const {'autoAttach': true, 'waitForDebuggerOnStart': false, 'flatten': true}),
      ]) {
        _call(c, p, s).ignore();
      }
      for (final x in _late.remove(s) ?? const <Map>[]) {
        _pages[s]!._event(x, s);
      }
      return;
    }
    if (m['method'] == 'Target.detachedFromTarget') {
      _pages.remove(a['sessionId']);
      if (visible && _pages.isEmpty) _close();
      return;
    }
    final s = m['sessionId'];
    if (s is String) _pages[s]?._event(m, s);
  }

  void _end() {
    if (_now == this) _now = null;
    if (!gone.isCompleted) gone.complete();
    for (final c in _wait.values) {
      if (!c.isCompleted) c.completeError(Exception('The browser was closed.'));
    }
    _wait.clear();
  }

  /// A new tab.
  Future<EyePage> page() async {
    final id = '${(await _call('Target.createTarget', {'url': 'about:blank'}))['targetId']}';
    for (var i = 0; i < 60; i++) {
      final p = _pages.values.where((p) => p.target == id).firstOrNull;
      if (p != null) return p;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw Exception('The browser gave no page.');
  }

  /// The tab the user looks at: the newest that is a real page.
  Future<EyePage?> front() async {
    EyePage? best;
    for (final p in _pages.values.toSet()) {
      try {
        if (await p.js('document.visibilityState=="visible"&&/^http/.test(location.href)') == true) best = p;
      } catch (_) {}
    }
    return best;
  }

  /// Done with it: closes when nobody else uses it.
  Future<void> leave() async {
    if (--_users <= 0) await _close();
  }

  Future<void> _close() async {
    if (_now == this) _now = null;
    if (!gone.isCompleted) _call('Browser.close').ignore();
    await _p.exitCode.timeout(const Duration(seconds: 6), onTimeout: () {
      _p.kill();
      return -1;
    });
    _end();
  }

  static Future<void> closeWindow() async => window?._close();
}

class EyePage {
  final WebEye eye;
  final String target, session;
  EyePage._(this.eye, this.target, this.session);

  final seen = <String, Map<String, dynamic>>{}; // from the network
  final _docs = <String, String>{}; // address -> request id of a page's text
  Completer<void> _loaded = Completer();

  static final _stream = RegExp(r'\.(m3u8|mpd)$'), _piece = RegExp(r'\.(ts|m4s|cmfv|cmfa|aac)$|/(seg|frag|chunk)[-_]?\d', caseSensitive: false);

  void _event(Map m, String s) {
    final a = m['params'] as Map? ?? const {};
    if (m['method'] == 'Page.loadEventFired' && s == session && !_loaded.isCompleted) _loaded.complete();
    if (m['method'] != 'Network.responseReceived') return;
    final r = a['response'] as Map, url = '${r['url']}', type = '${r['mimeType']}'.toLowerCase();
    if (a['type'] == 'Document' && s == session) _docs[url.split('#').first] = '${a['requestId']}';
    if (!url.startsWith('http') || (r['status'] as num) >= 400) return;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final stream = type.contains('mpegurl') || type.contains('dash+xml') || _stream.hasMatch(path);
    if (!stream && (!type.startsWith('video/') && !type.startsWith('audio/') || _piece.hasMatch(path) || type.contains('mp2t'))) return;
    // pieces of one stream come from one address with other numbers
    final host = Uri.parse(url).host, k = stream ? 'stream $host' : url.split('?').first;
    final head = {for (final e in (r['headers'] as Map? ?? const {}).entries) '${e.key}'.toLowerCase(): '${e.value}'};
    final size = int.tryParse(RegExp(r'/(\d+)$').firstMatch(head['content-range'] ?? '')?[1] ?? head['content-length'] ?? '') ?? 0;
    if (!stream && size > 0 && size < 60 << 10) return;
    final before = seen.length;
    seen.putIfAbsent(k, () => {'url': url, 'kind': stream ? 'Video stream' : type.startsWith('audio/') ? 'Music' : 'Video', if (size > 0) 'size': size, 'main': true});
    if (seen.length != before) eye.onSeen?.call();
  }

  Future<dynamic> js(String code) async {
    final r = await eye._call('Runtime.evaluate', {'expression': code, 'returnByValue': true, 'awaitPromise': true}, session);
    return (r['result'] as Map?)?['value'];
  }

  Future<void> go(String url) async {
    seen.clear();
    _docs.clear();
    _dom.clear();
    _loaded = Completer();
    final r = await eye._call('Page.navigate', {'url': url}, session);
    if (r['errorText'] != null && '${r['errorText']}'.isNotEmpty) throw Exception('No internet connection, or the site did not answer.');
    await _loaded.future.timeout(const Duration(seconds: 15), onTimeout: () {});
  }

  /// The text of the page as the site sent it, before its scripts changed it.
  Future<(String, String)> html(String url) async {
    await go(url);
    final at = '${await js('location.href')}'.split('#').first;
    final id = _docs[at] ?? _docs.values.lastOrNull;
    if (id == null) throw Exception('The site did not answer.');
    final r = await eye._call('Network.getResponseBody', {'requestId': id}, session);
    return (r['base64Encoded'] == true ? utf8.decode(base64Decode('${r['body']}'), allowMalformed: true) : '${r['body']}', at);
  }

  Future<void> close() => eye._call('Target.closeTarget', {'targetId': target}).then((_) {}, onError: (_) {});

  final _dom = <String, Map>{}; // what the page showed on the way down: some pages take away what is out of sight

  Future<Map> _peek() async {
    final d = jsonDecode('${await js(pageLook)}') as Map;
    for (final e in (d['items'] as List).whereType<Map>()) {
      final k = '${e['kind']}${e['url']}', old = _dom[k];
      if (old == null || old['main'] != true && e['main'] == true) _dom[k] = e;
    }
    return d;
  }

  /// Goes down the page once, so that pictures which load late are there too.
  Future<void> scroll() async {
    var n = -1, still = 0;
    for (var i = 0; i < 12 && still < 4; i++) {
      final x = await js('(()=>{document.querySelectorAll("video").forEach(v=>{try{v.muted=true;v.play().catch(()=>{})}catch(e){}});window.scrollBy(0,innerHeight*0.9);return document.images.length+document.querySelectorAll("video").length})()');
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (i.isOdd) await _peek();
      final now = (x is num ? x.toInt() : 0) + seen.length;
      now == n ? still++ : still = 0;
      n = now;
    }
  }

  /// What is on the page now, in the form of a "media" LinkInfo; empty 'entries' when there is nothing.
  Future<Map<String, dynamic>> look() async {
    final d = await _peek();
    final base = Uri.parse('${d['url']}');
    final all = <String, Map<String, dynamic>>{};
    void add(Map<String, dynamic> e) {
      final u = Uri.tryParse('${e['url']}');
      if (u == null || !u.scheme.startsWith('http')) return;
      final k = e['kind'] == 'Picture' ? '${u.host}${u.path}' : '$u';
      if (all.containsKey(k)) return;
      e['title'] = pageItemName(u, '${e['kind']}', '${d['title']}', all.length);
      all[k] = e;
    }

    seen.values.map((e) => {...e}).forEach(add);
    for (final e in _dom.values) {
      add(Map<String, dynamic>.from(e));
    }
    return pageResult(all.values.toList(), base, '${d['title']}', '${d['thumb'] ?? ''}');
  }

  /// The site asks for a proof that a person is there; only the user can give it.
  Future<bool> asksForPerson() async => RegExp(r'^(just a moment|attention required|verify you are|are you a robot|security check)', caseSensitive: false).hasMatch('${await js('document.title')}'.trim());
}
