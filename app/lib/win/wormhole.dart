// Magic Wormhole through wormhole-william. Lives outside the page, so a transfer goes on while you look at other tabs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/store.dart';
import 'transfers.dart';
import 'ytdlp.dart' show binDir;

enum HoleState { idle, waiting, running, done, failed }

class Wormhole extends ChangeNotifier {
  Wormhole._();
  static final i = Wormhole._();
  static File get exe => File('${binDir.path}\\wormhole-william.exe');

  /// GitHub shows no checksum for a release this old, so the version Satas was tested with is written down here.
  static const url = 'https://github.com/psanford/wormhole-william/releases/download/v1.0.8/wormhole-william-windows-amd64.exe';
  static const sha = '3070dfb895630fc01b4deabeffc3574681bb63f1dbd82f959aa663a6e09891fe';
  static String get folder => Store.get('wh_folder') ?? '${Platform.environment['USERPROFILE']}\\Downloads\\Satas\\Wormhole';

  HoleState state = HoleState.idle;
  bool sending = false;
  String what = '', status = '';
  String? code, error, text; // text = a message that came in
  List<String> got = []; // paths of what came in
  int done = 0, total = 0;
  double speed = 0;
  Process? _p;
  bool _stopped = false;

  bool get busy => state == HoleState.waiting || state == HoleState.running;
  double get progress => total == 0 ? 0 : (done / total).clamp(0, 1);
  int? get eta => speed < 1 || total == 0 ? null : (total - done) ~/ speed;

  /// "7 Guitar  revenge", "wormhole receive 7-guitar-revenge" and links all become 7-guitar-revenge.
  static String? cleanCode(String s) {
    final m = RegExp(r'(\d+)[\s\-–—_]+([a-z]+(?:[\s\-–—_]+[a-z]+)+)').firstMatch(s.replaceAll('%20', ' ').toLowerCase());
    return m == null ? null : '${m[1]}-${m[2]!.replaceAll(RegExp(r'[\s\-–—_]+'), '-')}';
  }

  static final _bar = RegExp(r'([\d.]+) ?([kMGT]?)B / ([\d.]+) ?([kMGT]?)B');
  static int _n(String v, String u) => (double.parse(v) * const {'': 1, 'k': 1e3, 'M': 1e6, 'G': 1e9, 'T': 1e12}[u]!).round();

  void cancel() {
    _stopped = true;
    _p?.kill();
  }

  void clear() {
    if (busy) return;
    state = HoleState.idle;
    code = error = text = null;
    got = [];
    notifyListeners();
  }

  void _begin(bool send, String w) {
    sending = send;
    what = w;
    state = HoleState.waiting;
    status = send ? 'Getting a code…' : 'Looking for the sender…';
    code = error = text = null;
    got = [];
    done = total = 0;
    speed = 0;
    _stopped = false;
    notifyListeners();
  }

