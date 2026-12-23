import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'dnsq.dart';

// ================================================================ encode / decode

typedef Codec1 = String Function(String in_, String key);

String _b64d(String s) {
  var t = s.trim().replaceAll('-', '+').replaceAll('_', '/').replaceAll(RegExp(r'\s'), '');
  while (t.length % 4 != 0) {
    t += '=';
  }
  final b = base64.decode(t);
  return utf8.decode(b, allowMalformed: true);
}

String _hexd(String s) {
  final h = s.replaceAll(RegExp(r'(0x|\\x|[\s:,-])', caseSensitive: false), '');
  if (h.length.isOdd) throw const FormatException('Odd number of hex digits');
  return utf8.decode([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)], allowMalformed: true);
}

String _rot(String s, int n) => String.fromCharCodes(s.codeUnits.map((c) {
      if (c >= 65 && c <= 90) return (c - 65 + n) % 26 + 65;
      if (c >= 97 && c <= 122) return (c - 97 + n) % 26 + 97;
      return c;
    }));

String _xor(String s, String key) {
  if (key.isEmpty) throw const FormatException('Type a key (text, or hex like 0x41)');
  final k = key.startsWith('0x') ? [for (var i = 2; i + 1 < key.length + 1; i += 2) int.parse(key.substring(i, min(i + 2, key.length)), radix: 16)] : utf8.encode(key);
  // Input may be hex (from a CTF) or text.
  final isHex = RegExp(r'^([0-9a-fA-F]{2}\s?)+$').hasMatch(s.trim());
  final b = isHex ? [for (final m in RegExp(r'[0-9a-fA-F]{2}').allMatches(s)) int.parse(m.group(0)!, radix: 16)] : utf8.encode(s);
  final o = [for (var i = 0; i < b.length; i++) b[i] ^ k[i % k.length]];
  final txt = utf8.decode(o, allowMalformed: true);
  final printable = o.every((x) => x == 9 || x == 10 || x == 13 || (x >= 32 && x < 127));
  return printable ? txt : o.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
}

const _html = {'&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&apos;': "'", '&nbsp;': ' '};

/// Name -> (convert, needs a key).
final codecs = <String, (Codec1, bool)>{
  'Base64 encode': ((s, _) => base64.encode(utf8.encode(s)), false),
  'Base64 decode': ((s, _) => _b64d(s), false),
  'Hex encode': ((s, _) => utf8.encode(s).map((b) => b.toRadixString(16).padLeft(2, '0')).join(), false),
  'Hex decode': ((s, _) => _hexd(s), false),
  'URL encode': ((s, _) => Uri.encodeComponent(s), false),
  'URL decode': ((s, _) => Uri.decodeComponent(s.replaceAll('+', ' ')), false),
  'ROT13': ((s, _) => _rot(s, 13), false),
  'Caesar (key = shift)': ((s, k) => _rot(s, ((int.tryParse(k) ?? 3) % 26 + 26) % 26), true),
  'Caesar: try all 25': ((s, _) => [for (var i = 1; i < 26; i++) '${i.toString().padLeft(2)}: ${_rot(s, i)}'].join('\n'), false),
  'XOR with key': ((s, k) => _xor(s, k), true),
  'Binary encode': ((s, _) => utf8.encode(s).map((b) => b.toRadixString(2).padLeft(8, '0')).join(' '), false),
  'Binary decode': ((s, _) => utf8.decode([for (final m in RegExp(r'[01]{8}').allMatches(s)) int.parse(m.group(0)!, radix: 2)], allowMalformed: true), false),
  'Decimal (ASCII) decode': ((s, _) => String.fromCharCodes([for (final m in RegExp(r'\d+').allMatches(s)) int.parse(m.group(0)!)]), false),
  'HTML entities decode': ((s, _) => s.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-z]+);'), (m) {
        final e = m.group(0)!;
        if (_html.containsKey(e)) return _html[e]!;
        final g = m.group(1)!;
        if (g.startsWith('#x')) return String.fromCharCode(int.parse(g.substring(2), radix: 16));
        if (g.startsWith('#')) return String.fromCharCode(int.parse(g.substring(1)));
        return e;
      }), false),
  'HTML entities encode': ((s, _) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;'), false),
  'Reverse': ((s, _) => s.split('').reversed.join(), false),
  'UPPER / lower swap': ((s, _) => String.fromCharCodes(s.codeUnits.map((c) => c >= 65 && c <= 90 ? c + 32 : (c >= 97 && c <= 122 ? c - 32 : c))), false),
  'Morse decode': ((s, _) => s.trim().split(RegExp(r'\s*/\s*|\s{3,}')).map((w) => w.split(RegExp(r'\s+')).map((c) => _morse[c] ?? '?').join()).join(' '), false),
};

