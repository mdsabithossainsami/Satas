import 'launch_agent.dart';
import 'ps.dart';
import 'recorder.dart';

/// A notification of macOS. Title and text travel as separate words, never as part of the script.
Future<void> showToast(String title, String text) =>
    run('/usr/bin/osascript', ['-e', 'on run argv', '-e', 'display notification (item 2 of argv) with title (item 1 of argv)', '-e', 'end run', '--', title, text], timeout: const Duration(seconds: 10));

/// Adds a disk reading every 15 minutes, even when Satas is closed. It belongs to this account only.
class BackgroundTask {
  static const _agent = LaunchAgent('app.satas.disks');

  static Future<bool> isOn() => _agent.loaded();

  /// Returns an error text, or null when it worked.
  static Future<String?> set(bool on) async {
    if (on) return _agent.set([installRecorder(), '--record'], every: 900);
    await _agent.remove();
    return null;
  }
}
