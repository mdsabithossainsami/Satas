// Every Wi-Fi this PC used: when, how long, how safe, how many devices were on it. Linux forgets its own log
// after some weeks; Satas keeps it for ever in ~/.local/share/satas/usage/wifi.json. Names only, never passwords.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/keep.dart';
import '../core/paths.dart';
import 'datause.dart' show nmFields;
import 'journal.dart';
import 'net.dart';
import 'ps.dart';

class WifiUse {
  final String ssid;
  int times = 0;
  Duration time = Duration.zero;
  DateTime? first, last;
  bool now = false;
  WifiUse(this.ssid);
}

class WifiLog {
  static File get _file => File('${usageDir.path}/wifi.json');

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

  static bool? _log; // may this account read the diary of NetworkManager?
  static String? _was;

  /// Called by the recorder every minute: writes joins and leaves down itself where Linux keeps its diary closed.
  static Future<void> tick() async {
    if (_log ??= await journalOpen()) return;
    final now = await current(), last = events().lastOrNull;
    _was ??= last?['on'] == true ? '${last!['ssid']}' : '';
    if ((now ?? '') == _was) return;
    final t = DateTime.now();
    _edit((j) => j['events'] = [
          ...(j['events'] as List? ?? const []),
          if (_was!.isNotEmpty) {'t': t.toIso8601String(), 'on': false, 'ssid': _was, 'reason': now == null ? 'left' : 'another network was chosen'},
          if (now != null) {'t': t.add(const Duration(milliseconds: 1)).toIso8601String(), 'on': true, 'ssid': now},
        ]);
    _was = now ?? '';
  }

  /// Adds what Linux logged since last time.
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

  /// Name of the Wi-Fi in use.
  static Future<String?> current() async => (await NetInfo.wifiNow())['SSID'];

  // ---------------------------------------------------------------- how safe

  /// How each saved Wi-Fi protects the radio: name -> (login kind, cipher).
  static Future<Map<String, (String, String)>> saved() async {
    final m = <String, (String, String)>{};
    for (final l in (await runText('nmcli', ['-t', '-f', 'UUID,TYPE', 'connection', 'show'])).split('\n')) {
      final f = nmFields(l);
      if (f.length < 2 || !f[1].contains('wireless')) continue;
      final g = (await runText('nmcli', ['-g', '802-11-wireless.ssid,802-11-wireless-security.key-mgmt,802-11-wireless-security.pairwise', 'connection', 'show', f[0]])).split('\n');
      if (g.first.isEmpty) continue;
      final pair = g.length > 2 ? g[2] : '';
      m[g.first.replaceAll(r'\:', ':')] = (
        switch (g.length > 1 ? g[1] : '') { 'sae' => 'WPA3-Personal', 'wpa-psk' => 'WPA2-Personal', 'owe' => 'OWE', 'none' || 'ieee8021x' => 'WEP', 'wpa-eap' || 'wpa-eap-suite-b-192' => 'WPA2-Enterprise', _ => 'Open' },
        pair.isEmpty ? 'CCMP' : pair.toUpperCase(),
      );
    }
    // the network in use, as the router really set it up
    final now = await NetInfo.wifiNow();
    if ('${now['Authentication'] ?? ''}'.isNotEmpty) m[now['SSID']!] = (now['Authentication']!, '${now['Cipher'] ?? ''}');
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
