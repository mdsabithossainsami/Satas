import 'dart:io';

import '../../core/paths.dart';
import '../../core/store.dart';
import '../elevate.dart';
import '../native.dart' show myUid;
import '../net.dart';
import '../pc_updates.dart';
import '../pcinfo.dart' show secureBoot;
import '../pkg.dart';
import '../ps.dart';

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

/// Settings of the kernel this looks at: name -> (value it should have, at least).
const _kernel = {
  'kernel/randomize_va_space': 2, 'kernel/yama/ptrace_scope': 1, 'kernel/kptr_restrict': 1, 'kernel/dmesg_restrict': 1, 'kernel/unprivileged_bpf_disabled': 1, //
  'fs/protected_symlinks': 1, 'fs/protected_hardlinks': 1, 'net/ipv4/tcp_syncookies': 1, 'net/ipv4/conf/all/accept_redirects': 0, 'net/ipv4/conf/all/accept_source_route': 0,
};

/// Reads everything. Only reads; no password needed.
Future<Map<String, dynamic>> readAudit() async {
  Future<String> say(String exe, List<String> a) => runText(exe, a, timeout: const Duration(seconds: 12)).catchError((_) => '');
  final root = readText('/proc/self/mounts').split('\n').map((l) => l.split(' ')).where((f) => f.length > 1 && f[1] == '/' && f[0].startsWith('/dev/')).firstOrNull?[0];
  final r = await Future.wait([
    say('systemctl', ['is-active', 'ssh', 'sshd', 'ssh.socket', 'sshd.socket']), // 0
    say('systemctl', ['is-active', 'smbd', 'smb']), // 1
    say('systemctl', ['is-active', 'firewalld', 'nftables']), // 2
    root == null ? Future.value('') : say('lsblk', ['-nso', 'TYPE', root]), // 3
    say('resolvectl', ['llmnr']), // 4
    say('timedatectl', ['show', '-p', 'NTP', '--value']), // 5
    _lock(), // 6
    say('gsettings', ['get', 'org.gnome.desktop.media-handling', 'autorun-never']), // 7
  ]);
  final pc = await PcUpdates.state();
  final open = <Map<String, String>>[];
  for (final l in (await say('nmcli', ['-t', '-f', 'UUID,TYPE,AUTOCONNECT,NAME', 'connection', 'show'])).split('\n')) {
    final f = l.split(':');
    if (f.length < 4 || !f[1].contains('wireless') || f[2] != 'yes') continue;
    if ((await say('nmcli', ['-g', '802-11-wireless-security.key-mgmt', 'connection', 'show', 'uuid', f[0]])).trim().isEmpty) open.add({'id': f[0], 'name': f.skip(3).join(':').replaceAll(r'\:', ':')});
  }
  String conf(String f) => readText(f);
  final sshConf = [conf('/etc/ssh/sshd_config'), for (final f in _files('/etc/ssh/sshd_config.d')) conf(f)];
  final home0 = FileStat.statSync(home).mode & 0x1ff;
  return {
    'update': pc.windowsAt?.toIso8601String(), 'restart': pc.restart,
    'ssh': r[0].split('\n').contains('active'), 'sshConf': sshConf.any((c) => c.isNotEmpty) ? sshConf.join('\n') : null,
    'smb': r[1].split('\n').contains('active'), 'smbConf': readText('/etc/samba/smb.conf'),
    'fw': readText('/etc/ufw/ufw.conf').contains(RegExp(r'^ENABLED=yes', multiLine: true)) ? 'ufw' : (r[2].split('\n').firstOrNull == 'active' ? 'firewalld' : (r[2].split('\n').skip(1).firstOrNull == 'active' ? 'nftables' : '')),
    'hasUfw': File('/etc/ufw/ufw.conf').existsSync(), 'hasFirewalld': has('firewall-cmd'),
    'crypt': root == null ? null : r[3].contains('crypt'),
    'llmnr': RegExp(r'^Global: (\w+)', multiLine: true).firstMatch(r[4])?[1], 'ntp': r[5].trim(), 'lock': r[6], 'autorun': r[7].trim(),
    'lsm': readText('/sys/kernel/security/lsm'), 'selinux': readText('/sys/fs/selinux/enforce'), 'apparmor': Directory('/sys/kernel/security/apparmor').existsSync() || readText('/sys/module/apparmor/parameters/enabled') == 'Y',
    'secureBoot': secureBoot(), 'kernel': {for (final k in _kernel.keys) if (readInt('/proc/sys/$k') case final v?) k: v},
    'holes': [for (final f in _files('/sys/devices/system/cpu/vulnerabilities')) if (readText(f).startsWith('Vulnerable')) baseName(f)],
    'auto': _autoUpdates(), 'autologin': _autoLogin(), 'home': home0,
    'roots': [for (final l in readText('/etc/passwd').split('\n')) if (l.split(':') case [final n, _, '0', ...] when n != 'root') n],
    'keys': [
      for (final f in _files('$home/.ssh'))
        if (!f.endsWith('.pub') && RegExp(r'/id_[^/]*$').hasMatch(f) && FileStat.statSync(f).mode & 0x3f != 0) f,
    ],
    'openWifi': open,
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

/// Does the screen lock by itself? "yes", "no", or empty when this desktop does not tell.
Future<String> _lock() async {
  final d = (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase();
  for (final (k, s) in const [('gnome', 'org.gnome.desktop.screensaver'), ('unity', 'org.gnome.desktop.screensaver'), ('budgie', 'org.gnome.desktop.screensaver'), ('cinnamon', 'org.cinnamon.desktop.screensaver'), ('mate', 'org.mate.screensaver')]) {
    if (!d.contains(k)) continue;
    final t = (await runText('gsettings', ['get', s, 'lock-enabled'], timeout: const Duration(seconds: 5))).trim();
    return t == 'true' ? 'yes' : (t == 'false' ? 'no $s' : '');
  }
  if (d.contains('kde')) return RegExp(r'^Autolock=false', multiLine: true).hasMatch(readText('$configHome/kscreenlockerrc')) ? 'no kde' : 'yes';
  return '';
}

/// Do important updates come by themselves? null = Satas cannot tell.
bool? _autoUpdates() => switch (pm) {
      // the last file with a word about it wins
      Pm.apt => [
          for (final f in _files('/etc/apt/apt.conf.d')..sort())
            for (final m in RegExp(r'^\s*APT::Periodic::Unattended-Upgrade\s+"(\d+)', multiLine: true).allMatches(readText(f))) m[1] != '0',
        ].lastOrNull ??
        false,
      Pm.dnf => File('/etc/systemd/system/timers.target.wants/dnf-automatic.timer').existsSync() || File('/etc/systemd/system/timers.target.wants/dnf5-automatic.timer').existsSync(),
      _ => null,
    };

/// The account that is signed in without a password at the start, or empty.
String _autoLogin() {
  for (final f in ['/etc/gdm3/custom.conf', '/etc/gdm3/daemon.conf', '/etc/gdm/custom.conf']) {
    final t = readText(f);
    if (RegExp(r'^\s*AutomaticLoginEnable\s*=\s*true', multiLine: true, caseSensitive: false).hasMatch(t)) return RegExp(r'^\s*AutomaticLogin\s*=\s*(\S+)', multiLine: true).firstMatch(t)?[1] ?? 'someone';
  }
  for (final f in ['/etc/sddm.conf', ..._files('/etc/sddm.conf.d')]) {
    final m = RegExp(r'\[Autologin\][^\[]*?^\s*User\s*=\s*(\S+)', multiLine: true, dotAll: true).firstMatch(readText(f));
    if (m != null) return m[1]!;
  }
  for (final f in ['/etc/lightdm/lightdm.conf', ..._files('/etc/lightdm/lightdm.conf.d')]) {
    final m = RegExp(r'^\s*autologin-user\s*=\s*(\S+)', multiLine: true).firstMatch(readText(f));
    if (m != null) return m[1]!;
  }
  return '';
}

/// Reads the PC and returns every check.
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

/// A setting of the kernel, kept over restarts in a file of its own that remembers the old value.
(String, String) _sysctl(String id, Map<String, int> keys) {
  final f = '/etc/sysctl.d/90-satas-$id.conf', names = {for (final k in keys.entries) k.key.replaceAll('/', '.'): k.value};
  return (
    [
      'f=$f; t=\$(mktemp)',
      for (final k in names.entries) 'echo "# before: ${k.key}=\$(sysctl -n ${k.key})" >> \$t; echo "${k.key} = ${k.value}" >> \$t; sysctl -qw ${k.key}=${k.value}',
      r'mv $t $f; chmod 644 $f',
    ].join('\n'),
    'f=$f\n[ -f \$f ] || exit 0\nsed -n "s/^# before: //p" \$f | while read -r l; do sysctl -qw "\$l" || true; done\nrm -f \$f',
  );
}

List<AuditCheck> buildChecks(Map<String, dynamic> d) {
  final upd = DateTime.tryParse('${d['update']}'), updDays = upd == null ? null : DateTime.now().difference(upd).inDays;
  final k = {for (final e in ((d['kernel'] as Map?) ?? {}).entries) '${e.key}': (e.value as num).toInt()};
  final ssh = d['ssh'] == true, conf = d['sshConf'] as String?;
  // the first line that names a setting counts
  String? sshSays(String n) => conf == null ? null : RegExp('^\\s*$n\\s+(\\S+)', multiLine: true, caseSensitive: false).firstMatch(conf)?[1]?.toLowerCase();
  final fw = '${d['fw'] ?? ''}', lock = '${d['lock'] ?? ''}', lsm = '${d['lsm'] ?? ''}', holes = [for (final h in (d['holes'] as List? ?? const [])) '$h'];
  final wifi = [for (final w in (d['openWifi'] as List? ?? const [])) w as Map], ports = [for (final p in (d['ports'] as List? ?? const [])) '$p'], keys = [for (final x in (d['keys'] as List? ?? const [])) '$x'];
  final homeOpen = ((d['home'] as num?)?.toInt() ?? 0) & 7 != 0, auto = d['auto'] as bool?, autologin = '${d['autologin'] ?? ''}', roots = [for (final r in (d['roots'] as List? ?? const [])) '$r'];
  final guard = d['selinux'] == '1' ? 'SELinux' : (d['apparmor'] == true && (lsm.isEmpty || lsm.contains('apparmor')) ? 'AppArmor' : '');
  final smb1 = RegExp(r'^\s*(server|client)?\s*min protocol\s*=\s*(NT1|LANMAN|CORE|COREPLUS)', multiLine: true, caseSensitive: false).hasMatch('${d['smbConf'] ?? ''}');

  AuditCheck kernel(String id, String group, String title, Map<String, int> want, String good, String bad, String why, {int weight = 1, bool careful = false, String? note}) {
    final known = [for (final e in want.entries) if (k[e.key] != null) e];
    final ok = known.isEmpty ? null : known.every((e) => e.value == 0 ? k[e.key] == 0 : k[e.key]! >= e.value);
    final (fix, undo) = _sysctl(id, {for (final e in known) e.key: e.value});
    return AuditCheck(id, group, title, ok, ok == null ? 'This Linux does not have it' : (ok ? good : bad), why, weight: weight, fix: known.isEmpty ? null : fix, undo: known.isEmpty ? null : undo, careful: careful, note: note);
  }

  return [
    // ---- Linux ----
    AuditCheck('update', 'Linux', 'Updates', updDays == null ? null : updDays <= 35, updDays == null ? 'Could not read' : 'Last update installed $updDays day(s) ago',
        'Most attacks use holes that an update already closed.', weight: 3, open: 'updates', note: 'Open Updates'),
    if (d['restart'] == true) const AuditCheck('restart', 'Linux', 'A restart is waiting', false, 'An update of the kernel or of a main part only works after a restart', 'Until then the old version, with its holes, keeps running.', weight: 2),
    if (auto != null)
      AuditCheck('auto', 'Linux', 'Security updates by themselves', auto, auto ? 'On' : 'Off', 'Holes get closed even when you forget to update.', weight: 2,
          fix: switch (pm) {
            Pm.apt => 'export DEBIAN_FRONTEND=noninteractive\ncommand -v unattended-upgrade >/dev/null || apt-get install -y -q unattended-upgrades\n'
                "printf 'APT::Periodic::Update-Package-Lists \"1\";\\nAPT::Periodic::Unattended-Upgrade \"1\";\\n' > /etc/apt/apt.conf.d/52satas-auto-upgrades",
            Pm.dnf => 'dnf install -y -q dnf-automatic\nmkdir -p /etc/dnf\n[ -f /etc/dnf/automatic.conf ] && sed -i "s/^upgrade_type.*/upgrade_type = security/; s/^apply_updates.*/apply_updates = yes/" /etc/dnf/automatic.conf\n'
                'if [ ! -f /etc/dnf/automatic.conf ]; then printf "[commands]\\nupgrade_type = security\\napply_updates = yes\\n" > /etc/dnf/automatic.conf; fi\n'
                'systemctl enable --now dnf-automatic.timer || systemctl enable --now dnf5-automatic.timer',
            _ => null,
          },
          undo: pm == Pm.apt ? "printf 'APT::Periodic::Unattended-Upgrade \"0\";\\n' > /etc/apt/apt.conf.d/52satas-auto-upgrades" : 'systemctl disable --now dnf-automatic.timer || systemctl disable --now dnf5-automatic.timer'),
    AuditCheck('lsm', 'Linux', 'Guard that limits programs (AppArmor / SELinux)', guard.isNotEmpty, guard.isNotEmpty ? '$guard is on' : (d['selinux'] == '0' ? 'SELinux only watches and does not stop anything' : 'None is on'),
        'Even when a program is tricked, it can only touch what it needs.', weight: 2,
        fix: d['selinux'] == '0' ? 'setenforce 1\nsed -i "s/^SELINUX=.*/SELINUX=enforcing/" /etc/selinux/config' : null, undo: d['selinux'] == '1' ? 'setenforce 0\nsed -i "s/^SELINUX=.*/SELINUX=permissive/" /etc/selinux/config' : null, careful: true),
    kernel('ptrace', 'Linux', 'Programs cannot read each other\'s memory', const {'kernel/yama/ptrace_scope': 1}, 'On', 'Off: any program of yours can read passwords out of the browser\'s memory',
        'Stops one bad program from looking inside the others.', weight: 2, note: 'Some debuggers then need the password'),
    kernel('aslr', 'Linux', 'Programs load at random places (ASLR)', const {'kernel/randomize_va_space': 2}, 'On', 'Off or half on', 'Makes it hard for an attack to find its target in memory.', weight: 3),
    kernel('links', 'Linux', 'Protected links in shared folders', const {'fs/protected_symlinks': 1, 'fs/protected_hardlinks': 1}, 'On', 'Off', 'Stops an old trick with links in /tmp that changes files of others.', weight: 2),
    kernel('kptr', 'Linux', 'Kernel keeps its addresses secret', const {'kernel/kptr_restrict': 1, 'kernel/dmesg_restrict': 1}, 'On', 'Programs can see addresses inside the kernel', 'Attacks on the kernel need these addresses.', weight: 1, note: '"dmesg" then needs the password'),
    kernel('bpf', 'Linux', 'Only the administrator loads code into the kernel (BPF)', const {'kernel/unprivileged_bpf_disabled': 1}, 'On', 'Any program can', 'Many holes of the last years were in this part.', weight: 1, careful: true, note: 'Undo needs a restart'),
    // ---- Accounts ----
    AuditCheck('lock', 'Accounts', 'Screen locks by itself', lock.isEmpty ? null : lock == 'yes', lock.isEmpty ? 'This desktop does not tell' : (lock == 'yes' ? 'On' : 'Off: anyone who walks by can use this PC'),
        'A PC left open is the easiest way in.', weight: 2, admin: false,
        fix: lock == 'no kde' ? 'sed -i "s/^Autolock=false/Autolock=true/" ${quoted('$configHome/kscreenlockerrc')}' : (lock.startsWith('no ') ? 'gsettings set ${lock.substring(3)} lock-enabled true' : null)),
    AuditCheck('autologin', 'Accounts', 'Password asked at the start', autologin.isEmpty, autologin.isEmpty ? 'Yes' : 'No: "$autologin" is signed in by itself', 'Whoever switches the PC on is inside at once.', weight: 2, open: 'users', note: 'Open Users'),
    AuditCheck('uid0', 'Accounts', 'Only one all-powerful account', roots.isEmpty, roots.isEmpty ? 'Only root' : 'Also: ${roots.join(', ')}', 'A second account with the power of root is a classic back door.', weight: 3),
    AuditCheck('home', 'Accounts', 'Your home folder is private', !homeOpen, homeOpen ? 'Other accounts on this PC can look inside' : 'Only you can open it', 'Matters when more people have an account here, or when a service is broken into.', weight: 1, admin: false,
        fix: 'chmod o-rwx ${quoted(home)}', undo: 'chmod o+rx ${quoted(home)}'),
    if (keys.isNotEmpty)
      AuditCheck('keys', 'Accounts', 'SSH keys are private', false, 'Others can read: ${keys.map(baseName).join(', ')}', 'Whoever has the key can sign in to your servers as you.', weight: 3, admin: false, fix: 'chmod 600 ${keys.map(quoted).join(' ')}'),
    // ---- Network ----
    AuditCheck('fw', 'Network', 'Firewall', fw.isNotEmpty, fw.isEmpty ? 'No firewall is on' : 'On ($fw)', 'The firewall blocks other devices from reaching programs on this PC.', weight: 3,
        fix: d['hasFirewalld'] == true
            ? 'systemctl enable --now firewalld'
            : (d['hasUfw'] == true || pm == Pm.apt || pm == Pm.pacman
                ? 'command -v ufw >/dev/null || {\n${sealedSystem ? 'false' : installCommand(['ufw']) ?? 'false'}\n}\nufw default deny incoming\nufw default allow outgoing${ssh ? '\nufw allow ssh || ufw allow 22/tcp' : ''}\nufw --force enable\nsystemctl enable ufw 2>/dev/null || true'
                // firewalld lets SSH in by itself
                : (!sealedSystem && (pm == Pm.dnf || pm == Pm.zypper) ? '${installCommand(['firewalld'])}\nsystemctl enable --now firewalld' : null)),
        undo: 'if command -v firewall-cmd >/dev/null; then systemctl disable --now firewalld; else ufw disable; fi'),
    AuditCheck('ssh', 'Network', 'Remote sign-in (SSH) off', ssh ? null : true, ssh ? 'On: others on the network can try to sign in' : 'Off', 'Good when you use it. If you do not, it is only an open door.', weight: 1,
        fix: ssh ? 'for s in ssh.socket sshd.socket ssh.service sshd.service; do systemctl disable --now \$s 2>/dev/null || true; done' : null, undo: 'systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd', careful: true, note: 'Make it off'),
    if (ssh && conf != null) ...[
      AuditCheck('sshroot', 'Network', 'Root cannot sign in from outside with a password', sshSays('PermitRootLogin') != 'yes', sshSays('PermitRootLogin') == 'yes' ? 'It can' : 'Right', 'Every attacker tries the name "root" first.', weight: 3,
          fix: _sshFix('PermitRootLogin', 'prohibit-password'), undo: _sshUndo),
      AuditCheck('sshpass', 'Network', 'SSH only with a key', sshSays('PasswordAuthentication') == 'no', sshSays('PasswordAuthentication') == 'no' ? 'Passwords are off' : 'A password is enough, so it can be guessed', 'Machines guess passwords all day long.', weight: 2,
          careful: true, note: 'First make sure that signing in with your key works', fix: _sshFix('PasswordAuthentication', 'no'), undo: _sshUndo),
    ],
    AuditCheck('smb1', 'Network', 'Old file sharing (SMBv1) off', !(d['smb'] == true && smb1), d['smb'] != true ? 'File sharing (Samba) is off' : (smb1 ? 'On: the hole WannaCry used' : 'Off'), 'SMBv1 is 30 years old and full of holes. In /etc/samba/smb.conf remove "min protocol = NT1".', weight: 3),
    if (d['llmnr'] != null)
      AuditCheck('llmnr', 'Network', 'Name guessing on the network (LLMNR) off', d['llmnr'] == 'no', d['llmnr'] == 'no' ? 'Off' : 'On: on public Wi-Fi a stranger can give false answers', 'When a name is mistyped, this PC asks the whole network; anyone there can answer.', weight: 1,
          fix: 'mkdir -p /etc/systemd/resolved.conf.d\nprintf "[Resolve]\\nLLMNR=no\\n" > /etc/systemd/resolved.conf.d/91-satas-llmnr.conf\nsystemctl restart systemd-resolved', undo: 'rm -f /etc/systemd/resolved.conf.d/91-satas-llmnr.conf\nsystemctl restart systemd-resolved'),
    kernel('redirect', 'Network', 'Nobody can send this PC another way', const {'net/ipv4/conf/all/accept_redirects': 0, 'net/ipv4/conf/all/accept_source_route': 0}, 'On', 'A device on the network can tell this PC to send its traffic through it',
        'Used to listen in on a shared network.', weight: 1),
    kernel('syn', 'Network', 'Stays up in a flood of false calls', const {'net/ipv4/tcp_syncookies': 1}, 'On', 'Off', 'Keeps the network working when someone floods this PC.', weight: 1),
    AuditCheck('wifi_open', 'Network', 'No open Wi-Fi joins by itself', wifi.isEmpty, wifi.isEmpty ? 'No saved open network connects by itself' : 'Joins by itself: ${wifi.map((w) => w['name']).join(', ')}',
        'A fake hotspot with the same name can pull this PC in without asking.', weight: 2, admin: false,
        fix: wifi.isEmpty ? null : wifi.map((w) => 'nmcli connection modify uuid ${w['id']} connection.autoconnect no').join('\n')),
    AuditCheck('ports', 'Network', 'Doors open to the network', ports.isEmpty ? true : null, ports.isEmpty ? 'None' : '${ports.take(12).join('  •  ')}${ports.length > 12 ? ' and ${ports.length - 12} more' : ''}',
        'Programs that listen for other devices. The Network tab shows each one. With the firewall on, others cannot reach them.', weight: 1),
    AuditCheck('ntp', 'Network', 'Clock sets itself', '${d['ntp']}'.isEmpty ? null : d['ntp'] == 'yes', d['ntp'] == 'yes' ? 'On' : ('${d['ntp']}'.isEmpty ? 'This Linux does not tell' : 'Off'), 'With a wrong clock, safe websites and sign-in codes stop working.', weight: 1,
        fix: d['ntp'] == 'no' ? 'timedatectl set-ntp true' : null, undo: 'timedatectl set-ntp false'),
    // ---- Desktop ----
    if ('${d['autorun']}' == 'true' || '${d['autorun']}' == 'false')
      AuditCheck('autorun', 'Linux', 'Nothing starts from a USB drive', d['autorun'] == 'true', d['autorun'] == 'true' ? 'Right' : 'The desktop asks to start programs from a drive you plug in', 'One wrong click then runs a stranger\'s program.', weight: 1, admin: false,
          fix: 'gsettings set org.gnome.desktop.media-handling autorun-never true', undo: 'gsettings set org.gnome.desktop.media-handling autorun-never false'),
    // ---- Hardware ----
    AuditCheck('crypt', 'Hardware', 'Drive encryption (LUKS)', d['crypt'] == null ? null : d['crypt'] == true, d['crypt'] == true ? 'On' : (d['crypt'] == null ? 'Could not read' : 'Off: if the PC is stolen, all files can be read'),
        'Can only be chosen when Linux is installed. Until then keep secret files in an encrypted 7-Zip file (Downloads > File tools).', weight: 2),
    AuditCheck('secureboot', 'Hardware', 'Secure Boot', '${d['secureBoot']}'.isEmpty ? null : d['secureBoot'] == 'On', '${d['secureBoot']}'.isEmpty ? 'This PC starts the old way (BIOS) and does not have it' : '${d['secureBoot']}', 'Stops bad programs that load before Linux. Changed in the BIOS; some graphics drivers need an extra step with it.', weight: 1),
    AuditCheck('holes', 'Hardware', 'Known holes in the processor are closed', holes.isEmpty, holes.isEmpty ? 'All of them' : 'Still open: ${holes.join(', ')}', 'Closed by updates of Linux and of the BIOS.', weight: 1),
    if (d['root'] == true) const AuditCheck('asroot', 'Accounts', 'You do not work as root', false, 'This session is root: every program can do everything', 'Make a normal account for every day.', weight: 3),
  ];
}

const _sshFile = '/etc/ssh/sshd_config.d/00-satas.conf';
String _sshFix(String key, String value) => 'grep -qi "^\\s*Include.*sshd_config.d" /etc/ssh/sshd_config\nmkdir -p /etc/ssh/sshd_config.d\necho "$key $value" >> $_sshFile\n'
    'if ! sshd -t; then sed -i "/^$key /d" $_sshFile; exit 1; fi\nsystemctl reload ssh 2>/dev/null || systemctl reload sshd';
const _sshUndo = 'rm -f $_sshFile\nsystemctl reload ssh 2>/dev/null || systemctl reload sshd';