  /// Runs it once; gives back (exit code, everything it said).
  Future<(int, List<String>)> _run(List<String> args, {String? cwd, bool yes = false}) async {
    final said = <String>[];
    final p = _p = await Process.start(exe.path, args, workingDirectory: cwd);
    if (yes) p.stdin.writeln('y');
    p.stdin.close().catchError((_) {});
    var at = DateTime.now(), was = 0;
    void line(String l) {
      final m = _bar.allMatches(l).lastOrNull;
      if (m != null) {
        final now = DateTime.now(), ms = now.difference(at).inMilliseconds;
        done = _n(m[1]!, m[2]!);
        total = _n(m[3]!, m[4]!);
        if (done > 0 && state == HoleState.waiting) {
          state = HoleState.running;
          at = now;
          was = done;
        } else if (ms >= 500) {
          final s = (done - was) / ms * 1000;
          speed = speed == 0 ? s : speed * 0.6 + s * 0.4;
          at = now;
          was = done;
        } else {
          return;
        }
        status = sending ? 'Sending' : 'Receiving';
        return notifyListeners();
      }
      if (l.trim().isEmpty) return;
      said.add(l.trim());
      if (sending && code == null) {
        final c = RegExp(r'\b(\d+(?:-[a-z]+){2,})\b').firstMatch(l);
        if (c != null) {
          code = c[1];
          status = 'Waiting until the other person types the code';
          notifyListeners();
        }
      }
    }

    final a = p.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).forEach(line);
    final b = p.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).forEach(line);
    final x = await p.exitCode;
    await Future.wait([a, b]).timeout(const Duration(seconds: 2), onTimeout: () => []);
    return (x, said);
  }

  static String _why(List<String> said) {
    final s = said.join(' ').toLowerCase();
    if (s.contains('decrypt') || s.contains('incorrect') || s.contains('scary')) return 'The code is not right, or it was already used once. Ask for a new code: each works one time only.';
    if (s.contains('lookup') || s.contains('no such host') || s.contains('dial') || s.contains('websocket')) return 'Could not reach the meeting server. Check the internet connection.';
    if (s.contains('eof') || s.contains('reset') || s.contains('closed')) return 'The connection broke, or the other side stopped.';
    if (s.contains('space')) return 'There is not enough space on the disk.';
    return said.isEmpty ? 'Nobody answered with this code. Look at it letter by letter, and ask the other person to keep their page open.' : said.last;
  }

  Future<void> send({String? path, String? message}) async {
    if (busy) return;
    final name = path?.split('\\').last ?? 'A message';
    _begin(true, name);
    try {
      final files = <(String, int)>[];
      if (path != null) {
        if (FileSystemEntity.isDirectorySync(path)) {
          await for (final f in Directory(path).list(recursive: true, followLinks: false).handleError((_) {})) {
            if (f is File) files.add((f.path, await f.length()));
          }
          if (files.isEmpty) throw 'The folder is empty.';
        } else {
          files.add((path, await File(path).length()));
        }
      }
      DateTime? from;
      void started() => state == HoleState.running ? from ??= DateTime.now() : null;
      addListener(started);
      // no code within reach of the first try: the meeting server was busy, so once more
      var r = await _run(['send', if (message != null) ...['--text', message] else path!]);
      if (r.$1 != 0 && code == null && !_stopped) r = await _run(['send', if (message != null) ...['--text', message] else path!]);
      removeListener(started);
      if (_stopped) throw 'Cancelled';
      if (r.$1 != 0) throw _why(r.$2);
      state = HoleState.done;
      status = 'Sent';
      if (files.isNotEmpty) Transfers.files('Wormhole', 'With a code', true, files, from == null ? 0 : DateTime.now().difference(from!).inMilliseconds / 1000);
    } catch (e) {
      state = HoleState.failed;
      error = '$e';
    }
    code = null;
    _p = null;
    notifyListeners();
  }

  Future<void> receive(String typed) async {
    if (busy) return;
    final c = cleanCode(typed);
    if (c == null) {
      state = HoleState.failed;
      error = 'A code looks like 7-guitar-revenge: a number and two words.';
      return notifyListeners();
    }
    _begin(false, 'Code $c');
    // Into an empty folder first: a file with the same name in your folder can neither stop it nor be overwritten.
    final tmp = Directory('$folder\\.incoming-${DateTime.now().millisecondsSinceEpoch}');
    try {
      tmp.createSync(recursive: true);
      DateTime? from;
      void started() => state == HoleState.running ? from ??= DateTime.now() : null;
      addListener(started);
      final r = await _run(['receive', c], cwd: tmp.path, yes: true);
      removeListener(started);
      if (_stopped) throw 'Cancelled';
      if (r.$1 != 0) throw _why(r.$2);
      // The tool leaves the zip it unpacked beside a received folder.
      for (final f in tmp.listSync().whereType<File>()) {
        final m = RegExp(r'^(.+)\.zip\.tmp\d+$').firstMatch(f.path.split('\\').last);
        if (m != null && Directory('${tmp.path}\\${m[1]}').existsSync()) f.deleteSync();
      }
      final files = [for (final f in tmp.listSync(recursive: true).whereType<File>()) (f.path, f.lengthSync())];
      if (files.isEmpty) {
        text = r.$2.join('\n');
      } else {
        Transfers.files('Wormhole', 'With a code', false, files, from == null ? 0 : DateTime.now().difference(from!).inMilliseconds / 1000);
        for (final e in tmp.listSync()) {
          got.add((e.renameSync(_free(e.path.split('\\').last))).path);
        }
      }
      state = HoleState.done;
      status = files.isEmpty ? 'A message came in' : 'Received ${files.length == 1 ? files.first.$1.split('\\').last : '${files.length} files'}';
    } catch (e) {
      state = HoleState.failed;
      error = '$e';
    }
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true); // only the unfinished rest of this transfer
    } catch (_) {}
    _p = null;
    notifyListeners();
  }

  static String _free(String name) {
    final dot = name.lastIndexOf('.');
    var p = '$folder\\$name';
    for (var n = 1; FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound; n++) {
      p = '$folder\\${dot > 0 ? '${name.substring(0, dot)} ($n)${name.substring(dot)}' : '$name ($n)'}';
    }
    return p;
  }
}
