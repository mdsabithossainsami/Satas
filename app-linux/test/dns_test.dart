import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas/ui/dns_icon.dart';
import 'package:satas/win/dns.dart';

void main() {
  test('every DNS server is there once, with addresses that can be right', () {
    expect(dnsServers.map((s) => s.name).toSet().length, dnsServers.length);
    final all = [for (final s in dnsServers) ...s.ips];
    expect(all.toSet().length, all.length);
    for (final s in dnsServers) {
      expect(dnsKinds.containsKey(s.kind) && s.kind != 'all', true, reason: s.name);
      for (final ip in s.ips) {
        final p = ip.split('.').map(int.parse).toList();
        expect(p.length == 4 && p.every((n) => n >= 0 && n < 256), true, reason: ip);
        expect(dnsByIp(ip), s);
      }
      if (s.secret) expect(dnsTlsName(s), isNotNull, reason: '${s.name} has no name for encrypted DNS');
      s.secret ? expect(Uri.parse(s.doh).scheme, 'https') : expect(s.plain, true, reason: '${s.name} answers nothing at all');
    }
    for (final n in ['Comodo Secure DNS', 'Verisign Public DNS', 'Alternate DNS']) {
      expect(dnsServers.firstWhere((s) => s.name == n).secret, false);
    }
  });

  testWidgets('every provider has its own mark', (t) async {
    final names = {for (final s in dnsServers) s.name};
    await t.pumpWidget(MaterialApp(home: Wrap(children: [for (final n in names) DnsIcon(n), const DnsIcon('my-own.example')])));
    expect(t.takeException(), null);
    for (final n in names) {
      final mark = DnsIcon.of(n).$2;
      if (mark is String) expect(['a', 'Y', 'M', 'W'], contains(mark), reason: '$n has no mark');
    }
  });
}
