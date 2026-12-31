import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/liquid.dart';
import '../ui/theme.dart';
import 'cyber/alerts_page.dart';
import 'cyber/audit_page.dart';
import 'cyber/checks_page.dart';
import 'cyber/lab_pages.dart';
import 'cyber/learn_page.dart';
import 'cyber/people_page.dart';
import 'cyber/study_page.dart';
import 'cyber/toolkit_page.dart';
import 'cyber/watch_page.dart';
import 'cyber/wifi_page.dart';
import 'clean_page.dart';
import 'clicks_page.dart';
import 'disk_apps.dart' show DiskAppsPage;
import 'dns_page.dart';
import 'backup_page.dart';
import 'files_tools_page.dart';
import 'links_page.dart';
import 'pc_details_page.dart';
import 'processor_page.dart';
import 'share_page.dart';
import 'system_widgets.dart' show CrashPage;
import 'tasks_page.dart';
import 'tools/safety.dart';
import 'transfers_page.dart';
import 'virustotal_page.dart';
import 'vpn_page.dart';
import 'wormhole_page.dart';

class SearchItem {
  final String title, sub, tab, keys;
  final IconData icon;
  final Widget Function()? page;
  const SearchItem(this.title, this.sub, this.icon, this.tab, {this.page, this.keys = ''});
}

