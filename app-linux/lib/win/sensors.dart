// Who uses the camera and the microphone right now. Linux keeps no list of the past.
import 'dart:io';

import '../core/paths.dart';
import 'desktop_files.dart';
import 'ps.dart';

/// {cap: webcam / microphone, app}
Future<List<Map<String, String>>> sensorsNow() async {
  final out = <String, Map<String, String>>{};
  void add(String cap, String app) => app.isEmpty ? null : out['$cap $app'] = {'cap': cap, 'app': app};
  // the camera: programs that hold /dev/video* open. Modern apps go through PipeWire, which then holds it for them.
  for (final d in _list('/proc')) {
    final id = int.tryParse(baseName(d));
    if (id == null) continue;
    for (final f in _list('$d/fd')) {
      try {
        if (!Link(f).targetSync().startsWith('/dev/video')) continue;
      } catch (_) {
        continue;
      }
      final n = readText('$d/comm');
      if (!const {'pipewire', 'wireplumber', 'pipewire-media-'}.contains(n)) add('webcam', _nice(n));
      break;
    }
  }
  if (has('pw-dump')) {
    final l = listOf(await runJson('pw-dump', []));
    Map props(Map x) => ((x['info'] as Map?)?['props'] as Map?) ?? const {};
    for (final x in l) {
      final p = props(x), running = (x['info'] as Map?)?['state'] == 'running';
      final cls = '${p['media.class'] ?? ''}';
      if (!running) continue;
      final app = '${p['application.name'] ?? p['node.description'] ?? p['node.name'] ?? ''}';
      if (cls == 'Stream/Input/Video') add('webcam', app);
      if (cls == 'Stream/Input/Audio' && '${p['stream.monitor']}' != 'true' && '${p['stream.capture.sink']}' != 'true') add('microphone', app);
    }
  } else {
    final t = await runText('pactl', ['list', 'source-outputs'], timeout: const Duration(seconds: 5)).catchError((_) => '');
    for (final b in t.split('Source Output #').skip(1)) {
      if (b.contains('Corked: yes') || b.contains('.monitor')) continue;
      add('microphone', RegExp(r'application\.name = "([^"]*)"').firstMatch(b)?[1] ?? '');
    }
  }
  return out.values.toList();
}

String _nice(String comm) => appByProgram(comm)?.name ?? comm;

List<String> _list(String dir) {
  try {
    return [for (final e in Directory(dir).listSync(followLinks: false)) e.path];
  } catch (_) {
    return const [];
  }
}
