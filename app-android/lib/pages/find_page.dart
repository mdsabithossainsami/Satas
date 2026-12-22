import 'dart:async';

import 'package:flutter/material.dart';

import '../core/edition.dart';
import '../core/nav.dart';
import '../core/store.dart';
import '../ui/glass.dart';
import '../ui/theme.dart';
import 'apps_page.dart';
import 'backup_page.dart';
import 'battery_page.dart';
import 'bookmarks_page.dart';
import 'dns_page.dart';
import 'downloader_page.dart';
import 'duplicates_page.dart';
import 'fmhy_page.dart';
import 'music_page.dart';
import 'reels_page.dart';
import 'satas_music_page.dart';
import 'secure_folder_page.dart';
import 'security_page.dart';
import 'settings_page.dart';
import 'share_page.dart';
import 'speed_test_page.dart';
import 'storage_page.dart';
import 'tether_page.dart';
import 'tools/age.dart';
import 'tools/bmi.dart';
import 'tools/budget.dart';
import 'tools/common.dart';
import 'tools/food_health.dart';
import 'tools/gym.dart';
import 'tools/notepad.dart';
import 'tools/plans.dart';
import 'tools/safety.dart';
import 'tools/scanner.dart';
import 'tools/study.dart';
import 'tools/weight.dart';
import 'tools/zip_page.dart';
import 'vpn_guide_page.dart';
import 'vpn_page.dart';
import 'wifi_history_page.dart';

/// One place in Satas that search can open: a page, a tool or a bottom tab.
class Place {
  final String id, title, sub, keys;
  final IconData icon;
  final Color Function() color;
  final Widget Function()? page; // null for a bottom tab
  final int tab;
  const Place(this.id, this.title, this.sub, this.icon, this.color, this.keys, {this.page, this.tab = -1});

  String get _text => '$title $sub $keys'.toLowerCase();

  void open(BuildContext context) {
    if (page != null) {
      SubPage.open(context, page!());
    } else {
      Places.record(id);
      Navigator.of(context).popUntil((r) => r.isFirst);
      goTab.value = tab;
    }
  }
}

