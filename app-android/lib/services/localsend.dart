import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/sha256.dart';

/// Built-in LocalSend (protocol v2): finds LocalSend devices on the same Wi-Fi
/// and sends/receives files with them. Works with the official LocalSend apps
/// on Windows, Mac, Linux, Android and iPhone.
class Peer {
  final String alias, deviceModel, deviceType, fingerprint, ip, protocol;
  final int port;
  DateTime seen;
  Peer(this.alias, this.deviceModel, this.deviceType, this.fingerprint, this.ip, this.protocol, this.port, this.seen);

  factory Peer.from(Map<String, dynamic> m, String ip) => Peer(
        '${m['alias'] ?? 'Unknown'}',
        '${m['deviceModel'] ?? ''}',
        '${m['deviceType'] ?? 'desktop'}',
        '${m['fingerprint'] ?? ip}',
        ip,
        '${m['protocol'] ?? 'https'}',
        (m['port'] as num?)?.toInt() ?? LocalSend.port,
        DateTime.now(),
      );

  String get base => '$protocol://$ip:$port/api/localsend/v2';
}

class LsFile {
  final String id, name, type;
  final int size;
  final String? preview;
  int done = 0;
  String? savedUri;
  String? path; // for sending
  LsFile(this.id, this.name, this.size, this.type, {this.preview, this.path});
}

enum TransferState { waiting, running, done, declined, failed, cancelled }

class Transfer {
  final bool incoming;
  final String peerName;
  final List<LsFile> files;
  final DateTime started = DateTime.now();
  TransferState state = TransferState.waiting;
  String? message; // text message
  String? error;
  int bytesDone = 0;
  double speed = 0; // bytes/s
  Transfer(this.incoming, this.peerName, this.files);
  int get total => files.fold(0, (a, f) => a + f.size);
  double get progress => total == 0 ? 1 : bytesDone / total;
}

class IncomingRequest {
  final String from;
  final String deviceModel;
  final List<LsFile> files;
  final Completer<bool> answer = Completer<bool>();
  IncomingRequest(this.from, this.deviceModel, this.files);
}

class _Session {
  final String id;
  final Map<String, LsFile> files;
  final Map<String, String> tokens;
  final Transfer transfer;
  _Session(this.id, this.files, this.tokens, this.transfer);
}

class LocalSend extends ChangeNotifier {
  LocalSend._();
  static final instance = LocalSend._();

  static const port = 53317;
  static const group = '224.0.0.167';

  String alias = 'Phone Stats';
  String deviceModel = 'Android';
  String fingerprint = '';
  String? myIp;
  String? error;
  bool started = false;
  bool autoAccept = false;
  bool scanning = false;

  final peers = <String, Peer>{};
  final transfers = <Transfer>[];
  final incoming = ValueNotifier<IncomingRequest?>(null);
  final textMessages = ValueNotifier<(String, String)?>(null); // (from, text)

  HttpServer? _server;
  RawDatagramSocket? _udp;
  Timer? announceTimer;
  _Session? _session;
  DateTime _sessionTouched = DateTime.now();
  String _cache = '';
  SecurityContext? _tls; // our certificate, required by the LocalSend desktop app
  final _rand = Random.secure();

  String _randomId([int n = 16]) => List.generate(n, (_) => _rand.nextInt(16).toRadixString(16)).join();

  Map<String, dynamic> get info => {
        'alias': alias,
        'version': '2.1',
        'deviceModel': deviceModel,
        'deviceType': 'mobile',
        'fingerprint': fingerprint,
        'port': port,
        'protocol': _tls == null ? 'http' : 'https',
        'download': false,
      };

  List<Peer> get peerList => peers.values.toList()..sort((a, b) => a.alias.compareTo(b.alias));

