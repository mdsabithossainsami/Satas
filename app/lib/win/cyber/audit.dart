import '../../core/store.dart';
import '../elevate.dart';
import '../ps.dart';

/// One hardening check. ok: true = fine, false = should be fixed, null = only information.
class AuditCheck {
  final String id, group, title, detail, why;
  final bool? ok;
  final int weight; // 3 = important, 2 = good to have, 1 = small
  final String? fix; // PowerShell that makes it safer
  final String? undo; // PowerShell that puts it back
  final bool admin; // fix needs the Windows admin question
  final bool careful; // can break old apps/drivers or needs a restart: never in "Fix all"
  final String? note; // shown next to the fix button
  final String? open; // settings page to open instead of a fix
  const AuditCheck(this.id, this.group, this.title, this.ok, this.detail, this.why,
      {this.weight = 2, this.fix, this.undo, this.admin = true, this.careful = false, this.note, this.open});
}

// Reads everything in one go. Only reads; no admin needed.
const _read = r'''
function P($k) { Get-ItemProperty $k -ErrorAction SilentlyContinue }
$lsa = P 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
$sys = P 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$mp = Get-MpComputerStatus; $pref = Get-MpPreference
$dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard
$tpm = (tpmtool getdeviceinformation 2>$null) -join "`n"
$bl = $null; try { $bl = (New-Object -ComObject Shell.Application).NameSpace('C:').Self.ExtendedProperty('System.Volume.BitLockerProtection') } catch {}
$users = @(Get-LocalUser | ForEach-Object { @{ sid = "$($_.SID)"; name = $_.Name; on = [bool]$_.Enabled } })
$hf = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
$net = (net accounts) -join "`n"
$prof = @(Get-NetConnectionProfile | ForEach-Object { @{ name = $_.Name; cat = "$($_.NetworkCategory)"; idx = $_.InterfaceIndex; alias = $_.InterfaceAlias } })
$fw = @(Get-NetFirewallProfile | ForEach-Object { @{ name = $_.Name; on = [bool]$_.Enabled; inb = "$($_.DefaultInboundAction)" } })
$shares = @(Get-CimInstance Win32_Share | Where-Object { $_.Name -notmatch '\$$' } | ForEach-Object { @{ name = $_.Name; path = $_.Path } })
$wifi = @()
$tmp = Join-Path $env:TEMP ("satas_wl_" + [guid]::NewGuid()); New-Item -ItemType Directory $tmp | Out-Null
netsh wlan export profile folder="$tmp" | Out-Null
foreach ($f in Get-ChildItem $tmp -Filter *.xml) { try { [xml]$x = Get-Content $f.FullName; $wifi += @{ name = $x.WLANProfile.name; auth = $x.WLANProfile.MSM.security.authEncryption.authentication; mode = $x.WLANProfile.connectionMode } } catch {} }
Remove-Item $tmp -Recurse -Force
$out = @{
  lsaPpl = $lsa.RunAsPPL; wdigest = (P 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest').UseLogonCredential
  lua = $sys.EnableLUA; consent = $sys.ConsentPromptBehaviorAdmin; secureDesk = $sys.PromptOnSecureDesktop
  av = [bool]$mp.AntivirusEnabled; rt = [bool]$mp.RealTimeProtectionEnabled; sigAge = $mp.AntivirusSignatureAge; tamper = [bool]$mp.IsTamperProtected
  pua = $pref.PUAProtection; cfa = $pref.EnableControlledFolderAccess; maps = $pref.MAPSReporting
  vbs = $dg.VirtualizationBasedSecurityStatus; running = @($dg.SecurityServicesRunning)
  hvci = (P 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity').Enabled
  tpm = $tpm; secureBoot = (P 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled; bitlocker = $bl
  users = $users; update = if ($hf) { $hf.InstalledOn.ToString('o') } else { $null }
  net = $net; prof = $prof; fw = $fw; shares = $shares; wifi = $wifi
  rdp = (P 'HKLM:\System\CurrentControlSet\Control\Terminal Server').fDenyTSConnections
  ra = (P 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance').fAllowToGetHelp
  smb1Reg = (P 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters').SMB1
  smb1Drv = [bool](Get-Service mrxsmb10 -ErrorAction SilentlyContinue)
  psv2 = (P 'HKLM:\SOFTWARE\Microsoft\PowerShell\1\PowerShellEngine').PowerShellVersion
  llmnr = (P 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient').EnableMulticast
  remReg = "$((Get-Service RemoteRegistry -ErrorAction SilentlyContinue).StartType)"
  autorunU = (P 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer').NoDriveTypeAutoRun
  autorunM = (P 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer').NoDriveTypeAutoRun
  autoplay = (P 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers').DisableAutoplay
  hideExt = (P 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced').HideFileExt
  smartscreen = (P 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer').SmartScreenEnabled
  smartPolicy = (P 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System').EnableSmartScreen
}
''';

