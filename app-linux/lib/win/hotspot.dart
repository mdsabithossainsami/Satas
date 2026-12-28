import 'dart:convert';
import 'dart:io';

import '../core/paths.dart';
import '../core/safe_file.dart';
import 'datause.dart';
import 'meters.dart';
import 'ps.dart';

/// Mobile hotspot devices, logged by the background tracker every minute while the hotspot is on.
/// Linux does not count data per device, so each minute's hotspot traffic is shared between
/// the devices connected in that minute (exact when only one device is on).
class HotLog {
  static File get file => File('${dataDir.path}/hotspot/devices.json');

  static Map<String, dynamic> read() {
    try {
      return (jsonDecode(file.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return {'devices': <String, dynamic>{}, 'sessions': <dynamic>[]};
    }
  }

  /// For whoever writes it back: a file that is in use for a moment must not look like an empty one.
  static Map<String, dynamic> _kept() =>
      readKept(file, (j) => {...j, 'devices': (j['devices'] as Map?) ?? <String, dynamic>{}, 'sessions': (j['sessions'] as List?) ?? <dynamic>[]}) ??
      {'devices': <String, dynamic>{}, 'sessions': <dynamic>[]};

  static void _save(Map<String, dynamic> m) {
    file.parent.createSync(recursive: true);
    saveText(file, jsonEncode(m));
  }

  static String _card = '', _ssid = '';

  /// True when this PC is a Wi-Fi hotspot.
  static Future<bool> active() async {
    final h = await hotspotCard();
    if (h == null) return false;
    if (h.$1 != _card || _ssid.isEmpty) _ssid = (await runText('nmcli', ['-g', '802-11-wireless.ssid', 'connection', 'show', 'id', h.$2])).trim();
    _card = h.$1;
    return true;
  }

  static Future<Map<String, dynamic>> poll() async {
    final l = await hotspotClients(_card), n = netCounters()[_card];
    return {
      'ssid': _ssid, 'sent': n?.$2 ?? 0, 'recv': n?.$1 ?? 0, //
      'clients': [for (final c in l) {'mac': c.$1, 'names': [if (c.$3.isNotEmpty) c.$3, if (c.$2.isNotEmpty) c.$2]}],
      'neigh': [for (final c in l) if (c.$2.isNotEmpty) {'mac': c.$1, 'ip': c.$2}],
    };
  }

  static double? _lastSent, _lastRecv;

  /// One minute of logging (called by the tracker).
  static Future<void> tick() async {
    if (!await active()) {
      _lastSent = _lastRecv = null;
      return;
    }
    final p = await poll();
    final sent = (p['sent'] as num?)?.toDouble() ?? 0, recv = (p['recv'] as num?)?.toDouble() ?? 0;
    var dDown = 0.0, dUp = 0.0;
    if (_lastSent != null && sent >= _lastSent! && recv >= _lastRecv!) {
      dDown = sent - _lastSent!; // PC sent to the devices = they downloaded
      dUp = recv - _lastRecv!;
    }
    _lastSent = sent;
    _lastRecv = recv;
    final clients = listOf(p['clients']);
    if (clients.isEmpty) return;
    final ips = {for (final n in listOf(p['neigh'])) '${n['mac']}': '${n['ip']}'};
    final m = _kept();
    final devs = (m['devices'] as Map).cast<String, dynamic>();
    final sessions = (m['sessions'] as List);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final c in clients) {
      final mac = '${c['mac']}';
      final names = [for (final n in (c['names'] as List? ?? [])) '$n'];
      final d = (devs[mac] as Map?)?.cast<String, dynamic>() ?? {'first': now, 'down': 0.0, 'up': 0.0, 'minutes': 0};
      final name = names.firstWhere((n) => !RegExp(r'^[\d.:]+$').hasMatch(n), orElse: () => '');
      if (name.isNotEmpty) d['name'] = name;
      d['ip'] = ips[mac] ?? names.firstWhere((n) => RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(n), orElse: () => '${d['ip'] ?? ''}');
      d['ssid'] = p['ssid'];
      final newSession = (now - ((d['last'] as num?) ?? 0)) > 3 * 60 * 1000;
      d['last'] = now;
      d['minutes'] = ((d['minutes'] as num?) ?? 0) + 1;
      d['down'] = ((d['down'] as num?) ?? 0) + dDown / clients.length;
      d['up'] = ((d['up'] as num?) ?? 0) + dUp / clients.length;
      d['shared'] = (d['shared'] == true) || clients.length > 1;
      devs[mac] = d;
      if (newSession) {
        sessions.add({'mac': mac, 'start': now, 'end': now, 'down': 0.0, 'up': 0.0});
      }
      final s = sessions.lastWhere((x) => x['mac'] == mac, orElse: () => null);
      if (s != null) {
        s['end'] = now;
        s['down'] = ((s['down'] as num?) ?? 0) + dDown / clients.length;
        s['up'] = ((s['up'] as num?) ?? 0) + dUp / clients.length;
      }
    }
    if (sessions.length > 2000) sessions.removeRange(0, sessions.length - 2000);
    _save(m);
  }

  static void forget(String mac) {
    final m = _kept();
    (m['devices'] as Map).remove(mac);
    (m['sessions'] as List).removeWhere((s) => s['mac'] == mac);
    _save(m);
  }

  /// A closer look at one device: TTL (system guess) and an iPhone-only port.
  static Future<Map<String, String>> probe(String ip) async {
    final out = <String, String>{};
    try {
      final r = await Process.run('ping', ['-c', '1', '-W', '2', ip]);
      final ttl = RegExp(r'ttl=(\d+)').firstMatch('${r.stdout}')?.group(1);
      final ms = RegExp(r'time[=<]([\d.]+) ?ms').firstMatch('${r.stdout}')?.group(1);
      if (ms != null) out['Ping'] = '$ms ms';
      if (ttl != null) {
        final t = int.parse(ttl);
        out['System (guess)'] = t > 128 ? 'Network device / router' : (t > 64 ? 'Windows PC' : 'Phone, Mac or Linux (Android / iPhone)');
      } else {
        out['Ping'] = 'No answer (the device blocks ping)';
      }
    } catch (_) {}
    try {
      final s = await Socket.connect(ip, 62078, timeout: const Duration(milliseconds: 800));
      s.destroy();
      out['Looks like'] = 'iPhone / iPad (Apple sync port open)';
    } catch (_) {}
    return out;
  }

  /// Phones use a random ("private") MAC on each Wi-Fi: the second hex digit is 2, 6, A or E.
  static bool randomMac(String mac) => mac.length > 1 && '26ae'.contains(mac[1].toLowerCase());
}