  Future<void> start() async {
    if (started) return;
    started = true;
    error = null;
    deviceModel = await PhoneApi.deviceName();
    try {
      final id = await PhoneApi.localSendIdentity();
      fingerprint = id['fingerprint'] as String;
      _tls = SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(utf8.encode(id['cert'] as String))
        ..usePrivateKeyBytes(utf8.encode(id['key'] as String));
    } catch (_) {
      fingerprint = _randomId(32);
    }
    alias = await PhoneApi.getPref('ls_alias') ?? '';
    if (alias.isEmpty || alias.startsWith('Phone Stats')) alias = 'Satas • $deviceModel';
    autoAccept = (await PhoneApi.getPref('ls_auto')) == '1';
    allowPlain = (await PhoneApi.getPref('ls_plain')) == '1';
    _cache = await PhoneApi.cacheDir();
    final w = await PhoneApi.wifiInfo();
    myIp = w['ip'] as String?;
    await PhoneApi.multicastLock(true);

    try {
      // HTTPS with our own certificate, like the official LocalSend apps: files are encrypted on the Wi-Fi.
      _server = _tls != null
          ? await HttpServer.bindSecure(InternetAddress.anyIPv4, port, _tls!)
          : await HttpServer.bind(InternetAddress.anyIPv4, port);
      _server!.listen(_handle, onError: (_) {});
    } catch (e) {
      error = 'Port $port is busy. Close the LocalSend app (or uninstall it) and try again.';
    }
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final wlan = ifaces.where((i) => i.addresses.any((a) => a.address == myIp)).firstOrNull ??
          ifaces.where((i) => i.name.startsWith('wlan')).firstOrNull;
      _udp!.joinMulticast(InternetAddress(group), wlan);
      _udp!.listen(_onUdp);
    } catch (e) {
      error ??= 'Could not listen for nearby devices: $e';
    }
    announce();
    announceTimer = Timer.periodic(const Duration(seconds: 20), (_) => announce());
    notifyListeners();
  }

  /// Turns LocalSend off completely: no server, no discovery, invisible to others.
  Future<void> stop() async {
    if (!started) return;
    started = false;
    announceTimer?.cancel();
    announceTimer = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _udp?.close();
    _udp = null;
    peers.clear();
    error = null;
    _session = null;
    incoming.value = null;
    await PhoneApi.multicastLock(false);
    notifyListeners();
  }

  bool get secure => _tls != null && _server != null;

  Future<void> setAlias(String a) async {
    alias = a.trim().isEmpty ? 'Satas • $deviceModel' : a.trim();
    await PhoneApi.setPref('ls_alias', alias);
    announce();
    notifyListeners();
  }

  Future<void> setAutoAccept(bool v) async {
    autoAccept = v;
    await PhoneApi.setPref('ls_auto', v ? '1' : '0');
    notifyListeners();
  }

  void announce() {
    final msg = utf8.encode(jsonEncode({...info, 'announce': true, 'announcement': true}));
    try {
      _udp?.send(msg, InternetAddress(group), port);
    } catch (_) {}
    // forget devices not seen for 2 minutes
    peers.removeWhere((_, p) => DateTime.now().difference(p.seen).inSeconds > 120);
  }

  /// Devices that only speak plain HTTP are hidden unless you allow them (Security page).
  static bool allowPlain = false;

  void _addPeer(Peer p) {
    if (p.fingerprint == fingerprint) return;
    if (p.protocol != 'https' && !allowPlain) return;
    // the certificate we saw at that address must be the one this device announced
    final seen = _certSeen[p.ip];
    if (p.protocol == 'https' && seen != null && seen != p.fingerprint.toUpperCase()) return;
    final isNew = !peers.containsKey(p.fingerprint);
    peers[p.fingerprint] = p;
    if (isNew) notifyListeners();
  }

  void _onUdp(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _udp?.receive();
    if (d == null) return;
    try {
      final m = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
      if (m['fingerprint'] == fingerprint) return;
      final p = Peer.from(m, d.address.address);
      _addPeer(p);
      if (m['announce'] == true || m['announcement'] == true) _reply(p);
    } catch (_) {}
  }

  /// Certificate fingerprint each address showed us over HTTPS.
  final Map<String, String> _certSeen = {};

  /// LocalSend uses self-signed certificates, so instead of a certificate authority we pin each device:
  /// the certificate must match the fingerprint the device announced. Someone else on the Wi-Fi
  /// pretending to be that device (a man in the middle) is refused.
  HttpClient _client() => HttpClient(context: _tls)
    ..badCertificateCallback = ((c, host, port) {
      final fp = sha256Hex(c.der);
      _certSeen[host] = fp;
      final known = peers.values.where((p) => p.ip == host && p.protocol == 'https').map((p) => p.fingerprint.toUpperCase()).toSet();
      return known.isEmpty || known.contains(fp);
    })
    ..connectionTimeout = const Duration(seconds: 4);

  Future<void> _reply(Peer p) async {
    final c = _client();
    try {
      final req = await c.postUrl(Uri.parse('${p.base}/register'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(info));
      final res = await req.close().timeout(const Duration(seconds: 4));
      await res.drain<void>();
    } catch (_) {
      try {
        _udp?.send(utf8.encode(jsonEncode({...info, 'announce': false, 'announcement': false})), InternetAddress(group), port);
      } catch (_) {}
    } finally {
      c.close(force: true);
    }
  }

  /// Fallback when multicast is blocked: ask every address on the Wi-Fi directly.
  Future<void> scan() async {
    if (scanning) return;
    scanning = true;
    announce();
    notifyListeners();
    final w = await PhoneApi.wifiInfo();
    myIp = w['ip'] as String?;
    final ip = myIp;
    if (ip != null) {
      final base = ip.substring(0, ip.lastIndexOf('.'));
      final c = _client()..connectionTimeout = const Duration(milliseconds: 900);
      Future<void> probe(String host) async {
        for (final proto in allowPlain ? const ['https', 'http'] : const ['https']) {
          try {
            final req = await c.postUrl(Uri.parse('$proto://$host:$port/api/localsend/v2/register'));
            req.headers.contentType = ContentType.json;
            req.write(jsonEncode(info));
            final res = await req.close().timeout(const Duration(seconds: 2));
            final body = await utf8.decodeStream(res);
            if (res.statusCode == 200) {
              final m = jsonDecode(body) as Map<String, dynamic>;
              _addPeer(Peer.from({...m, 'protocol': proto, 'port': port}, host));
              return;
            }
          } catch (_) {}
        }
      }

      final hosts = [for (var i = 1; i < 255; i++) '$base.$i']..remove(ip);
      for (var i = 0; i < hosts.length; i += 64) {
        await Future.wait(hosts.skip(i).take(64).map(probe));
      }
      c.close(force: true);
    }
    scanning = false;
    notifyListeners();
  }

  // ---------------- receiving ----------------

  Future<void> _json(HttpRequest r, Object body, [int status = 200]) async {
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType.json;
    r.response.write(jsonEncode(body));
    await r.response.close();
  }

  Future<void> _status(HttpRequest r, int status) async {
    r.response.statusCode = status;
    await r.response.close();
  }

  Future<void> _handle(HttpRequest r) async {
    final ip = r.connectionInfo?.remoteAddress.address ?? '';
    try {
      switch (r.uri.path) {
        case '/api/localsend/v2/register':
        case '/api/localsend/v1/register':
          final m = jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
          _addPeer(Peer.from(m, ip));
          return await _json(r, info);
        case '/api/localsend/v2/info':
        case '/api/localsend/v1/info':
          return await _json(r, info);
        case '/api/localsend/v2/prepare-upload':
          return await _prepare(r, ip);
        case '/api/localsend/v2/upload':
          return await _upload(r);
        case '/api/localsend/v2/cancel':
          final s = _session;
          if (s != null && r.uri.queryParameters['sessionId'] == s.id) {
            s.transfer.state = TransferState.cancelled;
            _session = null;
            notifyListeners();
          }
          return await _status(r, 200);
        default:
          return await _status(r, 404);
      }
    } catch (e) {
      try {
        await _status(r, 500);
      } catch (_) {}
    }
  }

  Future<void> _prepare(HttpRequest r, String ip) async {
    final body = jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
    final sender = Map<String, dynamic>.from(body['info'] as Map);
    final files = Map<String, dynamic>.from(body['files'] as Map);
    _addPeer(Peer.from(sender, ip));
    final from = '${sender['alias'] ?? ip}';
    final list = files.values.map((f) {
      final m = Map<String, dynamic>.from(f as Map);
      return LsFile('${m['id']}', '${m['fileName']}', (m['size'] as num?)?.toInt() ?? 0, '${m['fileType'] ?? ''}',
          preview: m['preview'] as String?);
    }).toList();

    // A text message: show it, no file transfer needed.
    if (list.length == 1 && list.first.type.startsWith('text/') && list.first.preview != null) {
      final t = Transfer(true, from, list)
        ..state = TransferState.done
        ..message = list.first.preview;
      transfers.insert(0, t);
      textMessages.value = (from, list.first.preview!);
      notifyListeners();
      return _status(r, 204);
    }
    // A sender that vanished mid-transfer must not block new transfers forever.
    if (_session != null && DateTime.now().difference(_sessionTouched).inSeconds > 45) {
      _session!.transfer.state = TransferState.failed;
      _session!.transfer.error = 'Sender stopped';
      _session = null;
    }
    if (_session != null) return _status(r, 409);

    bool ok = autoAccept;
    if (!ok) {
      final req = IncomingRequest(from, '${sender['deviceModel'] ?? ''}', list);
      incoming.value = req;
      ok = await req.answer.future.timeout(const Duration(seconds: 90), onTimeout: () => false);
      if (incoming.value == req) incoming.value = null;
    }
    final t = Transfer(true, from, list);
    transfers.insert(0, t);
    if (!ok) {
      t.state = TransferState.declined;
      notifyListeners();
      return _status(r, 403);
    }
    final sid = _randomId(24);
    final tokens = {for (final f in list) f.id: _randomId(24)};
    _session = _Session(sid, {for (final f in list) f.id: f}, tokens, t);
    _sessionTouched = DateTime.now();
    t.state = TransferState.running;
    notifyListeners();
    return _json(r, {'sessionId': sid, 'files': tokens});
  }

  Future<void> _upload(HttpRequest r) async {
    final q = r.uri.queryParameters;
    final s = _session;
    if (s == null || q['sessionId'] != s.id) return _status(r, 403);
    final f = s.files[q['fileId']];
    if (f == null || s.tokens[f.id] != q['token']) return _status(r, 403);

    final safe = f.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final tmp = File('$_cache/ls_${s.id}_$safe');
    final sink = tmp.openWrite();
    final sw = Stopwatch()..start();
    var lastNotify = 0;
    var lastBytes = s.transfer.bytesDone;
    try {
      await for (final chunk in r) {
        sink.add(chunk);
        f.done += chunk.length;
        s.transfer.bytesDone += chunk.length;
        _sessionTouched = DateTime.now();
        if (sw.elapsedMilliseconds - lastNotify > 250) {
          final dt = (sw.elapsedMilliseconds - lastNotify) / 1000;
          s.transfer.speed = (s.transfer.bytesDone - lastBytes) / dt;
          lastBytes = s.transfer.bytesDone;
          lastNotify = sw.elapsedMilliseconds;
          notifyListeners();
        }
      }
      await sink.close();
      f.savedUri = await PhoneApi.saveToDownloads(tmp.path, f.name, f.type.isEmpty ? 'application/octet-stream' : f.type);
    } catch (e) {
      await sink.close().catchError((_) {});
      s.transfer.state = TransferState.failed;
      s.transfer.error = '$e';
      _session = null;
      notifyListeners();
      return _status(r, 500);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
    if (s.files.values.every((x) => x.savedUri != null)) {
      s.transfer.state = TransferState.done;
      _session = null;
    }
    notifyListeners();
    return _status(r, 200);
  }

  // ---------------- sending ----------------

  static String mimeOf(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    const m = {
      'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp', 'heic': 'image/heic',
      'mp4': 'video/mp4', 'mkv': 'video/x-matroska', 'mov': 'video/quicktime', 'mp3': 'audio/mpeg', 'm4a': 'audio/mp4',
      'pdf': 'application/pdf', 'zip': 'application/zip', 'apk': 'application/vnd.android.package-archive',
      'txt': 'text/plain', 'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    };
    return m[ext] ?? 'application/octet-stream';
  }

  Future<Transfer> sendText(Peer p, String text) async {
    final f = LsFile(_randomId(), 'message.txt', utf8.encode(text).length, 'text/plain', preview: text);
    final t = Transfer(false, p.alias, [f])..message = text;
    transfers.insert(0, t);
    notifyListeners();
    final c = _client();
    try {
      final res = await _postJson(c, '${p.base}/prepare-upload', {
        'info': info,
        'files': {f.id: {'id': f.id, 'fileName': f.name, 'size': f.size, 'fileType': f.type, 'preview': text}},
      });
      t.state = res.$1 == 204 || res.$1 == 200 ? TransferState.done : res.$1 == 403 ? TransferState.declined : TransferState.failed;
      if (t.state == TransferState.failed) t.error = 'Error ${res.$1}';
      if (res.$1 == 200) {
        // receiver wants the file too
        final j = jsonDecode(res.$2) as Map<String, dynamic>;
        final token = Map<String, dynamic>.from(j['files'] as Map)[f.id];
        final req = await c.postUrl(Uri.parse('${p.base}/upload?sessionId=${j['sessionId']}&fileId=${f.id}&token=$token'));
        req.add(utf8.encode(text));
        await (await req.close()).drain<void>();
      }
    } catch (e) {
      t.state = TransferState.failed;
      t.error = 'Could not reach ${p.alias}';
    } finally {
      c.close(force: true);
      notifyListeners();
    }
    return t;
  }

  Future<(int, String)> _postJson(HttpClient c, String url, Object body) async {
    final req = await c.postUrl(Uri.parse(url));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close();
    return (res.statusCode, await utf8.decodeStream(res));
  }

  /// [files] are (name, size, path, byte stream opener).
  Future<Transfer> sendFiles(Peer p, List<(String, int, Stream<List<int>> Function())> files) async {
    final ls = [for (final f in files) LsFile(_randomId(), f.$1, f.$2, mimeOf(f.$1))];
    final t = Transfer(false, p.alias, ls);
    transfers.insert(0, t);
    notifyListeners();
    final c = _client()..idleTimeout = const Duration(minutes: 5);
    try {
      final (status, body) = await _postJson(c, '${p.base}/prepare-upload', {
        'info': info,
        'files': {
          for (final f in ls) f.id: {'id': f.id, 'fileName': f.name, 'size': f.size, 'fileType': f.type},
        },
      });
      if (status == 204) {
        t.state = TransferState.done;
        return t;
      }
      if (status != 200) {
        t.state = status == 403 ? TransferState.declined : TransferState.failed;
        t.error = status == 403
            ? '${p.alias} declined'
            : status == 409
                ? '${p.alias} is busy with another transfer'
                : 'Error $status';
        return t;
      }
      final j = jsonDecode(body) as Map<String, dynamic>;
      final sid = j['sessionId'];
      final tokens = Map<String, dynamic>.from(j['files'] as Map);
      t.state = TransferState.running;
      notifyListeners();
      final sw = Stopwatch()..start();
      var lastNotify = 0;
      var lastBytes = 0;
      for (var i = 0; i < ls.length; i++) {
        final f = ls[i];
        final token = tokens[f.id];
        if (token == null) continue; // receiver skipped this file
        final req = await c.postUrl(Uri.parse('${p.base}/upload?sessionId=$sid&fileId=${f.id}&token=$token'));
        req.headers.contentType = ContentType.parse(f.type);
        req.contentLength = f.size;
        await for (final chunk in files[i].$3()) {
          if (t.state == TransferState.cancelled) {
            req.abort();
            throw 'Cancelled';
          }
          req.add(chunk);
          await req.flush();
          f.done += chunk.length;
          t.bytesDone += chunk.length;
          if (sw.elapsedMilliseconds - lastNotify > 250) {
            t.speed = (t.bytesDone - lastBytes) / ((sw.elapsedMilliseconds - lastNotify) / 1000);
            lastBytes = t.bytesDone;
            lastNotify = sw.elapsedMilliseconds;
            notifyListeners();
          }
        }
        final res = await req.close();
        await res.drain<void>();
        if (res.statusCode != 200) throw 'Upload failed (${res.statusCode})';
      }
      t.state = TransferState.done;
    } catch (e) {
      if (t.state != TransferState.cancelled) {
        t.state = TransferState.failed;
        t.error = e is SocketException || e is HandshakeException ? 'Could not reach ${p.alias}' : '$e';
      }
    } finally {
      c.close(force: true);
      notifyListeners();
    }
    return t;
  }

  void cancel(Transfer t) {
    t.state = TransferState.cancelled;
    notifyListeners();
  }
}
