import 'dart:io';

/// A Windows notification (toast). Title and text go in through environment variables, never into the script itself.
Future<void> showToast(String title, String text) async {
  const script = r'''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > $null
$t = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
$x = $t.GetElementsByTagName('text')
$x.Item(0).AppendChild($t.CreateTextNode($env:SATAS_T)) > $null
$x.Item(1).AppendChild($t.CreateTextNode($env:SATAS_B)) > $null
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe').Show([Windows.UI.Notifications.ToastNotification]::new($t))
''';
  try {
    await Process.run('powershell', ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script],
        environment: {'SATAS_T': title, 'SATAS_B': text}, runInShell: false);
  } catch (_) {}
}

/// The Task Scheduler job that adds a disk reading every 15 minutes, even when Satas is closed.
class BackgroundTask {
  static const name = 'Satas disk history';

  static Future<bool> isOn() async {
    final r = await Process.run('schtasks', ['/Query', '/TN', name]);
    return r.exitCode == 0;
  }

  /// Returns an error text, or null when it worked.
  static Future<String?> set(bool on) async {
    final r = on
        ? await Process.run('schtasks', ['/Create', '/TN', name, '/TR', '"${Platform.resolvedExecutable}" --record', '/SC', 'MINUTE', '/MO', '15', '/F'])
        : await Process.run('schtasks', ['/Delete', '/TN', name, '/F']);
    if (r.exitCode == 0) return null;
    return '${r.stderr}'.trim().isEmpty ? 'Windows said no (code ${r.exitCode})' : '${r.stderr}'.trim();
  }
}
