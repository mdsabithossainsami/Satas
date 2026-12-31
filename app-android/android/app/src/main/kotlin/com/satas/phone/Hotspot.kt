package com.satas.phone

import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.TrafficStats
import android.os.Build
import org.json.JSONObject

/**
 * The internet this phone shares, live: the speed now, who is connected, and how much each device used.
 *
 * Android counts shared data as one total and never tells an app which device took it. So the number of a device is
 * exact while it is the only one on that way (hotspot, USB, Bluetooth). With several at once the total is split evenly
 * and marked as "about" (the "shared" part). Saved per day in hotspot_use.json: day -> device -> {name, type, down, up, shared, ms}.
 */
object Hotspot {
    private const val FILE = "hotspot_use.json"
    private const val KEEP_DAYS = 400

    private class Dev(val ip: String, val iface: String, val first: Long) {
        var name: String? = null
        var type: String? = null
        var mac: String? = null
        var seen = first
        var miss = 0
        val key get() = name ?: mac ?: ip
        var savedAs = ""
    }

    private val devs = HashMap<String, Dev>()
    @Volatile private var scanning = false
    @Volatile private var lastScan = 0L

    // counters
    private val lastIface = HashMap<String, LongArray>()
    private var lastAndroid: LongArray? = null
    private var countFrom = 0L
    private val sumIface = LongArray(2)
    private val sumAndroid = LongArray(2)
    private val sumOut = LongArray(2)
    private var lastAt = 0L
    private var downNow = -1.0
    private var upNow = -1.0

    private var days: JSONObject? = null
    private var dirty = false
    private var savedAt = 0L

    /** What Android itself counted as shared since [start]: (to the devices, from the devices). */
    private fun android(ctx: Context, start: Long): LongArray {
        val nsm = ctx.getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        val r = LongArray(2)
        for (type in listOf(ConnectivityManager.TYPE_WIFI, ConnectivityManager.TYPE_MOBILE)) try {
            val s = nsm.queryDetailsForUid(type, null, start, System.currentTimeMillis() + 3 * 3600_000L, NetworkStats.Bucket.UID_TETHERING)
            val b = NetworkStats.Bucket()
            while (s.hasNextBucket()) { s.getNextBucket(b); r[0] += b.rxBytes; r[1] += b.txBytes }
            s.close()
        } catch (_: Exception) {}
        return r
    }

    /** New bytes since the last call: per network interface, scaled to the bigger of the two counters Android offers. */
    private fun fresh(ctx: Context, ifaces: Set<String>): Map<String, DoubleArray> {
        val parts = HashMap<String, DoubleArray>()
        for (n in ifaces) {
            // sent to the interface = the devices download it
            val c = if (Build.VERSION.SDK_INT >= 31) longArrayOf(TrafficStats.getTxBytes(n), TrafficStats.getRxBytes(n)) else longArrayOf(-1, -1)
            val old = lastIface[n]
            val d = DoubleArray(2)
            if (c[0] >= 0 && c[1] >= 0) {
                if (old != null) for (i in 0..1) if (c[i] >= old[i]) { d[i] = (c[i] - old[i]).toDouble(); sumIface[i] += c[i] - old[i] }
                lastIface[n] = c
            }
            parts[n] = d
        }
        lastIface.keys.retainAll(ifaces)
        if (countFrom == 0L) countFrom = DataUsage.startOfDay(0)
        val a = android(ctx, countFrom)
        lastAndroid?.let { l -> for (i in 0..1) if (a[i] > l[i]) sumAndroid[i] += a[i] - l[i] }
        lastAndroid = a
        for (i in 0..1) {
            val out = maxOf(sumIface[i], sumAndroid[i], sumOut[i])
            val d = (out - sumOut[i]).toDouble()
            sumOut[i] = out
            val known = parts.values.sumOf { it[i] }
            for (p in parts.values) p[i] = if (known > 0) p[i] / known * d else d / parts.size
        }
        return parts
    }

    private var fileTime = 0L

