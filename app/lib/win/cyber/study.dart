import 'dart:convert';
import 'dart:io';

import '../../core/store.dart';
import '../ps.dart';
import 'watch.dart';

/// Offline cheat sheets: (command or term, what it does).
const cheatSheets = <String, List<(String, String)>>{
  'Nmap': [
    ('nmap -sn 192.168.0.0/24', 'Find which devices are up (no port scan)'),
    ('nmap -F 192.168.0.1', 'Fast scan of the 100 most common ports'),
    ('nmap -p- 192.168.0.5', 'All 65535 TCP ports'),
    ('nmap -sV 192.168.0.5', 'Ask each open port what software and version it runs'),
    ('nmap -O 192.168.0.5', 'Guess the operating system (needs admin)'),
    ('nmap -A 192.168.0.5', 'OS + versions + default scripts + traceroute'),
    ('nmap -sU --top-ports 50 host', 'Top UDP ports (slow; needs admin)'),
    ('nmap -T4 / -T2', 'Faster / gentler timing'),
    ('nmap --script vuln host', 'Run the vulnerability-check scripts'),
    ('nmap --script "safe and default" host', 'Only scripts that cannot harm the target'),
    ('nmap -oA scan host', 'Save normal, XML and grepable reports'),
    ('nmap -Pn host', 'Skip the "is it up?" check (for hosts that block ping)'),
    ('nmap --reason host', 'Show why each port got its state'),
  ],
  'Wireshark filters': [
    ('ip.addr == 192.168.0.5', 'Only traffic to or from one device'),
    ('dns', 'Name lookups (which sites are being visited)'),
    ('tls.handshake.extensions_server_name', 'HTTPS site names from the TLS hello'),
    ('http.request', 'Plain HTTP requests (not encrypted!)'),
    ('tcp.flags.syn == 1 && tcp.flags.ack == 0', 'Connection attempts (port scans look like many of these)'),
    ('arp.duplicate-address-detected', 'Two devices claim the same IP (ARP spoofing sign)'),
    ('dhcp', 'Devices joining the network and their names'),
    ('tcp.analysis.retransmission', 'Lost packets / bad connection'),
    ('frame contains "password"', 'Packets that contain a word'),
    ('!(arp or mdns or ssdp)', 'Hide the background chatter'),
    ('Capture filter: host 192.168.0.5', 'Record only one device (set before starting)'),
    ('Capture filter: port 53', 'Record only DNS'),
  ],
  'Linux basics': [
    ('ls -la', 'List all files with owners and permissions'),
    ('cd /etc ; pwd', 'Change folder ; print where you are'),
    ('cat / less / head -n 20 / tail -f', 'Read files; follow a log live'),
    ('grep -rin "password" /var/www', 'Search text inside files'),
    ('find / -perm -4000 2>/dev/null', 'Find SUID programs (privilege-escalation hunting)'),
    ('chmod 600 file ; chown user:group file', 'Change permissions / owner'),
    ('sudo -l', 'What may this user run as root?'),
    ('ps aux ; top', 'Running processes'),
    ('ss -tulpn', 'Open ports and the program behind each'),
    ('ip a ; ip r', 'Addresses and routes'),
    ('curl -I https://site', 'Just the HTTP headers'),
    ('nc -lvnp 4444', 'Listen on a port (netcat)'),
    ('python3 -m http.server 8000', 'Quick web server for the current folder'),
    ('ssh user@host -p 22', 'Remote shell'),
    ('cat /etc/passwd ; sudo cat /etc/shadow', 'Users ; password hashes'),
    ('history', 'Commands typed before'),
  ],
  'Windows / PowerShell': [
    ('whoami /all', 'Your user, groups and privileges'),
    ('net user ; net localgroup administrators', 'Local accounts ; who is admin'),
    ('ipconfig /all ; arp -a', 'Addresses ; devices this PC has talked to'),
    ('netstat -ano', 'All connections with process IDs'),
    ('Get-NetTCPConnection -State Listen', 'Open ports (PowerShell)'),
    ('tasklist /v ; Get-Process', 'Running programs'),
    ('schtasks /query /fo LIST /v', 'All scheduled tasks'),
    ('Get-WinEvent -LogName Security -MaxEvents 20', 'Latest security events (admin)'),
    ('Get-FileHash file -Algorithm SHA256', 'Hash a file'),
    ('Get-AuthenticodeSignature file.exe', 'Is a program signed, and by whom?'),
    ('certutil -hashfile file SHA256', 'Hash a file (old way)'),
    ('Get-MpComputerStatus', 'Defender state'),
    ('Set-ExecutionPolicy -Scope Process Bypass', 'Allow scripts for this window only'),
    ('netsh wlan show profiles', 'Saved Wi-Fi networks'),
    ('Get-LocalUser | Select Name, Enabled, LastLogon', 'Local users at a glance'),
  ],
  'OWASP Top 10 (2021)': [
    ('A01 Broken Access Control', 'Users can reach data or actions they should not (change an id in the URL and see someone else\'s order)'),
    ('A02 Cryptographic Failures', 'Data sent or stored without proper encryption; weak or home-made crypto'),
    ('A03 Injection', 'SQL, command or LDAP injection; XSS is here too. Fix: parameterised queries, output encoding'),
    ('A04 Insecure Design', 'The plan itself has no protection (no rate limit on password reset, etc.)'),
    ('A05 Security Misconfiguration', 'Default passwords, open admin pages, verbose errors, missing headers'),
    ('A06 Vulnerable Components', 'Old libraries and plugins with known CVEs'),
    ('A07 Identification & Authentication Failures', 'Weak passwords allowed, no lockout, session ids in URLs'),
    ('A08 Software & Data Integrity Failures', 'Unsigned updates, unsafe deserialisation, untrusted CI pipelines'),
    ('A09 Logging & Monitoring Failures', 'Attacks happen and nobody notices'),
    ('A10 Server-Side Request Forgery', 'The server can be told to fetch internal addresses (cloud metadata, admin panels)'),
  ],
  'Common ports': [
    ('21 FTP / 22 SSH / 23 Telnet', 'File transfer / secure shell / old unencrypted shell'),
    ('25, 465, 587 SMTP', 'Sending mail'),
    ('53 DNS', 'Name lookups (UDP, TCP for big answers)'),
    ('80 HTTP / 443 HTTPS', 'Web'),
    ('110 POP3 / 143 IMAP / 993 IMAPS', 'Reading mail'),
    ('135, 139, 445', 'Windows RPC, NetBIOS, SMB file sharing'),
    ('3389 RDP / 5900 VNC', 'Remote desktop'),
    ('3306 MySQL / 5432 PostgreSQL / 1433 MSSQL / 27017 MongoDB / 6379 Redis', 'Databases (should never face the internet)'),
    ('1900 SSDP / 5353 mDNS', 'Devices announcing themselves on the network'),
    ('8080, 8000, 8443', 'Alternate web / admin panels'),
  ],
  'Incident response': [
    ('1. Stay calm, do not turn it off', 'Memory holds evidence; pull the network cable / turn off Wi-Fi instead'),
    ('2. Write down the time and what you saw', 'Screenshots with the clock visible'),
    ('3. Disconnect from networks', 'Stops data leaving and spreading to other devices'),
    ('4. Note running programs and connections', 'Satas › Cyber Lab › Live watch › Copy report'),
    ('5. Change passwords from another device', 'Email first, then banking and social'),
    ('6. Scan offline', 'Microsoft Defender Offline scan (Windows Security › Scan options)'),
    ('7. Restore from a clean backup', 'Wipe and reinstall if anything kept running'),
    ('8. Learn', 'Find how it got in and close that hole'),
  ],
  'Hash cracking (own hashes / CTF)': [
    ('hashcat -m 0 hash.txt rockyou.txt', 'MD5 with a word list'),
    ('hashcat -m 1000 hash.txt rockyou.txt', 'NTLM (Windows) hashes'),
    ('hashcat -m 1800 hash.txt rockyou.txt', r'sha512crypt ($6$, Linux shadow)'),
    ('hashcat -m 3200 hash.txt list.txt', 'bcrypt (very slow by design)'),
    ('hashcat -m 16500 jwt.txt list.txt', 'JWT HS256 secret'),
    ('john --wordlist=rockyou.txt hash.txt', 'John the Ripper, auto-detects many types'),
    ('-a 3 ?l?l?l?l?d?d', 'Mask attack: 4 letters + 2 digits'),
  ],
};

