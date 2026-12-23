import 'dart:convert';
import 'dart:io';

import 'native.dart' show myUid;
import 'ps.dart';

/// Runs a shell script as administrator. macOS shows its own password window (or asks for your finger);
/// Satas never sees the password. Whatever the script prints comes back as text.
/// Returns (worked, text). worked = false when the window was closed or the script failed.
Future<(bool, String)> runAdmin(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  final (code, out, err) = await runRoot(body, timeout: timeout);
  final text = [out.trim(), err.trim()].where((s) => s.isNotEmpty).join('\n');
  if (code == 0) return (true, text);
  if (code == 126) return (false, 'The password window was closed, so nothing was changed.');
  return (false, text.isEmpty ? 'It did not work (code $code).' : text);
}

/// The same, with the output and the errors apart. Code 126: the person said no.
Future<(int, String, String)> runRoot(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  if (myUid == 0) return run('/bin/sh', ['-c', body], timeout: timeout);
  // The script goes in a file that only this account can open.
  final dir = Directory.systemTemp.createTempSync('satas_admin');
  try {
    final f = File('${dir.path}/satas-change')..writeAsStringSync('$body\n', flush: true);
    const ask = 'function run(a) { const x = Application.currentApplication(); x.includeStandardAdditions = true; '
        'return x.doShellScript("/bin/sh " + a[0], { administratorPrivileges: true, withPrompt: "Satas wants to make the change you just chose.", alteringLineEndings: false }); }';
    final (code, out, err) = await run('/usr/bin/osascript', ['-l', 'JavaScript', '-e', ask, quoted(f.path)], timeout: timeout);
    if (code == 0) return (0, out, '');
    if (err.contains('-128')) return (126, '', '');
    return (code == 126 ? 1 : code, out, err.replaceAll(RegExp(r'^.*execution error: (Error: )*|\(-?\d+\)\s*$', multiLine: true), '').trim());
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// Puts text safely inside single quotes for a shell script.
String quoted(String s) => "'${s.replaceAll("'", r"'\''")}'";

/// Text that a root script can write to a file without any of it being read as a command.
String asBase64(String s) => base64.encode(utf8.encode(s));
