// Opens every page of Satas one after another, writes what went wrong and saves a picture of each.
// Only for testing: flutter build macos --debug -t tool/tour.dart ; TOUR_OUT=/tmp/tour Satas.app/Contents/MacOS/Satas
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:satas/core/store.dart';
import 'package:satas/core/nav.dart';
import 'package:satas/main.dart' show ConstrainedPage, Shell, movableTabs;
import 'package:satas/pages/activity_page.dart';
import 'package:satas/pages/arrange_tabs.dart';
import 'package:satas/pages/backup_page.dart';
import 'package:satas/pages/battery_page.dart';
import 'package:satas/pages/bookmarks_page.dart';
import 'package:satas/pages/clean_page.dart';
import 'package:satas/pages/clicks_page.dart';
import 'package:satas/pages/cyber/alerts_page.dart';
import 'package:satas/pages/cyber/audit_page.dart';
import 'package:satas/pages/cyber/checks_page.dart';
import 'package:satas/pages/cyber/cyber_page.dart';
import 'package:satas/pages/cyber/lab_pages.dart';
import 'package:satas/pages/cyber/learn_page.dart';
import 'package:satas/pages/cyber/people_page.dart';
import 'package:satas/pages/cyber/study_page.dart';
import 'package:satas/pages/cyber/toolkit_page.dart';
import 'package:satas/pages/cyber/watch_page.dart';
import 'package:satas/pages/cyber/wifi_page.dart';
import 'package:satas/pages/disks_page.dart';
import 'package:satas/pages/dns_page.dart';
import 'package:satas/pages/downloads_page.dart';
import 'package:satas/pages/explore_page.dart';
import 'package:satas/pages/files_tools_page.dart';
import 'package:satas/pages/history_page.dart';
import 'package:satas/pages/home_page.dart';
import 'package:satas/pages/links_page.dart';
import 'package:satas/pages/memory_page.dart';
import 'package:satas/pages/network_page.dart';
import 'package:satas/pages/pc_details_page.dart';
import 'package:satas/pages/processor_page.dart';
import 'package:satas/pages/security_page.dart';
import 'package:satas/pages/settings_page.dart';
import 'package:satas/pages/share_hub.dart';
import 'package:satas/pages/share_page.dart';
import 'package:satas/pages/system_widgets.dart';
import 'package:satas/pages/tasks_page.dart';
import 'package:satas/pages/tools/safety.dart';
import 'package:satas/pages/transfers_page.dart';
import 'package:satas/pages/updates_page.dart';
import 'package:satas/pages/virustotal_page.dart';
import 'package:satas/pages/vpn_page.dart';
import 'package:satas/pages/wormhole_page.dart';
import 'package:satas/ui/glass.dart';
import 'package:satas/ui/skin.dart';
import 'package:satas/ui/theme.dart';