/// Every place, how often each is opened (kept only on this phone), and the Home shortcuts made from it.
class Places {
  static final all = <Place>[
    // bottom tabs
    Place('tab_data', 'Data usage', 'Data per app, data pack, daily history', Icons.data_usage_rounded, () => AppColors.cyan,
        'internet mb gb mobile data wifi pack limit bundle', tab: 1),
    Place('tab_network', 'Network', 'Wi-Fi, IP address, devices, nearby networks', Icons.wifi_rounded, () => AppColors.blue,
        'wifi ip router devices nearby internet live speed static', tab: 2),
    Place('tab_explore', 'Explore', 'Websites by category', Icons.explore_rounded, () => AppColors.violet,
        'websites sites links movies anime courses ai tools', tab: 3),
    Place('tab_activity', 'Activity', 'Screen time, unlocks, charging and logs', Icons.show_chart_rounded, () => AppColors.pink,
        'screen time unlocks usb bluetooth charger log history notifications most used critical events', tab: 4),
    Place('tab_life', 'Life', 'Today, calendar, habits and tools', Icons.event_note_rounded, () => AppColors.green,
        'calendar task event habit today plan reminder', tab: 5),
    // pages
    Place('music', 'YT Music', 'Play and download songs', Icons.library_music_rounded, () => AppColors.pink,
        'music song gaan play lyrics playlist youtube music album artist', page: () => const SatasMusicPage()),
    Place('downloader', 'Downloader', 'Video, music and pictures from a link', Icons.download_rounded, () => AppColors.green,
        'download video youtube facebook instagram tiktok mp3 mp4 save reel link', page: () => const DownloaderPage()),
    Place('reels', 'Reels', 'Count, limit and lock short videos', Icons.video_library_rounded, () => AppColors.red,
        'shorts reels tiktok limit focus lock block instagram facebook addiction', page: () => const ReelsPage()),
    Place('vpn', 'VPN', 'Connect your WireGuard server', Icons.vpn_lock_rounded, () => AppColors.violet,
        'vpn proton wireguard server kill switch private', page: () => const VpnPage()),
    Place('vpnguide', 'Free VPNs compared', 'Which VPN is good for what', Icons.travel_explore_rounded, () => AppColors.blue,
        'vpn guide proton windscribe free', page: () => const VpnGuidePage()),
    Place('dns', 'DNS', 'Block ads with private DNS', Icons.dns_rounded, () => AppColors.green,
        'adguard ads block cloudflare quad9 nextdns private dns', page: () => const DnsPage()),
    Place('speed', 'Speed test', 'Test your internet speed', Icons.speed_rounded, () => AppColors.cyan,
        'internet speed mbps ping slow', page: () => const SpeedTestPage()),
    Place('wifilog', 'Wi-Fi log', 'Every Wi-Fi you joined', Icons.manage_history_rounded, () => AppColors.violet,
        'wifi history password networks', page: () => const WifiHistoryPage()),
    Place('hotspot', 'Hotspot and sharing', 'Data shared with other devices', Icons.cable_rounded, () => AppColors.violet,
        'hotspot tether usb bluetooth share internet', page: () => const TetherPage()),
    Place('battery', 'Battery', 'Charging, health and temperature', Icons.battery_charging_full_rounded, () => AppColors.green,
        'charge charging health temperature heat hot alert', page: () => const BatteryPage()),
    Place('share', 'Share', 'Send files to a PC or phone (LocalSend)', Icons.send_rounded, () => AppColors.cyan,
        'localsend send receive transfer files pc laptop', page: () => const SharePage(back: true)),
    Place('storage', 'Storage', 'Space, file types and files', Icons.sd_storage_rounded, () => AppColors.amber,
        'space storage full free gb files browse folder', page: () => const StoragePage()),
    Place('apps', 'Apps', 'Running apps and app sizes', Icons.apps_rounded, () => AppColors.blue,
        'apps ram cpu uninstall size memory', page: () => const AppsPage()),
    Place('secure', 'Secure Folder', 'Hidden, encrypted photos and files', Icons.lock_rounded, () => AppColors.green,
        'hide private vault photos videos lock folder', page: () => const SecureFolderPage()),
    Place('security', 'Privacy & security', 'App lock, phone check, app permissions', Icons.shield_rounded, () => AppColors.amber,
        'app lock pin fingerprint permissions camera microphone location safety erase screenshot keyboard', page: () => const SecurityPage()),
    Place('settings', 'Settings', 'Look, text size and permissions', Icons.tune_rounded, () => AppColors.blue,
        'theme colour color style text size font speed meter status bar recording background permission profile swipe', page: () => const SettingsPage()),
    Place('backup', 'Backup & restore', 'Save all your data to a locked file', Icons.settings_backup_restore_rounded, () => AppColors.cyan,
        'backup export import restore move new phone', page: () => const BackupPage()),
    Place('stats', 'Listening stats', 'What you listen to, and how much', Icons.insights_rounded, () => AppColors.violet,
        'music history top songs artists', page: () => const MusicPage()),
    Place('fmhy', 'FMHY collection', 'Free tools and sites in 17 categories', Icons.travel_explore_rounded, () => AppColors.blue,
        'free sites tools apps', page: () => const FmhyHome()),
    Place('bookmarks', 'Saved sites', 'Your websites by category', Icons.bookmarks_rounded, () => AppColors.violet,
        'bookmarks links websites', page: () => const BookmarksPage()),
    // tools
    Place('study', 'Study', 'Routine, exams, CGPA and notes', Icons.school_rounded, () => AppColors.violet,
        'class routine exam cgpa gpa notes university result', page: () => const StudyPage()),
    Place('scanner', 'Scanner', 'Scan paper to PDF, Word or JPG', Icons.document_scanner_rounded, () => AppColors.cyan,
        'scan pdf camera document word ocr paper', page: () => const ScannerPage()),
    Place('duplicates', 'Duplicates', 'Find and delete copies', Icons.file_copy_rounded, () => AppColors.orange,
        'duplicate copies clean space photos same', page: () => const DuplicatesPage()),
    Place('zip', 'ZIP', 'Pack and unpack files', Icons.folder_zip_rounded, () => AppColors.amber,
        'zip unzip extract compress archive', page: () => const ZipPage()),
    Place('notepad', 'Notepad', 'Quick notes', Icons.sticky_note_2_rounded, () => AppColors.cyan, 'note notes write', page: () => const NotepadPage()),
    Place('plans', 'Plans & memories', 'Goals, someday ideas and moments', Icons.auto_awesome_rounded, () => AppColors.violet,
        'plans goals memories someday trip', page: () => const PlansPage()),
    Place('budget', 'Budget', 'Money in and out', Icons.account_balance_wallet_rounded, () => AppColors.green,
        'money expense income spend cost', page: () => const BudgetPage()),
    Place('food', 'Food & health', 'Calories and medicines', Icons.restaurant_menu_rounded, () => AppColors.pink,
        'food calories medicine health diet pill', page: () => const FoodHealthPage()),
    Place('gym', 'Gym', 'Workout days', Icons.fitness_center_rounded, () => AppColors.orange, 'gym workout exercise', page: () => const GymPage()),
    Place('weight', 'Weight', 'Log and goal', Icons.monitor_weight_rounded, () => AppColors.blue, 'weight kg', page: () => const WeightPage()),
    Place('bmi', 'BMI', 'Healthy weight range', Icons.accessibility_new_rounded, () => AppColors.green, 'bmi height', page: () => const BmiPage()),
    Place('age', 'Age', 'Exact age and next birthday', Icons.cake_rounded, () => AppColors.amber, 'age birthday birth date', page: () => const AgePage()),
    // safety tools
    Place('link', 'Link & QR check', 'Is this link safe?', Icons.qr_code_scanner_rounded, () => AppColors.blue,
        'qr link url scam phishing safe scan code', page: () => const LinkPage()),
    Place('auth', 'Authenticator', '2FA codes', Icons.pin_rounded, () => AppColors.pink, '2fa otp code totp google authenticator two factor', page: () => const AuthenticatorPage()),
    Place('passwords', 'Passwords', 'Encrypted password vault', Icons.password_rounded, () => AppColors.green, 'password vault login account', page: () => const PasswordsPage()),
    Place('photoclean', 'Photo cleaner', 'Remove hidden place and camera info', Icons.no_photography_rounded, () => AppColors.pink,
        'photo location gps metadata exif remove', page: () => const PhotoCleanPage()),
    Place('apk', 'APK check', 'Check an app file before you install', Icons.android_rounded, () => AppColors.green,
        'apk install virus check app file', page: () => const ApkPage()),
    Place('wifisafe', 'Wi-Fi safety', 'Fake Wi-Fi and new devices', Icons.wifi_password_rounded, () => AppColors.blue,
        'wifi safe public fake new device', page: () => const WifiSafetyPage()),
    Place('sensors', 'Camera & mic log', 'When apps used them', Icons.mic_external_on_rounded, () => AppColors.amber,
        'camera microphone mic spy who used', page: () => const SensorPage()),
    Place('intruder', 'Break-in photo', 'Photo of who typed a wrong PIN', Icons.face_retouching_off_rounded, () => AppColors.red,
        'intruder wrong pin selfie thief', page: () => const IntruderPage()),
    Place('firewall', 'Firewall', 'Block apps from the internet', Icons.local_fire_department_rounded, () => AppColors.orange,
        'block internet app firewall data', page: () => const FirewallPage()),
  ]..removeWhere((p) => kFamily && (p.id == 'reels' || p.id == 'stats'));