const _morse = {
  '.-': 'A', '-...': 'B', '-.-.': 'C', '-..': 'D', '.': 'E', '..-.': 'F', '--.': 'G', '....': 'H', '..': 'I', '.---': 'J', '-.-': 'K', '.-..': 'L', '--': 'M', //
  '-.': 'N', '---': 'O', '.--.': 'P', '--.-': 'Q', '.-.': 'R', '...': 'S', '-': 'T', '..-': 'U', '...-': 'V', '.--': 'W', '-..-': 'X', '-.--': 'Y', '--..': 'Z',
  '-----': '0', '.----': '1', '..---': '2', '...--': '3', '....-': '4', '.....': '5', '-....': '6', '--...': '7', '---..': '8', '----.': '9',
};

// ================================================================ hashes

/// Guesses the hash type from its shape.
List<String> identifyHash(String h) {
  final s = h.trim();
  final hex = RegExp(r'^[0-9a-fA-F]+$').hasMatch(s);
  if (s.startsWith(r'$2a$') || s.startsWith(r'$2b$') || s.startsWith(r'$2y$')) return ['bcrypt (slow, salted: good for passwords)'];
  if (s.startsWith(r'$argon2')) return ['Argon2 (modern, salted: best for passwords)'];
  if (s.startsWith(r'$6$')) return ['SHA-512 crypt (Linux /etc/shadow)'];
  if (s.startsWith(r'$5$')) return ['SHA-256 crypt (Linux)'];
  if (s.startsWith(r'$1$')) return ['MD5 crypt (old Linux)'];
  if (s.startsWith(r'$y$')) return ['yescrypt (new Linux /etc/shadow)'];
  if (s.startsWith('pbkdf2')) return ['PBKDF2 (Django and others)'];
  if (RegExp(r'^[0-9a-fA-F]{32}:[0-9a-fA-F]{32}$').hasMatch(s)) return ['LM:NTLM pair (Windows SAM dump)'];
  if (hex) {
    switch (s.length) {
      case 8:
        return ['CRC32', 'Adler-32'];
      case 16:
        return ['MySQL 3 (old)', 'half MD5'];
      case 32:
        return ['MD5', 'NTLM (Windows password)', 'MD4'];
      case 40:
        return ['SHA-1', 'RIPEMD-160', 'MySQL 5 (with a leading *)'];
      case 56:
        return ['SHA-224', 'SHA3-224'];
      case 64:
        return ['SHA-256', 'SHA3-256', 'BLAKE2s'];
      case 96:
        return ['SHA-384', 'SHA3-384'];
      case 128:
        return ['SHA-512', 'SHA3-512', 'Whirlpool', 'BLAKE2b'];
    }
  }
  if (RegExp(r'^[A-Za-z0-9+/]+=*$').hasMatch(s) && s.length % 4 == 0) {
    try {
      final n = base64.decode(s).length;
      return ['Base64 of $n bytes${n == 16 ? ' (maybe MD5)' : n == 20 ? ' (maybe SHA-1)' : n == 32 ? ' (maybe SHA-256)' : ''}'];
    } catch (_) {}
  }
  return ['Unknown shape'];
}

// ================================================================ JWT

/// Splits a JWT into its readable parts plus warnings.
(Map<String, dynamic>, Map<String, dynamic>, List<String>) decodeJwt(String t) {
  final p = t.trim().split('.');
  if (p.length < 2) throw const FormatException('A JWT has 3 parts separated by dots');
  final h = jsonDecode(_b64d(p[0])) as Map<String, dynamic>;
  final b = jsonDecode(_b64d(p[1])) as Map<String, dynamic>;
  final notes = <String>[];
  final alg = '${h['alg']}';
  if (alg.toLowerCase() == 'none') notes.add('alg "none": no signature at all. A server that accepts this is broken.');
  if (alg.startsWith('HS')) notes.add('$alg: shared-secret signature. Weak secrets can be cracked offline (hashcat -m 16500).');
  if (p.length < 3 || p[2].isEmpty) notes.add('No signature part.');
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  for (final k in ['exp', 'iat', 'nbf']) {
    final v = b[k];
    if (v is num) {
      final d = DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
      notes.add('$k = $d${k == 'exp' ? (v < now ? '  (EXPIRED)' : '  (valid for ${Duration(seconds: v.toInt() - now).inMinutes} more minutes)') : ''}');
    }
  }
  if (h['jku'] != null || h['x5u'] != null) notes.add('Header points to an outside key (jku/x5u): a known attack path if the server trusts it.');
  if (h['kid'] != null) notes.add('kid = "${h['kid']}" (check the server does not use it in file paths or SQL).');
  return (h, b, notes);
}

// ================================================================ time

