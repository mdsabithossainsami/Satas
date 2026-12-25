import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/core/roots.dart';

void main() {
  test('secure sites work with the own list alone, and only with it', () async {
    Future<bool> ok(SecurityContext c) async {
      final h = HttpClient(context: c);
      try {
        return (await (await h.getUrl(Uri.parse('https://github.com/robots.txt'))).close()).statusCode == 200;
      } on HandshakeException {
        return false;
      } finally {
        h.close(force: true);
      }
    }

    expect(await ok(SecurityContext(withTrustedRoots: false)), isFalse);
    expect(await ok(SecurityContext(withTrustedRoots: false)..setTrustedCertificates('assets/certs/roots.pem')), isTrue);
    trustRoots(File('assets/certs/roots.pem')); // also fine beside the ones Windows has
    expect(await ok(SecurityContext.defaultContext), isTrue);
  });

}
