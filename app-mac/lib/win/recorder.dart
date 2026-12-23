// The recorder: a small program of its own that comes with Satas (satas-recorder). It is copied into the user's own
// folder and started from there, so it keeps working when Satas is closed, updated or moved.
import 'dart:ffi' show Abi;
import 'dart:io';

import '../core/paths.dart';
import 'ps.dart' show startApart;

/// One for Apple chips and one for Intel come with the app.
File get _shipped => File('${File(Platform.resolvedExecutable).parent.path}/satas-recorder-${Abi.current() == Abi.macosArm64 ? 'arm64' : 'x64'}');
final File recorderFile = File('${dataDir.path}/bin/satas-recorder');

/// Which build of the recorder a file is.
String recorderBuild(File f) {
  final s = f.statSync();
  return s.type == FileSystemEntityType.notFound ? '' : '${s.size}|${s.modified.millisecondsSinceEpoch ~/ 1000}';
}

/// Puts the recorder of this Satas in its place. Returns the file to start.
String installRecorder() {
  final from = _shipped;
  if (!from.existsSync()) return recorderFile.existsSync() ? recorderFile.path : from.path;
  try {
    if (recorderBuild(from) != recorderBuild(recorderFile)) {
      recorderFile.parent.createSync(recursive: true);
      final tmp = File('${recorderFile.path}.new');
      tmp.writeAsBytesSync(from.readAsBytesSync(), flush: true);
      Process.runSync('/bin/chmod', ['755', tmp.path]);
      tmp.setLastModifiedSync(from.lastModifiedSync());
      tmp.renameSync(recorderFile.path); // the old one may be running: it keeps its own file until it ends
    }
    return recorderFile.path;
  } catch (_) {
    return from.path;
  }
}

/// Starts it in the background.
Future<bool> startRecorder(String job) => startApart(installRecorder(), [job]);

