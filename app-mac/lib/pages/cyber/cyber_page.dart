import 'package:flutter/material.dart';

import '../../core/store.dart';
import '../../ui/charts.dart';
import '../../ui/glass.dart';
import '../../ui/parts.dart';
import '../../ui/theme.dart';
import '../../win/cyber/people.dart';
import '../../win/cyber/tools.dart';
import '../../win/cyber/watch.dart';
import '../virustotal_page.dart';
import 'alerts_page.dart';
import 'audit_page.dart';
import 'checks_page.dart';
import 'lab_pages.dart';
import 'learn_page.dart';
import 'people_page.dart';
import 'study_page.dart';
import 'toolkit_page.dart';
import 'watch_page.dart';
import 'wifi_page.dart';

/// Cyber Lab: is this Mac safe, who is on the Wi-Fi, check something, and learn.
class CyberPage extends StatefulWidget {
  const CyberPage({super.key});
  @override
  State<CyberPage> createState() => _CyberPageState();
}

class _CyberPageState extends State<CyberPage> with PartsAware {
  Future<void> _open(Widget p) async {
    await SubPage.open(context, p);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final score = lastAuditScore(), bait = baitFiles(), hit = checkBait(), guardOn = Store.flagOf('guard_on', def: true);
    final serious = alertsNow().where((a) => !a.read && a.level == 2).length;
    // one thing to do next, the most important first
    final (String title, String sub, String button, Widget page, Color c) = hit.isNotEmpty
        ? ('A bait file was touched', 'Something is going through your files. Look at it now.', 'Look', const WatchPage(start: 6), AppColors.red)
        : serious > 0
            ? ('$serious serious alert${serious == 1 ? '' : 's'}', 'Read what it means and what to do.', 'Read', const AlertsPage(), AppColors.red)
            : score == null
                ? ('Let us check this Mac first', '20 checks, about a minute. Nothing is changed without asking.', 'Check now', const AuditPage(), AppColors.cyan)
                : score < 65
                    ? ('This Mac needs some work', 'The check shows what is open. Most of it is one click.', 'Fix it', const AuditPage(), AppColors.red)
                    : score < 85
                        ? ('Quite good, a few things are open', 'Each one is explained, and can be undone.', 'See them', const AuditPage(), AppColors.amber)
                        : !guardOn
                            ? ('This Mac is well protected', 'The Wi-Fi guard is off, though.', 'Turn it on', const WifiWatchPage(), AppColors.amber)
                            : ('This Mac is well protected', 'Nothing to do. Satas keeps watching.', 'Check again', const AuditPage(), AppColors.green);
    return GlassPage(title: 'Cyber Lab', parts: 'Cyber Lab', subtitle: 'Protect this Mac, see your Wi-Fi, check things and learn', onRefresh: () async => setState(() {}), children: [
      Part('Score of this Mac', Glass(
        tint: c,
        child: Row(children: [
          RingGauge(value: score == null ? 0 : score / 100, size: 92, stroke: 9, colors: [c, c], center: Text(score == null ? '?' : '$score', style: T.num)),
          const SizedBox(width: 20),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: T.num),
              const SizedBox(height: 4),
              Text(sub, style: T.sub),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                Pill('Wi-Fi guard ${guardOn ? 'on' : 'off'}', guardOn ? AppColors.green : AppColors.sub, icon: Icons.wifi_rounded),
                Pill(bait.isEmpty ? 'No bait files' : 'Bait files ${hit.isEmpty ? 'untouched' : 'touched'}', bait.isEmpty ? AppColors.sub : (hit.isEmpty ? AppColors.green : AppColors.red), icon: Icons.phishing_rounded),
              ]),
            ]),
          ),
          const SizedBox(width: 12),
          GlassButton(button, icon: Icons.arrow_forward_rounded, onPressed: () => _open(page)),
        ]),
      )),
      Part('Who is on my Wi-Fi', PeopleBar(back: () => mounted ? setState(() {}) : null)),
      Part('Alerts', AlertsCard(back: () => mounted ? setState(() {}) : null)),
      ...partTiles('Cyber Lab', 'Is it safe?', [
        TileItem(Icons.coronavirus_rounded, AppColors.green, 'A file or link', 'VirusTotal: 70 virus scanners', () => _open(const VirusTotalPage())),
        TileItem(Icons.mark_email_read_rounded, AppColors.blue, 'An e-mail', 'Is the sender real?', () => _open(const MailPage())),
        TileItem(Icons.router_rounded, AppColors.violet, 'My router', 'Its lock and its open doors', () => _open(const RouterPage())),
        TileItem(Icons.biotech_rounded, AppColors.pink, 'Look inside a file', 'What it really is, hidden text', () => _open(const FileLabPage())),
      ]),
      ...partTiles('Cyber Lab', 'This Mac', [
        TileItem(Icons.health_and_safety_rounded, AppColors.green, 'Safety check', score == null ? '20 checks with one-click fixes' : 'Score $score, with one-click fixes', () => _open(const AuditPage())),
        TileItem(Icons.memory_rounded, AppColors.cyan, 'What is running', 'Programs, and what looks odd', () => _open(const WatchPage())),
        TileItem(Icons.play_circle_outline_rounded, AppColors.orange, 'What starts by itself', 'Where viruses like to hide', () => _open(const WatchPage(start: 2))),
        TileItem(Icons.phishing_rounded, AppColors.pink, 'Bait files', 'Warn early about ransomware', () => _open(const WatchPage(start: 6))),
        TileItem(Icons.verified_user_rounded, AppColors.blue, 'Who can read along', 'Certificates and proxy', () => _open(const WatchPage(start: 5))),
        TileItem(Icons.public_rounded, AppColors.violet, 'Who talks outside', 'Programs and their connections', () => _open(const WatchPage(start: 1))),
        TileItem(Icons.password_rounded, AppColors.amber, 'My password', 'How strong, and was it leaked?', () => _open(const ToolkitPage(start: 4))),
        TileItem(Icons.bug_report_rounded, AppColors.red, 'Known holes', 'Does one of my apps have one?', () => _open(const StudyPage(start: 3))),
      ]),
      ...partTiles('Cyber Lab', 'My network', [
        TileItem(Icons.wifi_tethering_error_rounded, AppColors.green, 'Wi-Fi guard', 'False routers, copies of my Wi-Fi', () => _open(const WifiWatchPage())),
        TileItem(Icons.radar_rounded, AppColors.cyan, 'Nmap', nmapExe() == null ? 'Install with one click' : 'Ready-made scans, explained', () => _open(const WifiWatchPage(start: 1))),
        TileItem(Icons.graphic_eq_rounded, AppColors.amber, 'Packet view', tsharkExe() == null ? 'Install Wireshark with one click' : 'Wireshark, made readable', () => _open(const WifiWatchPage(start: 2))),
        TileItem(Icons.travel_explore_rounded, AppColors.blue, 'Look up a website', 'Owner, certificate, open doors', () => _open(const WebLabPage())),
      ]),
      ...partTiles('Cyber Lab', 'Learn', [
        TileItem(Icons.school_rounded, AppColors.green, 'Step by step', '${lessonsDone().length} of ${lessons.length} lessons done', () => _open(const LearnPage())),
        TileItem(Icons.menu_book_rounded, AppColors.cyan, 'Cheat sheets', 'Nmap, Wireshark, Linux…', () => _open(const StudyPage())),
        TileItem(Icons.sports_esports_rounded, AppColors.violet, 'Practice sites', 'TryHackMe, HTB and more', () => _open(const StudyPage(start: 2))),
        TileItem(Icons.flag_rounded, AppColors.amber, 'My notes', 'Locked, for flags and finds', () => _open(const StudyPage(start: 1))),
      ]),
      ...partTiles('Cyber Lab', 'Small tools', [
        TileItem(Icons.transform_rounded, AppColors.cyan, 'Encode and decode', 'Base64, hex, Morse…', () => _open(const ToolkitPage())),
        TileItem(Icons.fingerprint_rounded, AppColors.violet, 'Fingerprints (hash)', 'Of a text or a file', () => _open(const ToolkitPage(start: 1))),
        TileItem(Icons.meeting_room_rounded, AppColors.blue, 'What is this port?', 'Doors in plain words', () => _open(const PortsPage())),
        TileItem(Icons.build_rounded, AppColors.amber, 'Small helpers', 'JWT, time, regex, subnet', () => _open(const ToolkitPage(start: 2))),
      ]),
      const Text('Scan and record only your own devices and networks.', style: T.small),
    ]);
  }
}
