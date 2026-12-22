// Every Wi-Fi this PC used: when, how long, how safe, how many devices were on it. Windows forgets its own log
// after some weeks; Satas keeps it for ever in %LOCALAPPDATA%\Satas\usage\wifi.json. Names only, never passwords.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/keep.dart';
import 'net.dart';
import 'ps.dart';
import 'tracker.dart' show usageDir;

class WifiUse {
  final String ssid;
  int times = 0;
  Duration time = Duration.zero;
  DateTime? first, last;
  bool now = false;
  WifiUse(this.ssid);
}

class WifiLog {
  static File get _file => File('${usageDir.path}\\wifi.json');

  static Map<String, dynamic> _read() {
    try {
      return (jsonDecode(_file.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  static void _edit(void Function(Map<String, dynamic> j) f) {
    final j = _read();
    f(j);
    usageDir.createSync(recursive: true);
    final tmp = File('${_file.path}.$pid.tmp')..writeAsStringSync(jsonEncode(j), flush: true);
    tmp.renameSync(_file.path);
  }

  /// Adds what Windows logged since last time.
  static Future<void> sync() async {
    final l = await wifiHistory();
    if (l.isEmpty) return;
    _edit((j) {
      final m = {for (final e in (j['events'] as List? ?? const [])) '${(e as Map)['t']}': e};
      for (final e in l) {
        m['${e['t']}'] = e;
      }
      j['events'] = m.values.toList()..sort((a, b) => '${a['t']}'.compareTo('${b['t']}'));
    });
  }

  static List<Map<String, dynamic>> events() => [for (final e in (_read()['events'] as List? ?? const [])) (e as Map).cast<String, dynamic>()];

  static Map<String, WifiUse> uses() {
    final out = <String, WifiUse>{};
    DateTime? start;
    String? cur;
    void end(DateTime t) {
      // a join without a leave in between (crash, sleep) counts for at most 12 hours
      if (cur != null && start != null) out[cur]!.time += Duration(minutes: math.min(720, math.max(0, t.difference(start!).inMinutes)));
      cur = null;
      start = null;
    }

    for (final e in events()) {
      final t = DateTime.tryParse('${e['t']}')?.toLocal();
      final ssid = '${e['ssid'] ?? ''}';
      if (t == null || ssid.isEmpty) continue;
      end(t);
      final u = out[ssid] ??= WifiUse(ssid)..first = t;
      u.last = t;
      if (e['on'] == true) {
        u.times++;
        cur = ssid;
        start = t;
      }
    }
    if (cur != null) {
      out[cur]!
        ..now = true
        ..last = DateTime.now();
      end(DateTime.now());
    }
    return out;
  }

  // ---------------------------------------------------------------- who is on it

  /// Remembers how many devices a scan found.
  static void people(String ssid, List<LanDevice> l) => _edit((j) {
        final p = (j['people'] as Map?) ?? {};
        final list = (p[ssid] as List?) ?? [];
        list.add({'t': DateTime.now().millisecondsSinceEpoch, 'n': l.length});
        p[ssid] = list;
        j['people'] = p;
      });

  static List<(DateTime, int)> peopleOf(String ssid) => [
        for (final e in ((_read()['people'] as Map?)?[ssid] as List? ?? const [])) (DateTime.fromMillisecondsSinceEpoch(((e as Map)['t'] as num).toInt()), (e['n'] as num).toInt()),
      ];

  /// Name of the Wi-Fi in use. Windows hides it from apps while Location is off, but its own log has it.
  static Future<String?> current() async {
    final j = await psJson(r'''
$e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; Id = 8001, 8003 } -MaxEvents 1
if ($e -and $e.Id -eq 8001) { $s = ''; foreach ($x in ([xml]$e.ToXml()).Event.EventData.Data) { if ($x.Name -eq 'SSID') { $s = $x.'#text' } }; $out = [pscustomobject]@{ ssid = $s } }
''').catchError((_) => null);
    final s = j is Map ? '${j['ssid'] ?? ''}' : '';
    return s.isEmpty ? null : s;
  }

  // ---------------------------------------------------------------- how safe

  /// How each saved Wi-Fi protects the radio: name -> (login kind, cipher).
  static Future<Map<String, (String, String)>> saved() async {
    final l = listOf(await psJson(r'''
$out = @(netsh wlan show profiles | Select-String ' : ' | ForEach-Object { ($_ -split ' : ', 2)[1].Trim() } | Where-Object { $_ } | ForEach-Object {
  $n = $_; $t = netsh wlan show profile name="$n"
  [pscustomobject]@{ n = $n; a = (@($t | Select-String 'Authentication' | ForEach-Object { ($_ -split ' : ', 2)[1].Trim() } | Select-Object -Unique) -join '/'); c = (@($t | Select-String 'Cipher' | ForEach-Object { ($_ -split ' : ', 2)[1].Trim() } | Select-Object -Unique) -join '/') }
})
''', timeout: const Duration(seconds: 60)));
    final m = {for (final e in l) '${e['n']}': ('${e['a']}', '${e['c']}')};
    if (m.isNotEmpty) Keep.put('wifi_saved', {for (final e in m.entries) e.key: [e.value.$1, e.value.$2]}, disk: true);
    return m;
  }

  static Map<String, (String, String)> savedBefore() {
    final m = Keep.get<Map<String, dynamic>>('wifi_saved') ?? {};
    return {for (final e in m.entries) if (e.value is List && (e.value as List).length == 2) e.key: ('${e.value[0]}', '${e.value[1]}')};
  }
}

/// How well a Wi-Fi protects what goes through the air, in % and in words.
(int, String) wifiSafety(String auth, String cipher) {
  final a = auth.toLowerCase(), c = cipher.toLowerCase();
  if (a.isEmpty) return (0, 'Not known');
  if (a.contains('wpa3') && a.contains('wpa2')) return (88, 'Strong. Older phones may still join with WPA2');
  if (a.contains('wpa3')) return (96, 'The newest and strongest kind (WPA3)');
  if (a.contains('owe')) return (70, 'No password, but the air is encrypted');
  if (a.contains('wpa2') && a.contains('enterprise')) return (90, 'Each person has an own login (WPA2 Enterprise)');
  if (a.contains('wpa2') && (c.contains('ccmp') || c.contains('gcmp'))) return (80, 'Good (WPA2, AES). As strong as its password; people who know it could listen in');
  if (a.contains('wpa2')) return (50, 'WPA2 with the old TKIP cipher, which can be broken');
  if (a.contains('wpa')) return (30, 'Old WPA: can be broken. Set the router to WPA2 or WPA3');
  if (a.contains('wep') || c.contains('wep') || a.contains('shared')) return (8, 'WEP: broken within minutes');
  return (5, 'Open: no password and no protection. Anyone near can listen');
}