/// Every tab, page and tool Satas has, with extra words people might type.
List<SearchItem> searchIndex(List<(IconData, String)> tabs) {
  const words = {
    'Home': 'overview cpu ram memory processor dashboard power mode boost',
    'Disks': 'ssd hdd health smart temperature tbw speed test drive storage space folders big files recycle temp unsafe shut down',
    'History': 'every day diary calendar past log',
    'Battery': 'charge health cycles watts power electricity bill price cost currency kwh',
    'Network': 'wifi internet ping speed test ip lan devices dns wifi history traceroute ports data usage mb gb per app hotspot shared privacy who sees',
    'Activity': 'screen time usage apps hours sleep shut down',
    'Downloads': 'youtube video music yt-dlp download playlist',
    'Share': 'localsend wormhole send file receive vpn',
    'Life': 'tools notes tasks calendar habits virustotal',
    'Explore': 'fmhy websites links bookmarks categories status',
    'Security': 'privacy passwords authenticator 2fa camera mic startup',
    'RAM': 'memory boost clear free heavy apps read write history chips',
    'Settings': 'theme style look glass about contact mail email help problem idea',
    'Cyber Lab': 'cybersecurity hacking ctf nmap wireshark audit hardening pentest',
  };
  return [
    for (final t in tabs) SearchItem(t.$2, 'Tab', t.$1, t.$2, keys: words[t.$2] ?? ''),
    SearchItem('Update Satas', 'A newer version of this app', Icons.auto_awesome_rounded, 'Updates', keys: 'update satas new version github self upgrade'),
    SearchItem('Contact', 'Write to the maker of Satas', Icons.mail_rounded, 'Settings', keys: 'github issue help problem bug idea feature request support'),
    SearchItem('Updates', 'Every program, Linux, drivers and tools', Icons.system_update_alt_rounded, 'Updates', keys: 'update upgrade new version apt dnf pacman zypper flatpak snap linux driver bios firmware store'),
    SearchItem('Safety check', '30 checks with one-click fixes', Icons.health_and_safety_rounded, 'Cyber Lab', page: () => const AuditPage(), keys: 'hardening audit smb rdp uac bitlocker lsa firewall defender harden cis'),
    SearchItem('What is running', 'Programs, connections, what starts by itself, events', Icons.monitor_heart_rounded, 'Cyber Lab', page: () => const WatchPage(), keys: 'live watch process malware netstat persistence services scheduled tasks event log usb'),
    SearchItem('Bait files', 'Honeypot files that catch ransomware', Icons.phishing_rounded, 'Cyber Lab', page: () => const WatchPage(start: 6), keys: 'honeypot canary ransomware decoy'),
    SearchItem('Wi-Fi guard', 'ARP spoofing, evil twin, new devices', Icons.wifi_tethering_error_rounded, 'Cyber Lab', page: () => const WifiWatchPage(), keys: 'arp spoof mitm evil twin intruder'),
    SearchItem('Who is on my Wi-Fi', 'Every device, and which websites are talked to', Icons.wifi_rounded, 'Cyber Lab', page: () => const PeoplePage(), keys: 'devices lan intruder scan people connected packets ip'),
    SearchItem('Alerts', 'What the guard noticed, in plain words', Icons.notifications_rounded, 'Cyber Lab', page: () => const AlertsPage(), keys: 'warning notification intruder'),
    SearchItem('Is this e-mail real?', 'Check the sender', Icons.mark_email_read_rounded, 'Cyber Lab', page: () => const MailPage(), keys: 'phishing spam header dmarc spf dkim fake email'),
    SearchItem('Is my router safe?', 'Wi-Fi lock and open doors', Icons.router_rounded, 'Cyber Lab', page: () => const RouterPage(), keys: 'wpa telnet password'),
    SearchItem('What is this port?', 'Ports in plain words', Icons.meeting_room_rounded, 'Cyber Lab', page: () => const PortsPage(), keys: 'port number lookup'),
    SearchItem('Learn cyber security', 'Short lessons with a question', Icons.school_rounded, 'Cyber Lab', page: () => const LearnPage(), keys: 'lesson course quiz beginner'),
    SearchItem('Transfer history', 'What was sent or copied, how fast, to which device', Icons.swap_vert_rounded, 'Share', page: () => const TransfersPage(), keys: 'usb copied sent received speed log'),
    SearchItem('Nmap scan', 'Scan devices and ports', Icons.radar_rounded, 'Cyber Lab', page: () => const WifiWatchPage(start: 1), keys: 'nmap port scan os detection network map'),
    SearchItem('Packet view', 'Wireshark, made readable', Icons.graphic_eq_rounded, 'Cyber Lab', page: () => const WifiWatchPage(start: 2), keys: 'live traffic wireshark tshark pcap packet capture sniff pktmon'),
    SearchItem('Encode / decode', 'Base64, hex, XOR, ROT13', Icons.transform_rounded, 'Cyber Lab', page: () => const ToolkitPage(), keys: 'cyberchef base64 hex xor rot13 caesar morse url decode'),
    SearchItem('Hash tools', 'Hash files, identify hashes', Icons.tag_rounded, 'Cyber Lab', page: () => const ToolkitPage(start: 1), keys: 'md5 sha1 sha256 ntlm checksum'),
    SearchItem('JWT decoder', 'Read a JSON Web Token', Icons.key_rounded, 'Cyber Lab', page: () => const ToolkitPage(start: 2), keys: 'jwt token'),
    SearchItem('Password strength', 'Entropy and leak check', Icons.password_rounded, 'Cyber Lab', page: () => const ToolkitPage(start: 4), keys: 'pwned hibp entropy'),
    SearchItem('Subnet calculator', 'CIDR, mask, hosts', Icons.lan_rounded, 'Cyber Lab', page: () => const ToolkitPage(start: 6), keys: 'cidr ip mask'),
    SearchItem('Look inside a file', 'What it really is, without running it', Icons.biotech_rounded, 'Cyber Lab', page: () => const FileLabPage(), keys: 'malware analysis pe exe entropy strings exif gps metadata'),
    SearchItem('Look up a website', 'Owner, certificate, open doors', Icons.travel_explore_rounded, 'Cyber Lab', page: () => const WebLabPage(), keys: 'whois rdap ssl tls certificate spf dmarc headers port scan'),
    SearchItem('Cheat sheets', 'Nmap, Linux, PowerShell, OWASP', Icons.menu_book_rounded, 'Cyber Lab', page: () => const StudyPage(), keys: 'commands linux owasp ports hashcat'),
    SearchItem('CTF notes', 'Notes and flags', Icons.flag_rounded, 'Cyber Lab', page: () => const StudyPage(start: 1), keys: 'ctf flag writeup'),
    SearchItem('Known exploited bugs', 'CISA KEV vs your apps', Icons.bug_report_rounded, 'Cyber Lab', page: () => const StudyPage(start: 3), keys: 'cve kev vulnerability'),
    SearchItem('Processor', 'Running apps, threads, temperature, turn apps off', Icons.developer_board_rounded, 'Home', page: () => const ProcessorPage(), keys: 'cpu task manager process kill end running apps thread temperature startup'),
    SearchItem('Memory', 'Boost RAM, heavy apps, history, chips', Icons.memory_rounded, 'RAM', keys: 'ram clear free boost standby cache'),
    SearchItem('Boost RAM by itself', 'Clears memory when it gets full', Icons.auto_mode_rounded, 'RAM', keys: 'auto boost memory clear'),
    SearchItem('Crash history', 'Apps that crashed or froze, blue screens', Icons.report_gmailerrorred_rounded, 'Home', page: () => const CrashPage(), keys: 'bsod error hang freeze event log'),
    SearchItem('Clicks and keys', 'Total clicks per device', Icons.ads_click_rounded, 'Home', page: () => const ClicksPage(), keys: 'bongo cat counter mouse keyboard touchpad'),
    SearchItem('PC details','Every part of this PC', Icons.computer_rounded, 'Home', page: () => const PcDetailsPage(), keys: 'hardware specs gpu ram slots bios motherboard system info'),
    SearchItem('Private DNS', 'Ping DNS servers, set encrypted DNS', Icons.dns_rounded, 'Network', page: () => const DnsPage(), keys: 'doh adguard cloudflare quad9 nextdns block ads'),
    SearchItem('Clean', 'Junk cleaner', Icons.cleaning_services_rounded, 'Home', page: () => const CleanPage(back: true), keys: 'cleaner junk cache temp free space smart scan'),
    SearchItem('Uninstall apps', 'Remove apps you do not use', Icons.delete_sweep_rounded, 'Home', page: () => const CleanPage(back: true, start: 1), keys: 'uninstall remove apps programs'),
    SearchItem('Browser links', 'Bookmarks and quick links from your browsers', Icons.bookmarks_rounded, 'Explore', page: () => const LinksPage(), keys: 'links bookmarks brave chrome edge librewolf firefox quick links browser'),
    SearchItem('ZIP & 7z', 'Pack or unpack with a password', Icons.folder_zip_rounded, 'Life', page: () => const ArchivePage(), keys: 'zip 7z rar password archive extract compress'),
    SearchItem('Lock a folder', 'AES-256 password', Icons.lock_rounded, 'Life', page: () => const ArchivePage(lockMode: true), keys: 'secure folder encrypt hide'),
    SearchItem('Apps on the disk', 'Which app read and wrote how much, by day and hour', Icons.data_usage_rounded, 'Disks', page: () => const DiskAppsPage(), keys: 'read write disk use gb per app ssd wear io history hour day'),
    SearchItem('Duplicate files', 'Same file saved twice', Icons.copy_all_rounded, 'Disks', page: () => const DuplicatesPage(), keys: 'duplicates copies'),
    SearchItem('Backup Satas', 'Settings and history in one file', Icons.backup_rounded, 'Settings', page: () => const BackupPage(), keys: 'restore export'),
    SearchItem('VirusTotal', 'Is this file or link safe?', Icons.coronavirus_rounded, 'Cyber Lab', page: () => const VirusTotalPage(), keys: 'virus scan malware hash url check'),
    SearchItem('LocalSend', 'Send files to nearby devices', Icons.send_to_mobile_rounded, 'Share', page: () => const SharePage(back: true), keys: 'share send receive nearby phone'),
    SearchItem('Wormhole', 'Send a file anywhere with a code', Icons.cyclone_rounded, 'Share', page: () => const WormholePage(), keys: 'magic wormhole share online'),
    SearchItem('VPN', 'Connect, apps, WireGuard', Icons.vpn_key_rounded, 'Share', page: () => const VpnPage(), keys: 'proton wireguard tunnel'),
    for (final t in lifeTools) SearchItem(t.$1, t.$2, t.$3, 'Life', page: t.$5),
    for (final t in safetyTools) SearchItem(t.$1, t.$2, t.$3, 'Security', page: t.$5),
  ];
}

