// Reads the few lines of a certificate that a person wants to see: for whom, by whom, from when to when. Pure Dart.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class CertInfo {
  final String subject, issuer, thumb;
  final DateTime? from, to;
  const CertInfo(this.subject, this.issuer, this.from, this.to, this.thumb);
  Map<String, dynamic> toMap() => {'subject': subject, 'issuer': issuer, 'from': from?.toIso8601String(), 'to': to?.toIso8601String(), 'thumb': thumb};
}

/// Every certificate in a file, as text (PEM) or raw (DER).
List<CertInfo> readCerts(Uint8List file) {
  final out = <CertInfo>[];
  void one(Uint8List der) {
    try {
      out.add(_cert(der));
    } catch (_) {} // not a certificate
  }

  if (file.isNotEmpty && file[0] == 0x30) {
    one(file);
    return out;
  }
  final text = latin1.decode(file);
  for (final m in RegExp(r'-----BEGIN (?:TRUSTED )?CERTIFICATE-----([^-]*)-----END').allMatches(text)) {
    try {
      one(base64.decode(m[1]!.replaceAll(RegExp(r'\s'), '')));
    } catch (_) {}
  }
  return out;
}

class _Der {
  final Uint8List b;
  int at;
  final int end;
  _Der(this.b, this.at, this.end);

  /// The next part: (kind, start of its content, end).
  (int, int, int) next() {
    final tag = b[at++];
    var n = b[at++];
    if (n >= 0x80) {
      var k = n & 0x7f;
      n = 0;
      while (k-- > 0) {
        n = n << 8 | b[at++];
      }
    }
    final s = at;
    at = s + n;
    if (at > end) throw const FormatException('cut off');
    return (tag, s, at);
  }

  _Der into() {
    final (_, s, e) = next();
    return _Der(b, s, e);
  }

  bool get more => at < end;
}

const _oids = {'55.4.3': 'CN', '55.4.10': 'O', '55.4.11': 'OU', '55.4.6': 'C'};

String _name(_Der d) {
  final out = <String, String>{};
  while (d.more) {
    final pair = d.into().into(); // SET { SEQUENCE { oid, text } }
    final (_, s, e) = pair.next();
    final oid = d.b.sublist(s, e);
    final (tag, vs, ve) = pair.next();
    final key = oid.length == 3 && oid[0] == 0x55 && oid[1] == 4 ? _oids['55.4.${oid[2]}'] : null;
    if (key == null) continue;
    final v = d.b.sublist(vs, ve);
    out[key] = tag == 0x1e ? String.fromCharCodes([for (var i = 0; i + 1 < v.length; i += 2) v[i] << 8 | v[i + 1]]) : utf8.decode(v, allowMalformed: true);
  }
  return [for (final k in ['CN', 'O', 'OU', 'C']) if (out[k] != null) '$k=${out[k]}'].join(', ');
}

DateTime? _time(Uint8List b, (int, int, int) p) {
  final s = latin1.decode(b.sublist(p.$2, p.$3));
  final t = p.$1 == 0x17 ? '${int.parse(s.substring(0, 2)) < 50 ? '20' : '19'}$s' : s;
  return t.length < 12 ? null : DateTime.tryParse('${t.substring(0, 8)}T${t.substring(8, 12)}00Z');
}

CertInfo _cert(Uint8List der) {
  final whole = _Der(der, 0, der.length), start = whole.at;
  final cert = whole.into();
  final thumb = sha1.convert(der.sublist(start, whole.at)).toString().toUpperCase();
  final t = cert.into();
  if (t.b[t.at] == 0xa0) t.next(); // version
  t.next(); // serial number
  t.next(); // way of signing
  final issuer = _name(t.into());
  final dates = t.into(), from = _time(der, dates.next()), to = _time(der, dates.next());
  return CertInfo(_name(t.into()), issuer, from, to, thumb);
}
