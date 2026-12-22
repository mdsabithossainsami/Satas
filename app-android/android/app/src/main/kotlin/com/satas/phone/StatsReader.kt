package com.satas.phone

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.TrafficStats
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import java.io.File
import java.util.Locale
import kotlin.math.abs

/** Reads the phone's current state: RAM, CPU, battery, temperatures, network counters. */
object StatsReader {

    private fun readLong(path: String): Long? = try {
        File(path).readText().trim().toLong()
    } catch (e: Exception) {
        null
    }

    fun cpuFreqs(): List<Map<String, Any?>> {
        val n = Runtime.getRuntime().availableProcessors()
        return (0 until n).map { i ->
            val base = "/sys/devices/system/cpu/cpu$i/cpufreq"
            mapOf(
                "cur" to (readLong("$base/scaling_cur_freq") ?: readLong("$base/cpuinfo_cur_freq")),
                "min" to readLong("$base/cpuinfo_min_freq"),
                "max" to readLong("$base/cpuinfo_max_freq"),
            )
        }
    }

    /** Estimated load 0..100 from core speeds (Android hides real CPU usage). -1 if unknown. */
    fun cpuLoadEstimate(freqs: List<Map<String, Any?>>): Double {
        val vals = freqs.mapNotNull { f ->
            val cur = f["cur"] as Long?
            val max = f["max"] as Long?
            val min = (f["min"] as Long?) ?: 0L
            if (cur == null || max == null || max <= min) null
            else ((cur - min).toDouble() / (max - min)).coerceIn(0.0, 1.0) * 100.0
        }
        return if (vals.isEmpty()) -1.0 else vals.average()
    }

    fun memory(ctx: Context): Map<String, Any> {
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mi = ActivityManager.MemoryInfo()
        am.getMemoryInfo(mi)
        return mapOf("total" to mi.totalMem, "avail" to mi.availMem, "low" to mi.lowMemory)
    }

