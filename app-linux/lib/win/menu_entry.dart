// Satas in the list of apps of the desktop, with its picture. An AppImage is one loose file, so it has to put itself there.
import 'dart:io';

import '../core/paths.dart';
import 'ps.dart';
import 'recorder.dart' show execWord;

class MenuEntry {
  static const id = 'app.satas.satas';
  static File get _file => File('$dataHome/applications/$id.desktop');
  static File get _icon => File('$dataHome/icons/hicolor/256x256/apps/$id.png');

  /// Installed as a package it is there already and there is nothing to switch.
  static bool get byPackage => File('/usr/share/applications/$id.desktop').existsSync();
  static bool get on => _file.existsSync();

  static String text(String program) => '''
[Desktop Entry]
Type=Application
Name=Satas
GenericName=PC care
Comment=Disks, battery, network, downloads, safety and more in one app
Exec=${execWord(program)}
Icon=$id
Terminal=false
Categories=System;Utility;
Keywords=disk;battery;wifi;download;security;
StartupWMClass=$id
StartupNotify=true
''';

  /// Returns an error text, or null when it worked.
  static Future<String?> set(bool want) async {
    try {
      if (!want) {
        for (final f in [_file, _icon]) {
          if (f.existsSync()) f.deleteSync();
        }
      } else {
        final icon = File('${File(Platform.resolvedExecutable).parent.path}/data/satas.png');
        if (icon.existsSync()) {
          _icon.parent.createSync(recursive: true);
          icon.copySync(_icon.path);
        }
        _file.parent.createSync(recursive: true);
        final t = text(satasFile);
        if (!_file.existsSync() || _file.readAsStringSync() != t) _file.writeAsStringSync(t);
      }
      if (has('update-desktop-database')) await run('update-desktop-database', [_file.parent.path], timeout: const Duration(seconds: 10));
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// The AppImage may have been moved since the last start.
  static Future<void> follow() async {
    if (on && !byPackage && _file.readAsStringSync() != text(satasFile)) await set(true);
  }
}