/// Every common way a moment is written, from one input (unix s/ms, FILETIME, ISO date).
List<(String, String)> convertTime(String s) {
  final t = s.trim();
  DateTime? d;
  final n = int.tryParse(t);
  if (n != null) {
    if (n > 100000000000000000) {
      d = DateTime.utc(1601).add(Duration(microseconds: n ~/ 10)); // Windows FILETIME (100 ns since 1601)
    } else if (n > 100000000000) {
      d = DateTime.fromMillisecondsSinceEpoch(n, isUtc: true);
    } else {
      d = DateTime.fromMillisecondsSinceEpoch(n * 1000, isUtc: true);
    }
  } else {
    d = DateTime.tryParse(t)?.toUtc();
  }
  if (d == null) return [('?', 'Type a number (unix time, milliseconds, Windows FILETIME) or a date like 2026-12-19 14:30')];
  final ft = d.difference(DateTime.utc(1601)).inMicroseconds * 10;
  return [
    ('UTC', d.toIso8601String()),
    ('Your time', d.toLocal().toString()),
    ('Unix seconds', '${d.millisecondsSinceEpoch ~/ 1000}'),
    ('Unix milliseconds', '${d.millisecondsSinceEpoch}'),
    ('Windows FILETIME', '$ft'),
    ('How long ago', _ago(DateTime.now().toUtc().difference(d))),
  ];
}

String _ago(Duration d) {
  final f = d.isNegative ? 'in ' : '';
  final a = d.abs();
  final s = a.inDays > 365 ? '${(a.inDays / 365).toStringAsFixed(1)} years' : a.inDays > 0 ? '${a.inDays} days' : a.inHours > 0 ? '${a.inHours} hours' : '${a.inMinutes} minutes';
  return d.isNegative ? '$f$s' : '$s ago';
}

// ================================================================ passwords

/// Rough strength: bits of entropy and the time an offline GPU attack would need.
(double, String, String) passwordStrength(String p) {
  if (p.isEmpty) return (0, '—', '');
  var pool = 0;
  if (RegExp(r'[a-z]').hasMatch(p)) pool += 26;
  if (RegExp(r'[A-Z]').hasMatch(p)) pool += 26;
  if (RegExp(r'\d').hasMatch(p)) pool += 10;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) pool += 33;
  var bits = p.length * log(max(pool, 1)) / ln2;
  final low = p.toLowerCase();
  final notes = <String>[];
  for (final w in ['password', 'pass', '1234', 'qwerty', 'admin', 'welcome', 'iloveyou', 'dhaka', 'bangladesh', 'abc', '1111', '0000', 'love']) {
    if (low.contains(w)) {
      bits -= 18;
      notes.add('contains "$w"');
    }
  }
  if (RegExp(r'(.)\1\1').hasMatch(p)) {
    bits -= 8;
    notes.add('repeats a character');
  }
  if (RegExp(r'(19|20)\d\d').hasMatch(p)) {
    bits -= 6;
    notes.add('has a year');
  }
  bits = max(0, bits);
  final secs = pow(2, bits) / 2 / 1e11; // 100 billion guesses a second (fast hash, one GPU rig)
  String t;
  if (secs < 1) {
    t = 'instantly';
  } else if (secs < 3600) {
    t = '${(secs / 60).ceil()} minutes';
  } else if (secs < 86400 * 2) {
    t = '${(secs / 3600).ceil()} hours';
  } else if (secs < 86400 * 365) {
    t = '${(secs / 86400).ceil()} days';
  } else if (secs < 86400 * 365 * 1e6) {
    t = '${(secs / 86400 / 365).toStringAsFixed(0)} years';
  } else {
    t = 'millions of years';
  }
  return (bits, t, notes.join(', '));
}

// ================================================================ subnet

List<(String, String)> subnetInfo(String cidr) {
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)(?:/(\d+))?$').firstMatch(cidr.trim());
  if (m == null) return [('?', 'Type an address like 192.168.0.10/24')];
  final ip = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
  if (ip.any((x) => x > 255)) return [('?', 'Each part must be 0 to 255')];
  final bits = int.parse(m.group(5) ?? '24');
  if (bits > 32) return [('?', 'The /number must be 0 to 32')];
  final v = (ip[0] << 24) | (ip[1] << 16) | (ip[2] << 8) | ip[3];
  final mask = bits == 0 ? 0 : (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF;
  final net = v & mask, bc = net | (~mask & 0xFFFFFFFF);
  String s(int x) => '${(x >> 24) & 255}.${(x >> 16) & 255}.${(x >> 8) & 255}.${x & 255}';
  final hosts = bits >= 31 ? (bits == 32 ? 1 : 2) : (bc - net - 1);
  final kind = ip[0] == 10 || (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) || (ip[0] == 192 && ip[1] == 168)
      ? 'Private (home / office network)'
      : ip[0] == 127
          ? 'This Mac (loopback)'
          : ip[0] == 169 && ip[1] == 254
              ? 'Link-local (no DHCP answer)'
              : ip[0] == 100 && ip[1] >= 64 && ip[1] <= 127
                  ? 'Carrier-grade NAT (shared by your ISP)'
                  : ip[0] >= 224
                      ? 'Multicast / reserved'
                      : 'Public internet';
  return [
    ('Network', '${s(net)}/$bits'),
    ('Mask', s(mask)),
    ('Wildcard', s(~mask & 0xFFFFFFFF)),
    ('First device', bits >= 31 ? s(net) : s(net + 1)),
    ('Last device', bits >= 31 ? s(bc) : s(bc - 1)),
    ('Broadcast', s(bc)),
    ('Usable addresses', '$hosts'),
    ('Kind', kind),
  ];
}

// ================================================================ network checks

