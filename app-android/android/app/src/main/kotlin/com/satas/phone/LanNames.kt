package com.satas.phone

import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.Socket
import java.net.URL
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit

/**
 * Finds names and types for devices on the network, the way Wi-Fi analyzer apps do:
 *  - NetBIOS (Windows PCs answer with their computer name and network card address)
 *  - mDNS (iPhones, Macs, printers and many smart devices answer with "name.local")
 *  - UPnP/SSDP (TVs, routers, media boxes describe themselves: maker, model, friendly name)
 *  - a few well-known ports to guess what kind of device it is
 * Android blocks the ARP table, so the MAC address is only known when NetBIOS sends it.
 */
object LanNames {

    // ---------- NetBIOS node status (UDP 137) ----------

    fun netbios(ip: String, timeoutMs: Int = 700): Pair<String?, String?> {
        val q = byteArrayOf(
            0x13, 0x37, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x20, 0x43, 0x4b, *ByteArray(30) { 0x41 }, 0x00, 0x00, 0x21, 0x00, 0x01,
        )
        return try {
            DatagramSocket().use { s ->
                s.soTimeout = timeoutMs
                s.send(DatagramPacket(q, q.size, InetAddress.getByName(ip), 137))
                val buf = ByteArray(1024)
                val p = DatagramPacket(buf, buf.size)
                s.receive(p)
                val d = p.data
                val n = d[56].toInt() and 0xff
                var name: String? = null
                for (i in 0 until n) {
                    val off = 57 + i * 18
                    if (off + 18 > p.length) break
                    val nm = String(d, off, 15, Charsets.US_ASCII).trim()
                    val type = d[off + 15].toInt() and 0xff
                    val flags = d[off + 16].toInt() and 0xff
                    if (type == 0x00 && flags and 0x80 == 0 && nm.isNotEmpty()) { name = nm; break }
                }
                val macOff = 57 + n * 18
                val mac = if (macOff + 6 <= p.length) (0 until 6).joinToString(":") { "%02X".format(d[macOff + it]) } else null
                name to mac?.takeIf { it != "00:00:00:00:00:00" }
            }
        } catch (_: Exception) {
            null to null
        }
    }

    // ---------- mDNS reverse lookup (ask the device itself on port 5353) ----------

    private fun dnsName(name: String): ByteArray {
        val out = ByteArrayOutputStream()
        for (label in name.split('.')) {
            if (label.isEmpty()) continue
            val b = label.toByteArray()
            out.write(b.size); out.write(b)
        }
        out.write(0)
        return out.toByteArray()
    }

    private fun readName(d: ByteArray, start: Int, len: Int): Pair<String, Int> {
        val parts = ArrayList<String>()
        var i = start
        var end = -1
        var jumps = 0
        while (i < len) {
            val l = d[i].toInt() and 0xff
            if (l == 0) { i++; break }
            if (l and 0xC0 == 0xC0) {
                if (end < 0) end = i + 2
                i = ((l and 0x3f) shl 8) or (d[i + 1].toInt() and 0xff)
                if (++jumps > 20) break
                continue
            }
            parts.add(String(d, i + 1, l, Charsets.UTF_8))
            i += l + 1
        }
        return parts.joinToString(".") to (if (end >= 0) end else i)
    }

