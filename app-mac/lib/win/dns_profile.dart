// Encrypted DNS on a Mac is switched on with a small settings file that the user allows in System Settings.
import 'dart:io';
import 'dart:math';

import '../core/paths.dart';
import 'launch_agent.dart' show xmlText;
import 'ps.dart';

String _uuid() {
  final r = Random.secure(), b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  b[6] = b[6] & 15 | 64;
  b[8] = b[8] & 63 | 128;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

String dnsProfile(String name, String url, List<String> ips) => '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>PayloadContent</key><array><dict>
		<key>DNSSettings</key><dict>
			<key>DNSProtocol</key><string>HTTPS</string>
			<key>ServerURL</key><string>${xmlText(url)}</string>
			<key>ServerAddresses</key><array>${[for (final i in ips) '<string>${xmlText(i)}</string>'].join()}</array>
		</dict>
		<key>PayloadDisplayName</key><string>${xmlText(name)}</string>
		<key>PayloadIdentifier</key><string>app.satas.dns.server</string>
		<key>PayloadType</key><string>com.apple.dnsSettings.managed</string>
		<key>PayloadUUID</key><string>${_uuid()}</string>
		<key>PayloadVersion</key><integer>1</integer>
	</dict></array>
	<key>PayloadDescription</key><string>Uses encrypted DNS of ${xmlText(name)}. Made by Satas on this Mac. Remove it to go back.</string>
	<key>PayloadDisplayName</key><string>Satas DNS: ${xmlText(name)}</string>
	<key>PayloadIdentifier</key><string>app.satas.dns</string>
	<key>PayloadRemovalDisallowed</key><false/>
	<key>PayloadType</key><string>Configuration</string>
	<key>PayloadUUID</key><string>${_uuid()}</string>
	<key>PayloadVersion</key><integer>1</integer>
</dict></plist>
''';

/// Writes the file and hands it to System Settings. Null when that worked.
Future<String?> openDnsProfile(String name, String url, List<String> ips) async {
  final f = File('${dataDir.path}/satas-dns.mobileconfig')..writeAsStringSync(dnsProfile(name, url, ips), flush: true);
  if (!await openThing(f.path)) return 'macOS did not open the profile.';
  await openThing('x-apple.systempreferences:com.apple.preferences.configurationprofiles');
  return null;
}