List<SearchItem> searchFind(List<SearchItem> all, String q) {
  q = q.trim().toLowerCase();
  if (q.isEmpty) return all.where((i) => i.page != null).take(12).toList();
  int score(SearchItem i) {
    final t = i.title.toLowerCase();
    if (t == q) return 0;
    if (t.startsWith(q)) return 1;
    if (t.contains(q)) return 2;
    if (i.sub.toLowerCase().contains(q)) return 3;
    if (q.split(' ').every((w) => '${i.keys} ${i.tab}'.toLowerCase().contains(w))) return 4;
    return 99;
  }

  final seen = <String>{};
  final r = [for (final i in all) if (score(i) < 99 && seen.add('${i.title}|${i.tab}')) i]..sort((a, b) => score(a).compareTo(score(b)));
  return r.take(14).toList();
}

/// The search box (Ctrl+K). Returns what was picked.
Future<SearchItem?> showSatasSearch(BuildContext context, List<SearchItem> all) => showGeneralDialog<SearchItem>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Search',
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: const Duration(milliseconds: 260),
      transitionBuilder: (_, a, __, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)), child: child),
      ),
      pageBuilder: (c, _, __) => _SearchBox(all),
    );

class _SearchBox extends StatefulWidget {
  final List<SearchItem> all;
  const _SearchBox(this.all);
  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  String q = '';
  int sel = 0;
  final _selKey = GlobalKey();

