package com.satas.phone

import android.annotation.SuppressLint
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.Inet4Address
import java.net.NetworkInterface

/** Small JSON files in the app's private folder. */
object JsonFile {
    fun read(ctx: Context, name: String): JSONObject = try {
        val f = File(ctx.filesDir, name)
        if (f.exists()) JSONObject(f.sRead()) else JSONObject()
    } catch (_: Exception) {
        JSONObject()
    }

    fun write(ctx: Context, name: String, o: JSONObject) {
        try {
            val tmp = File(ctx.filesDir, "$name.tmp")
            tmp.sWrite(o.toString())
            tmp.renameTo(File(ctx.filesDir, name))
        } catch (_: Exception) {
        }
    }

    fun toKotlin(v: Any?): Any? = when (v) {
        is JSONObject -> v.keys().asSequence().associateWith { toKotlin(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { toKotlin(v.get(it)) }
        JSONObject.NULL -> null
        else -> v
    }
}

/**
 * Every Wi-Fi network the phone joins: when, how long, how much data.
 * Checked once a minute by the recorder and whenever the app shows Wi-Fi details.
 * Android hides saved Wi-Fi passwords from apps, so a password can only be typed in by you (kept in the app's settings).
 */
object WifiHistory {
    private const val FILE = "wifi_history.json"

    private fun wifiBytes(ctx: Context, start: Long, end: Long): Long = try {
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        val b = nsm.querySummaryForDevice(ConnectivityManager.TYPE_WIFI, null, start, end)
        b.rxBytes + b.txBytes
    } catch (_: Exception) {
        0L
    }

    @SuppressLint("MissingPermission")
    @Synchronized
    fun tick(ctx: Context) {
        val o = JsonFile.read(ctx, FILE)
        val nets = o.optJSONObject("nets") ?: JSONObject()
        val sessions = o.optJSONArray("sessions") ?: JSONArray()
        var cur = o.optJSONObject("cur")
        val now = System.currentTimeMillis()

        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        // Samsung lists its own hotspot as a Wi-Fi network even with Wi-Fi off: that is not a network we joined
        @Suppress("DEPRECATION")
        val net = if (!wm.isWifiEnabled) null else cm.allNetworks.firstOrNull { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true }
        @Suppress("DEPRECATION")
        val info = try { wm.connectionInfo } catch (_: Exception) { null }
        var ssid = info?.ssid?.trim('"') ?: ""
        if (ssid == "<unknown ssid>") ssid = ""

        fun close(c: JSONObject) {
            val start = c.optLong("start")
            val last = c.optLong("last")
            val name = c.optString("ssid").ifEmpty { "Unknown Wi-Fi" }
            val bytes = wifiBytes(ctx, start, last + 60_000)
            val n = nets.optJSONObject(name) ?: JSONObject().put("first", start)
            n.put("first", minOf(n.optLong("first", start), start))
            n.put("last", maxOf(n.optLong("last", 0), last))
            n.put("connects", n.optInt("connects") + 1)
            n.put("ms", n.optLong("ms") + (last - start).coerceAtLeast(0))
            n.put("bytes", n.optLong("bytes") + bytes)
            for (k in listOf("security", "band", "bssid")) if (c.has(k)) n.put(k, c.get(k))
            nets.put(name, n)
            sessions.put(JSONObject().put("ssid", name).put("start", start).put("end", last).put("bytes", bytes))
        }

        if (net == null) {
            if (cur != null) close(cur)
            cur = null
        } else {
            val handle = net.networkHandle
            if (cur != null && cur.optLong("handle") == handle && now - cur.optLong("last") < 15 * 60_000) {
                cur.put("last", now)
            } else {
                if (cur != null) close(cur)
                cur = JSONObject().put("handle", handle).put("start", now).put("last", now)
            }
            if (ssid.isNotEmpty()) {
                cur.put("ssid", ssid)
                val freq = info?.frequency ?: 0
                if (freq > 0) cur.put("band", NetInfo.band(freq))
                info?.bssid?.takeIf { it != "02:00:00:00:00:00" }?.let { cur.put("bssid", it) }
            }
        }
        // keep the newest 1000 sessions
        val trimmed = JSONArray()
        for (i in maxOf(0, sessions.length() - 1000) until sessions.length()) trimmed.put(sessions.get(i))
        o.put("nets", nets).put("sessions", trimmed)
        if (cur != null) o.put("cur", cur) else o.remove("cur")
        JsonFile.write(ctx, FILE, o)
    }

    /** Networks with totals (the one you are on now included live), newest first. */
    @Suppress("UNCHECKED_CAST")
    fun read(ctx: Context): Map<String, Any?> {
        try { tick(ctx) } catch (_: Exception) {}
        val o = JsonFile.read(ctx, FILE)
        val nets = (JsonFile.toKotlin(o.optJSONObject("nets") ?: JSONObject()) as Map<String, Map<String, Any?>>)
            .mapValues { it.value.toMutableMap() }.toMutableMap()
        val cur = o.optJSONObject("cur")
        var current: String? = null
        if (cur != null) {
            val name = cur.optString("ssid").ifEmpty { "Unknown Wi-Fi" }
            current = name
            val start = cur.optLong("start")
            val last = cur.optLong("last")
            val live = wifiBytes(ctx, start, System.currentTimeMillis())
            val n = nets.getOrPut(name) { mutableMapOf("first" to start, "connects" to 0, "ms" to 0L, "bytes" to 0L) }
            n["connects"] = ((n["connects"] as? Number)?.toInt() ?: 0) + 1
            n["ms"] = ((n["ms"] as? Number)?.toLong() ?: 0L) + (last - start)
            n["bytes"] = ((n["bytes"] as? Number)?.toLong() ?: 0L) + live
            n["last"] = last
            n["current"] = true
            n["since"] = start
            for (k in listOf("security", "band", "bssid")) if (cur.has(k)) n[k] = cur.get(k)
        }
        val sessions = (JsonFile.toKotlin(o.optJSONArray("sessions") ?: JSONArray()) as List<Map<String, Any?>>).reversed()
        val list = nets.map { (k, v) ->
            val days = sessions.filter { it["ssid"] == k }
                .map { HistoryStore.dayKeyOf((it["start"] as Number).toLong()) }.toMutableSet()
            if (v["current"] == true) days.add(HistoryStore.dayKey())
            v + mapOf("ssid" to k, "days" to days.size)
        }.sortedByDescending { (it["last"] as? Number)?.toLong() ?: 0L }
        return mapOf("networks" to list, "sessions" to sessions.take(300), "current" to current)
    }
}

/**
 * Hotspot, USB and Bluetooth tethering: when it was on, how much the other devices used
 * and which devices were seen on it (found the same way as "Devices on this Wi-Fi").
 */
object TetherHistory {
    private const val FILE = "tether_history.json"

    /** Interfaces this phone is sharing its internet on right now: name -> (way, ip, prefix). */
    fun active(): Map<String, Triple<String, String, Int>> {
        val out = HashMap<String, Triple<String, String, Int>>()
        try {
            for (ni in NetworkInterface.getNetworkInterfaces()) {
                if (!ni.isUp || ni.isLoopback) continue
                val n = ni.name
                val way = when {
                    n.startsWith("swlan") || n.startsWith("ap") || n.startsWith("softap") || n == "wlan1" -> "Hotspot"
                    n.startsWith("rndis") || n.startsWith("ncm") -> "USB"
                    n.startsWith("bt-pan") -> "Bluetooth"
                    else -> continue
                }
                val a = ni.interfaceAddresses.firstOrNull { it.address is Inet4Address } ?: continue
                out[n] = Triple(way, a.address.hostAddress ?: continue, a.networkPrefixLength.toInt())
            }
        } catch (_: Exception) {
        }
        return out
    }

    fun tetherBytes(ctx: Context, start: Long, end: Long): Long {
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        var sum = 0L
        for (type in listOf(ConnectivityManager.TYPE_WIFI, ConnectivityManager.TYPE_MOBILE)) {
            try {
                val s = nsm.queryDetailsForUid(type, null, start, end, NetworkStats.Bucket.UID_TETHERING)
                val b = NetworkStats.Bucket()
                while (s.hasNextBucket()) { s.getNextBucket(b); sum += b.rxBytes + b.txBytes }
                s.close()
            } catch (_: Exception) {
            }
        }
        return sum
    }

    /** Called once a minute. Scans for connected devices every 5 minutes while sharing is on. */
    @Synchronized
    fun tick(ctx: Context) {
        val act = active()
        val o = JsonFile.read(ctx, FILE)
        val cur = o.optJSONObject("cur") ?: JSONObject()
        val sessions = o.optJSONArray("sessions") ?: JSONArray()
        val now = System.currentTimeMillis()
        // close ways that stopped
        for (iface in cur.keys().asSequence().toList()) {
            if (iface in act) continue
            val c = cur.getJSONObject(iface)
            c.put("end", c.optLong("last"))
            c.put("bytes", tetherBytes(ctx, c.optLong("start"), c.optLong("last") + 60_000))
            sessions.put(c)
            cur.remove(iface)
        }
        for ((iface, v) in act) {
            val c = cur.optJSONObject(iface) ?: JSONObject().put("way", v.first).put("start", now).put("iface", iface)
                .put("clients", JSONObject())
            c.put("last", now)
            if (now - c.optLong("scanned") > 5 * 60_000 && now - c.optLong("start") > 20_000) {
                c.put("scanned", now)
                try {
                    val found = NetInfo.scanSubnet(v.second, v.third, null, quick = true)
                    val clients = c.optJSONObject("clients") ?: JSONObject()
                    for (d in found) {
                        if (d["self"] == true) continue
                        val ip = d["ip"] as String
                        val e = clients.optJSONObject(ip) ?: JSONObject().put("first", now)
                        e.put("last", now)
                        (d["name"] as? String)?.let { e.put("name", it) }
                        (d["type"] as? String)?.let { e.put("type", it) }
                        (d["mac"] as? String)?.let { e.put("mac", it) }
                        clients.put(ip, e)
                    }
                    c.put("clients", clients)
                } catch (_: Exception) {
                }
            }
            cur.put(iface, c)
        }
        val trimmed = JSONArray()
        for (i in maxOf(0, sessions.length() - 500) until sessions.length()) trimmed.put(sessions.get(i))
        o.put("cur", cur).put("sessions", trimmed)
        JsonFile.write(ctx, FILE, o)
    }

    /** Daily totals (all ways together, as Android counts them) plus the sessions Satas saw. */
    @Suppress("UNCHECKED_CAST")
    fun read(ctx: Context, days: Int): Map<String, Any?> {
        try { tick(ctx) } catch (_: Exception) {}
        val start = DataUsage.startOfDay(days - 1)
        val now = System.currentTimeMillis()
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        val perDay = HashMap<String, LongArray>() // day -> [wifiRx, wifiTx, mobileRx, mobileTx]
        for ((type, off) in listOf(ConnectivityManager.TYPE_WIFI to 0, ConnectivityManager.TYPE_MOBILE to 2)) {
            try {
                val s = nsm.queryDetailsForUid(type, null, start, now, NetworkStats.Bucket.UID_TETHERING)
                val b = NetworkStats.Bucket()
                while (s.hasNextBucket()) {
                    s.getNextBucket(b)
                    val a = perDay.getOrPut(HistoryStore.dayKeyOf(b.startTimeStamp)) { LongArray(4) }
                    a[off] += b.rxBytes; a[off + 1] += b.txBytes
                }
                s.close()
            } catch (_: Exception) {
            }
        }
        val daily = perDay.entries.sortedByDescending { it.key }.map { (k, a) ->
            mapOf("day" to k, "down" to a[0] + a[2], "up" to a[1] + a[3], "viaWifi" to a[0] + a[1], "viaMobile" to a[2] + a[3])
        }
        val o = JsonFile.read(ctx, FILE)
        val sessions = (JsonFile.toKotlin(o.optJSONArray("sessions") ?: JSONArray()) as List<Map<String, Any?>>).toMutableList()
        val cur = o.optJSONObject("cur")
        if (cur != null) for (k in cur.keys()) {
            val c = JsonFile.toKotlin(cur.getJSONObject(k)) as Map<String, Any?>
            val st = (c["start"] as Number).toLong()
            sessions.add(c + mapOf("active" to true, "end" to now, "bytes" to tetherBytes(ctx, st, now)))
        }
        val list = sessions.map { s ->
            val clients = (s["clients"] as? Map<String, Map<String, Any?>> ?: emptyMap()).map { (ip, v) -> v + mapOf("ip" to ip) }
            s - "clients" + mapOf("clients" to clients)
        }.sortedByDescending { (it["start"] as Number).toLong() }
        return mapOf("daily" to daily, "sessions" to list, "active" to active().values.map { it.first }.distinct())
    }
}

/** Every Bluetooth device that ever connected, kept even after you unpair it or turn Bluetooth off. */
object BtHistory {
    private const val FILE = "bt_devices.json"

    fun kindOf(d: BluetoothDevice?): String = try {
        val c = d?.bluetoothClass
        when (c?.majorDeviceClass) {
            BluetoothClass.Device.Major.AUDIO_VIDEO -> when (c.deviceClass) {
                BluetoothClass.Device.AUDIO_VIDEO_CAR_AUDIO, BluetoothClass.Device.AUDIO_VIDEO_HANDSFREE -> "car"
                BluetoothClass.Device.AUDIO_VIDEO_LOUDSPEAKER, BluetoothClass.Device.AUDIO_VIDEO_HIFI_AUDIO,
                BluetoothClass.Device.AUDIO_VIDEO_PORTABLE_AUDIO -> "speaker"
                BluetoothClass.Device.AUDIO_VIDEO_VIDEO_DISPLAY_AND_LOUDSPEAKER, BluetoothClass.Device.AUDIO_VIDEO_VIDEO_MONITOR -> "tv"
                else -> "headphones"
            }
            BluetoothClass.Device.Major.PHONE -> "phone"
            BluetoothClass.Device.Major.COMPUTER -> when (c.deviceClass) {
                BluetoothClass.Device.COMPUTER_HANDHELD_PC_PDA, BluetoothClass.Device.COMPUTER_PALM_SIZE_PC_PDA -> "tablet"
                else -> "computer"
            }
            BluetoothClass.Device.Major.WEARABLE -> "watch"
            BluetoothClass.Device.Major.PERIPHERAL -> "input"
            BluetoothClass.Device.Major.HEALTH -> "health"
            BluetoothClass.Device.Major.IMAGING -> "printer"
            BluetoothClass.Device.Major.TOY -> "toy"
            else -> "other"
        }
    } catch (_: Exception) {
        "other"
    }

    @Synchronized
    fun onConnection(ctx: Context, d: BluetoothDevice?, connected: Boolean) {
        val addr = d?.address ?: return
        val o = JsonFile.read(ctx, FILE)
        val devs = o.optJSONObject("devices") ?: JSONObject()
        val now = System.currentTimeMillis()
        val e = devs.optJSONObject(addr) ?: JSONObject().put("first", now)
        val name = NetInfo.btName(d)
        if (name != addr || !e.has("name")) e.put("name", name)
        val kind = kindOf(d)
        if (kind != "other" || !e.has("kind")) e.put("kind", kind)
        if (connected) {
            e.put("count", e.optInt("count") + 1)
            e.put("last", now)
            e.put("on", now)
        } else {
            val on = e.optLong("on", 0)
            if (on > 0) e.put("ms", e.optLong("ms") + (now - on))
            e.remove("on")
            e.put("lastOff", now)
        }
        devs.put(addr, e)
        o.put("devices", devs)
        JsonFile.write(ctx, FILE, o)
    }

    /** First run: rebuild from the Bluetooth events already logged. */
    @Synchronized
    private fun backfill(ctx: Context, o: JSONObject, bonded: Map<String, Map<String, Any?>>) {
        if (o.optBoolean("backfilled")) return
        val devs = o.optJSONObject("devices") ?: JSONObject()
        val evs = HistoryStore.eventsRange(ctx, 400, setOf("BLUETOOTH")).reversed() // oldest first
        for (ev in evs) {
            val title = ev["title"] as String
            val addr = (ev["detail"] as String).trim()
            if (addr.isEmpty() || !title.startsWith("Connected: ")) continue
            val t = (ev["t"] as Number).toLong()
            val e = devs.optJSONObject(addr) ?: JSONObject().put("first", t)
            e.put("name", title.removePrefix("Connected: "))
            e.put("kind", (bonded[addr]?.get("kind") as? String)?.let { mapKind(it) } ?: e.optString("kind", "other"))
            e.put("count", e.optInt("count") + 1)
            e.put("last", maxOf(e.optLong("last"), t))
            devs.put(addr, e)
        }
        o.put("devices", devs).put("backfilled", true)
        JsonFile.write(ctx, FILE, o)
    }

    private fun mapKind(k: String) = when (k) { "audio" -> "headphones"; else -> k }

    @Suppress("UNCHECKED_CAST")
    fun read(ctx: Context): List<Map<String, Any?>> {
        val bonded = try {
            (NetInfo.bluetooth(ctx)["bonded"] as? List<Map<String, Any?>> ?: emptyList()).associateBy { it["address"] as String }
        } catch (_: Exception) {
            emptyMap()
        }
        val o = JsonFile.read(ctx, FILE)
        backfill(ctx, o, bonded)
        val devs = JsonFile.read(ctx, FILE).optJSONObject("devices") ?: JSONObject()
        val out = ArrayList<Map<String, Any?>>()
        for (addr in devs.keys()) {
            val e = JsonFile.toKotlin(devs.getJSONObject(addr)) as Map<String, Any?>
            val b = bonded[addr]
            out.add(e + mapOf("address" to addr, "paired" to (b != null), "connected" to (b?.get("connected") == true)))
        }
        // paired devices that never connected while Satas was recording
        for ((addr, b) in bonded) if (!devs.has(addr)) {
            out.add(mapOf("address" to addr, "name" to b["name"], "kind" to mapKind(b["kind"] as String), "count" to 0, "paired" to true,
                "connected" to (b["connected"] == true)))
        }
        return out.sortedByDescending { (it["last"] as? Number)?.toLong() ?: 0L }
    }
}
