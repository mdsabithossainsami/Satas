package com.satas.phone

import android.annotation.SuppressLint
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.wifi.ScanResult
import android.net.wifi.WifiManager
import android.os.Build
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Wi-Fi details, nearby networks, devices on the LAN, Bluetooth and USB status. */
object NetInfo {

    private fun wifiLink(ctx: Context): Pair<LinkProperties?, NetworkCapabilities?> {
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        @Suppress("DEPRECATION")
        for (n in cm.allNetworks) {
            val c = cm.getNetworkCapabilities(n) ?: continue
            if (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return cm.getLinkProperties(n) to c
        }
        return null to null
    }

    private fun standardName(s: Int): String = when (s) {
        1 -> "Wi-Fi 1/2/3 (legacy)"
        4 -> "Wi-Fi 4 (802.11n)"
        5 -> "Wi-Fi 5 (802.11ac)"
        6 -> "Wi-Fi 6 (802.11ax)"
        7 -> "WiGig (802.11ad)"
        8 -> "Wi-Fi 7 (802.11be)"
        else -> "Unknown"
    }

    fun band(freq: Int): String = when {
        freq in 2400..2500 -> "2.4 GHz"
        freq in 4900..5900 -> "5 GHz"
        freq in 5925..7125 -> "6 GHz"
        freq > 50000 -> "60 GHz"
        else -> "$freq MHz"
    }

    fun channel(freq: Int): Int = when {
        freq == 2484 -> 14
        freq in 2412..2472 -> (freq - 2407) / 5
        freq in 5000..5900 -> (freq - 5000) / 5
        freq in 5955..7115 -> (freq - 5950) / 5
        else -> 0
    }

    fun ipv4(ctx: Context): Triple<String?, Int, String?> {
        val (lp, _) = wifiLink(ctx)
        val la = lp?.linkAddresses?.firstOrNull { it.address is Inet4Address }
        val gw = lp?.routes?.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }?.gateway?.hostAddress
        return Triple(la?.address?.hostAddress, la?.prefixLength ?: 24, gw)
    }

