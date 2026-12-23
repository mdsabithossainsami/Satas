// Small background programs of this account: macOS starts them itself ("Login items" in System Settings). Pure Dart.
import 'dart:io';

import '../core/paths.dart';
import 'native.dart' show myUid;
import 'ps.dart';

String xmlText(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

class LaunchAgent {
  final String label;
  const LaunchAgent(this.label);

  static final Directory folder = Directory('$library/LaunchAgents');
  File get file => File('${folder.path}/$label.plist');
  bool get there => file.existsSync();

  static String text(String label, List<String> words, {int every = 0}) => '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$label</string>
	<key>ProgramArguments</key>
	<array>
${[for (final w in words) '\t\t<string>${xmlText(w)}</string>'].join('\n')}
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>ProcessType</key>
	<string>Background</string>
${every > 0 ? '\t<key>StartInterval</key>\n\t<integer>$every</integer>\n' : ''}</dict>
</plist>
''';

  /// Is it on? The user can switch it off in System Settings as well.
  Future<bool> loaded() async => there && (await run('/bin/launchctl', ['print', 'gui/$myUid/$label'], timeout: const Duration(seconds: 8))).$1 == 0;

  /// Returns an error text, or null when it worked.
  Future<String?> set(List<String> words, {int every = 0}) async {
    final t = text(label, words, every: every);
    if (there && file.readAsStringSync() == t && await loaded()) return null; // nothing new
    folder.createSync(recursive: true);
    file.writeAsStringSync(t, flush: true);
    await run('/bin/launchctl', ['bootout', 'gui/$myUid/$label'], timeout: const Duration(seconds: 15));
    final (code, _, err) = await run('/bin/launchctl', ['bootstrap', 'gui/$myUid', file.path], timeout: const Duration(seconds: 15));
    return code == 0 || await loaded() ? null : (err.trim().isEmpty ? 'macOS said no (code $code)' : err.trim());
  }

  Future<void> remove() async {
    await run('/bin/launchctl', ['bootout', 'gui/$myUid/$label'], timeout: const Duration(seconds: 15));
    if (there) file.deleteSync();
  }
}