/// Reads the PC and returns every check (about 30 seconds at most).
Future<List<AuditCheck>> runAudit() async {
  final j = await psJson(_read, timeout: const Duration(seconds: 90));
  if (j is! Map) throw Exception('Could not read the security settings.');
  return buildChecks(j.cast<String, dynamic>());
}

/// Ids that Satas changed, so they can be put back.
Set<String> auditFixed() => ((Store.jsonOf('audit_fixed') as List?) ?? []).map((e) => '$e').toSet();
void _markFixed(Iterable<String> ids, bool on) {
  final s = auditFixed();
  on ? s.addAll(ids) : s.removeAll(ids);
  Store.setJson('audit_fixed', s.toList());
}

/// Fixes several checks with one admin question (and the no-admin ones directly).
Future<(bool, String)> applyFixes(List<AuditCheck> list, {bool undo = false}) async {
  final admin = [for (final c in list) if (c.admin && (undo ? c.undo : c.fix) != null) c];
  final user = [for (final c in list) if (!c.admin && (undo ? c.undo : c.fix) != null) c];
  final log = StringBuffer();
  var ok = true;
  if (user.isNotEmpty) {
    try {
      log.writeln(await runPs(user.map((c) => undo ? c.undo! : c.fix!).join('\n')));
    } catch (e) {
      ok = false;
      log.writeln('$e');
    }
  }
  if (admin.isNotEmpty) {
    final body = admin.map((c) => "Write-Output '>> ${c.title.replaceAll("'", "")}'\ntry { ${undo ? c.undo! : c.fix!} } catch { Write-Output \$_.Exception.Message }").join('\n');
    final r = await runAdmin(body);
    ok = ok && r.$1;
    log.writeln(r.$2);
    if (!r.$1) {
      if (user.isNotEmpty) _markFixed(user.map((c) => c.id), !undo);
      return (false, log.toString().trim());
    }
  }
  _markFixed(list.map((c) => c.id), !undo);
  return (ok, log.toString().trim());
}

const _lsaKey = r"'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'";
const _sysKey = r"'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'";

List<AuditCheck> buildChecks(Map<String, dynamic> d) {
  num? n(String k) => numOf(d[k]);
  final users = listOf(d['users']);
  final guest = users.where((u) => '${u['sid']}'.endsWith('-501')).firstOrNull;
  final admin = users.where((u) => '${u['sid']}'.endsWith('-500')).firstOrNull;
  final upd = DateTime.tryParse('${d['update']}');
  final updDays = upd == null ? null : DateTime.now().difference(upd).inDays;
  final tpm = '${d['tpm'] ?? ''}';
  final tpmOn = RegExp(r'TPM Present:\s*True', caseSensitive: false).hasMatch(tpm);
  final tpmVer = RegExp(r'TPM Version:\s*([\d.]+)').firstMatch(tpm)?.group(1);
  final bl = n('bitlocker'); // 1 = on, 2 = off, 3 = encrypting, 0/5 = none
  final running = (d['running'] as List? ?? []).map((e) => numOf(e)).toSet();
  final fw = listOf(d['fw']);
  final net = '${d['net'] ?? ''}';
  final lockout = RegExp(r'Lockout threshold:\s*(\S+)', caseSensitive: false).firstMatch(net)?.group(1) ?? '';
  final prof = listOf(d['prof']);
  final openWifi = [for (final w in listOf(d['wifi'])) if ('${w['auth']}'.toLowerCase() == 'open' && '${w['mode']}' == 'auto') '${w['name']}'];
  final shares = listOf(d['shares']);
  final autorunOff = n('autorunU') == 255 || n('autorunM') == 255 || n('autoplay') == 1;
  final smartOff = '${d['smartscreen']}'.toLowerCase() == 'off' || n('smartPolicy') == 0;
  final psv2 = '${d['psv2'] ?? ''}'.startsWith('2');
  final smb1 = n('smb1Reg') == 1 || d['smb1Drv'] == true;

  return [
    // ---- Antivirus ----
    AuditCheck('rt', 'Antivirus', 'Real-time virus protection', d['rt'] == true, d['rt'] == true ? 'Microsoft Defender is watching files as they open' : 'Defender is not scanning files as they open',
        'Without it, a bad file can run before anything checks it.', weight: 3, fix: r'Set-MpPreference -DisableRealtimeMonitoring $false'),
    AuditCheck('sig', 'Antivirus', 'Virus definitions up to date', (n('sigAge') ?? 99) <= 3, (n('sigAge') ?? 0) > 3650 ? 'Never downloaded' : 'Updated ${n('sigAge') ?? '?'} day(s) ago',
        'New viruses appear every day; old definitions miss them.', weight: 2, fix: r'Update-MpSignature'),
    AuditCheck('tamper', 'Antivirus', 'Tamper protection', d['tamper'] == true, d['tamper'] == true ? 'On: malware cannot switch Defender off' : 'Off: malware could switch Defender off',
        'Stops bad programs from quietly turning off your antivirus.', weight: 2, open: 'windowsdefender://threatsettings', note: 'Turn on "Tamper Protection" in Windows Security'),
    AuditCheck('pua', 'Antivirus', 'Block unwanted apps (adware, bundled junk)', n('pua') == 1, n('pua') == 1 ? 'On' : 'Off',
        'Catches installers that sneak in toolbars, miners and adware.', weight: 2, fix: r'Set-MpPreference -PUAProtection Enabled', undo: r'Set-MpPreference -PUAProtection Disabled'),
    AuditCheck('cloud', 'Antivirus', 'Cloud protection', (n('maps') ?? 0) > 0, (n('maps') ?? 0) > 0 ? 'On' : 'Off',
        'Lets Defender recognise brand-new threats within seconds.', weight: 1, fix: r'Set-MpPreference -MAPSReporting Advanced', undo: r'Set-MpPreference -MAPSReporting Disabled'),
    AuditCheck('cfa', 'Antivirus', 'Ransomware protection (protected folders)', n('cfa') == 1, n('cfa') == 1 ? 'On' : 'Off',
        'Only trusted apps may change Documents, Pictures and Desktop, so ransomware cannot encrypt them.',
        weight: 1, careful: true, note: 'Some apps may be blocked from saving; you can allow them in Windows Security', fix: r'Set-MpPreference -EnableControlledFolderAccess Enabled', undo: r'Set-MpPreference -EnableControlledFolderAccess Disabled'),
    // ---- Windows ----
    AuditCheck('update', 'Windows', 'Windows updates', updDays == null ? null : updDays <= 35, updDays == null ? 'Could not read' : 'Last update installed $updDays day(s) ago',
        'Most attacks use holes that an update already closed.', weight: 3, open: 'ms-settings:windowsupdate', note: 'Opens Windows Update'),
    AuditCheck('uac', 'Windows', 'Admin question (UAC)', n('lua') != 0, n('lua') != 0 ? 'On' : 'Off: programs get admin rights without asking',
        'Makes Windows ask before any program changes the system.', weight: 3, fix: 'Set-ItemProperty $_sysKey EnableLUA 1', careful: true, note: 'Needs a restart'),
    AuditCheck('uac_prompt', 'Windows', 'Admin question is really asked', !(n('consent') == 0) && n('secureDesk') != 0,
        n('consent') == 0 ? 'Set to "never notify": programs become admin silently' : (n('secureDesk') == 0 ? 'The question is not on the dimmed secure screen' : 'Asks on the secure screen'),
        'The dimmed screen stops other programs from clicking "Yes" for you.', weight: 2,
        fix: 'Set-ItemProperty $_sysKey ConsentPromptBehaviorAdmin 5; Set-ItemProperty $_sysKey PromptOnSecureDesktop 1'),
    AuditCheck('smartscreen', 'Windows', 'SmartScreen', !smartOff, smartOff ? 'Off' : 'On', 'Warns before you run a downloaded file that few people have used.',
        weight: 2, fix: r"Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' SmartScreenEnabled 'Warn'"),
    AuditCheck('ext', 'Windows', 'Show file extensions', n('hideExt') == 0, n('hideExt') == 0 ? 'Shown (invoice.pdf.exe is easy to spot)' : 'Hidden: "invoice.pdf.exe" looks like "invoice.pdf"',
        'A classic trick hides ".exe" at the end of a file that pretends to be a document.', weight: 2, admin: false,
        fix: r"Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' HideFileExt 0",
        undo: r"Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' HideFileExt 1", note: 'Shows after File Explorer reopens'),
    AuditCheck('autorun', 'Windows', 'AutoPlay for USB drives', autorunOff, autorunOff ? 'Off' : 'On: plugging in a drive can start things',
        'Infected USB sticks used AutoPlay to spread.', weight: 1, admin: false,
        fix: r"New-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Force | Out-Null; Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' NoDriveTypeAutoRun 255 -Type DWord; Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers' DisableAutoplay 1 -Type DWord",
        undo: r"Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' NoDriveTypeAutoRun; Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers' DisableAutoplay 0 -Type DWord"),
    AuditCheck('psv2', 'Windows', 'Old PowerShell 2.0 removed', !psv2, psv2 ? 'Installed: attackers use it to skip logging' : 'Not installed',
        'PowerShell 2 has no script logging or AMSI, so malware likes it.', weight: 2,
        fix: r'Disable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root -NoRestart | Out-Null',
        undo: r'Enable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root -NoRestart | Out-Null'),
    // ---- Passwords & accounts ----
    AuditCheck('lsa', 'Accounts', 'Password memory protection (LSA)', n('lsaPpl') == 1 || n('lsaPpl') == 2, (n('lsaPpl') ?? 0) > 0 ? 'On' : 'Off',
        'Stops tools like Mimikatz from reading passwords out of memory.', weight: 3, careful: true, note: 'Needs a restart',
        fix: 'Set-ItemProperty $_lsaKey RunAsPPL 1 -Type DWord', undo: 'Remove-ItemProperty $_lsaKey RunAsPPL'),
    AuditCheck('wdigest', 'Accounts', 'No plain-text passwords in memory (WDigest)', n('wdigest') != 1, n('wdigest') == 1 ? 'On: your password is kept readable in memory' : 'Off',
        'An old sign-in method that keeps your password readable.', weight: 3,
        fix: r"Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' UseLogonCredential 0 -Type DWord"),
    AuditCheck('guest', 'Accounts', 'Guest account off', guest == null ? null : guest['on'] != true, guest == null ? 'Not found' : (guest['on'] == true ? 'On' : 'Off'),
        'A guest account lets anyone sign in without a password.', weight: 2,
        fix: r"Get-LocalUser | Where-Object { $_.SID -like '*-501' } | Disable-LocalUser", undo: r"Get-LocalUser | Where-Object { $_.SID -like '*-501' } | Enable-LocalUser"),
    AuditCheck('admin', 'Accounts', 'Built-in Administrator account off', admin == null ? null : admin['on'] != true, admin == null ? 'Not found' : (admin['on'] == true ? 'On' : 'Off'),
        'Its name is known to every attacker, so it is the first one they try.', weight: 2,
        fix: r"Get-LocalUser | Where-Object { $_.SID -like '*-500' } | Disable-LocalUser", undo: r"Get-LocalUser | Where-Object { $_.SID -like '*-500' } | Enable-LocalUser"),
    AuditCheck('lockout', 'Accounts', 'Lock after many wrong passwords', lockout.isEmpty ? null : lockout.toLowerCase() != 'never' && lockout != '0',
        lockout.isEmpty ? 'Could not read' : (lockout.toLowerCase() == 'never' ? 'Never locks: unlimited password guesses' : 'Locks after $lockout wrong tries'),
        'Stops someone from guessing your local password again and again.', weight: 1,
        fix: 'net accounts /lockoutthreshold:10 /lockoutduration:15 /lockoutwindow:15', undo: 'net accounts /lockoutthreshold:0'),
    // ---- Network ----
    AuditCheck('fw', 'Network', 'Firewall on for every network', fw.isEmpty ? null : fw.every((p) => p['on'] == true),
        fw.isEmpty ? 'Could not read' : fw.map((p) => '${p['name']}: ${p['on'] == true ? 'on' : 'OFF'}').join(' • '),
        'The firewall blocks other devices from reaching programs on this PC.', weight: 3, fix: r'Set-NetFirewallProfile -All -Enabled True'),
    AuditCheck('smb1', 'Network', 'Old file sharing (SMBv1) off', !smb1, smb1 ? 'On: the hole WannaCry used' : 'Off',
        'SMBv1 is 30 years old and was used by WannaCry ransomware.', weight: 3,
        fix: r"Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart | Out-Null; Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' SMB1 0 -Type DWord",
        undo: r'Enable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart | Out-Null', note: 'Finishes after a restart'),
    AuditCheck('rdp', 'Network', 'Remote Desktop off', n('rdp') != 0, n('rdp') == 0 ? 'On: others can try to sign in remotely' : 'Off',
        'Open Remote Desktop is a top way in for ransomware gangs.', weight: 3,
        fix: r"Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 1",
        undo: r"Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0"),
    AuditCheck('ra', 'Network', 'Remote Assistance off', n('ra') != 1, n('ra') == 1 ? 'On' : 'Off', 'Scammers ask you to open it so they can control your PC.', weight: 1,
        fix: r"Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance' fAllowToGetHelp 0",
        undo: r"Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance' fAllowToGetHelp 1"),
    AuditCheck('llmnr', 'Network', 'Name guessing on the network (LLMNR) off', n('llmnr') == 0, n('llmnr') == 0 ? 'Off' : 'On: tools like Responder can steal password hashes on public Wi-Fi',
        'When a name is mistyped, Windows asks the whole network; a fake answer can capture your sign-in hash.', weight: 2,
        fix: r"New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Force | Out-Null; Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' EnableMulticast 0 -Type DWord",
        undo: r"Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' EnableMulticast"),
    AuditCheck('remreg', 'Network', 'Remote Registry off', '${d['remReg']}' == 'Disabled' || '${d['remReg']}'.isEmpty, 'Start type: ${d['remReg'] ?? '?'}',
        'Lets other computers read and change your registry.', weight: 1,
        fix: r'Stop-Service RemoteRegistry -Force; Set-Service RemoteRegistry -StartupType Disabled', undo: r'Set-Service RemoteRegistry -StartupType Manual'),
    AuditCheck('wifi_open', 'Network', 'No open Wi-Fi joins by itself', openWifi.isEmpty, openWifi.isEmpty ? 'No saved open network auto-connects' : 'Auto-joins: ${openWifi.join(', ')}',
        'A fake hotspot with the same name can pull this PC in without asking.', weight: 2, admin: false,
        fix: openWifi.isEmpty ? null : openWifi.map((w) => 'netsh wlan set profileparameter name="${w.replaceAll('"', '')}" connectionmode=manual').join('; '),
        undo: openWifi.isEmpty ? null : openWifi.map((w) => 'netsh wlan set profileparameter name="${w.replaceAll('"', '')}" connectionmode=auto').join('; ')),
    for (final p in prof)
      AuditCheck('netcat_${p['idx']}', 'Network', 'Network type: ${p['name']}', null,
          '${p['cat']}${p['cat'] == 'Private' ? ': other devices here can find this PC' : ': this PC is hidden from other devices'}',
          'Choose Public on campus, café or hotel Wi-Fi; Private only at home.', weight: 1,
          fix: p['cat'] == 'Private' ? 'Set-NetConnectionProfile -InterfaceIndex ${p['idx']} -NetworkCategory Public' : null,
          undo: 'Set-NetConnectionProfile -InterfaceIndex ${p['idx']} -NetworkCategory Private', note: 'Make it Public'),
    if (shares.isNotEmpty)
      AuditCheck('shares', 'Network', 'Shared folders', null, shares.map((s) => '${s['name']} (${s['path']})').join(' • '),
          'Anyone on the same network who has a password for this PC can open these.', weight: 1),
    // ---- Hardware ----
    AuditCheck('hvci', 'Hardware', 'Memory integrity (Core isolation)', running.contains(2) || n('hvci') == 1, running.contains(2) ? 'Running' : (n('hvci') == 1 ? 'On (after restart)' : 'Off'),
        'Stops bad drivers from getting into the heart of Windows.', weight: 2, careful: true, note: 'Restart needed; very old drivers may stop working',
        fix: r"New-Item 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Force | Out-Null; Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' Enabled 1 -Type DWord",
        undo: r"Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' Enabled 0 -Type DWord"),
    AuditCheck('cg', 'Hardware', 'Credential Guard', running.contains(1), running.contains(1) ? 'Running' : 'Not running (needs Pro/Enterprise and VBS)',
        'Keeps sign-in secrets in a sealed part of memory.', weight: 1),
    AuditCheck('secureboot', 'Hardware', 'Secure Boot', d['secureBoot'] == null ? null : n('secureBoot') == 1, n('secureBoot') == 1 ? 'On' : 'Off',
        'Stops bootkits that load before Windows. Changed in the BIOS.', weight: 2),
    AuditCheck('tpm', 'Hardware', 'Security chip (TPM)', tpm.isEmpty ? null : tpmOn, tpmOn ? 'TPM ${tpmVer ?? ''} present' : 'Not found', 'Stores encryption keys in hardware.', weight: 1),
    AuditCheck('bitlocker', 'Hardware', 'Drive encryption (BitLocker) on C:', bl == null || bl == 0 ? null : bl == 1 || bl == 3,
        bl == 1 ? 'On' : (bl == 3 ? 'Encrypting…' : (bl == 2 ? 'Off: if the laptop is stolen, files can be read' : 'Not available on this edition')),
        'If the laptop is lost, nobody can read the drive without your sign-in.', weight: 2, open: 'ms-settings:deviceencryption', note: 'Opens Device encryption'),
  ];
}