    fun battery(ctx: Context): Map<String, Any?> {
        val i = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val bm = ctx.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val status = i?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val plugged = i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val health = i?.getIntExtra(BatteryManager.EXTRA_HEALTH, 0) ?: 0
        val tempC = (i?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0) / 10.0
        val voltageMv = i?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) ?: 0
        val tech = i?.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY) ?: ""

        // Docs say microamps, but some Samsung phones report milliamps.
        val raw = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
        val currentMa = when {
            raw == Long.MIN_VALUE || raw == 0L -> 0.0
            abs(raw) < 10_000 -> raw.toDouble()
            else -> raw / 1000.0
        }
        val counter = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER) // µAh
        val pct = if (level >= 0 && scale > 0) level * 100 / scale else -1

        return mapOf(
            "level" to pct,
            "plugged" to (plugged != 0),
            "plugType" to plugName(plugged),
            "full" to (status == BatteryManager.BATTERY_STATUS_FULL),
            "charging" to (status == BatteryManager.BATTERY_STATUS_CHARGING),
            "health" to healthName(health),
            "healthGood" to (health == BatteryManager.BATTERY_HEALTH_GOOD || health == 0),
            "tempC" to tempC,
            "voltageMv" to voltageMv,
            "currentMa" to currentMa,
            "counterUah" to if (counter == Long.MIN_VALUE || counter <= 0) -1L else counter,
            "technology" to tech,
        )
    }

    private var designCapacityMah: Double? = null

    /** Battery size when new, from Android's power profile (e.g. 4000 mAh). */
    fun designCapacity(ctx: Context): Double {
        designCapacityMah?.let { return it }
        val v = try {
            val cls = Class.forName("com.android.internal.os.PowerProfile")
            val pp = cls.getConstructor(Context::class.java).newInstance(ctx)
            (cls.getMethod("getBatteryCapacity").invoke(pp) as Double)
        } catch (_: Throwable) {
            -1.0
        }
        designCapacityMah = v
        return v
    }

    /**
     * Battery health estimate: how much the battery can hold now compared with when it was new.
     * Full capacity now = charge counter / level. Averaged with earlier readings so it stays steady.
     */
    private var healthCache: Map<String, Any?>? = null
    private var healthAt = 0L

    fun batteryHealth(ctx: Context): Map<String, Any?> {
        val t = SystemClock.elapsedRealtime()
        healthCache?.let { if (t - healthAt < 30_000) return it }
        healthAt = t
        val b = battery(ctx)
        val level = b["level"] as Int
        val counter = (b["counterUah"] as Long)
        val design = designCapacity(ctx)
        var fullNow = if (counter > 0 && level >= 20) counter / 1000.0 / (level / 100.0) else -1.0
        val sp = ctx.getSharedPreferences("phone_stats", Context.MODE_PRIVATE)
        val prev = sp.getFloat("full_cap", -1f).toDouble()
        if (fullNow > 0) {
            fullNow = if (prev > 0) prev * 0.9 + fullNow * 0.1 else fullNow
            sp.edit().putFloat("full_cap", fullNow.toFloat()).apply()
        } else fullNow = prev
        var cycles = -1
        if (Build.VERSION.SDK_INT >= 34) {
            val i = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            cycles = i?.getIntExtra(BatteryManager.EXTRA_CYCLE_COUNT, -1) ?: -1
        }
        val pct = if (design > 0 && fullNow > 0) (fullNow / design * 100).coerceAtMost(100.0) else -1.0
        return mapOf(
            "percent" to pct, "fullMah" to fullNow, "designMah" to design, "cycles" to cycles,
            "status" to b["health"], "good" to b["healthGood"],
        ).also { healthCache = it }
    }

    fun plugName(plugged: Int): String = when (plugged) {
        BatteryManager.BATTERY_PLUGGED_AC -> "AC charger"
        BatteryManager.BATTERY_PLUGGED_USB -> "USB"
        BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Wireless"
        8 -> "Dock"
        else -> ""
    }

    private fun healthName(h: Int): String = when (h) {
        BatteryManager.BATTERY_HEALTH_GOOD -> "Good"
        BatteryManager.BATTERY_HEALTH_OVERHEAT -> "Overheat"
        BatteryManager.BATTERY_HEALTH_DEAD -> "Dead"
        BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "Over voltage"
        BatteryManager.BATTERY_HEALTH_COLD -> "Cold"
        BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> "Failure"
        else -> "Unknown"
    }

    fun thermalStatus(ctx: Context): Int {
        if (Build.VERSION.SDK_INT < 29) return -1
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.currentThermalStatus
    }

    private fun thermalHeadroom(ctx: Context): Double {
        if (Build.VERSION.SDK_INT < 30) return -1.0
        return try {
            val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
            val h = pm.getThermalHeadroom(0).toDouble()
            if (h.isNaN()) -1.0 else h
        } catch (_: Exception) {
            -1.0
        }
    }

    // ---------- Real-time temperature sensors ----------

    private data class Zone(val path: String, val category: String)

    private var zones: List<Zone>? = null

    private fun category(type: String): String? {
        val t = type.lowercase(Locale.US)
        if (t.contains("step") || t.contains("bcl") || t.contains("lvl")) return null
        return when {
            t.startsWith("cpu") || t.startsWith("cpuss") -> "CPU"
            t.startsWith("gpu") -> "GPU"
            t.startsWith("nsp") -> "AI chip"
            t.startsWith("ddr") -> "Memory"
            t.startsWith("xo-therm") || t.contains("skin") || t == "ac" -> "Body"
            t.startsWith("usb") -> "USB port"
            t.startsWith("wpc") -> "Wireless coil"
            t.startsWith("camera") -> "Camera"
            t.startsWith("mdmss") || t.startsWith("modem-lte") -> "Modem"
            t.startsWith("video") -> "Video"
            t.startsWith("pm") && t.endsWith("_tz") -> "Power chip"
            t.contains("battery") -> "Battery sensor"
            else -> null
        }
    }

    private fun loadZones(): List<Zone> {
        zones?.let { return it }
        val found = ArrayList<Zone>()
        val dirs = File("/sys/class/thermal").listFiles { f -> f.name.startsWith("thermal_zone") }
        dirs?.forEach { d ->
            try {
                val type = File(d, "type").readText().trim()
                val cat = category(type) ?: return@forEach
                val v = File(d, "temp").readText().trim().toLong()
                val c = if (abs(v) > 1000) v / 1000.0 else v.toDouble()
                if (c in 5.0..130.0) found.add(Zone(File(d, "temp").path, cat))
            } catch (_: Exception) {
            }
        }
        zones = found
        return found
    }

    /**
     * One reading per part of the phone. CPU and GPU use the average of their sensors
     * (single cores spike for a split second, which made the CPU look hotter than it is);
     * the rest use their hottest sensor.
     */
    fun temperatures(): Map<String, Double> {
        val all = LinkedHashMap<String, MutableList<Double>>()
        for (z in loadZones()) {
            val v = readLong(z.path) ?: continue
            val c = if (abs(v) > 1000) v / 1000.0 else v.toDouble()
            if (c !in 5.0..130.0) continue
            all.getOrPut(z.category) { ArrayList() }.add(c)
        }
        return all.mapValues { (k, l) -> if (k == "CPU" || k == "GPU") l.average() else l.max() }
    }

    private var xoZone: String? = null
    private var xoSearched = false

    /**
     * "Phone temperature" = how warm the phone's body is (what you feel, and what Samsung uses
     * for heat warnings). Android keeps its own "skin" sensor private, so Satas estimates it:
     * battery sensor + 30 % of the gap to the board sensor (xo-therm). Checked against
     * Android's skin reading on this phone: within about 0.2 °C.
     */
    fun phoneTemp(ctx: Context): Double {
        val bat = battery(ctx)["tempC"] as Double
        if (!xoSearched) {
            xoSearched = true
            xoZone = File("/sys/class/thermal").listFiles { f -> f.name.startsWith("thermal_zone") }?.firstNotNullOfOrNull { d ->
                try { if (File(d, "type").readText().trim().startsWith("xo-therm")) File(d, "temp").path else null } catch (_: Exception) { null }
            }
        }
        val xo = xoZone?.let { readLong(it) }?.let { if (abs(it) > 1000) it / 1000.0 else it.toDouble() }
        if (xo == null || xo !in 5.0..110.0 || xo <= bat) return bat
        return bat + (xo - bat) * 0.3
    }

    fun live(ctx: Context): Map<String, Any?> {
        val freqs = cpuFreqs()
        val chip = if (Build.VERSION.SDK_INT >= 31) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.HARDWARE
        return mapOf(
            "model" to "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}",
            "android" to Build.VERSION.RELEASE,
            "chip" to chip,
            "cores" to freqs.size,
            "cpuFreqs" to freqs,
            "cpuLoad" to cpuLoadEstimate(freqs),
            "memory" to memory(ctx),
            "battery" to battery(ctx),
            "batteryHealth" to batteryHealth(ctx),
            "thermal" to thermalStatus(ctx),
            "headroom" to thermalHeadroom(ctx),
            "temps" to temperatures(),
            "phoneTemp" to phoneTemp(ctx),
            "rxTotal" to TrafficStats.getTotalRxBytes(),
            "txTotal" to TrafficStats.getTotalTxBytes(),
            "uptimeMs" to SystemClock.elapsedRealtime(),
        )
    }

    /** One CSV line for the all-day history:
     *  timeMs,level,plugged,currentMa,counterUah,cpuLoad,ramUsedPct,tempC,thermal,cpuTempC */
    fun sampleLine(ctx: Context): String {
        val b = battery(ctx)
        val m = memory(ctx)
        val total = m["total"] as Long
        val avail = m["avail"] as Long
        val ramPct = if (total > 0) (total - avail) * 100.0 / total else -1.0
        val cpu = cpuLoadEstimate(cpuFreqs())
        val cpuTemp = temperatures()["CPU"] ?: -1.0
        return listOf(
            System.currentTimeMillis(),
            b["level"],
            if (b["plugged"] == true) 1 else 0,
            "%.1f".format(Locale.US, b["currentMa"] as Double),
            b["counterUah"],
            "%.1f".format(Locale.US, cpu),
            "%.1f".format(Locale.US, ramPct),
            b["tempC"],
            thermalStatus(ctx),
            "%.1f".format(Locale.US, cpuTemp),
        ).joinToString(",")
    }
}