final pages = <(String, Widget Function())>[
  ('home', () => const HomePage()), ('disks', () => const DisksPage()), ('battery', () => const BatteryPage()), ('network', () => const NetworkPage()), //
  ('activity', () => const ActivityPage()), ('downloads', () => const DownloadsPage()), ('share', () => const ShareHub()), ('life', () => const TasksPage(active: true)),
  ('explore', () => const ExplorePage()), ('security', () => const SecurityPage()), ('cyber', () => const CyberPage()), ('updates', () => const UpdatesPage()),
  ('history', () => const HistoryPage()), ('settings', () => const SettingsPage()), ('processor', () => const ProcessorPage()), ('memory', () => const MemoryPage()),
  ('pcdetails', () => const PcDetailsPage()), ('clean', () => const CleanPage(back: true)), ('clean1', () => const CleanPage(back: true, start: 1)), ('clicks', () => const ClicksPage()),
  ('crash', () => const CrashPage()), ('crash1', () => const CrashPage(start: 1)), ('dns', () => const DnsPage()), ('vpn', () => const VpnPage()), ('backup', () => const BackupPage()),
  ('archive', () => const ArchivePage()), ('duplicates', () => const DuplicatesPage()), ('links', () => const LinksPage()), ('bookmarks', () => const BookmarksPage()),
  ('localsend', () => const SharePage(back: true)), ('transfers', () => const TransfersPage()), ('wormhole', () => const WormholePage()), ('virustotal', () => const VirusTotalPage()),
  ('linkcheck', () => const LinkPage()), ('authenticator', () => const AuthenticatorPage()), ('passwords', () => const PasswordsPage()), ('alerts', () => const AlertsPage()),
  ('audit', () => const AuditPage()), ('mail', () => const MailPage()), ('router', () => const RouterPage()), ('ports', () => const PortsPage()), ('filelab', () => const FileLabPage()),
  ('weblab', () => const WebLabPage()), ('learn', () => const LearnPage()), ('people', () => const PeoplePage()), ('study', () => const StudyPage()), ('study3', () => const StudyPage(start: 3)),
  ('toolkit', () => const ToolkitPage()), for (var i = 0; i < 7; i++) ('watch$i', () => WatchPage(start: i)), for (var i = 0; i < 4; i++) ('wifi$i', () => WifiWatchPage(start: i)),
  ('tab-life', () => const Shell()), ('tab-arrange', () => const Shell()), // the whole window, for the pictures on the web page
];

final _shot = GlobalKey();
final _nav = GlobalKey<NavigatorState>();
String _now = '';
final _tall = double.parse(Platform.environment['TOUR_TALL'] ?? '1700');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment, out = Directory(env['TOUR_OUT'] ?? '/tmp/tour')..createSync(recursive: true);
  final log = File('${out.path}/log_${(env['TOUR_PART'] ?? 'all').replaceAll('/', '-')}.txt').openWrite();
  void bad(Object e, StackTrace? s) {
    log.writeln('!! $_now: $e\n${'$s'.split('\n').where((l) => l.contains('package:satas')).take(4).join('\n')}');
  }

  FlutterError.onError = (d) => bad(d.exceptionAsString().split('\n').take(3).join(' '), d.stack);
  ui.PlatformDispatcher.instance.onError = (e, s) {
    bad(e, s);
    return true;
  };
  try {
    Look.use(Store.get('look'));
    Skin.use(Store.get('skin'));
  } catch (_) {}
  runApp(MaterialApp(
    navigatorKey: _nav,
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    // taller than the window, so the picture shows what is further down as well
    builder: (c, child) => OverflowBox(
      alignment: Alignment.topLeft,
      minHeight: _tall,
      maxHeight: _tall,
      child: MediaQuery(
        data: MediaQuery.of(c).copyWith(size: Size(MediaQuery.of(c).size.width, _tall)),
        child: RepaintBoundary(key: _shot, child: Stack(children: [const AppBackground(), Scaffold(backgroundColor: Colors.transparent, body: child)])),
      ),
    ),
    home: const SizedBox(),
  ));
  final part = (env['TOUR_PART'] ?? '0/1').split('/').map(int.parse).toList(), only = env['TOUR_ONLY']?.split(',');
  final wait = int.parse(env['TOUR_WAIT'] ?? '6');
  await Future<void>.delayed(const Duration(seconds: 1));
  for (final (i, (name, make)) in pages.indexed) {
    if (only != null ? !only.contains(name) : i % part[1] != part[0]) continue;
    _now = name;
    final sw = Stopwatch()..start();
    _nav.currentState!.pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => name.startsWith('tab-') ? make() : ConstrainedPage(child: make())), (_) => false);
    if (name.startsWith('tab-')) {
      await Future<void>.delayed(const Duration(seconds: 1));
      goTab.value = 'Life';
      if (name == 'tab-arrange') unawaited(glassSheet(_nav.currentContext!, (_) => ArrangeTabs(movableTabs)));
    }
    await Future<void>.delayed(Duration(seconds: wait));
    final img = await (_shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    File('${out.path}/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    log.writeln('ok $name ${sw.elapsedMilliseconds} ms');
  }
  await log.flush();
  exit(0);
}
