// Asks the DNS server of this Mac directly, without any other program. Pure Dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/paths.dart';

const dnsTypes = {'A': 1, 'NS': 2, 'CNAME': 5, 'SOA': 6, 'MX': 15, 'TXT': 16, 'AAAA': 28, 'CAA': 257};
final _typeName = {for (final e in dnsTypes.entries) e.value: e.key};

Uint8List dnsQuestion(int id, String name, int type) {
  final q = BytesBuilder()..add([id >> 8, id & 255, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1]);
  for (final p in name.split('.')) {
    final b = utf8.encode(p);
    if (b.isEmpty) continue;
    if (b.length > 63) throw const FormatException('This is not a website name.');
    q
      ..addByte(b.length)
      ..add(b);
  }
  q.add([0, type >> 8, type & 255, 0, 1]);
  q.add([0, 0, 41, 0x10, 0, 0, 0, 0, 0, 0, 0]); // "I can take up to 4096 bytes"
  return q.takeBytes();
}

(String, int) _name(Uint8List b, int at) {
  final parts = <String>[];
  var end = -1;
  for (var jumps = 0; at < b.length;) {
    final n = b[at];
    if (n & 0xc0 == 0xc0) {
      if (end < 0) end = at + 2;
      if (++jumps > 30) break;
      at = (n & 0x3f) << 8 | b[at + 1];
      continue;
    }
    at++;
    if (n == 0) break;
    parts.add(utf8.decode(b.sublist(at, at + n), allowMalformed: true));
    at += n;
  }
  return (parts.join('.'), end < 0 ? at : end);
}

/// The answers in a reply: {type, value, ttl}.
List<Map<String, dynamic>> dnsAnswers(Uint8List b) {
  final d = ByteData.sublistView(b), out = <Map<String, dynamic>>[];
  var at = 12;
  for (var i = 0; i < d.getUint16(4); i++) {
    at = _name(b, at).$2 + 4;
  }
  for (var i = 0; i < d.getUint16(6) && at < b.length; i++) {
    at = _name(b, at).$2;
    final type = d.getUint16(at), ttl = d.getUint32(at + 4), n = d.getUint16(at + 8);
    at += 10;
    final r = b.sublist(at, at + n);
    final v = switch (type) {
      1 when n == 4 => r.join('.'),
      28 when n == 16 => InternetAddress.fromRawAddress(r).address,
      2 || 5 => _name(b, at).$1,
      15 => '${d.getUint16(at)} ${_name(b, at + 2).$1}',
      16 => () {
          final t = BytesBuilder();
          for (var p = 0; p < n; p += r[p] + 1) {
            t.add(r.sublist(p + 1, min(n, p + 1 + r[p])));
          }
          return utf8.decode(t.takeBytes(), allowMalformed: true);
        }(),
      6 => () {
          final (server, p) = _name(b, at);
          final (mail, q) = _name(b, p);
          return '$server $mail serial ${d.getUint32(q)}';
        }(),
      257 when n > 2 => '${r[0]} ${latin1.decode(r.sublist(2, 2 + r[1]))} "${latin1.decode(r.sublist(2 + r[1]))}"',
      _ => null,
    };
    if (v != null) out.add({'type': _typeName[type] ?? '$type', 'value': v, 'ttl': ttl});
    at += n;
  }
  return out;
}

List<String> _servers() => [for (final m in RegExp(r'^nameserver\s+(\S+)', multiLine: true).allMatches(readText('/etc/resolv.conf'))) m[1]!.split('%').first];

/// One question. Asks again over TCP when the answer does not fit.
Future<List<Map<String, dynamic>>> dnsAsk(String name, String type, {String? server}) async {
  final id = Random().nextInt(65536), q = dnsQuestion(id, name, dnsTypes[type]!);
  final servers = server != null ? [server] : _servers();
  if (servers.isEmpty) servers.add('127.0.0.53');
  Object? fail;
  for (final s in servers.take(3)) {
    try {
      final ip = InternetAddress(s);
      var a = await _udp(ip, q, id);
      if (a.length > 3 && a[2] & 2 != 0) a = await _tcp(ip, q);
      final code = a[3] & 15;
      if (code == 3) throw const FormatException('This name does not exist.');
      return dnsAnswers(a);
    } on FormatException {
      rethrow;
    } catch (e) {
      fail = e;
    }
  }
  throw Exception('The DNS server did not answer${fail is TimeoutException || fail == null ? '' : ' ($fail)'}.');
}

Future<Uint8List> _udp(InternetAddress ip, Uint8List q, int id) async {
  final s = await RawDatagramSocket.bind(ip.type == InternetAddressType.IPv6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4, 0);
  try {
    final done = Completer<Uint8List>();
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d != null && d.data.length > 11 && d.data[0] == id >> 8 && d.data[1] == (id & 255) && !done.isCompleted) done.complete(d.data);
    });
    for (var i = 0; i < 2; i++) {
      s.send(q, ip, 53);
      try {
        return await done.future.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        if (i == 1) rethrow;
      }
    }
    throw TimeoutException('');
  } finally {
    s.close();
  }
}

Future<Uint8List> _tcp(InternetAddress ip, Uint8List q) async {
  final s = await Socket.connect(ip, 53, timeout: const Duration(seconds: 4));
  try {
    s.add([q.length >> 8, q.length & 255, ...q]);
    final b = BytesBuilder();
    await for (final x in s.timeout(const Duration(seconds: 5))) {
      b.add(x);
      final a = b.toBytes();
      if (a.length > 2 && a.length >= 2 + (a[0] << 8 | a[1])) return a.sublist(2, 2 + (a[0] << 8 | a[1]));
    }
    throw const SocketException('cut off');
  } finally {
    s.destroy();
  }
}
