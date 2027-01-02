import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_phone/pages/dns_page.dart';
import 'package:satas_phone/ui/dns_icon.dart';

void main() {
  testWidgets('every DNS is there once and has its own mark', (t) async {
    expect({for (final s in dnsServers) s.host}.length, dnsServers.length);
    expect({for (final s in dnsServers) s.name}.length, dnsServers.length);
    for (final s in dnsServers) {
      expect(RegExp(r'^[a-z0-9][a-z0-9.-]+\.[a-z]{2,}$').hasMatch(s.host), true, reason: s.host);
      final mark = DnsIcon.of(s.name).$2;
      if (mark is String) expect(['a', 'Y', 'M', 'W'], contains(mark), reason: '${s.name} has no mark');
    }
    await t.pumpWidget(MaterialApp(home: Wrap(children: [for (final s in dnsServers) DnsIcon(s.name), const DnsIcon('my-own.example')])));
    expect(t.takeException(), null);
  });
}