    @SuppressLint("MissingPermission")
    fun wifiInfo(ctx: Context): Map<String, Any?> {
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val (lp, caps) = wifiLink(ctx)
        @Suppress("DEPRECATION")
        val info = wm.connectionInfo
        val (ip, prefix, gw) = ipv4(ctx)
        val active = cm.getNetworkCapabilities(cm.activeNetwork)
        val activeType = when {
            active == null -> "Offline"
            active.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "VPN"
            active.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
            active.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "Mobile data"
            active.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "Ethernet"
            else -> "Other"
        }
        // Samsung shows its hotspot (swlan0) as a Wi-Fi network even while Wi-Fi itself is off
        val connected = lp != null && wm.isWifiEnabled
        var ssid = info?.ssid?.trim('"')
        if (ssid == "<unknown ssid>") ssid = null
        val freq = info?.frequency ?: 0
        val security = if (Build.VERSION.SDK_INT >= 31) when (info?.currentSecurityType) {
            0 -> "Open"; 1 -> "WEP"; 2 -> "WPA2/WPA3 Personal"; 3 -> "WPA2/WPA3 Enterprise"
            4 -> "WPA3 Personal (SAE)"; 5 -> "WPA3 Enterprise"; 6 -> "WPA3 Enterprise 192-bit"
            7 -> "Enhanced Open (OWE)"; 8 -> "WAPI"; 9 -> "WAPI cert"
            else -> null
        } else null
        return mapOf(
            "enabled" to wm.isWifiEnabled,
            "connected" to connected,
            "hotspot" to (lp != null && !wm.isWifiEnabled),
            "activeType" to activeType,
            "ssid" to ssid,
            "bssid" to info?.bssid?.takeIf { it != "02:00:00:00:00:00" },
            "rssi" to info?.rssi,
            "linkMbps" to info?.linkSpeed,
            "txMbps" to if (Build.VERSION.SDK_INT >= 29) info?.txLinkSpeedMbps else null,
            "rxMbps" to if (Build.VERSION.SDK_INT >= 29) info?.rxLinkSpeedMbps else null,
            "frequency" to freq,
            "band" to if (freq > 0) band(freq) else null,
            "channel" to if (freq > 0) channel(freq) else null,
            "standard" to if (Build.VERSION.SDK_INT >= 30 && info != null) standardName(info.wifiStandard) else null,
            "security" to security,
            "ip" to ip,
            "prefix" to prefix,
            "gateway" to gw,
            "dns" to (lp?.dnsServers?.mapNotNull { it.hostAddress } ?: emptyList<String>()),
            "validated" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true),
            "downKbps" to caps?.linkDownstreamBandwidthKbps,
            "upKbps" to caps?.linkUpstreamBandwidthKbps,
            "interface" to lp?.interfaceName,
            "vpn" to vpnOn(ctx),
            "ipv6" to (lp?.linkAddresses?.map { it.address }?.filter { it is java.net.Inet6Address && !it.isLinkLocalAddress }
                ?.mapNotNull { it.hostAddress?.substringBefore('%') } ?: emptyList<String>()),
            "mac" to macAddress(info, lp?.interfaceName),
        )
    }

    /** The MAC address the router sees. Android hides it from apps on most phones; null when hidden. */
    private fun macAddress(info: android.net.wifi.WifiInfo?, iface: String?): String? {
        @Suppress("DEPRECATION")
        val m = info?.macAddress
        if (m != null && m != "02:00:00:00:00:00") return m.uppercase()
        return try {
            val hw = java.net.NetworkInterface.getByName(iface ?: "wlan0")?.hardwareAddress ?: return null
            hw.joinToString(":") { "%02X".format(it) }
        } catch (_: Exception) {
            null
        }
    }

    fun vpnOn(ctx: Context): Boolean {
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        @Suppress("DEPRECATION")
        return cm.allNetworks.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true }
    }

    private fun securityOf(caps: String): String = when {
        caps.contains("SAE") && caps.contains("PSK") -> "WPA2/WPA3"
        caps.contains("SAE") -> "WPA3"
        caps.contains("EAP") -> "Enterprise"
        caps.contains("WPA2") || caps.contains("RSN") -> "WPA2"
        caps.contains("WPA") -> "WPA"
        caps.contains("WEP") -> "WEP"
        caps.contains("OWE") -> "Enhanced Open"
        else -> "Open"
    }

    @SuppressLint("MissingPermission")
    fun scan(ctx: Context, trigger: Boolean): List<Map<String, Any?>> {
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        if (trigger) {
            @Suppress("DEPRECATION")
            try { wm.startScan() } catch (_: Exception) {}
        }
        @Suppress("DEPRECATION")
        val current = wm.connectionInfo?.bssid
        val results: List<ScanResult> = try { wm.scanResults ?: emptyList() } catch (_: SecurityException) { emptyList() }
        return results.sortedByDescending { it.level }.map { r ->
            @Suppress("DEPRECATION")
            val ssid = r.SSID
            mapOf(
                "ssid" to (if (ssid.isNullOrBlank()) "(hidden network)" else ssid),
                "bssid" to r.BSSID,
                "level" to r.level,
                "frequency" to r.frequency,
                "band" to band(r.frequency),
                "channel" to channel(r.frequency),
                "security" to securityOf(r.capabilities ?: ""),
                "standard" to if (Build.VERSION.SDK_INT >= 30) standardName(r.wifiStandard) else null,
                "width" to when (r.channelWidth) {
                    0 -> 20; 1 -> 40; 2 -> 80; 3 -> 160; 4 -> 80; 5 -> 320; else -> 0
                },
                "connected" to (r.BSSID == current),
            )
        }
    }

    // ---------- Devices on the same Wi-Fi ----------

    /**
     * Is anything at [ip]? One TCP connect tells us three ways:
     *  - connected / "refused"  -> a device answered (we also get its response time)
     *  - "No route to host"     -> nobody answered the Wi-Fi ARP request: empty address
     *  - still silent after 4 s -> a device exists (ARP worked) but its firewall drops everything,
     *                              e.g. a Windows PC on a "Public" network
     */
    private fun probe(ip: String, timeoutMs: Int = 4000): Triple<Boolean, Long, Boolean> {
        val t0 = System.nanoTime()
        val s = Socket()
        return try {
            s.connect(InetSocketAddress(ip, 7), timeoutMs)
            Triple(true, (System.nanoTime() - t0) / 1_000_000, false)
        } catch (_: java.net.SocketTimeoutException) {
            Triple(true, 0L, true)
        } catch (e: Exception) {
            val m = e.message ?: ""
            when {
                m.contains("refused", true) -> Triple(true, (System.nanoTime() - t0) / 1_000_000, false)
                else -> Triple(false, 0L, false) // EHOSTUNREACH and friends
            }
        } finally {
            try { s.close() } catch (_: Exception) {}
        }
    }
    private fun ipToInt(ip: String): Int = ip.split('.').fold(0) { acc, s -> (acc shl 8) or s.toInt() }
    private fun intToIp(v: Int): String = "${(v ushr 24) and 255}.${(v ushr 16) and 255}.${(v ushr 8) and 255}.${v and 255}"

    fun lanScan(ctx: Context): Map<String, Any?> {
        val (ip, prefixRaw, gw) = ipv4(ctx)
        if (ip == null) return mapOf("error" to "Not connected to Wi-Fi", "devices" to emptyList<Any>())
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val lock = wm.createMulticastLock("lanscan").apply { setReferenceCounted(false); acquire() }
        try {
            val found = scanSubnet(ip, prefixRaw, gw, quick = false)
            return mapOf("ip" to ip, "prefix" to prefixRaw, "gateway" to gw, "devices" to found)
        } finally {
            lock.release()
        }
    }

    /**
     * Every device on [ip]/[prefix]: response time, name, type and (for Windows PCs) MAC address.
     * [quick] skips UPnP and the port check (used for the hotspot scan in the background).
     */
    fun scanSubnet(ip: String, prefixRaw: Int, gw: String?, quick: Boolean): List<MutableMap<String, Any?>> {
        val prefix = prefixRaw.coerceIn(24, 30) // scan at most 254 addresses
        val mask = if (prefix == 0) 0 else (-1 shl (32 - prefix))
        val net = ipToInt(ip) and mask
        val count = (1 shl (32 - prefix)) - 2
        val pool = Executors.newFixedThreadPool(128)
        // UPnP answers come in while the addresses are being checked
        val upnpJob = if (quick) null else pool.submit(Callable { LanNames.ssdp() })
        val jobs = (1..count).map { i ->
            val host = intToIp(net + i)
            host to pool.submit(Callable { if (host == ip) Triple(true, 0L, false) else probe(host) })
        }
        val found = ArrayList<MutableMap<String, Any?>>()
        for ((host, f) in jobs) {
            val (ok, ms, stealth) = try { f.get(15, TimeUnit.SECONDS) } catch (_: Exception) { Triple(false, 0L, false) }
            if (ok) found.add(mutableMapOf("ip" to host, "ms" to ms, "stealth" to stealth, "self" to (host == ip), "gateway" to (host == gw)))
        }
        // Many ARP requests at once can time out instead of failing cleanly, so re-check the silent ones
        // a few at a time with a longer wait. Only real (firewalled) devices stay silent.
        val silent = found.filter { it["stealth"] == true }
        if (silent.isNotEmpty()) {
            val slow = Executors.newFixedThreadPool(12)
            val checks = silent.map { d -> d to slow.submit(Callable { probe(d["ip"] as String, 6000) }) }
            for ((d, f) in checks) {
                val (ok, ms, stealth) = try { f.get(20, TimeUnit.SECONDS) } catch (_: Exception) { Triple(true, 0L, true) }
                if (!ok) found.remove(d) else { d["ms"] = ms; d["stealth"] = stealth }
            }
            slow.shutdownNow()
        }
        val upnp = try { upnpJob?.get(8, TimeUnit.SECONDS) } catch (_: Exception) { null } ?: emptyMap()
        // Names: router DNS, NetBIOS, mDNS, all in parallel.
        val portPool = Executors.newFixedThreadPool(64)
        val lookups = found.map { d ->
            val h = d["ip"] as String
            pool.submit(Callable {
                val dns = try {
                    val n = InetAddress.getByName(h).canonicalHostName
                    if (n != h) n else null
                } catch (_: Exception) {
                    null
                }
                val (nb, mac) = if (d["self"] == true) null to null else LanNames.netbios(h)
                val md = if (d["self"] == true) null else LanNames.mdns(h)
                val ports = if (quick || d["self"] == true) emptySet() else LanNames.openPorts(h, portPool)
                arrayOf(dns, nb, mac, md, ports)
            })
        }
        found.forEachIndexed { i, d ->
            val r = try { lookups[i].get(12, TimeUnit.SECONDS) } catch (_: Exception) { arrayOf(null, null, null, null, emptySet<Int>()) }
            val dns = r[0] as String?
            val nb = r[1] as String?
            val mac = r[2] as String?
            val md = r[3] as String?
            @Suppress("UNCHECKED_CAST") val ports = r[4] as Set<Int>
            val u = upnp[d["ip"]]
            val name = u?.first ?: md ?: nb ?: dns?.removeSuffix(".lan")?.removeSuffix(".local")?.removeSuffix(".home")
            d["name"] = name
            d["netbios"] = nb
            d["mdns"] = md
            d["dns"] = dns
            d["mac"] = mac
            d["maker"] = u?.second
            d["model"] = u?.third
            d["ports"] = ports.sorted()
            d["type"] = LanNames.guessType(ports, d["gateway"] == true, d["self"] == true, listOfNotNull(name, nb, md, dns).joinToString(" "), u)
        }
        pool.shutdownNow()
        portPool.shutdownNow()
        return found
    }

    // ---------- Bluetooth ----------

    private fun deviceKind(d: BluetoothDevice): String = try {
        when (d.bluetoothClass?.majorDeviceClass) {
            BluetoothClass.Device.Major.AUDIO_VIDEO -> "audio"
            BluetoothClass.Device.Major.PHONE -> "phone"
            BluetoothClass.Device.Major.COMPUTER -> "computer"
            BluetoothClass.Device.Major.WEARABLE -> "watch"
            BluetoothClass.Device.Major.PERIPHERAL -> "input"
            BluetoothClass.Device.Major.HEALTH -> "health"
            BluetoothClass.Device.Major.IMAGING -> "printer"
            else -> "other"
        }
    } catch (_: SecurityException) {
        "other"
    }

    @SuppressLint("MissingPermission")
    fun bluetooth(ctx: Context): Map<String, Any?> {
        val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
        val a = bm?.adapter ?: return mapOf("available" to false)
        return try {
            val bonded = a.bondedDevices?.map { d ->
                val connected = try {
                    d.javaClass.getMethod("isConnected").invoke(d) as Boolean
                } catch (_: Exception) {
                    false
                }
                mapOf("name" to (d.name ?: d.address), "address" to d.address, "kind" to deviceKind(d), "connected" to connected)
            }?.sortedByDescending { it["connected"] as Boolean } ?: emptyList()
            mapOf("available" to true, "permission" to true, "enabled" to a.isEnabled, "name" to a.name, "bonded" to bonded)
        } catch (_: SecurityException) {
            mapOf("available" to true, "permission" to false, "enabled" to a.isEnabled)
        }
    }

    fun btName(d: BluetoothDevice?): String = try {
        @SuppressLint("MissingPermission")
        val n = d?.name
        n ?: d?.address ?: "Unknown device"
    } catch (_: SecurityException) {
        d?.address ?: "Unknown device"
    }

    // ---------- USB ----------

    const val USB_STATE = "android.hardware.usb.action.USB_STATE"

    fun usbModes(i: Intent?): List<String> {
        if (i == null) return emptyList()
        val names = linkedMapOf(
            "mtp" to "File transfer", "ptp" to "Photo transfer", "adb" to "USB debugging",
            "rndis" to "USB tethering", "ncm" to "USB tethering", "midi" to "MIDI", "accessory" to "Accessory",
        )
        return names.filter { i.getBooleanExtra(it.key, false) }.values.distinct()
    }

    fun usbStatus(ctx: Context): Map<String, Any?> {
        val i = ctx.registerReceiver(null, IntentFilter(USB_STATE))
        val bat = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val plugged = bat?.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val um = ctx.getSystemService(Context.USB_SERVICE) as UsbManager
        val otg = um.deviceList.values.map { d ->
            mapOf("name" to (d.productName ?: "USB device"), "maker" to d.manufacturerName)
        }
        return mapOf(
            "dataConnected" to (i?.getBooleanExtra("connected", false) == true),
            "configured" to (i?.getBooleanExtra("configured", false) == true),
            "modes" to usbModes(i),
            "power" to StatsReader.plugName(plugged),
            "otg" to otg,
        )
    }
}