    /** Read again when the file changed behind our back (a restored backup). */
    private fun data(ctx: Context): JSONObject {
        val t = java.io.File(ctx.filesDir, FILE).lastModified()
        days?.let { if (t == fileTime) return it }
        fileTime = t
        return JsonFile.read(ctx, FILE).also { days = it }
    }

    private fun add(ctx: Context, d: Dev?, down: Double, up: Double, shared: Boolean, ms: Long, now: Long) {
        val all = data(ctx)
        val day = HistoryStore.dayKey()
        val today = all.optJSONObject(day) ?: JSONObject().also { all.put(day, it) }
        val key = d?.key ?: "?"
        if (d != null) {
            // the name often arrives a little later than the device
            if (d.savedAs.isNotEmpty() && d.savedAs != key) today.optJSONObject(d.savedAs)?.let { old ->
                val e = today.optJSONObject(key) ?: JSONObject().also { today.put(key, it) }
                for (k in listOf("down", "up", "shared", "ms")) e.put(k, e.optLong(k) + old.optLong(k))
                today.remove(d.savedAs)
            }
            d.savedAs = key
        } else if (down + up < 1) return
        val e = today.optJSONObject(key) ?: JSONObject().also { today.put(key, it) }
        e.put("down", e.optLong("down") + Math.round(down)).put("up", e.optLong("up") + Math.round(up)).put("ms", e.optLong("ms") + ms).put("last", now)
        if (shared) e.put("shared", e.optLong("shared") + Math.round(down + up))
        d?.name?.let { e.put("name", it) }
        d?.type?.let { e.put("type", it) }
        dirty = true
    }

    private fun save(ctx: Context, now: Long, force: Boolean) {
        if (!dirty || (!force && now - savedAt < 20_000)) return
        val all = data(ctx)
        val oldest = HistoryStore.dayKey(KEEP_DAYS)
        all.keys().asSequence().toList().filter { it < oldest }.forEach { all.remove(it) }
        JsonFile.write(ctx, FILE, all)
        fileTime = java.io.File(ctx.filesDir, FILE).lastModified()
        savedAt = now
        dirty = false
    }

    /** Looks for devices in the background: the search takes some seconds and must not hold up the counting. */
    private fun scan(act: Map<String, Triple<String, String, Int>>, every: Long) {
        val now = System.currentTimeMillis()
        if (scanning || now - lastScan < every) return
        scanning = true
        Thread {
            try {
                for ((iface, v) in act) {
                    val found = NetInfo.scanSubnet(v.second, v.third, null, quick = true).filter { it["self"] != true }
                    val t = System.currentTimeMillis()
                    synchronized(this) {
                        for (f in found) {
                            val ip = f["ip"] as String
                            val d = devs[ip]?.takeIf { it.iface == iface } ?: Dev(ip, iface, t).also { devs[ip] = it }
                            d.seen = t
                            d.miss = 0
                            (f["name"] as? String)?.let { d.name = it }
                            (f["type"] as? String)?.let { d.type = it }
                            (f["mac"] as? String)?.let { d.mac = it }
                        }
                        val ips = found.map { it["ip"] }.toSet()
                        // a sleeping phone may miss one search; after the second it is gone
                        devs.values.filter { it.iface == iface && it.ip !in ips }.forEach { it.miss++ }
                        devs.values.removeAll { it.miss >= 2 }
                    }
                }
            } catch (_: Exception) {
            } finally {
                lastScan = System.currentTimeMillis()
                scanning = false
            }
        }.start()
    }