/// DNS records (A, AAAA, MX, TXT, NS, CNAME, SOA, CAA) plus DMARC email protection, asked from the DNS server of this Mac.
Future<List<Map<String, dynamic>>> dnsRecords(String name) async {
  final n = name.trim().replaceAll(RegExp(r'^https?://'), '').split('/').first;
  final got = await Future.wait([for (final t in dnsTypes.keys) dnsAsk(n, t).then<(List<Map<String, dynamic>>, Object?)>((l) => (l, null), onError: (Object e) => (<Map<String, dynamic>>[], e))]);
  if (got.every((g) => g.$2 != null)) throw got.first.$2!;
  // an alias (CNAME) comes back with every question: once is enough
  final seen = <String>{}, out = [for (final g in got) for (final r in g.$1) if (seen.add('${r['type']} ${r['value']}')) r];
  for (final r in await dnsAsk('_dmarc.$n', 'TXT').catchError((_) => <Map<String, dynamic>>[])) {
    if (r['type'] == 'TXT') out.add({...r, 'type': 'DMARC'});
  }
  return out;
}

/// Domain owner info through RDAP (the modern WHOIS). Sends only the domain name to rdap.org.
Future<Map<String, dynamic>> rdap(String domain) async {
  final d = domain.trim().replaceAll(RegExp(r'^https?://'), '').split('/').first;
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final isIp = RegExp(r'^[\d.]+$|:').hasMatch(d);
    final req = await c.getUrl(Uri.parse('https://rdap.org/${isIp ? 'ip' : 'domain'}/$d'));
    req.headers.set('Accept', 'application/rdap+json');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw Exception('Not found (${res.statusCode})');
    return (jsonDecode(body) as Map).cast<String, dynamic>();
  } finally {
    c.close();
  }
}

/// Reads a site's HTTPS certificate without trusting it, so bad ones can be shown too.
Future<Map<String, String>> certInfo(String host, {int port = 443}) async {
  final h = host.trim().replaceAll(RegExp(r'^https?://'), '').split('/').first;
  X509Certificate? cert;
  var trusted = true;
  final sw = Stopwatch()..start();
  final s = await SecureSocket.connect(h, port, timeout: const Duration(seconds: 10), onBadCertificate: (c) {
    trusted = false;
    cert = c;
    return true;
  });
  final ms = sw.elapsedMilliseconds;
  cert ??= s.peerCertificate;
  final proto = s.selectedProtocol ?? '';
  s.destroy();
  final c = cert;
  if (c == null) throw Exception('No certificate');
  final left = c.endValidity.difference(DateTime.now()).inDays;
  return {
    'Trusted by macOS': trusted ? 'Yes' : 'NO (self-signed, wrong name, expired, or someone in the middle)',
    'Issued to': c.subject,
    'Issued by': c.issuer,
    'Valid from': c.startValidity.toLocal().toString().substring(0, 16),
    'Valid until': '${c.endValidity.toLocal().toString().substring(0, 16)}  (${left < 0 ? 'EXPIRED' : '$left days left'})',
    'SHA-1 fingerprint': c.sha1.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':').toUpperCase(),
    'Handshake time': '$ms ms',
    if (proto.isNotEmpty) 'Protocol (ALPN)': proto,
  };
}

/// Security headers a website sends, each with a verdict.
Future<(int, List<(String, String?, String)>, Map<String, String>)> headerCheck(String url) async {
  var u = url.trim();
  if (!u.startsWith('http')) u = 'https://$u';
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  c.userAgent = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Satas';
  try {
    final req = await c.getUrl(Uri.parse(u));
    req.followRedirects = true;
    final res = await req.close().timeout(const Duration(seconds: 20));
    await res.drain<void>();
    final all = <String, String>{};
    res.headers.forEach((k, v) => all[k] = v.join(', '));
    String? g(String k) => all[k];
    final list = <(String, String?, String)>[
      ('strict-transport-security', g('strict-transport-security'), 'Forces HTTPS so nobody can downgrade you to plain HTTP'),
      ('content-security-policy', g('content-security-policy'), 'Limits which scripts may run: the main defence against XSS'),
      ('x-frame-options', g('x-frame-options') ?? (g('content-security-policy')?.contains('frame-ancestors') == true ? 'via CSP frame-ancestors' : null), 'Stops the site being hidden inside another page (clickjacking)'),
      ('x-content-type-options', g('x-content-type-options'), 'Stops the browser guessing file types (nosniff)'),
      ('referrer-policy', g('referrer-policy'), 'Controls what address is leaked to other sites'),
      ('permissions-policy', g('permissions-policy'), 'Turns off camera, mic, location for the page unless needed'),
      ('cross-origin-opener-policy', g('cross-origin-opener-policy'), 'Isolates the page from pop-ups of other sites'),
    ];
    final score = list.where((e) => e.$2 != null).length;
    final leaks = <String, String>{for (final k in ['server', 'x-powered-by', 'x-aspnet-version', 'x-generator', 'via']) if (all[k] != null) k: all[k]!};
    leaks['status'] = '${res.statusCode}';
    return (score, list, leaks);
  } finally {
    c.close();
  }
}

