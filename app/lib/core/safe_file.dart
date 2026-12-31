import 'dart:convert';
import 'dart:io';

/// Writes [text] beside the file and then swaps the two, so a broken-off save never leaves half a file.
/// The window and the background recorder use the same files: while one reads, Windows refuses the swap for a
/// moment, so it is tried again instead of losing the save.
void saveText(File f, String text, {bool flush = false}) {
  final tmp = File('${f.path}.$pid.tmp')..writeAsStringSync(text, flush: flush);
  swapIn(tmp, f);
}

/// Puts [tmp] in the place of [f], with a few tries.
void swapIn(File tmp, File f) {
  for (var i = 0; ; i++) {
    try {
      tmp.renameSync(f.path);
      return;
    } on FileSystemException {
      if (i >= 12) {
        try {
          tmp.deleteSync();
        } catch (_) {}
        rethrow;
      }
      sleep(Duration(milliseconds: 10 + i * 10));
    }
  }
}

/// What [make] builds from the JSON object in [f], or null when there is no such file yet. A file that is in use is
/// tried again; one that is damaged is kept beside the new one, never written over.
T? readKept<T>(File f, T Function(Map<String, dynamic> j) make) {
  Object? why;
  for (var i = 0; i < 5; i++) {
    if (!f.existsSync()) return null;
    try {
      return make((jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
    } catch (e) {
      why = e;
      sleep(Duration(milliseconds: 20 + i * 20));
    }
  }
  if (why is! FileSystemException && f.lengthSync() > 0) {
    try {
      f.copySync('${f.path}.damaged-${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
    return null;
  }
  if (why is FileSystemException) throw why; // it is there but locked: the caller must not start an empty one
  return null;
}