    /** Counts what is new. Called every 2 seconds while the page is open ([live]) and once a minute by the recorder. */
    @Synchronized
    private fun count(ctx: Context, live: Boolean): Map<String, Triple<String, String, Int>> {
        val now = System.currentTimeMillis()
        val act = TetherHistory.active()
        if (act.isEmpty()) {
            save(ctx, now, true)
            devs.clear(); lastIface.clear(); lastAndroid = null; countFrom = 0L; lastAt = 0L; downNow = -1.0; upNow = -1.0
            sumIface.fill(0); sumAndroid.fill(0); sumOut.fill(0)
            lastScan = 0L
            return act
        }
        devs.values.removeAll { it.iface !in act }
        scan(act, if (live) 20_000 else 240_000)
        val dt = now - lastAt
        if (lastAt > 0 && dt < 700) return act
        val parts = fresh(ctx, act.keys)
        val first = lastAt == 0L
        lastAt = now
        if (first) return act
        val down = parts.values.sumOf { it[0] }
        val up = parts.values.sumOf { it[1] }
        // after a long gap the average says nothing about "now"
        downNow = if (dt < 15_000) down * 1000 / dt else -1.0
        upNow = if (dt < 15_000) up * 1000 / dt else -1.0
        for ((iface, p) in parts) {
            val on = devs.values.filter { it.iface == iface }
            if (on.isEmpty()) add(ctx, null, p[0], p[1], false, 0, now)
            for (d in on) add(ctx, d, p[0] / on.size, p[1] / on.size, on.size > 1, minOf(dt, 120_000), now)
        }
        save(ctx, now, !live)
        return act
    }

    fun tick(ctx: Context) { count(ctx, false) }

    /** Devices seen right now, for the sharing history. */
    @Synchronized
    fun here(iface: String): List<Map<String, Any?>> = devs.values.filter { it.iface == iface }
        .map { mapOf("ip" to it.ip, "name" to it.name, "type" to it.type, "mac" to it.mac, "seen" to it.seen) }

    @Synchronized
    fun live(ctx: Context): Map<String, Any?> {
        val act = count(ctx, true)
        val today = data(ctx).optJSONObject(HistoryStore.dayKey())
        val perWay = devs.values.groupBy { it.iface }
        val list = devs.values.sortedBy { it.first }.map { d ->
            val e = today?.optJSONObject(d.key)
            mapOf("ip" to d.ip, "name" to d.name, "type" to d.type, "mac" to d.mac, "way" to act[d.iface]?.first, "first" to d.first,
                "alone" to (perWay[d.iface]?.size == 1), "down" to (e?.optLong("down") ?: 0L), "up" to (e?.optLong("up") ?: 0L),
                "shared" to (e?.optLong("shared") ?: 0L))
        }
        var td = 0L
        var tu = 0L
        today?.keys()?.forEach { k -> today.optJSONObject(k)?.let { td += it.optLong("down"); tu += it.optLong("up") } }
        return mapOf("on" to act.isNotEmpty(), "ways" to act.values.map { it.first }.distinct(), "downNow" to downNow, "upNow" to upNow,
            "devices" to list, "todayDown" to td, "todayUp" to tu, "searching" to (scanning && list.isEmpty()))
    }

    /** Every device over the last [n] days: what it used, on how many days. Biggest first. */
    @Synchronized
    fun devices(ctx: Context, n: Int): List<Map<String, Any?>> {
        val all = data(ctx)
        val from = HistoryStore.dayKey(n - 1)
        val sum = HashMap<String, HashMap<String, Any?>>()
        for (day in all.keys()) {
            if (day < from) continue
            val o = all.optJSONObject(day) ?: continue
            for (k in o.keys()) {
                val e = o.optJSONObject(k) ?: continue
                val m = sum.getOrPut(k) { hashMapOf("key" to k, "name" to (if (k == "?") "Not recognised" else k), "down" to 0L, "up" to 0L, "shared" to 0L, "ms" to 0L, "days" to 0, "last" to 0L) }
                for (f in listOf("down", "up", "shared", "ms")) m[f] = (m[f] as Long) + e.optLong(f)
                m["days"] = (m["days"] as Int) + 1
                m["last"] = maxOf(m["last"] as Long, e.optLong("last"))
                e.optString("type").takeIf { it.isNotEmpty() }?.let { m["type"] = it }
            }
        }
        return sum.values.sortedByDescending { (it["down"] as Long) + (it["up"] as Long) }
    }
}