/// Common ports with a plain name.
const commonPorts = {
  21: 'FTP', 22: 'SSH', 23: 'Telnet', 25: 'SMTP mail', 53: 'DNS', 67: 'DHCP', 80: 'HTTP web', 110: 'POP3 mail', 111: 'RPC', 135: 'Windows RPC', 139: 'NetBIOS', //
  143: 'IMAP mail', 161: 'SNMP', 389: 'LDAP', 443: 'HTTPS web', 445: 'Windows file sharing (SMB)', 465: 'SMTPS', 515: 'Printer (LPD)', 548: 'Apple file sharing',
  554: 'RTSP camera stream', 587: 'Mail submit', 631: 'Printer (IPP)', 853: 'DNS over TLS', 873: 'rsync', 993: 'IMAPS', 995: 'POP3S', 1080: 'SOCKS proxy',
  1433: 'SQL Server', 1521: 'Oracle DB', 1723: 'PPTP VPN', 1883: 'MQTT (smart home)', 1900: 'UPnP', 2049: 'NFS', 2375: 'Docker (no TLS!)', 3000: 'Dev web server',
  3306: 'MySQL', 3389: 'Remote Desktop', 5000: 'UPnP / dev server', 5353: 'mDNS', 5432: 'PostgreSQL', 5555: 'Android debug (ADB)', 5900: 'VNC', 5985: 'WinRM',
  6379: 'Redis', 7547: 'Router remote management (TR-069)', 8000: 'Web (alt)', 8008: 'Chromecast', 8080: 'Web proxy / admin', 8081: 'Web (alt)', 8443: 'HTTPS (alt)',
  8888: 'Web (alt)', 9000: 'Web admin', 9100: 'Printer (raw)', 9200: 'Elasticsearch', 11211: 'Memcached', 27017: 'MongoDB', 37777: 'Dahua camera', 49152: 'UPnP',
  62078: 'iPhone sync',
};

/// Plain TCP "knock" scan with optional banner (what the service says first). Use only on your own devices.
Future<List<(int, String)>> tcpScan(String host, List<int> ports, {void Function(int done, int total)? progress, bool Function()? keepGoing, int parallel = 200}) async {
  final open = <(int, String)>[];
  var i = 0, done = 0;
  Future<void> worker() async {
    while (i < ports.length && (keepGoing?.call() ?? true)) {
      final p = ports[i++];
      try {
        final s = await Socket.connect(host, p, timeout: const Duration(milliseconds: 900));
        var banner = '';
        try {
          if ({80, 8080, 8000, 8008, 8081, 8888, 3000, 5000, 9000}.contains(p)) s.write('HEAD / HTTP/1.0\r\nHost: $host\r\n\r\n');
          final data = await s.first.timeout(const Duration(milliseconds: 1500));
          banner = latin1.decode(data, allowInvalid: true).replaceAll(RegExp(r'[^\x20-\x7E\n]'), '').trim();
          final server = RegExp(r'^Server:\s*(.+)$', multiLine: true, caseSensitive: false).firstMatch(banner)?.group(1);
          banner = server ?? banner.split('\n').first;
          if (banner.length > 120) banner = banner.substring(0, 120);
        } catch (_) {}
        s.destroy();
        open.add((p, banner));
      } catch (_) {}
      done++;
      progress?.call(done, ports.length);
    }
  }

  await Future.wait([for (var w = 0; w < min(parallel, ports.length); w++) worker()]);
  open.sort((a, b) => a.$1.compareTo(b.$1));
  return open;
}

List<int> parsePorts(String s) {
  final out = <int>{};
  for (final part in s.split(RegExp(r'[,\s]+'))) {
    final m = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(part.trim());
    if (m == null) continue;
    final a = int.parse(m.group(1)!), b = int.parse(m.group(2) ?? m.group(1)!);
    for (var p = max(1, a); p <= min(65535, b); p++) {
      out.add(p);
    }
  }
  return out.toList()..sort();
}

// ================================================================ file analysis

