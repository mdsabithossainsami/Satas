import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';

import 'paths.dart';
import 'store.dart';
import '../win/ps.dart';
import '../win/safe_native.dart' as safe;

typedef Json = Map<String, dynamic>;

Json asJson(Object? o) => o == null ? <String, dynamic>{} : Map<String, dynamic>.from(o as Map);
List<Json> asJsonList(Object? o) => o == null ? <Json>[] : (o as List).map(asJson).toList();

/// The readable part of an error.
String errText(Object e) {
  final s = '$e';
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}

/// macOS stand-ins for the phone app's native calls, so shared pages work unchanged.
class PhoneApi {
  static void Function()? onExternal;

  static Future<T?> call<T>(String m, [Map<String, dynamic>? args]) async {
    final a = args ?? const {};
    final Object? r = switch (m) {
      'totp' => safe.totp('${a['secret']}', (a['digits'] as int?) ?? 6, (a['period'] as int?) ?? 30, '${a['algo'] ?? 'SHA1'}'),
      'pwned' => await safe.pwned('${a['pass']}'),
      'linkTrace' => await safe.traceLink('${a['url']}'),
      'auth' => await safe.askOwner('${a['title'] ?? 'Satas'}'),
      'boxScreen' => null, // macOS has no way to keep a window out of screenshots
      'copySecret' => _done(() => safe.copySecret('${a['text']}')),
      'qrScan' => throw Exception('Scanning QR codes needs a phone camera. Paste the link or key instead.'),
      _ => throw UnsupportedError('Not on this Mac: $m'),
    };
    return r as T?;
  }

  /// Opens a web link in the default browser.
  static Object? _done(void Function() f) {
    f();
    return null;
  }

  static Future<bool> openLink(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https' || u.scheme == 'mailto')) return false;
    return openThing(u.toString());
  }

  static Future<String?> pickFile([List<String>? mimes]) async {
    final exts = <String>[
      for (final m in mimes ?? const <String>[])
        ...switch (m) {
          'text/html' || 'application/xhtml+xml' => ['html', 'htm'],
          'text/plain' => ['txt'],
          'application/json' => ['json'],
          _ => <String>[],
        },
    ];
    final f = await openFile(acceptedTypeGroups: [XTypeGroup(label: 'Files', extensions: exts.isEmpty ? null : exts)]);
    return f?.path;
  }

  static Future<String> readUriText(String uri) => File(uri).readAsString();

  static Future<void> ensureService() async {}
  // ---- LocalSend helpers (versions of the phone calls for this Mac) ----
  static Future<String> deviceName() async => Platform.localHostname;
  static Future<String> cacheDir() async {
    final d = Directory('${dataDir.path}/cache')..createSync(recursive: true);
    return d.path;
  }

  static Future<String?> getPref(String key) async => Store.get(key);
  static Future<void> setPref(String key, String value) async => Store.put(key, value);
  static Future<void> multicastLock(bool on) async {}

  /// This Mac's address on the home network (Wi-Fi or cable).
  static Future<Json> wifiInfo() async {
    String? best;
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      final n = nic.name.toLowerCase();
      if (RegExp(r'^(lo|docker|br-|virbr|veth|vboxnet|vmnet|tun|tap|wg|tailscale|zt|podman|lxc|lxd|waydroid)').hasMatch(n)) continue;
      for (final a in nic.addresses) {
        final ip = a.address;
        final private = ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
        if (private) {
          best ??= ip;
          if (RegExp(r'^(wl|en|eth|usb)').hasMatch(n)) best = ip;
        }
      }
    }
    return {'ip': best};
  }

  /// A TLS identity for LocalSend: made once with openssl, kept sealed in Satas settings.
  static Future<Json> localSendIdentity() async {
    var id = Store.jsonOf('ls_identity') as Map?;
    if (id == null || id['key'] == null) { // none yet, or the one of Windows out of a backup
      if (!has('openssl')) throw Exception('This needs "openssl", which comes with macOS.');
      final d = Directory.systemTemp.createTempSync('satas_id'); // a folder only this account can open
      try {
        final (a, _, e1) = await run('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-sha256', '-nodes', '-days', '3650', '-subj', '/CN=Satas LocalSend', '-keyout', '${d.path}/k.pem', '-out', '${d.path}/c.pem']);
        final (b, _, e2) = await run('openssl', ['x509', '-in', '${d.path}/c.pem', '-outform', 'DER', '-out', '${d.path}/c.der']);
        if (a != 0 || b != 0) throw Exception('Could not make a certificate. ${'$e1$e2'.trim().split('\n').last}');
        id = {'key': File('${d.path}/k.pem').readAsStringSync(), 'crt': File('${d.path}/c.pem').readAsStringSync(), 'der': base64.encode(File('${d.path}/c.der').readAsBytesSync())};
      } finally {
        d.deleteSync(recursive: true);
      }
      Store.setJson('ls_identity', id);
    }
    final der = base64.decode(id['der'] as String);
    return {'key': id['key'], 'crt': id['crt'], 'fingerprint': sha256.convert(der).toString()};
  }

  static String get receiveFolder => Store.get('ls_folder') ?? '$downloadsDir/Satas/LocalSend';

  /// Moves a received file into the LocalSend folder and returns its path.
  static Future<String> saveToDownloads(String path, String name, String mime) async {
    final dir = Directory(receiveFolder)..createSync(recursive: true);
    var safe = name.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[:*?"<>|]'), '_');
    if (safe.trim().isEmpty || safe == '.' || safe == '..') safe = 'file';
    var target = File('${dir.path}/$safe');
    var n = 1;
    final dot = safe.lastIndexOf('.');
    while (target.existsSync()) {
      target = File('${dir.path}/${dot > 0 ? '${safe.substring(0, dot)} ($n)${safe.substring(dot)}' : '$safe ($n)'}');
      n++;
    }
    try {
      await File(path).rename(target.path);
    } catch (_) {
      await File(path).copy(target.path);
      await File(path).delete();
    }
    return target.path;
  }

  static Future<void> openUri(String uri) async => showInFolder(uri);

  static Future<void> openDownloads() async {
    final dir = Directory(receiveFolder)..createSync(recursive: true);
    await openThing(dir.path);
  }

  /// Opens a page of the desktop's own settings: network, wifi, power, notifications, bluetooth, display, privacy, users.
  static Future<void> openSettingsPage(String page) async => openSettings(page);
}
