import 'dart:io';
import '../../core/paths.dart';
import '../../core/store.dart';
import '../elevate.dart';
import '../native.dart' show myUid;
import '../net.dart';
import '../pc_updates.dart';
import '../ps.dart';
import '../system.dart' show macMajor;
/// One hardening check. ok: true = fine, false = should be fixed, null = only information.
class AuditCheck {
  final String id, group, title, detail, why;
  final bool? ok;
  final int weight; // 3 = important, 2 = good to have, 1 = small
  final String? fix; // shell script that makes it safer
  final String? undo; // shell script that puts it back
  final bool admin; // fix needs the password
  final bool careful; // can break old programs or needs a restart: never in "Fix all"
  final String? note; // shown next to the fix button
  final String? open; // settings page to open instead of a fix
  const AuditCheck(this.id, this.group, this.title, this.ok, this.detail, this.why,
      {this.weight = 2, this.fix, this.undo, this.admin = true, this.careful = false, this.note, this.open});
}

/// Reads everything. Only reads; no password needed.
Future<Map<String, dynamic>> readAudit() async {
  Future<String> say(String exe, List<String> a) async => (await run(exe, a, timeout: const Duration(seconds: 12)).then((r) => '${r.$2}\n${r.$3}').catchError((_) => '')).trim();
  Future<String> pref(String domain, String key) async => (await runText('/usr/bin/defaults', ['read', domain, key], timeout: const Duration(seconds: 6)).catchError((_) => '')).trim();
  const fw = '/usr/libexec/ApplicationFirewall/socketfilterfw', soft = '/Library/Preferences/com.apple.SoftwareUpdate', login = '/Library/Preferences/com.apple.loginwindow';
  final r = await Future.wait([
    say('/usr/bin/csrutil', ['status']), // 0
    say('/usr/sbin/spctl', ['--status']), // 1
    say('/usr/bin/fdesetup', ['status']), // 2
    say(fw, ['--getglobalstate']), // 3
    say(fw, ['--getstealthmode']), // 4
    say('/bin/launchctl', ['print-disabled', 'system']), // 5
    say('/usr/sbin/sysadminctl', ['-screenLock', 'status']), // 6
    pref(login, 'autoLoginUser'), // 7
    pref(login, 'GuestEnabled'), // 8
    pref(soft, 'AutomaticallyInstallMacOSUpdates'), // 9
    pref(soft, 'CriticalUpdateInstall'), // 10
    pref('NSGlobalDomain', 'AppleShowAllExtensions'), // 11
    say('/usr/bin/dscl', ['.', '-list', '/Users', 'UniqueID']), // 12
    pref('com.apple.Terminal', 'SecureKeyboardEntry'), // 13
    pref(soft, 'AutomaticDownload'), // 14
  ]);
  final pc = await PcUpdates.state();
  bool? service(String name) => switch (RegExp('"${RegExp.escape(name)}" => (\\w+)').firstMatch(r[5])?[1]) { 'enabled' || 'false' => true, 'disabled' || 'true' => false, _ => r[5].contains('=>') ? false : null };
  final sshConf = [readText('/etc/ssh/sshd_config'), for (final f in _files('/etc/ssh/sshd_config.d')) readText(f)];
  return {
    'update': pc.windowsAt?.toIso8601String(), 'virus': pc.virusAt?.toIso8601String(), 'major': macMajor, //
    'sip': r[0].contains('enabled') && !r[0].contains('unknown'), 'gate': r[1].contains('assessments enabled'), 'crypt': r[2].contains('FileVault is On') ? true : (r[2].contains('FileVault is Off') ? false : null),
    'fw': RegExp(r'State = [12]|is enabled').hasMatch(r[3]), 'stealth': RegExp(r'is (enabled|on)', caseSensitive: false).hasMatch(r[4]),
    'ssh': service('com.openssh.sshd'), 'screen': service('com.apple.screensharing'), 'smb': service('com.apple.smbd'), 'sshConf': sshConf.any((c) => c.isNotEmpty) ? sshConf.join('\n') : null,
    'lock': r[6], 'autologin': r[7], 'guest': r[8] == '1', 'auto': r[9] == '1', 'critical': r[10] != '0', 'download': r[14] != '0', 'ext': r[11] == '1' || r[11] == 'true', 'keyEntry': r[13] == '1' || r[13] == 'true',
    'home': FileStat.statSync(home).mode & 0x1ff,
    'roots': [for (final m in RegExp(r'^(\S+)\s+0$', multiLine: true).allMatches(r[12])) if (m[1] != 'root') m[1]!],
    'keys': [
      for (final f in _files('$home/.ssh'))
        if (!f.endsWith('.pub') && RegExp(r'/id_[^/]*$').hasMatch(f) && FileStat.statSync(f).mode & 0x3f != 0) f,
    ],
    'ports': [for (final p in await listeningPorts().catchError((_) => <Map<String, dynamic>>[])) if (!'${p['addr']}'.startsWith('127.') && '${p['addr']}' != '::1') '${p['app'] ?? ''}:${p['port']}'].toSet().toList(),
    'root': myUid == 0,
  };
}

