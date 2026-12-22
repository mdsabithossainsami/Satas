import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import 'native.dart' show myUid;
import 'ps.dart';

/// Without a password window of the desktop, pkexec would ask in the terminal and freeze Satas. This makes it say no.
const askInWindow = '--disable-internal-agent';
const noWindow = 'This desktop has no password window (polkit agent). Install one, for example polkit-gnome, and sign in again.';
bool lacksWindow(int code, String err) => code == 127 && err.contains('agent');

/// Runs a shell script as administrator (root). The desktop shows its own password window (polkit);
/// Satas never sees the password. Whatever the script prints comes back as text.
/// Returns (worked, text). worked = false when the window was closed or the script failed.
Future<(bool, String)> runAdmin(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  final (code, out, err) = await runRoot(body, timeout: timeout);
  final text = [out.trim(), err.trim()].where((s) => s.isNotEmpty).join('\n');
  if (code == 0) return (true, text);
  if (code == 126) return (false, 'The password window was closed, so nothing was changed.');
  if (lacksWindow(code, err)) return (false, noWindow);
  return (false, text.isEmpty ? 'It did not work (code $code).' : text);
}

/// The same, with the output and the errors apart.
Future<(int, String, String)> runRoot(String body, {Duration timeout = const Duration(minutes: 10)}) async {
  if (myUid == 0) return run('/bin/sh', ['-c', body], timeout: timeout);
  final exe = which('pkexec');
  if (exe == null) return (1, '', 'This needs administrator rights, and this PC has no "pkexec" (polkit) to ask for them.');
  // The password window shows the command, so the script goes in a file with a name that says what it is, in a folder
  // that only this account can open.
  final dir = Directory.systemTemp.createTempSync('satas_admin');
  try {
    final f = File('${dir.path}/satas-change')..writeAsStringSync('$body\n', flush: true);
    return await run(exe, [askInWindow, '/bin/sh', f.path], timeout: timeout);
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
