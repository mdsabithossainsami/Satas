import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'ps.dart';

/// Is this Windows activated? Asking Windows' licence service directly takes no time (through PowerShell: 40 seconds).
String windowsActivated() {
  final app = calloc<Uint8>(16), state = calloc<Uint32>();
  try {
    app.asTypedList(16).setAll(0, const [0x34, 0x27, 0xc9, 0x55, 0x82, 0xd6, 0x71, 0x4d, 0x98, 0x3e, 0xd6, 0xec, 0x3f, 0x16, 0x05, 0x9f]); // Windows
    final f = DynamicLibrary.open('slwga.dll')
        .lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint32>, Pointer), int Function(Pointer<Uint8>, Pointer<Uint32>, Pointer)>('SLIsGenuineLocal');
    return f(app, state, nullptr) != 0 ? '' : (state.value == 0 ? 'Yes' : 'No');
  } catch (_) {
    return '';
  } finally {
    calloc.free(app);
    calloc.free(state);
  }
}

/// Everything about this PC in one read (no admin needed).
Future<Map<String, dynamic>> pcDetails() async {
  const ps = r'''
function G($c, $ns = 'root\cimv2') { Get-CimInstance -ClassName $c -Namespace $ns -ErrorAction SilentlyContinue }
$cs = G Win32_ComputerSystem; $os = G Win32_OperatingSystem; $bios = G Win32_BIOS; $bb = G Win32_BaseBoard; $cpu = @(G Win32_Processor)[0]
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$gpuMem = @{}; Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
  $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue; if ($p.DriverDesc -and $p.'HardwareInformation.qwMemorySize') { $gpuMem[$p.DriverDesc] = [double]$p.'HardwareInformation.qwMemorySize' } }
$ff = @{ 8 = 'DIMM'; 12 = 'SODIMM' }
$mt = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
$mon = @(G WmiMonitorID 'root\wmi' | ForEach-Object { [pscustomobject]@{ name = (($_.UserFriendlyName | Where-Object { $_ }) | ForEach-Object { [char]$_ }) -join ''; maker = (($_.ManufacturerName | Where-Object { $_ }) | ForEach-Object { [char]$_ }) -join ''; year = $_.YearOfManufacture } })
$dg = G Win32_DeviceGuard 'root\Microsoft\Windows\DeviceGuard'
$mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
$pnp = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue)
$out = [pscustomobject]@{
  system = [pscustomobject]@{ name = $env:COMPUTERNAME; maker = $cs.Manufacturer; model = $cs.Model; family = $cs.SystemFamily; type = @('Unknown','Desktop','Laptop','Workstation','Server','Server','Appliance','Server','Tablet')[[int]$cs.PCSystemType]
    board = "$($bb.Manufacturer) $($bb.Product)"; bios = "$($bios.Manufacturer) $($bios.SMBIOSBIOSVersion)"; biosDate = if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('yyyy-MM-dd') } else { '' }
    firmware = $env:firmware_type; user = $env:USERNAME }
  windows = [pscustomobject]@{ name = $os.Caption; version = $cv.DisplayVersion; build = "$($cv.CurrentBuild).$($cv.UBR)"; arch = $os.OSArchitecture; installed = $os.InstallDate.ToString('yyyy-MM-dd'); boot = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm'); lang = (Get-Culture).DisplayName; tz = (Get-TimeZone).DisplayName }
  cpu = [pscustomobject]@{ name = $cpu.Name.Trim(); maker = $cpu.Manufacturer; cores = $cpu.NumberOfCores; threads = $cpu.NumberOfLogicalProcessors; mhz = $cpu.MaxClockSpeed; l2 = $cpu.L2CacheSize; l3 = $cpu.L3CacheSize; socket = $cpu.SocketDesignation; virt = $cpu.VirtualizationFirmwareEnabled; id = $cpu.Caption }
  gpus = @(G Win32_VideoController | ForEach-Object { [pscustomobject]@{ name = $_.Name; driver = $_.DriverVersion; date = if ($_.DriverDate) { $_.DriverDate.ToString('yyyy-MM-dd') } else { '' }; mem = if ($gpuMem[$_.Name]) { $gpuMem[$_.Name] } else { [double]$_.AdapterRAM }; res = "$($_.CurrentHorizontalResolution) x $($_.CurrentVerticalResolution)"; hz = $_.CurrentRefreshRate } })
  ram = @(G Win32_PhysicalMemory | ForEach-Object { [pscustomobject]@{ slot = $_.DeviceLocator; size = [double]$_.Capacity; speed = $_.Speed; run = $_.ConfiguredClockSpeed; maker = $_.Manufacturer; part = "$($_.PartNumber)".Trim(); form = $ff[[int]$_.FormFactor]; type = $mt[[int]$_.SMBIOSMemoryType] } })
  ramSlots = (G Win32_PhysicalMemoryArray | Measure-Object -Property MemoryDevices -Sum).Sum
  ramMax = (G Win32_PhysicalMemoryArray | Measure-Object -Property MaxCapacityEx -Sum).Sum
  disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ name = $_.FriendlyName; size = [double]$_.Size; bus = "$($_.BusType)"; media = "$($_.MediaType)" } })
  monitors = $mon
  audio = @(G Win32_SoundDevice | ForEach-Object { $_.Name })
  nics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ name = $_.Name; desc = $_.InterfaceDescription; mac = $_.MacAddress; speed = $_.LinkSpeed; status = "$($_.Status)" } })
  usb = @($pnp | Where-Object { $_.InstanceId -like 'USB\*' -and $_.Class -notin 'USB','HIDClass','USBDevice' -and $_.FriendlyName } | Select-Object -ExpandProperty FriendlyName -Unique)
  bt = @(Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -and ($_.InstanceId -like 'BTHENUM\DEV_*' -or $_.InstanceId -like 'BTHLE\DEV_*') } | ForEach-Object { [pscustomobject]@{ name = $_.FriendlyName; on = $_.Status -eq 'OK' } })
  cams = @($pnp | Where-Object { $_.Class -in 'Camera','Image' } | Select-Object -ExpandProperty FriendlyName)
  problems = @($pnp | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' -and $_.FriendlyName } | ForEach-Object { [pscustomobject]@{ name = $_.FriendlyName; status = "$($_.Status)"; cls = $_.Class } })
  more = [pscustomobject]@{
    serial = $bios.SerialNumber; sku = $cs.SystemSKUNumber
    pageFile = [double](G Win32_PageFileUsage | Measure-Object -Property AllocatedBaseSize -Sum).Sum * 1MB
    pageUsed = [double](G Win32_PageFileUsage | Measure-Object -Property CurrentUsage -Sum).Sum * 1MB
    plan = ((powercfg /getactivescheme) -replace '^.*\((.*)\).*$', '$1')
    updates = @(Get-HotFix -ErrorAction SilentlyContinue | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 5 | ForEach-Object { [pscustomobject]@{ id = $_.HotFixID; d = $_.InstalledOn.ToString('yyyy-MM-dd'); what = $_.Description } })
    tpm = (@($pnp | Where-Object Class -eq 'SecurityDevices' | ForEach-Object FriendlyName) -join ', ')
    secureBoot = switch ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction SilentlyContinue).UEFISecureBootEnabled) { 1 { 'On' } 0 { 'OFF' } default { '' } }
    volumes = @(G Win32_LogicalDisk | Where-Object { $_.Size } | ForEach-Object { [pscustomobject]@{ l = $_.DeviceID.TrimEnd(':'); n = $_.VolumeName; fs = $_.FileSystem; size = [double]$_.Size; free = [double]$_.FreeSpace } })
    ps = "$($PSVersionTable.PSVersion)"; net = "$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue).Version)"
  }
  security = [pscustomobject]@{
    vbs = @('Off','On, not running','Running')[[int]$dg.VirtualizationBasedSecurityStatus]
    defender = if ($mp) { if ($mp.RealTimeProtectionEnabled) { 'On' } else { 'Real-time protection off' } } else { 'Not available' }
    sigs = if ($mp) { $mp.AntivirusSignatureLastUpdated.ToString('yyyy-MM-dd') } else { '' }
    firewall = (@(Get-NetFirewallProfile -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) $(if ($_.Enabled) { 'on' } else { 'OFF' })" }) -join ', ')
    uac = if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA -eq 1) { 'On' } else { 'OFF' }
  }
}
''';
  final j = await psJson(ps, timeout: const Duration(seconds: 90));
  if (j is! Map) return {};
  if (j['more'] is Map) (j['more'] as Map)['active'] = windowsActivated();
  return j.cast<String, dynamic>();
}

