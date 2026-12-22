// The recorder: a small program of its own that comes with Satas (satas-recorder). It is copied into the user's own
// folder and started from there, so it keeps working when Satas is closed, updated or moved.
import 'dart:io';

import '../core/paths.dart';
import 'ps.dart' show startApart;

File get _shipped => File('${File(Platform.resolvedExecutable).parent.path}/satas-recorder');
final File recorderFile = File('${dataDir.path}/bin/satas-recorder');

/// Which build of the recorder a file is.
String recorderBuild(File f) {
  final s = f.statSync();
  return s.type == FileSystemEntityType.notFound ? '' : '${s.size}|${s.modified.millisecondsSinceEpoch ~/ 1000}';
}

/// Puts the recorder of this Satas in its place. Returns the file to start.
String installRecorder() {
  final from = _shipped;
  if (!from.existsSync()) return recorderFile.existsSync() ? recorderFile.path : satasFile;
  try {
    if (recorderBuild(from) != recorderBuild(recorderFile)) {
      recorderFile.parent.createSync(recursive: true);
      final tmp = File('${recorderFile.path}.new');
      from.copySync(tmp.path);
      Process.runSync('chmod', ['755', tmp.path]);
      tmp.setLastModifiedSync(from.lastModifiedSync());
      tmp.renameSync(recorderFile.path); // the old one may be running: it keeps its own file until it ends
    }
    return recorderFile.path;
  } catch (_) {
    return satasFile; // Satas itself passes --tracker and --record on
  }
}

/// Starts it in the background. Some PCs do not let programs run from the home folder: then Satas' own copy is used.
Future<bool> startRecorder(String job) async => await startApart(installRecorder(), [job]) || await startApart(satasFile, [job]);

/// A program path as one word of an Exec= line.
String execWord(String s) => '"${s.replaceAllMapped(RegExp(r'[\\"`$]'), (m) => '\\${m[0]}').replaceAll(r'\', r'\\').replaceAll('%', '%%')}"';
