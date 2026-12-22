import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';

import 'store.dart';
import '../win/safe_native.dart' as safe;

typedef Json = Map<String, dynamic>;

Json asJson(Object? o) => o == null ? <String, dynamic>{} : Map<String, dynamic>.from(o as Map);
List<Json> asJsonList(Object? o) => o == null ? <Json>[] : (o as List).map(asJson).toList();

/// The readable part of an error.
String errText(Object e) {
  final s = '$e';
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}

/// Windows stand-ins for the phone app's native calls, so shared pages work unchanged.
class PhoneApi {
  static void Function()? onExternal;

  static Future<T?> call<T>(String m, [Map<String, dynamic>? args]) async {
    final a = args ?? const {};
    final Object? r = switch (m) {
      'totp' => safe.totp('${a['secret']}', (a['digits'] as int?) ?? 6, (a['period'] as int?) ?? 30, '${a['algo'] ?? 'SHA1'}'),
      'pwned' => await safe.pwned('${a['pass']}'),
      'linkTrace' => await safe.traceLink('${a['url']}'),
      'auth' => await safe.windowsHello('${a['title'] ?? 'Satas'}'),
      'boxScreen' => _done(() => safe.blockScreenshots(a['on'] == true)),
      'copySecret' => _done(() => safe.copySecret('${a['text']}')),
      'qrScan' => throw Exception('Scanning QR codes needs a phone camera. Paste the link or key instead.'),
      _ => throw UnsupportedError('Not on Windows: $m'),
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
    final r = await Process.run('rundll32', ['url.dll,FileProtocolHandler', u.toString()]);
    return r.exitCode == 0;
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
  // ---- LocalSend helpers (Windows versions of the phone calls) ----
  static Future<String> deviceName() async => Platform.localHostname;
  static Future<String> cacheDir() async {
    final d = Directory('${Platform.environment['LOCALAPPDATA']}\\Satas\\cache')..createSync(recursive: true);
    return d.path;
  }

  static Future<String?> getPref(String key) async => Store.get(key);
  static Future<void> setPref(String key, String value) async => Store.put(key, value);
  static Future<void> multicastLock(bool on) async {}

  /// This PC's address on the home network (Wi-Fi or cable).
  static Future<Json> wifiInfo() async {
    String? best;
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      final n = nic.name.toLowerCase();
      if (n.contains('vethernet') || n.contains('virtual') || n.contains('vmware') || n.contains('loopback')) continue;
      for (final a in nic.addresses) {
        final ip = a.address;
        final private = ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
        if (private && !ip.startsWith('192.168.56.')) {
          best ??= ip;
          if (n.contains('wi-fi') || n.contains('wlan') || n.contains('ethernet')) best = ip;
        }
      }
    }
    return {'ip': best};
  }

  /// A TLS identity for LocalSend: made once with Windows' own certificate tool, kept sealed in Satas settings.
  static Future<Json> localSendIdentity() async {
    var id = Store.jsonOf('ls_identity') as Map?;
    if (id == null) {
      final rnd = Random.secure();
      final pw = List.generate(24, (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[rnd.nextInt(31)]).join();
      final ps = r"$c = New-SelfSignedCertificate -Subject 'CN=Satas LocalSend' -KeyAlgorithm RSA -KeyLength 2048 "
          r"-CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(10) -KeyExportPolicy Exportable; "
          "\$pfx = \$c.Export('Pfx', '$pw'); "
          r"$der = $c.RawData; Remove-Item ('Cert:\CurrentUser\My\' + $c.Thumbprint) -DeleteKey; "
          r"[Convert]::ToBase64String($pfx) + '|' + [Convert]::ToBase64String($der)";
      final r = await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-Command', ps]);
      final parts = '${r.stdout}'.trim().split('|');
      if (parts.length != 2) throw Exception('Could not make a certificate');
      id = {'pfx': parts[0], 'der': parts[1], 'pw': pw};
      Store.setJson('ls_identity', id);
    }
    final der = base64.decode(id['der'] as String);
    return {'pfx': id['pfx'], 'pw': id['pw'], 'fingerprint': sha256.convert(der).toString()};
  }

  static String get receiveFolder => Store.get('ls_folder') ?? '${Platform.environment['USERPROFILE']}\\Downloads\\Satas\\LocalSend';

  /// Moves a received file into the LocalSend folder and returns its path.
  static Future<String> saveToDownloads(String path, String name, String mime) async {
    final dir = Directory(receiveFolder)..createSync(recursive: true);
    var safe = name.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[:*?"<>|]'), '_');
    if (safe.trim().isEmpty || safe == '.' || safe == '..') safe = 'file';
    var target = File('${dir.path}\\$safe');
    var n = 1;
    final dot = safe.lastIndexOf('.');
    while (target.existsSync()) {
      target = File('${dir.path}\\${dot > 0 ? '${safe.substring(0, dot)} ($n)${safe.substring(dot)}' : '$safe ($n)'}');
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

  static Future<void> openUri(String uri) async => Process.run('explorer', ['/select,', uri]);

  static Future<void> openDownloads() async {
    final dir = Directory(receiveFolder)..createSync(recursive: true);
    await Process.run('explorer', [dir.path]);
  }

  /// Opens a Windows Settings page, e.g. 'network-vpn'.
  static Future<void> openSettingsPage(String page) async => Process.run('explorer', ['ms-settings:$page']);
}