    fun mdns(ip: String, timeoutMs: Int = 700): String? {
        val rev = ip.split('.').reversed().joinToString(".") + ".in-addr.arpa"
        val out = ByteArrayOutputStream()
        out.write(byteArrayOf(0x12, 0x34, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
        out.write(dnsName(rev))
        out.write(byteArrayOf(0, 12, 0, 1)) // PTR, IN
        val q = out.toByteArray()
        return try {
            DatagramSocket().use { s ->
                s.soTimeout = timeoutMs
                s.send(DatagramPacket(q, q.size, InetAddress.getByName(ip), 5353))
                val buf = ByteArray(1500)
                val p = DatagramPacket(buf, buf.size)
                s.receive(p)
                val d = p.data
                val an = ((d[6].toInt() and 0xff) shl 8) or (d[7].toInt() and 0xff)
                val qd = ((d[4].toInt() and 0xff) shl 8) or (d[5].toInt() and 0xff)
                var i = 12
                repeat(qd) { i = readName(d, i, p.length).second + 4 }
                repeat(an) {
                    i = readName(d, i, p.length).second
                    val type = ((d[i].toInt() and 0xff) shl 8) or (d[i + 1].toInt() and 0xff)
                    val rdl = ((d[i + 8].toInt() and 0xff) shl 8) or (d[i + 9].toInt() and 0xff)
                    if (type == 12) return readName(d, i + 10, p.length).first.removeSuffix(".local").removeSuffix(".")
                    i += 10 + rdl
                }
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    // ---------- UPnP / SSDP ----------

    /** ip -> (friendly name, maker, model). One multicast question, answers for ~2.5 s. */
    fun ssdp(waitMs: Int = 2500): Map<String, Triple<String?, String?, String?>> {
        val locations = HashMap<String, String>()
        val servers = HashMap<String, String>()
        try {
            MulticastSocket(null).use { s ->
                s.reuseAddress = true
                s.bind(InetSocketAddress(0))
                s.soTimeout = 400
                val msg = ("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\n" +
                    "ST: ssdp:all\r\n\r\n").toByteArray()
                val group = InetAddress.getByName("239.255.255.250")
                repeat(2) { s.send(DatagramPacket(msg, msg.size, group, 1900)) }
                val end = System.currentTimeMillis() + waitMs
                val buf = ByteArray(2048)
                while (System.currentTimeMillis() < end) {
                    try {
                        val p = DatagramPacket(buf, buf.size)
                        s.receive(p)
                        val ip = p.address.hostAddress ?: continue
                        val text = String(p.data, 0, p.length)
                        for (line in text.split("\r\n")) {
                            val k = line.substringBefore(':').trim().lowercase()
                            val v = line.substringAfter(':', "").trim()
                            if (k == "location" && ip !in locations) locations[ip] = v
                            if (k == "server" && ip !in servers) servers[ip] = v
                        }
                    } catch (_: java.net.SocketTimeoutException) {
                    }
                }
            }
        } catch (_: Exception) {
        }
        val out = HashMap<String, Triple<String?, String?, String?>>()
        for ((ip, loc) in locations) {
            try {
                // Only ask the device that answered, and only on its own LAN address (a reply can't send us elsewhere).
                val u = URL(loc)
                if (u.protocol != "http" || u.host != ip) throw IllegalArgumentException("other host")
                val xml = Socket().use { sk ->
                    sk.connect(InetSocketAddress(ip, if (u.port > 0) u.port else 80), 1200)
                    sk.soTimeout = 1200
                    val path = (u.path.ifEmpty { "/" }) + (u.query?.let { "?$it" } ?: "")
                    sk.getOutputStream().write("GET $path HTTP/1.0\r\nHost: $ip\r\nConnection: close\r\n\r\n".toByteArray())
                    val buf = java.io.ByteArrayOutputStream()
                    val b = ByteArray(4096)
                    val ins = sk.getInputStream()
                    while (buf.size() < 20000) { val n = ins.read(b); if (n <= 0) break; buf.write(b, 0, n) }
                    buf.toString("UTF-8")
                }
                fun tag(t: String) = Regex("<$t>([^<]*)</$t>").find(xml)?.groupValues?.get(1)?.trim()?.takeIf { it.isNotEmpty() }
                out[ip] = Triple(tag("friendlyName"), tag("manufacturer"), tag("modelName"))
            } catch (_: Exception) {
                out[ip] = Triple(null, null, servers[ip])
            }
        }
        return out
    }

    // ---------- ports ----------

    private val PORTS = intArrayOf(62078, 445, 3389, 548, 7000, 8008, 8009, 5555, 9100, 631, 554, 22, 80, 443, 53, 8080)

    fun openPorts(ip: String, pool: ExecutorService, timeoutMs: Int = 450): Set<Int> {
        val jobs = PORTS.map { port ->
            port to pool.submit(Callable {
                try {
                    Socket().use { it.connect(InetSocketAddress(ip, port), timeoutMs) }
                    true
                } catch (_: Exception) {
                    false
                }
            })
        }
        return jobs.filter { (_, f) -> try { f.get(3, TimeUnit.SECONDS) } catch (_: Exception) { false } }.map { it.first }.toSet()
    }

    fun guessType(ports: Set<Int>, gateway: Boolean, self: Boolean, name: String?, upnp: Triple<String?, String?, String?>?): String {
        val n = (name ?: "").lowercase() + " " + (upnp?.first ?: "").lowercase() + " " + (upnp?.second ?: "").lowercase() +
            " " + (upnp?.third ?: "").lowercase()
        return when {
            self -> "This phone"
            gateway -> "Router"
            62078 in ports || n.contains("iphone") || n.contains("ipad") -> "iPhone / iPad"
            n.contains("tv") || n.contains("bravia") || n.contains("roku") || n.contains("chromecast") || 8008 in ports || 8009 in ports -> "TV / media box"
            5555 in ports -> "Android TV / box"
            9100 in ports || 631 in ports || n.contains("printer") || n.contains("epson") || n.contains("canon") -> "Printer"
            554 in ports || n.contains("camera") || n.contains("ipcam") -> "Camera"
            3389 in ports || 445 in ports || n.contains("desktop-") || n.contains("laptop-") -> "Windows PC"
            548 in ports || 7000 in ports || n.contains("macbook") || n.contains("imac") -> "Mac / Apple device"
            n.contains("galaxy") || n.contains("android") || n.contains("pixel") || n.contains("redmi") || n.contains("xiaomi") ||
                n.contains("oppo") || n.contains("vivo") || n.contains("realme") || n.contains("oneplus") -> "Android phone"
            22 in ports -> "Linux / Raspberry Pi"
            53 in ports || (80 in ports && 443 in ports && upnp != null) -> "Router / access point"
            80 in ports || 443 in ports || 8080 in ports -> "Smart device"
            else -> "Phone or device"
        }
    }
}
