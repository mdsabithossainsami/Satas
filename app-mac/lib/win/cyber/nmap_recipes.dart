/// Ready-made Nmap commands, grouped, each with what it does and what you learn from it.
/// target: 'net' = a whole range like 192.168.0.0/24, 'host' = one device, 'site' = a website you own.
class NmapRecipe {
  final String group, name, what, learn, target;
  final List<String> args;
  final bool admin, slow;
  const NmapRecipe(this.group, this.name, this.args, this.what, this.learn, {this.target = 'host', this.admin = false, this.slow = false});
}

const nmapGroups = ['Find devices', 'Open ports', 'Versions & OS', 'Safe scripts', 'Windows & files', 'Web & HTTPS', 'Smart home & IoT', 'Firewall & stealth', 'Speed & output'];

const nmapRecipes = <NmapRecipe>[
  // ---------------------------------------------------------------- find devices
  NmapRecipe('Find devices', 'Who is online (ARP)', ['-sn', '-T4'], 'Asks every address on the Wi-Fi "are you there?" with ARP, the most reliable way on a home network.',
      'List of devices with their IP, MAC and maker. Unknown makers or new MACs deserve a look.', target: 'net'),
  NmapRecipe('Find devices', 'Who is online + names', ['-sn', '-T4', '-R'], 'Same as above but also asks DNS for each device\'s name.',
      'Device names your router hands out (e.g. "Galaxy-S24", "LAPTOP-ABC").', target: 'net'),
  NmapRecipe('Find devices', 'Only list the addresses', ['-sL', '-n'], 'Does not send anything to the devices; just expands the range into a list.',
      'Check what a range like /24 or /22 actually covers before you scan.', target: 'net'),
  NmapRecipe('Find devices', 'Find devices that ignore ping', ['-Pn', '-T4', '-F'], 'Skips the "are you there?" step and checks ports on every address. Finds devices that hide from ping.',
      'Hidden devices (cameras, firewalled PCs) show up if any common port is open.', target: 'net', slow: true),
  NmapRecipe('Find devices', 'ICMP + TCP discovery', ['-sn', '-PE', '-PS22,80,443,3389', '-PA80'], 'Uses several kinds of "hello" (ping, TCP SYN to 22/80/443/3389, TCP ACK) to find devices.',
      'Works across routers / VPNs where ARP does not reach.', target: 'net', admin: true),
  NmapRecipe('Find devices', 'IPv6 neighbours', ['-6', '-sn', 'ff02::1%WiFi'], 'Finds devices that answer on IPv6 (link-local). Replace the target if your adapter is not called WiFi.',
      'Some phones and IoT gadgets only show up clearly on IPv6.', target: 'net', admin: true),
  NmapRecipe('Find devices', 'Trace route to a device', ['-sn', '--traceroute'], 'Shows each router hop between you and the target.',
      'Where traffic leaves your network and how many hops away a server is.', admin: true),

  // ---------------------------------------------------------------- ports
  NmapRecipe('Open ports', 'Fast: top 100 ports', ['-T4', '-F', '--open'], 'Checks the 100 most common ports and shows only the open ones.',
      'Quick picture of what services each device offers.', target: 'net'),
  NmapRecipe('Open ports', 'Default: top 1000 ports', ['-T4', '--open'], 'Nmap\'s normal scan of the 1000 most common TCP ports.',
      'The standard view of a device\'s open doors.'),
  NmapRecipe('Open ports', 'Every TCP port (1-65535)', ['-T4', '-p-', '--open'], 'Checks all 65,535 TCP ports on one device. Takes a few minutes.',
      'Finds services hiding on unusual ports (admin panels, backdoors).', slow: true),
  NmapRecipe('Open ports', 'Top UDP ports', ['-sU', '--top-ports', '50', '--open'], 'UDP services: DNS 53, DHCP 67, SNMP 161, UPnP 1900, mDNS 5353…',
      'UDP is often forgotten; open SNMP or UPnP can leak a lot.', admin: true, slow: true),
  NmapRecipe('Open ports', 'SYN (half-open) scan', ['-sS', '-T4', '--open'], 'Sends only the first step of a TCP handshake. Faster and the classic "stealth" scan.',
      'Same open-port list, with fewer log entries on the target.', admin: true),
  NmapRecipe('Open ports', 'Specific ports', ['-p', '21,22,23,80,443,445,3389,8080', '--open'], 'Only the ports you list (edit them in "My own options").',
      'Fast yes/no for the services you care about.'),
  NmapRecipe('Open ports', 'Dangerous-if-open ports', ['-p', '21,23,135,139,445,1433,2375,3306,3389,5555,5900,6379,9200,11211,27017', '--open'],
      'FTP, Telnet, SMB, databases, Docker, ADB, VNC, Redis, Elasticsearch, Memcached, MongoDB.', 'Any of these open on a home device is worth fixing.', target: 'net'),

  // ---------------------------------------------------------------- versions & OS
  NmapRecipe('Versions & OS', 'Service versions', ['-sV', '-T4', '--open'], 'Talks to each open port to learn the exact software and version.',
      'Old versions = known bugs. Compare with the "Known exploited bugs" list.'),
  NmapRecipe('Versions & OS', 'Deep version check', ['-sV', '--version-intensity', '9', '--open'], 'Tries every probe Nmap has to identify stubborn services.',
      'Names for services that a normal -sV shows as "unknown".', slow: true),
  NmapRecipe('Versions & OS', 'Guess the operating system', ['-O', '--osscan-guess'], 'Reads tiny details of the network replies to guess Windows/Linux/Android/router firmware.',
      'What a mystery device really is.', admin: true),
  NmapRecipe('Versions & OS', 'Aggressive: everything', ['-A', '-T4'], 'OS guess + versions + default scripts + traceroute in one go.',
      'The most complete picture of one device.', admin: true, slow: true),

  // ---------------------------------------------------------------- safe scripts
  NmapRecipe('Safe scripts', 'Default scripts', ['-sC', '-sV'], 'Runs Nmap\'s default, safe scripts on each open port.',
      'Titles of web pages, SSH keys, SMB info, certificate details and more.'),
  NmapRecipe('Safe scripts', 'Known weak spots (vuln + safe)', ['-sV', '--script', 'vuln and safe'], 'Checks for well-known vulnerabilities using only non-intrusive scripts.',
      'Named CVEs the device may have, with links.', slow: true),
  NmapRecipe('Safe scripts', 'Discovery scripts', ['--script', 'discovery and safe', '-sV'], 'Asks services to describe themselves (shares, users, network info).',
      'What a stranger on your Wi-Fi could learn without a password.', slow: true),
  NmapRecipe('Safe scripts', 'Broadcast discovery', ['--script', 'broadcast-dhcp-discover,broadcast-upnp-info,broadcast-dns-service-discovery,broadcast-netbios-master-browser'],
      'Listens to and asks the whole network via broadcast (DHCP, UPnP, mDNS/Bonjour, NetBIOS).', 'Rogue DHCP servers, chatty smart devices, printers, Chromecasts.', target: 'none', admin: true),
  NmapRecipe('Safe scripts', 'Rogue DHCP server check', ['--script', 'broadcast-dhcp-discover'], 'Asks who hands out addresses on this network. Should be only your router.',
      'A second DHCP server = someone may be redirecting your traffic.', target: 'none', admin: true),
  NmapRecipe('Safe scripts', 'Default login check (safe)', ['--script', 'http-default-accounts', '-p', '80,443,8080,8443'], 'Tries the factory username/password on web admin pages it recognises.',
      'Routers/cameras still using admin/admin. Only on your own devices!'),

  // ---------------------------------------------------------------- windows & files
  NmapRecipe('Windows & files', 'SMB (file sharing) info', ['-p', '139,445', '--script', 'smb-os-discovery,smb-protocols,smb2-security-mode'], 'Windows file-sharing details: OS, SMB versions, signing.',
      'SMBv1 still on, or signing not required = easy target.'),
  NmapRecipe('Windows & files', 'Shared folders', ['-p', '445', '--script', 'smb-enum-shares'], 'Lists shared folders that can be seen without a password.',
      'Folders you did not mean to share.'),
  NmapRecipe('Windows & files', 'EternalBlue (MS17-010) check', ['-p', '445', '--script', 'smb-vuln-ms17-010'], 'Checks for the bug WannaCry used.',
      'If VULNERABLE, update that PC now.'),
  NmapRecipe('Windows & files', 'Remote Desktop info', ['-p', '3389', '--script', 'rdp-enum-encryption,rdp-ntlm-info'], 'Remote Desktop security level and computer/domain name.',
      'Whether RDP is open and how well it is protected.'),
  NmapRecipe('Windows & files', 'NetBIOS names', ['-sU', '-p', '137', '--script', 'nbstat'], 'Asks Windows devices for their NetBIOS name and workgroup.',
      'Real computer names behind IP addresses.', target: 'net', admin: true),
  NmapRecipe('Windows & files', 'FTP anonymous login', ['-p', '21', '--script', 'ftp-anon'], 'Checks if an FTP server lets anyone in without a password.',
      'Open FTP on NAS or routers.'),

  // ---------------------------------------------------------------- web & https
  NmapRecipe('Web & HTTPS', 'Web page titles', ['-p', '80,443,8000,8080,8443,8888', '--script', 'http-title', '--open'], 'Reads the title of every web page on common web ports.',
      'Finds hidden admin panels (router, camera, printer, NAS).', target: 'net'),
  NmapRecipe('Web & HTTPS', 'HTTPS ciphers grade', ['-p', '443', '--script', 'ssl-enum-ciphers'], 'Lists every TLS version and cipher the server accepts, graded A-F.',
      'Old TLS 1.0/1.1 or weak ciphers.', target: 'site'),
  NmapRecipe('Web & HTTPS', 'Certificate details', ['-p', '443', '--script', 'ssl-cert'], 'Who issued the certificate, for which names, and when it expires.',
      'Expired or self-signed certificates.', target: 'site'),
  NmapRecipe('Web & HTTPS', 'Security headers', ['-p', '80,443', '--script', 'http-security-headers'], 'Checks HSTS, CSP, X-Frame-Options and friends.',
      'Missing browser protections.', target: 'site'),
  NmapRecipe('Web & HTTPS', 'Allowed HTTP methods', ['-p', '80,443', '--script', 'http-methods'], 'Asks which HTTP methods are allowed (PUT/DELETE/TRACE are risky).',
      'Servers that accept uploads or TRACE.', target: 'site'),
  NmapRecipe('Web & HTTPS', 'Heartbleed check', ['-p', '443', '--script', 'ssl-heartbleed'], 'Checks for the famous OpenSSL memory-leak bug.',
      'Old devices (NAS, routers) still vulnerable.'),

  // ---------------------------------------------------------------- iot
  NmapRecipe('Smart home & IoT', 'UPnP devices', ['-sU', '-p', '1900', '--script', 'upnp-info'], 'Asks smart TVs, routers, consoles to describe themselves via UPnP.',
      'Model names and firmware; UPnP on the router can open ports by itself.', target: 'net', admin: true),
  NmapRecipe('Smart home & IoT', 'mDNS / Bonjour services', ['-sU', '-p', '5353', '--script', 'dns-service-discovery'], 'Lists services devices announce (AirPlay, Chromecast, printers).',
      'What each smart device offers on the network.', target: 'net', admin: true),
  NmapRecipe('Smart home & IoT', 'Cameras (RTSP)', ['-p', '554,8554', '--script', 'rtsp-methods', '--open'], 'Finds IP cameras streaming video over RTSP.',
      'Cameras that might stream without a password.', target: 'net'),
  NmapRecipe('Smart home & IoT', 'Android debug (ADB) open', ['-p', '5555', '--open'], 'Finds Android TVs/phones with network debugging on.',
      'ADB open = full control over that device for anyone on the Wi-Fi.', target: 'net'),
  NmapRecipe('Smart home & IoT', 'SNMP info', ['-sU', '-p', '161', '--script', 'snmp-info,snmp-sysdescr'], 'Reads router/printer details over SNMP with the default "public" password.',
      'Devices leaking configuration via SNMP.', target: 'net', admin: true),
  NmapRecipe('Smart home & IoT', 'Router check', ['-sV', '-p', '22,23,53,80,443,1900,7547,8080,8443', '--script', 'http-title,upnp-info'], 'Common router services, including TR-069 (7547) used by ISPs.',
      'Remote admin or old firmware on your router.'),

  // ---------------------------------------------------------------- firewall & stealth
  NmapRecipe('Firewall & stealth', 'Firewall map (ACK scan)', ['-sA', '-T4'], 'Sends ACK packets to see which ports a firewall filters, not which are open.',
      'Whether a device has a firewall and how it is set.', admin: true),
  NmapRecipe('Firewall & stealth', 'Slow and quiet', ['-sS', '-T2', '--max-retries', '1'], 'Spreads the scan out over time to avoid alarms.',
      'Test whether your own IDS/router notices slow scans.', admin: true, slow: true),
  NmapRecipe('Firewall & stealth', 'Fragmented packets', ['-sS', '-f'], 'Splits probes into tiny pieces, an old trick to slip past simple filters.',
      'Whether your firewall reassembles packets properly.', admin: true),
  NmapRecipe('Firewall & stealth', 'Decoys', ['-sS', '-D', 'RND:5'], 'Hides your scan among 5 random fake source addresses.',
      'How hard it is for a target to tell who scanned it.', admin: true),
  NmapRecipe('Firewall & stealth', 'Source port 53', ['-sS', '--source-port', '53'], 'Pretends the probes come from DNS; badly configured firewalls let that through.',
      'Firewall rules that trust "DNS" traffic.', admin: true),
  NmapRecipe('Firewall & stealth', 'NULL / FIN / Xmas scans', ['-sF'], 'Sends odd TCP flags (FIN). Change -sF to -sN or -sX for the others.',
      'Old firewalls that only watch for SYN packets.', admin: true),

  // ---------------------------------------------------------------- speed & output
  NmapRecipe('Speed & output', 'Very fast (T5)', ['-T5', '-F', '--open'], 'Maximum speed. May miss ports on slow Wi-Fi.', 'Quick check when time matters.', target: 'net'),
  NmapRecipe('Speed & output', 'Gentle (T2)', ['-T2', '-F'], 'Slow and polite; good on weak devices that crash under load.', 'Safe scanning of old IoT gadgets.'),
  NmapRecipe('Speed & output', 'Show why (reason)', ['-T4', '-F', '--reason'], 'Explains why each port is open/closed/filtered (e.g. "syn-ack", "reset").',
      'Learn how Nmap decides port states.'),
  NmapRecipe('Speed & output', 'Packet trace', ['-F', '--packet-trace', '-n'], 'Prints every packet Nmap sends and receives.', 'See exactly what a scan looks like on the wire (great for learning).',
      admin: true),
  NmapRecipe('Speed & output', 'Verbose + timing stats', ['-v', '-T4', '-F', '--stats-every', '5s'], 'More detail and a progress line every 5 seconds.', 'Progress of long scans.'),
];

/// Splits "a b 'c d'" / "a \"c d\"" into arguments, keeping quoted parts together.
List<String> splitArgs(String s) {
  final out = <String>[];
  final b = StringBuffer();
  String? q;
  for (final ch in s.split('')) {
    if (q != null) {
      if (ch == q) {
        q = null;
      } else {
        b.write(ch);
      }
    } else if (ch == '"' || ch == "'") {
      q = ch;
    } else if (ch.trim().isEmpty) {
      if (b.isNotEmpty) out.add(b.toString());
      b.clear();
    } else {
      b.write(ch);
    }
  }
  if (b.isNotEmpty) out.add(b.toString());
  return out;
}

String joinArgs(List<String> a) => a.map((x) => x.contains(' ') ? '"$x"' : x).join(' ');