/// Free places to practise legally.
const learnLinks = <(String, String, String)>[
  ('TryHackMe', 'https://tryhackme.com', 'Guided rooms from zero; best first step'),
  ('Hack The Box', 'https://www.hackthebox.com', 'Real machines to break into; Academy has courses'),
  ('PortSwigger Web Security Academy', 'https://portswigger.net/web-security', 'Free, the best for web hacking labs'),
  ('OverTheWire', 'https://overthewire.org/wargames/', 'Linux and SSH games (start with Bandit)'),
  ('picoCTF', 'https://picoctf.org', 'Beginner CTF, open all year'),
  ('CyberDefenders', 'https://cyberdefenders.org', 'Blue team: logs, memory and packet forensics'),
  ('LetsDefend', 'https://letsdefend.io', 'Practise as a SOC analyst'),
  ('Blue Team Labs Online', 'https://blueteamlabs.online', 'Defensive investigations'),
  ('pwn.college', 'https://pwn.college', 'Binary exploitation, from Arizona State University'),
  ('CryptoHack', 'https://cryptohack.org', 'Learn cryptography by breaking it'),
  ('Root Me', 'https://www.root-me.org', 'Hundreds of challenges in many areas'),
  ('OWASP Juice Shop', 'https://owasp.org/www-project-juice-shop/', 'A purposely broken web shop to hack locally'),
  ('CTFtime', 'https://ctftime.org', 'Calendar of upcoming CTF competitions'),
  ('GTFOBins', 'https://gtfobins.github.io', 'Linux programs that can be abused for privilege escalation'),
  ('LOLBAS', 'https://lolbas-project.github.io', 'Windows programs attackers misuse'),
  ('CyberChef', 'https://gchq.github.io/CyberChef/', 'The famous data-conversion kitchen (runs in your browser)'),
];