const _magic = <(List<int?>, int, String, String)>[
  ([0x4D, 0x5A], 0, 'Windows program (EXE / DLL)', 'exe dll sys scr com cpl ocx'),
  ([0x7F, 0x45, 0x4C, 0x46], 0, 'Linux program (ELF)', 'elf so bin'),
  ([0x25, 0x50, 0x44, 0x46], 0, 'PDF document', 'pdf'),
  ([0x50, 0x4B, 0x03, 0x04], 0, 'ZIP (also Office docx/xlsx/pptx, apk, jar)', 'zip docx xlsx pptx apk jar odt epub'),
  ([0x52, 0x61, 0x72, 0x21], 0, 'RAR archive', 'rar'),
  ([0x37, 0x7A, 0xBC, 0xAF], 0, '7-Zip archive', '7z'),
  ([0x1F, 0x8B], 0, 'GZip archive', 'gz tgz'),
  ([0xD0, 0xCF, 0x11, 0xE0], 0, 'Old Office file (doc / xls / ppt / msi)', 'doc xls ppt msi msg'),
  ([0xFF, 0xD8, 0xFF], 0, 'JPEG picture', 'jpg jpeg'),
  ([0x89, 0x50, 0x4E, 0x47], 0, 'PNG picture', 'png'),
  ([0x47, 0x49, 0x46, 0x38], 0, 'GIF picture', 'gif'),
  ([0x42, 0x4D], 0, 'BMP picture', 'bmp'),
  ([0x52, 0x49, 0x46, 0x46], 0, 'RIFF (WAV / AVI / WebP)', 'wav avi webp'),
  ([0x66, 0x74, 0x79, 0x70], 4, 'MP4 / MOV / HEIC', 'mp4 m4a mov heic 3gp'),
  ([0x49, 0x44, 0x33], 0, 'MP3 audio', 'mp3'),
  ([0x4C, 0x00, 0x00, 0x00, 0x01, 0x14, 0x02, 0x00], 0, 'Windows shortcut (LNK): can run commands!', 'lnk'),
  ([0x7B, 0x5C, 0x72, 0x74, 0x66], 0, 'RTF document', 'rtf'),
  ([0x43, 0x44, 0x30, 0x30, 0x31], 0x8001, 'ISO disc image', 'iso'),
  ([0x53, 0x51, 0x4C, 0x69, 0x74, 0x65], 0, 'SQLite database', 'sqlite db'),
  ([0x0A, 0x0D, 0x0D, 0x0A], 0, 'Packet capture (pcapng)', 'pcapng'),
  ([0xD4, 0xC3, 0xB2, 0xA1], 0, 'Packet capture (pcap)', 'pcap cap'),
  ([0xCA, 0xFE, 0xBA, 0xBE], 0, 'Java class / Mach-O', 'class'),
  ([0x23, 0x21], 0, 'Script with #! line', 'sh py pl'),
];

class FileReport {
  final String path;
  final int size;
  String type = 'Unknown (text or raw data)';
  bool extMismatch = false;
  double entropy = 0;
  final List<double> blockEntropy = [];
  final List<String> strings = [];
  final Map<String, String> pe = {};
  final List<(String, double)> sections = [];
  final List<String> imports = [];
  final List<String> warnings = [];
  final List<(String, String)> meta = [];
  FileReport(this.path, this.size);
}

double _ent(Uint8List b, [int from = 0, int? to]) {
  final end = to ?? b.length;
  if (end <= from) return 0;
  final c = List.filled(256, 0);
  for (var i = from; i < end; i++) {
    c[b[i]]++;
  }
  final n = (end - from).toDouble();
  var e = 0.0;
  for (final x in c) {
    if (x > 0) {
      final p = x / n;
      e -= p * log(p) / ln2;
    }
  }
  return e;
}

/// Looks inside a file without running it: real type, randomness (packed/encrypted?), readable text, and for programs their PE header.
FileReport analyzeFile(String path) {
  final f = File(path);
  final size = f.lengthSync();
  final r = FileReport(path, size);
  final raf = f.openSync();
  final b = raf.readSync(min(size, 32 * 1024 * 1024)); // first 32 MB is plenty
  raf.closeSync();
  final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
  for (final m in _magic) {
    final sig = m.$1, off = m.$2;
    if (b.length < off + sig.length) continue;
    var ok = true;
    for (var i = 0; i < sig.length; i++) {
      if (sig[i] != null && b[off + i] != sig[i]) {
        ok = false;
        break;
      }
    }
    if (ok) {
      r.type = m.$3;
      if (ext.isNotEmpty && !m.$4.split(' ').contains(ext)) r.extMismatch = true;
      break;
    }
  }
  if (r.extMismatch) r.warnings.add('The name ends in ".$ext" but the file is really: ${r.type}. Files that lie about their type are a common trick.');
  if (RegExp(r'\.(pdf|docx?|xlsx?|jpg|png|txt|mp4)\.(exe|scr|bat|cmd|js|vbs|lnk|hta)$', caseSensitive: false).hasMatch(path)) {
    r.warnings.add('Double extension: it pretends to be a document but is a program.');
  }
  r.entropy = _ent(b);
  const blk = 4096;
  final step = max(blk, (b.length / 64).ceil());
  for (var i = 0; i < b.length; i += step) {
    r.blockEntropy.add(_ent(b, i, min(b.length, i + blk)));
  }
  if (r.entropy > 7.5 && !RegExp(r'ZIP|RAR|7-Zip|GZip|JPEG|PNG|MP4|MP3|GIF').hasMatch(r.type)) {
    r.warnings.add('Very random content (${r.entropy.toStringAsFixed(2)} of 8): it is compressed, packed or encrypted. Packed programs hide what they do.');
  }
  // Readable strings (ASCII and UTF-16), interesting ones first.
  final seen = <String>{};
  final cur = StringBuffer();
  void flush() {
    if (cur.length >= 5 && seen.length < 4000) seen.add(cur.toString());
    cur.clear();
  }

  for (final x in b) {
    if (x >= 32 && x < 127) {
      cur.writeCharCode(x);
    } else {
      flush();
    }
  }
  flush();
  for (var i = 0; i + 1 < b.length; i += 2) {
    if (b[i] >= 32 && b[i] < 127 && b[i + 1] == 0) {
      cur.writeCharCode(b[i]);
    } else {
      flush();
    }
  }
  flush();
  final interesting = RegExp(r'/bin/(ba)?sh|/etc/(passwd|shadow|cron)|/dev/tcp|LD_PRELOAD|ptrace|chmod \+x|https?://|\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b|HKEY_|\\Run|powershell|cmd\.exe|\.onion|password|bitcoin|wallet|\.exe|\.dll|CreateRemoteThread|VirtualAlloc|keylog|GetAsyncKeyState|InternetOpen|URLDownloadToFile|WinExec|ShellExecute',
      caseSensitive: false);
  final list = seen.toList();
  list.sort((a, c) => (interesting.hasMatch(c) ? 1 : 0).compareTo(interesting.hasMatch(a) ? 1 : 0));
  r.strings.addAll(list);
  if (b.length > 0x40 && b[0] == 0x4D && b[1] == 0x5A) _pe(b, r);
  if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) r.meta.addAll(jpegMeta(b));
  return r;
}

