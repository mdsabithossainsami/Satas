// Linux versions of the phone app's safety helpers: 2FA codes, leaked-password check, link trace, asking who you are.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../core/paths.dart';
import 'elevate.dart' show askInWindow, lacksWindow, noWindow;
import 'ps.dart' show run;

Map<String, dynamic> totp(String secret, int digits, int period, String algo) {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var buf = 0, bits = 0;
  final key = <int>[];
  for (final ch in secret.toUpperCase().split('').where((c) => c != ' ' && c != '-' && c != '=')) {
    final v = abc.indexOf(ch);
    if (v < 0) throw Exception('This is not a valid key');
    buf = ((buf << 5) | v) & 0xFFFFFFFF;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      key.add((buf >> bits) & 255);
    }
  }
  if (key.isEmpty) throw Exception('This is not a valid key');
  final hash = switch (algo.toUpperCase()) { 'SHA256' => sha256, 'SHA512' => sha512, _ => sha1 };
  final d = digits.clamp(6, 8), p = period.clamp(10, 300);
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String code(int step) {
    final msg = ByteData(8)..setInt64(0, step);
    final h = Hmac(hash, key).convert(msg.buffer.asUint8List()).bytes;
    final o = h.last & 15;
    final n = ((h[o] & 127) << 24) | ((h[o + 1] & 255) << 16) | ((h[o + 2] & 255) << 8) | (h[o + 3] & 255);
    var m = 1;
    for (var i = 0; i < d; i++) {
      m *= 10;
    }
    return (n % m).toString().padLeft(d, '0');
  }

  return {'code': code(now ~/ p), 'next': code(now ~/ p + 1), 'left': p - now % p, 'period': p};
}

/// How often a password is in known leaks. Only the first 5 letters of its SHA-1 leave the PC (k-anonymity).
Future<int> pwned(String pass) async {
  final h = sha1.convert(utf8.encode(pass)).toString().toUpperCase();
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final rq = await c.getUrl(Uri.parse('https://api.pwnedpasswords.com/range/${h.substring(0, 5)}'));
    rq.headers.set('Add-Padding', 'true');
    final body = await (await rq.close()).transform(utf8.decoder).join();
    for (final l in const LineSplitter().convert(body)) {
      if (l.toUpperCase().startsWith(h.substring(5))) return int.tryParse(l.split(':').last.trim()) ?? 0;
    }
    return 0;
  } finally {
    c.close(force: true);
  }
}

/// Follows a link step by step without opening the page, to show where it really ends.
Future<Map<String, dynamic>> traceLink(String url) async {
  final hops = <String>[url];
  var u = url;
  String? err;
  var code = 0;
  var type = '';
  final c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36';
  try {
    for (var i = 0; i < 10; i++) {
      var x = Uri.parse(u);
      if (x.scheme != 'https' && x.scheme != 'http') break;
      // a link must not reach the router or other things at home
      for (final a in await InternetAddress.lookup(x.host)) {
        if (a.isLoopback || a.isLinkLocal || _private(a)) throw Exception('This link points inside your own network');
      }
      if (x.scheme == 'http') x = x.replace(scheme: 'https');
      final rq = await c.getUrl(x);
      rq.followRedirects = false;
      rq.headers.set('Range', 'bytes=0-0');
      final rs = await rq.close().timeout(const Duration(seconds: 10));
      code = rs.statusCode;
      type = rs.headers.contentType?.toString() ?? '';
      final next = rs.headers.value('location');
      rs.drain<void>().catchError((_) {});
      u = x.toString();
      if (code < 300 || code > 399 || next == null) break;
      u = x.resolve(next).toString();
      hops.add(u);
    }
  } on HandshakeException {
    err = 'Its security certificate is not valid';
  } on SocketException catch (e) {
    err = const [-2, -3, -5].contains(e.osError?.errorCode) ? 'This site does not exist' : e.message;
  } catch (e) {
    err = '$e'.replaceFirst('Exception: ', '');
  }
  String? born;
  final host = Uri.tryParse(u)?.host ?? '';
  try {
    final p = host.split('.');
    final two = p.length > 2 && p[p.length - 2].length <= 3 && p.last.length == 2;
    final rq = await c.getUrl(Uri.parse('https://rdap.org/domain/${p.sublist(p.length - (two ? 3 : 2)).join('.')}'));
    final j = jsonDecode(await (await rq.close().timeout(const Duration(seconds: 10))).transform(utf8.decoder).join()) as Map;
    for (final e in (j['events'] as List? ?? [])) {
      if ((e as Map)['eventAction'] == 'registration') born = '${e['eventDate']}';
    }
  } catch (_) {}
  c.close(force: true);
  return {'hops': hops, 'final': u, 'host': host, 'error': err, 'code': code, 'type': type, 'born': born};
}

bool _private(InternetAddress a) {
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || b[0] == 0;
  }
  return (b[0] & 0xFE) == 0xFC; // fc00::/7
}

/// Asks for the password of this account (or a fingerprint, where the desktop is set up for it) in the desktop's own
/// window. Satas never sees it. False when the window was closed.
Future<bool> askOwner(String title) async {
  if (!has('pkexec')) throw Exception('This PC has no "pkexec" (polkit), so Satas cannot ask who you are.');
  // the window names the command it is for: a harmless one that does nothing
  final (code, _, err) = await run('pkexec', [askInWindow, which('true') ?? '/bin/true'], timeout: const Duration(minutes: 3));
  if (code == 0) return true;
  if (lacksWindow(code, err)) throw Exception(noWindow);
  return false;
}

Timer? _clearClip;

/// Copies a secret and removes it from the clipboard after 45 seconds (if nothing else was copied meanwhile).
Future<void> copySecret(String t) async {
  await Clipboard.setData(ClipboardData(text: t));
  _clearClip?.cancel();
  _clearClip = Timer(const Duration(seconds: 45), () async {
    if ((await Clipboard.getData('text/plain'))?.text == t) await Clipboard.setData(const ClipboardData(text: ''));
  });
}