  void _move(int by) {
    final n = searchFind(widget.all, q).length;
    if (n == 0) return;
    setState(() => sel = (sel + by) % n);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _selKey.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: 0.5, duration: const Duration(milliseconds: 120));
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = searchFind(widget.all, q);
    if (sel >= r.length) sel = 0;
    return Align(
      alignment: const Alignment(0, -0.55),
      child: Material(
        color: Colors.transparent,
        child: LiquidRim(radius: 26, child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: Container(
              width: 640,
              constraints: const BoxConstraints(maxHeight: 560),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                color: Colors.white.withValues(alpha: 0.10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
                    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
                  },
                  child: TextField(
                  autofocus: true,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(hintText: 'Search Satas: a page, a tool, a setting…', prefixIcon: Icon(Icons.search_rounded), border: InputBorder.none),
                  onChanged: (v) => setState(() {
                    q = v;
                    sel = 0;
                  }),
                  onSubmitted: (_) => r.isEmpty ? null : Navigator.pop(context, r[sel]),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(top: 6), children: [
                    if (r.isEmpty) Padding(padding: const EdgeInsets.all(18), child: Text('Nothing found', style: T.sub)),
                    for (var i = 0; i < r.length; i++)
                      ListTile(
                        key: i == sel ? _selKey : null,
                        dense: true,
                        selected: i == sel,
                        selectedTileColor: Colors.white.withValues(alpha: 0.08),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        leading: Icon(r[i].icon, color: AppColors.cyan),
                        title: Text(r[i].title, style: T.title),
                        subtitle: Text(r[i].sub == 'Tab' ? 'Tab' : '${r[i].sub} • in ${r[i].tab}', style: T.small),
                        onTap: () => Navigator.pop(context, r[i]),
                      ),
                  ]),
                ),
                Padding(padding: const EdgeInsets.only(top: 6), child: Text('↑ ↓ to choose • Enter opens it • Esc closes • Ctrl+K opens this anywhere', style: T.small)),
              ]),
            ),
          ),
        )),
      ),
    );
  }
}
