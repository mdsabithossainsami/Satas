import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Runs a PowerShell script and returns `$out` as parsed JSON.
/// The script is sent base64-encoded, so quotes and $ signs need no escaping.
/// Only reads; nothing here needs admin.
Future<dynamic> psJson(String script, {Duration timeout = const Duration(seconds: 45)}) async {
  final full = "\$ErrorActionPreference='SilentlyContinue'\n[Console]::OutputEncoding=[Text.Encoding]::UTF8\n\$out=\$null\n$script\n"
      "if (\$null -ne \$out) { \$out | ConvertTo-Json -Depth 7 -Compress }";
  final bytes = <int>[];
  for (final u in full.codeUnits) {
    bytes..add(u & 0xff)..add(u >> 8);
  }
  final p = await Process.start('powershell', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', base64.encode(bytes)]);
  final outF = p.stdout.transform(utf8.decoder).join();
  unawaited(p.stderr.drain<void>());
  final code = await p.exitCode.timeout(timeout, onTimeout: () {
    p.kill();
    return -1;
  });
  final s = (await outF).trim();
  if (code == -1) throw Exception('Windows took too long to answer.');
  if (s.isEmpty) return null;
  final i = s.indexOf(RegExp(r'[\[{"]'));
  return jsonDecode(i > 0 ? s.substring(i) : s);
}

/// Makes sure a JSON value is a list (PowerShell gives a bare object for one item).
List<Map<String, dynamic>> listOf(dynamic v) {
  if (v == null) return [];
  if (v is List) return v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  if (v is Map) return [v.cast<String, dynamic>()];
  return [];
}

num? numOf(dynamic v) => v is num ? v : num.tryParse('${v ?? ''}');

/// Runs a normal program and returns its text output (console code page).
Future<String> runText(String exe, List<String> args, {Duration timeout = const Duration(seconds: 30)}) async {
  final r = await Process.run(exe, args, stdoutEncoding: systemEncoding).timeout(timeout);
  return '${r.stdout}';
}

/// Runs a short PowerShell script on one thing (a path, a name), given to it as $env:SATAS_ARG so that no
/// character in it can be taken for a command. Returns null when it worked, else what went wrong.
Future<String?> psFile(String script, String arg, {Duration timeout = const Duration(minutes: 2)}) async {
  final r = await Process.run(
    'powershell',
    ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', "\$ErrorActionPreference='Stop'; try { $script } catch { [Console]::Error.WriteLine(\$_.Exception.Message); exit 1 }"],
    environment: {'SATAS_ARG': arg},
  ).timeout(timeout);
  if (r.exitCode == 0) return null;
  final e = '${r.stderr}'.trim();
  return e.isEmpty ? 'Error ${r.exitCode}' : e.split('\n').first.trim();
}

/// Moves one file to the Recycle Bin. Returns null when it is really gone from its place.
Future<String?> toRecycleBin(String path) async {
  final e = await psFile(
      r"Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($env:SATAS_ARG, 'OnlyErrorDialogs', 'SendToRecycleBin')", path);
  return e ?? (File(path).existsSync() ? 'The file is still there' : null);
}
