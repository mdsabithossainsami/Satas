import 'dart:io';

import 'ps.dart';

/// Data use from Satas' own diary (see datalog.dart).
class DataUse {
  final List<Map<String, dynamic>> apps, nets, days;
  DataUse(this.apps, this.nets, this.days);

  /// The recorder already saves readable names.
  static String niceName(String raw) => raw.isEmpty ? 'Linux itself' : raw;
}

/// The fields of a line of `nmcli -t`: colons inside a value are written as \:
List<String> nmFields(String line) {
  final out = <String>[], b = StringBuffer();
  for (var i = 0; i < line.length; i++) {
    if (line[i] == r'\' && i + 1 < line.length) {
      b.write(line[++i]);
    } else if (line[i] == ':') {
      out.add('$b');
      b.clear();
    } else {
      b.write(line[i]);
    }
  }
  return out..add('$b');
}

/// The Wi-Fi hotspot this PC makes right now: (card, connection), or null.
Future<(String, String)?> hotspotCard() async {
  final t = await runText('nmcli', ['-t', '-f', 'DEVICE,TYPE,NAME', 'connection', 'show', '--active'], timeout: const Duration(seconds: 8));
  for (final l in t.split('\n')) {
    final f = nmFields(l);
    if (f.length < 3 || !f[1].contains('wireless')) continue;
    if ((await runText('nmcli', ['-g', '802-11-wireless.mode', 'connection', 'show', 'id', f[2]])).trim() == 'ap') return (f[0], f[2]);
  }
  return null;
}

/// Mobile hotspot: on/off and who is connected.
Future<Map<String, dynamic>?> hotspotState() async {
  final h = await hotspotCard();
  if (h == null) return {'state': 'Off', 'clients': 0, 'max': 0, 'ssid': '', 'band': '', 'list': const []};
  final g = (await runText('nmcli', ['-g', '802-11-wireless.ssid,802-11-wireless.band', 'connection', 'show', 'id', h.$2])).split('\n');
  final l = await hotspotClients(h.$1);
  return {
    'state': 'On', 'clients': l.length, 'max': 0, 'ssid': g.firstOrNull ?? '', //
    'band': switch (g.length > 1 ? g[1].trim() : '') { 'a' => '5 GHz', 'bg' => '2.4 GHz', _ => '' },
    'list': [for (final c in l) {'mac': c.$1, 'names': [if (c.$3.isNotEmpty) c.$3, if (c.$2.isNotEmpty) c.$2]}],
  };
}

/// Devices on the hotspot of [card]: (hardware address, IP address, name).
Future<List<(String, String, String)>> hotspotClients(String card) async {
  final ips = <String, String>{};
  for (final l in (await runText('ip', ['-4', 'neigh', 'show', 'dev', card])).split('\n')) {
    final m = RegExp(r'^(\d+\.\d+\.\d+\.\d+) .*lladdr ([0-9a-f:]{17})').firstMatch(l);
    if (m != null && !l.contains('FAILED')) ips[m[2]!.toLowerCase()] = m[1]!;
  }
  final near = [for (final m in RegExp(r'^Station ([0-9a-f:]{17})', multiLine: true).allMatches(await runText('iw', ['dev', card, 'station', 'dump']))) m[1]!.toLowerCase()];
  // the names the devices gave when they asked for an address, when this account may read that list
  final names = <String, String>{};
  try {
    for (final l in File('/var/lib/NetworkManager/dnsmasq-$card.leases').readAsLinesSync()) {
      final f = l.split(' ');
      if (f.length > 3 && f[3] != '*') names[f[1].toLowerCase()] = f[3];
    }
  } catch (_) {}
  return [for (final mac in near.isEmpty ? ips.keys : near) (mac, ips[mac] ?? '', names[mac] ?? '')];
}