List<String> _files(String dir) {
  try {
    return [for (final f in Directory(dir).listSync()) if (f is File) f.path]..sort();
  } catch (_) {
    return const [];
  }
}

/// Reads the Mac and returns every check.
Future<List<AuditCheck>> runAudit() async => buildChecks(await readAudit());

/// Ids that Satas changed, so they can be put back.
Set<String> auditFixed() => ((Store.jsonOf('audit_fixed') as List?) ?? []).map((e) => '$e').toSet();
void _markFixed(Iterable<String> ids, bool on) {
  final s = auditFixed();
  on ? s.addAll(ids) : s.removeAll(ids);
  Store.setJson('audit_fixed', s.toList());
}

/// The scripts of several checks in one. Each runs apart, so one that fails does not stop the others.
String fixScript(List<AuditCheck> list, {bool undo = false}) => [
      'bad=0',
      for (final c in list) ...[
        '(set -e', // not inside "if": there a shell does not stop at the first mistake
        undo ? c.undo! : c.fix!,
        ') 2>&1',
        'if [ \$? -eq 0 ]; then echo "##ok ${c.id}"; else echo ${quoted('It did not work: ${c.title}')}; bad=1; fi',
      ],
      r'exit $bad',
    ].join('\n');

/// Fixes several checks with one question for the password (and the ones of this account directly).
Future<(bool, String)> applyFixes(List<AuditCheck> list, {bool undo = false}) async {
  final log = <String>[], done = <String>[];
  var ok = true;
  for (final admin in [false, true]) {
    final l = [for (final c in list) if (c.admin == admin && (undo ? c.undo : c.fix) != null) c];
    if (l.isEmpty) continue;
    final body = fixScript(l, undo: undo);
    final (good, text) = admin ? await runAdmin(body) : await run('/bin/sh', ['-c', body]).then((r) => (r.$1 == 0, '${r.$2}\n${r.$3}'));
    ok = ok && good;
    for (final line in text.split('\n')) {
      line.startsWith('##ok ') ? done.add(line.substring(5).trim()) : (line.trim().isEmpty ? null : log.add(line));
    }
  }
  _markFixed(done, !undo);
  return (ok, log.join('\n').trim());
}