int _u16(Uint8List b, int o) => o + 1 < b.length ? b[o] | (b[o + 1] << 8) : 0;
int _u32(Uint8List b, int o) => o + 3 < b.length ? b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24) : 0;

void _pe(Uint8List b, FileReport r) {
  final pe = _u32(b, 0x3C);
  if (pe + 24 > b.length || _u32(b, pe) != 0x4550) return;
  final machine = _u16(b, pe + 4);
  final nsec = _u16(b, pe + 6);
  final stamp = _u32(b, pe + 8);
  final optSize = _u16(b, pe + 20);
  final chars = _u16(b, pe + 22);
  final opt = pe + 24;
  final magic = _u16(b, opt);
  final is64 = magic == 0x20B;
  r.pe['Kind'] = chars & 0x2000 != 0 ? 'DLL (library)' : (chars & 0x0002 != 0 ? 'Program (EXE)' : 'Object');
  r.pe['CPU'] = {0x14c: 'x86 (32-bit)', 0x8664: 'x64 (64-bit)', 0xAA64: 'ARM64'}[machine] ?? '0x${machine.toRadixString(16)}';
  final when = DateTime.fromMillisecondsSinceEpoch(stamp * 1000, isUtc: true);
  r.pe['Built (claimed)'] = stamp == 0 ? '—' : when.toString().substring(0, 19);
  if (when.isAfter(DateTime.now().add(const Duration(days: 2))) || when.year < 1995) r.pe['Built (claimed)'] = '${r.pe['Built (claimed)']} (fake / reproducible build)';
  final sub = _u16(b, opt + 68);
  r.pe['Window'] = {2: 'Normal window app', 3: 'Console (text) app', 1: 'Driver / native', 10: 'EFI'}[sub] ?? '$sub';
  final dll = _u16(b, opt + 70);
  r.pe['Protections'] = [
    if (dll & 0x40 != 0) 'ASLR',
    if (dll & 0x100 != 0) 'DEP',
    if (dll & 0x4000 != 0) 'CFG',
    if (dll & 0x20 != 0) 'High-entropy ASLR',
  ].join(', ').ifEmpty('none (old or unusual)');
  final dirs = opt + (is64 ? 112 : 96);
  final certSize = _u32(b, dirs + 4 * 8 + 4);
  r.pe['Signature block'] = certSize > 0 ? 'Present (${certSize} bytes); see the signer check' : 'None: not digitally signed';
  // Sections
  final secStart = opt + optSize;
  final secs = <(String, int, int, int)>[]; // name, virtualAddr, rawPtr, rawSize
  for (var i = 0; i < nsec && secStart + i * 40 + 40 <= b.length; i++) {
    final o = secStart + i * 40;
    final name = String.fromCharCodes(b.sublist(o, o + 8).takeWhile((c) => c != 0));
    final va = _u32(b, o + 12), rawSize = _u32(b, o + 16), raw = _u32(b, o + 20);
    secs.add((name, va, raw, rawSize));
    final e = raw < b.length ? _ent(b, raw, min(b.length, raw + rawSize)) : 0.0;
    r.sections.add((name, e));
    if (RegExp(r'upx|aspack|themida|vmp|mpress|petite|nsp', caseSensitive: false).hasMatch(name)) r.warnings.add('Section "$name" belongs to a packer: the real code is hidden.');
    if (e > 7.2 && rawSize > 4096) r.warnings.add('Section "$name" is almost random (${e.toStringAsFixed(2)}): packed or encrypted code.');
  }
  // Imported DLLs
  int rva2off(int rva) {
    for (final s in secs) {
      if (rva >= s.$2 && rva < s.$2 + max(s.$4, 1)) return rva - s.$2 + s.$3;
    }
    return -1;
  }

  final impRva = _u32(b, dirs + 8);
  var o = rva2off(impRva);
  for (var i = 0; o > 0 && i < 200 && o + 20 <= b.length; i++, o += 20) {
    final nameRva = _u32(b, o + 12);
    if (nameRva == 0) break;
    final no = rva2off(nameRva);
    if (no < 0 || no >= b.length) break;
    r.imports.add(String.fromCharCodes(b.sublist(no, min(b.length, no + 64)).takeWhile((c) => c != 0)));
  }
  if (r.imports.isEmpty && secs.isNotEmpty) r.warnings.add('Imports almost nothing: typical for packed malware that loads its code later.');
}

