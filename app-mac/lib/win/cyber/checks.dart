// Small checks for people who are not experts: is this mail real, is my router set up well.
import 'lab.dart';
import 'people.dart';
import 'watch.dart';

/// (level, title, text): 0 good, 1 look at it, 2 bad.
typedef Verdict = (int, String, String);

String _domain(String s) {
  final m = RegExp(r'@([A-Za-z0-9.-]+)').firstMatch(s)?[1]?.toLowerCase() ?? '';
  final p = m.split('.');
  if (p.length <= 2) return m;
  final two = p.last.length == 2 && p[p.length - 2].length <= 3;
  return p.sublist(p.length - (two ? 3 : 2)).join('.');
}

/// Reads the hidden lines at the top of an e-mail. Nothing is sent anywhere.
List<Verdict> readMail(String raw) {
  final text = raw.replaceAll('\r', '').replaceAll(RegExp(r'\n[ \t]+'), ' ');
  String h(String n) => RegExp('^$n:\\s*(.*)\$', multiLine: true, caseSensitive: false).firstMatch(text)?[1]?.trim() ?? '';
  final from = h('From'), reply = h('Reply-To'), back = h('Return-Path'), auth = '${h('Authentication-Results')} ${h('ARC-Authentication-Results')} ${h('Received-SPF').isEmpty ? '' : 'spf=${h('Received-SPF').split(' ').first}'}'.toLowerCase();
  if (from.isEmpty) return const [(1, 'These are not the hidden lines of an e-mail', 'In Gmail: open the mail, the three dots, "Show original", then copy everything. In Outlook: File, Properties, Internet headers.')];
  final d = _domain(from), out = <Verdict>[];
  String res(String k) => RegExp('$k=(\\w+)').firstMatch(auth)?[1] ?? '';
  final dmarc = res('dmarc'), dkim = res('dkim'), spf = res('spf');
  out.add(switch (dmarc) {
    'pass' => (0, 'It really comes from $d', 'The owner of $d vouches for this mail (DMARC passed). Is $d the company it says it is? Read the name letter by letter.'),
    'fail' => (2, 'It does not come from $d', 'The sender address is false (DMARC failed). Do not press any link in it.'),
    _ => (1, 'Nobody vouches for $d', 'The sender\'s domain has no DMARC result here, so the address could be made up.'),
  });
  if (dkim.isNotEmpty) out.add((dkim == 'pass' ? 0 : 1, dkim == 'pass' ? 'Nobody changed it on the way' : 'The seal is broken or missing', 'DKIM: $dkim. A seal the sending server puts on the mail.'));
  if (spf.isNotEmpty) out.add((spf == 'pass' ? 0 : (spf == 'fail' ? 2 : 1), spf == 'pass' ? 'Sent by a server that is allowed to' : 'Sent by a server that is not on the list', 'SPF: $spf.'));
  if (reply.isNotEmpty && _domain(reply) != d) out.add((2, 'Your answer would go somewhere else', 'It says it is from $d, but an answer goes to ${_domain(reply)}. Cheats often do this.'));
  if (back.contains('@') && _domain(back) != d) out.add((1, 'It was sent through ${_domain(back)}', 'Normal for newsletters. Odd for a bank or a friend.'));
  final shown = RegExp(r'^"?([^"<]+)"?\s*<').firstMatch(from)?[1]?.trim() ?? '';
  if (shown.contains('@') && _domain(shown) != d) out.add((2, 'The name shows another address', 'You see "$shown", but the real sender is $from.'));
  if (RegExp(r'xn--').hasMatch(d)) out.add((2, 'The address uses look-alike letters', '$d contains foreign letters that can look like normal ones.'));
  final hops = RegExp(r'^Received:', multiLine: true, caseSensitive: false).allMatches(text).length;
  out.add((0, 'It passed $hops servers', h('Date').isEmpty ? '' : 'Sent: ${h('Date')}'));
  return out;
}

/// Looks at the router from inside: the Wi-Fi's lock and the doors that are open.
Future<List<Verdict>> checkRouter(void Function(double) step) async {
  final g = guardData(), n = (((g['nets'] as Map?) ?? {})[g['current']] as Map?) ?? {};
  final gw = '${n['gw'] ?? ''}', auth = '${n['auth'] ?? ''}';
  if (gw.isEmpty) return const [(1, 'No router found', 'Connect to your Wi-Fi and try again.')];
  final out = <Verdict>[
    if (auth.contains('WPA3'))
      (0, 'The Wi-Fi has the newest lock (WPA3)', '')
    else if (auth.contains('WPA2'))
      (0, 'The Wi-Fi has a good lock (WPA2)', 'With a password of 12 letters or more it is safe. If the router offers WPA3, take it.')
    else if (auth.isEmpty)
      (0, 'You are connected by cable', '')
    else
      (2, auth.toLowerCase().contains('open') ? 'The Wi-Fi has no lock' : 'The Wi-Fi has an old, weak lock', 'It says "$auth". Set WPA2 or WPA3 in the router\'s Wi-Fi settings.'),
  ];
  final open = [for (final x in await tcpScan(gw, const [21, 22, 23, 80, 443, 445, 1900, 2323, 5555, 7547, 8080, 8443], progress: (d, t) => step(d / t))) x.$1];
  if (open.contains(23) || open.contains(2323)) out.add((2, 'Old remote control is on (Telnet)', 'Viruses for routers come in this way. Turn off Telnet in the router.'));
  if (open.contains(21)) out.add((1, 'File transfer is on (FTP)', 'Turn it off if you do not share a USB drive through the router.'));
  if (open.contains(22)) out.add((1, 'Remote control is on (SSH)', 'Fine if you set it up yourself. If not, turn it off.'));
  if (open.contains(7547)) out.add((1, 'Your internet company can manage it (port 7547)', 'Common here. Keep the router\'s software new.'));
  if (open.contains(5555)) out.add((2, 'A debugging door is open (5555)', 'This should not be on a router.'));
  if (open.contains(80) && !open.contains(443)) out.add((1, 'The settings page is not encrypted', 'Only change router settings from home, never on a Wi-Fi with strangers.'));
  if (!open.any(const {21, 22, 23, 2323, 5555, 7547}.contains)) out.add((0, 'No risky door is open towards your home', 'Checked from inside; from the internet it may look different.'));
  final others = peopleNow().where((p) => p.now && !p.known).length;
  if (others > 0) out.add((1, '$others device${others == 1 ? '' : 's'} you have not named', 'Name them under "Who is on my Wi-Fi", then a stranger stands out.'));
  out.add((1, 'Only you can check: the router\'s own password', 'Open http://$gw. If "admin / admin" or the password on the sticker still works, change it.'));
  return out;
}