  static const _defaults = ['music', 'vpn', 'battery', 'share'];
  static Map<String, dynamic> _use = {}; // id -> [count, last opened ms]
  static bool smart = true;
  static final changed = ValueNotifier<int>(0);
  static Timer? _save;
  static final Map<Type, String> _byType = {};

  static Future<void> init() async {
    smart = await Store.flag('smart_shortcuts', def: true);
    final j = await Store.json('place_use');
    if (j is Map<String, dynamic>) _use = j;
    for (final p in all) {
      if (p.page != null) _byType[p.page!().runtimeType] = p.id;
    }
    SubPage.onOpen = (w) {
      final id = _byType[w.runtimeType];
      if (id != null) record(id);
    };
    changed.value++;
  }

  static void record(String id) {
    if (!smart) return;
    final o = _use[id];
    final n = o is List && o.isNotEmpty ? (o[0] as num).toInt() : 0;
    _use[id] = [n + 1, DateTime.now().millisecondsSinceEpoch];
    _save?.cancel();
    _save = Timer(const Duration(seconds: 2), () => Store.setJson('place_use', _use));
    changed.value++;
  }

  static Future<void> setSmart(bool on) async {
    smart = on;
    await Store.setFlag('smart_shortcuts', on);
    if (!on) {
      _use = {};
      await Store.setJson('place_use', null);
    }
    changed.value++;
  }