// ---------------------------------------------------------------- CTF notes (kept locked in Store, DPAPI)

List<Map<String, dynamic>> ctfNotes() => ((Store.jsonOf('ctf_notes') as List?) ?? []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
void saveCtfNotes(List<Map<String, dynamic>> l) => Store.setJson('ctf_notes', l);

// ---------------------------------------------------------------- known exploited bugs (CISA KEV), matched on this PC

const kevUrl = 'https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json';
File get _kevFile => File('${cyberDir.path}\\kev.json');

/// Downloads CISA's public list (nothing about this PC is sent) and keeps it for offline matching.
Future<int> updateKev() async {
  final c = HttpClient()..userAgent = 'Satas';
  try {
    final res = await (await c.getUrl(Uri.parse(kevUrl))).close().timeout(const Duration(seconds: 60));
    final body = await res.transform(utf8.decoder).join();
    final j = jsonDecode(body) as Map;
    await _kevFile.writeAsString(body);
    return (j['vulnerabilities'] as List).length;
  } finally {
    c.close();
  }
}

DateTime? kevDate() => _kevFile.existsSync() ? _kevFile.lastModifiedSync() : null;

/// Installed programs (local) matched against the KEV list. Version numbers are not in KEV,
/// so a match means "check that you are on the fixed version", not "you are hacked".
Future<List<(Map<String, dynamic>, List<Map<String, dynamic>>)>> kevMatches() async {
  if (!_kevFile.existsSync()) return [];
  final kev = listOf((jsonDecode(await _kevFile.readAsString()) as Map)['vulnerabilities']);
  final apps = listOf(await psJson(r'''
$keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
$out = @(Get-ItemProperty $keys | Where-Object { $_.DisplayName -and -not $_.SystemComponent } | ForEach-Object { @{ name = $_.DisplayName; by = $_.Publisher; ver = $_.DisplayVersion } } | Sort-Object { $_.name } -Unique)
''', timeout: const Duration(seconds: 60)));
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final out = <(Map<String, dynamic>, List<Map<String, dynamic>>)>[];
  final cutoff = DateTime.now().subtract(const Duration(days: 365 * 3));
  for (final a in apps) {
    final name = norm('${a['name']}');
    final by = norm('${a['by']}');
    final hits = kev.where((k) {
      final prod = norm('${k['product']}');
      final vendor = norm('${k['vendorProject']}');
      if (prod.length < 4 || {'windows', 'win32k', 'internet explorer', 'multiple products', 'office'}.contains(prod)) return false;
      final added = DateTime.tryParse('${k['dateAdded']}');
      if (added != null && added.isBefore(cutoff)) return false;
      return name.contains(prod) && (by.isEmpty || by.contains(vendor.split(' ').first) || name.contains(vendor.split(' ').first));
    }).toList();
    if (hits.isNotEmpty) out.add((a, hits));
  }
  return out;
}

// ---------------------------------------------------------------- security news (optional, off by default)

const newsFeeds = {
  'The Hacker News': 'https://feeds.feedburner.com/TheHackersNews',
  'BleepingComputer': 'https://www.bleepingcomputer.com/feed/',
  'Krebs on Security': 'https://krebsonsecurity.com/feed/',
};

Future<List<(String, String, String, DateTime?)>> readNews() async {
  final c = HttpClient()..userAgent = 'Mozilla/5.0 Satas';
  final out = <(String, String, String, DateTime?)>[];
  String clean(String s) => s.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '').replaceAll(RegExp(r'<[^>]+>'), '').replaceAll('&amp;', '&').replaceAll('&#8217;', "'").replaceAll('&quot;', '"').trim();
  try {
    for (final e in newsFeeds.entries) {
      try {
        final res = await (await c.getUrl(Uri.parse(e.value))).close().timeout(const Duration(seconds: 20));
        final x = await res.transform(utf8.decoder).join();
        for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(x).take(12)) {
          final b = m.group(1)!;
          final t = clean(RegExp(r'<title>([\s\S]*?)</title>').firstMatch(b)?.group(1) ?? '');
          final l = clean(RegExp(r'<link>([\s\S]*?)</link>').firstMatch(b)?.group(1) ?? '');
          final d = RegExp(r'<pubDate>([\s\S]*?)</pubDate>').firstMatch(b)?.group(1);
          DateTime? when;
          try {
            when = d == null ? null : HttpDate.parse(d.trim().replaceAll(RegExp(r'\s[+-]\d{4}$'), ' GMT'));
          } catch (_) {}
          if (t.isNotEmpty) out.add((t, l, e.key, when));
        }
      } catch (_) {}
    }
  } finally {
    c.close();
  }
  out.sort((a, b) => (b.$4 ?? DateTime(2000)).compareTo(a.$4 ?? DateTime(2000)));
  return out;
}