extension on String {
  String ifEmpty(String d) => isEmpty ? d : this;
}

/// Camera, date and GPS hidden in a JPEG (EXIF), read without any library.
List<(String, String)> jpegMeta(Uint8List b) {
  final out = <(String, String)>[];
  var i = 2;
  while (i + 4 < b.length && b[i] == 0xFF) {
    final marker = b[i + 1];
    final len = (b[i + 2] << 8) | b[i + 3];
    if (marker == 0xE1 && i + 10 < b.length && String.fromCharCodes(b.sublist(i + 4, i + 8)) == 'Exif') {
      final t = i + 10;
      final le = b[t] == 0x49;
      int u16(int o) => le ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];
      int u32(int o) => le ? b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24) : (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
      String str(int o, int n) => String.fromCharCodes(b.sublist(t + o, min(b.length, t + o + n)).takeWhile((c) => c != 0)).trim();
      double rat(int o) {
        final d = u32(t + o + 4);
        return d == 0 ? 0 : u32(t + o) / d;
      }

      void ifd(int off, String where) {
        if (t + off + 2 > b.length) return;
        final n = u16(t + off);
        for (var k = 0; k < n && t + off + 2 + k * 12 + 12 <= b.length; k++) {
          final e = t + off + 2 + k * 12;
          final tag = u16(e), count = u32(e + 4), val = u32(e + 8);
          String s() => count <= 4 ? String.fromCharCodes(b.sublist(e + 8, e + 8 + count).takeWhile((c) => c != 0)) : str(val, count);
          switch (tag) {
            case 0x010F:
              out.add(('Camera maker', s()));
            case 0x0110:
              out.add(('Camera / phone', s()));
            case 0x0131:
              out.add(('Software', s()));
            case 0x0132:
            case 0x9003:
              out.add(('Taken', s()));
            case 0x013B:
              out.add(('Artist', s()));
            case 0x8769:
              ifd(val, 'exif');
            case 0x8825:
              final g = val;
              final gn = u16(t + g);
              String? latRef, lonRef;
              double? lat, lon;
              for (var q = 0; q < gn; q++) {
                final ge = t + g + 2 + q * 12;
                final gt = u16(ge), gv = u32(ge + 8);
                if (gt == 1) latRef = String.fromCharCode(b[ge + 8]);
                if (gt == 3) lonRef = String.fromCharCode(b[ge + 8]);
                if (gt == 2) lat = rat(gv) + rat(gv + 8) / 60 + rat(gv + 16) / 3600;
                if (gt == 4) lon = rat(gv) + rat(gv + 8) / 60 + rat(gv + 16) / 3600;
              }
              if (lat != null && lon != null) {
                out.add(('GPS location', '${(latRef == 'S' ? -lat : lat).toStringAsFixed(5)}, ${(lonRef == 'W' ? -lon : lon).toStringAsFixed(5)}  ← shows where the photo was taken'));
              }
          }
        }
      }

      try {
        ifd(u32(t + 4), 'main');
      } catch (_) {}
    }
    if (marker == 0xDA) break;
    i += 2 + len;
  }
  return out;
}

/// Copy of a JPEG or PNG without hidden data (EXIF, GPS, comments, text chunks). The picture itself is unchanged.
Uint8List? stripMeta(Uint8List b) {
  if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) {
    final out = BytesBuilder()..add([0xFF, 0xD8]);
    var i = 2;
    while (i + 4 <= b.length && b[i] == 0xFF) {
      final m = b[i + 1];
      if (m == 0xDA) {
        out.add(b.sublist(i));
        return out.toBytes();
      }
      final len = (b[i + 2] << 8) | b[i + 3];
      final keep = !(m == 0xE1 || m == 0xED || m == 0xFE || (m >= 0xE2 && m <= 0xEF && m != 0xE2)); // drop EXIF/XMP, Photoshop, comments, other APPn (keep ICC colour)
      if (keep) out.add(b.sublist(i, min(b.length, i + 2 + len)));
      i += 2 + len;
    }
    return out.toBytes();
  }
  if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50) {
    final out = BytesBuilder()..add(b.sublist(0, 8));
    var i = 8;
    while (i + 12 <= b.length) {
      final len = (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
      final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
      final end = min(b.length, i + 12 + len);
      if (!{'tEXt', 'iTXt', 'zTXt', 'eXIf', 'tIME'}.contains(type)) out.add(b.sublist(i, end));
      i = end;
    }
    return out.toBytes();
  }
  return null;
}