List<AuditCheck> buildChecks(Map<String, dynamic> d) {
  final upd = DateTime.tryParse('${d['update']}'), updDays = upd == null ? null : DateTime.now().difference(upd).inDays, vir = DateTime.tryParse('${d['virus']}'), virDays = vir == null ? null : DateTime.now().difference(vir).inDays;
  final ssh = d['ssh'] == true, conf = d['sshConf'] as String?;
  // the first line that names a setting counts
  String? sshSays(String n) => conf == null ? null : RegExp('^\\s*$n\\s+(\\S+)', multiLine: true, caseSensitive: false).firstMatch(conf)?[1]?.toLowerCase();
  final lock = '${d['lock'] ?? ''}'.toLowerCase(), autologin = '${d['autologin'] ?? ''}';
  final ports = [for (final p in (d['ports'] as List? ?? const [])) '$p'], keys = [for (final x in (d['keys'] as List? ?? const [])) '$x'], roots = [for (final r in (d['roots'] as List? ?? const [])) '$r'];
  final homeOpen = ((d['home'] as num?)?.toInt() ?? 0) & 7 != 0;
  final secs = RegExp(r'(\d+(?:\.\d+)?) seconds').firstMatch(lock)?[1], lockOk = lock.contains('immediate') || (secs != null && double.parse(secs) <= 300);
  const fw = '/usr/libexec/ApplicationFirewall/socketfilterfw', soft = '/Library/Preferences/com.apple.SoftwareUpdate';
  final auto = d['auto'] == true && d['critical'] == true && d['download'] == true;

  /// A way in from outside, switched in System Settings.
  AuditCheck share(String id, String title, Object? on, String what) => AuditCheck(id, 'Network', title, on == null ? null : (on == true ? null : true), on == null ? 'macOS does not tell' : (on == true ? 'On: $what' : 'Off'), 'Good when you use it. If you do not, it is only an open door.', weight: 1, open: 'sharing', note: 'Open Sharing');

  return [
    // ---- macOS ----
    AuditCheck('update', 'macOS', 'Updates', updDays == null ? null : updDays <= 75, updDays == null ? 'Could not read' : 'Last update of macOS installed $updDays day(s) ago', 'Most attacks use holes that an update already closed.', weight: 3, open: 'updates', note: 'Open Updates'),
    AuditCheck('auto', 'macOS', 'Updates by themselves', auto, auto ? 'On' : 'Not everything comes by itself', 'Holes get closed even when you forget to update.', weight: 2,
        fix: [for (final k in const ['AutomaticCheckEnabled', 'AutomaticDownload', 'CriticalUpdateInstall', 'ConfigDataInstall', 'AutomaticallyInstallMacOSUpdates']) '/usr/bin/defaults write $soft $k -bool true'].join('\n'),
        undo: '/usr/bin/defaults write $soft AutomaticallyInstallMacOSUpdates -bool false'),
    AuditCheck('virus', 'macOS', 'Virus list of macOS (XProtect)', virDays == null ? null : virDays <= 60, virDays == null ? 'Could not read' : 'Renewed $virDays day(s) ago', 'macOS checks every new program against this list. It comes by itself.', weight: 2),
    AuditCheck('sip', 'macOS', 'macOS protects itself (SIP)', d['sip'] == true, d['sip'] == true ? 'On' : 'Off: a bad program can change macOS itself', 'To turn it on: start the Mac holding the power button (Intel: Command-R), open Terminal there and type "csrutil enable".', weight: 3),
    AuditCheck('gate', 'macOS', 'Only programs of known makers (Gatekeeper)', d['gate'] == true, d['gate'] == true ? 'On' : 'Off: every downloaded program starts without a question', 'Stops programs nobody has signed until you allow them yourself.', weight: 3,
        fix: ((d['major'] as num?) ?? 0) >= 15 ? null : '/usr/sbin/spctl --master-enable', open: ((d['major'] as num?) ?? 0) >= 15 ? 'privacy' : null, note: ((d['major'] as num?) ?? 0) >= 15 ? 'Open Privacy & Security' : null),
    AuditCheck('ext', 'macOS', 'File endings are shown', d['ext'] == true, d['ext'] == true ? 'On' : 'Hidden: "photo.jpg.app" can look like "photo.jpg"', 'A bad program often dresses up as a picture or a document.', weight: 1, admin: false, note: 'Seen after you open Finder again',
        fix: '/usr/bin/defaults write NSGlobalDomain AppleShowAllExtensions -bool true', undo: '/usr/bin/defaults write NSGlobalDomain AppleShowAllExtensions -bool false'),
    // ---- Accounts ----
    AuditCheck('lock', 'Accounts', 'Password after the screen goes off', lock.isEmpty || !lock.contains('screenlock') ? null : lockOk, lock.isEmpty || !lock.contains('screenlock') ? 'macOS does not tell' : (lockOk ? 'On' : (lock.contains('off') ? 'Off: anyone who walks by can use this Mac' : 'Only after a long time')),
        'A Mac left open is the easiest way in.', weight: 2, open: 'lock', note: 'Open Lock Screen'),
    AuditCheck('autologin', 'Accounts', 'Password asked at the start', autologin.isEmpty, autologin.isEmpty ? 'Yes' : 'No: "$autologin" is signed in by itself', 'Whoever switches the Mac on is inside at once.', weight: 2, open: 'users', note: 'Open Users'),
    AuditCheck('guest', 'Accounts', 'No guest account', d['guest'] != true, d['guest'] == true ? 'A guest can sign in without a password' : 'Off', 'A guest cannot see your files, but can use the Mac and the network.', weight: 1,
        fix: '/usr/sbin/sysadminctl -guestAccount off', undo: '/usr/sbin/sysadminctl -guestAccount on'),
    AuditCheck('uid0', 'Accounts', 'Only one all-powerful account', roots.isEmpty, roots.isEmpty ? 'Only root' : 'Also: ${roots.join(', ')}', 'A second account with the power of root is a classic back door.', weight: 3),
    AuditCheck('home', 'Accounts', 'Your home folder is private', !homeOpen, homeOpen ? 'Other accounts on this Mac can look inside' : 'Only you can open it', 'Matters when more people have an account here.', weight: 1, admin: false, fix: '/bin/chmod o-rwx ${quoted(home)}', undo: '/bin/chmod o+rx ${quoted(home)}'),
    if (keys.isNotEmpty)
      AuditCheck('keys', 'Accounts', 'SSH keys are private', false, 'Others can read: ${keys.map(baseName).join(', ')}', 'Whoever has the key can sign in to your servers as you.', weight: 3, admin: false, fix: '/bin/chmod 600 ${keys.map(quoted).join(' ')}'),
    AuditCheck('keyentry', 'Accounts', 'Terminal hides what you type', d['keyEntry'] == true ? true : null, d['keyEntry'] == true ? 'On' : 'Off: other programs could read along in Terminal', 'Useful when you type passwords in Terminal. Some helper programs for typing stop working there.', weight: 1, admin: false, careful: true, note: 'Make it on',
        fix: d['keyEntry'] == true ? null : '/usr/bin/defaults write com.apple.Terminal SecureKeyboardEntry -bool true', undo: '/usr/bin/defaults write com.apple.Terminal SecureKeyboardEntry -bool false'),
    // ---- Network ----
    AuditCheck('fw', 'Network', 'Firewall', d['fw'] == true, d['fw'] == true ? 'On' : 'Off', 'The firewall blocks other devices from reaching programs on this Mac.', weight: 3, fix: '$fw --setglobalstate on', undo: '$fw --setglobalstate off'),
    AuditCheck('stealth', 'Network', 'Does not answer strangers (stealth mode)', d['stealth'] == true, d['stealth'] == true ? 'On' : 'Off: this Mac answers when a stranger knocks', 'On public Wi-Fi others do not see that a Mac is here.', weight: 1, fix: '$fw --setstealthmode on', undo: '$fw --setstealthmode off'),
    share('ssh', 'Remote Login (SSH) off', d['ssh'], 'others on the network can try to sign in'),
    if (ssh && conf != null)
      AuditCheck('sshpass', 'Network', 'SSH only with a key', sshSays('PasswordAuthentication') == 'no', sshSays('PasswordAuthentication') == 'no' ? 'Passwords are off' : 'A password is enough, so it can be guessed', 'Machines guess passwords all day long.', weight: 2,
          careful: true, note: 'First make sure that signing in with your key works', fix: _sshFix, undo: 'rm -f $_sshFile'),
    share('screen', 'Screen Sharing off', d['screen'], 'others with your password can see and use this screen'),
    share('smb', 'File Sharing off', d['smb'], 'others on the network can ask for your shared folders'),
    AuditCheck('ports', 'Network', 'Doors open to the network', ports.isEmpty ? true : null, ports.isEmpty ? 'None' : '${ports.take(12).join('  •  ')}${ports.length > 12 ? ' and ${ports.length - 12} more' : ''}',
        'Programs that listen for other devices. The Network tab shows each one. With the firewall on, others cannot reach them.', weight: 1),
    // ---- Hardware ----
    AuditCheck('crypt', 'Hardware', 'Drive encryption (FileVault)', d['crypt'] == null ? null : d['crypt'] == true, d['crypt'] == true ? 'On' : (d['crypt'] == null ? 'Could not read' : 'Off: if the Mac is stolen, the files are easier to get'),
        'Turn it on in System Settings and keep the recovery key in a safe place: without the password and the key, nobody can open the files again.', weight: 3, open: 'privacy', note: 'Open Privacy & Security'),
    if (d['root'] == true) const AuditCheck('asroot', 'Accounts', 'You do not work as root', false, 'This session is root: every program can do everything', 'Make a normal account for every day.', weight: 3),
  ];
}

const _sshFile = '/etc/ssh/sshd_config.d/000-satas.conf';
const _sshFix = 'mkdir -p /etc/ssh/sshd_config.d\nprintf "PasswordAuthentication no\\nKbdInteractiveAuthentication no\\n" > $_sshFile\nif ! /usr/sbin/sshd -t; then rm -f $_sshFile; exit 1; fi';