  static double _score(String id) {
    final o = _use[id];
    if (o is! List || o.length < 2) return 0;
    final days = (DateTime.now().millisecondsSinceEpoch - (o[1] as num).toInt()) / 86400000;
    return (o[0] as num).toDouble() / (1 + days / 7); // recent use counts more
  }

  static Place byId(String id) => all.firstWhere((p) => p.id == id);

  /// The places opened most, then the usual four.
  static List<Place> top(int n) {
    final used = smart ? (all.where((p) => _score(p.id) > 0).toList()..sort((a, b) => _score(b.id).compareTo(_score(a.id)))) : <Place>[];
    final out = <Place>[...used.take(n)];
    for (final d in _defaults) {
      if (out.length >= n) break;
      if (!out.any((p) => p.id == d)) out.add(byId(d));
    }
    return out;
  }

  static List<Place> search(String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return [];
    int rank(Place p) {
      final t = p.title.toLowerCase();
      if (t.startsWith(words.first)) return 0;
      if (t.contains(words.first)) return 1;
      return 2;
    }

    return all.where((p) => words.every((w) => p._text.contains(w))).toList()..sort((a, b) => rank(a).compareTo(rank(b)));
  }
}

/// Search box for every page and tool in Satas.
class FindPage extends StatefulWidget {
  const FindPage({super.key});
  @override
  State<FindPage> createState() => _FindPageState();
}

class _FindPageState extends State<FindPage> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final res = Places.search(q);
    final recent = Places.smart ? Places.top(6) : <Place>[];
    return GlassPage(title: 'Find', subtitle: 'Every page, tool and setting in Satas', back: true, children: [
      TextField(
        autofocus: true,
        enableIMEPersonalizedLearning: false,
        style: T.body,
        textInputAction: TextInputAction.search,
        onChanged: (v) => setState(() => q = v),
        onSubmitted: (_) {
          if (res.isNotEmpty) res.first.open(context);
        },
        decoration: glassInput('Try "battery", "pdf", "vpn", "money"…', icon: Icons.search_rounded),
      ),
      if (q.trim().isNotEmpty && res.isEmpty)
        const EmptyHint(Icons.search_off_rounded, 'Nothing found', 'Try a shorter or different word.'),
      if (q.trim().isNotEmpty)
        for (final p in res) _row(p),
      if (q.trim().isEmpty) ...[
        if (recent.isNotEmpty) ...[
          const SectionLabel('Used most'),
          for (final p in recent) _row(p),
        ],
        const SectionLabel('Everything'),
        for (final p in [...Places.all]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()))) _row(p),
      ],
    ]);
  }

  Widget _row(Place p) => Glass(
        onTap: () => p.open(context),
        radius: 20,
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(children: [
          IconBadge(p.icon, p.color(), size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.title, style: T.title.copyWith(fontSize: 15)),
              Text(p.sub, style: T.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: AppColors.sub),
        ]),
      );
}
