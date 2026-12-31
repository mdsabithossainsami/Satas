package com.satas.phone

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.TrafficStats
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.max

/**
 * Background service:
 *  - records one sample per minute (battery, CPU, RAM, temperature)
 *  - logs USB, charger and Bluetooth connections and critical alerts
 *  - optional status-bar speed meter, updated every second
 */
class MonitorService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private lateinit var nm: NotificationManager

    private var lastSample = 0L
    private var lastRx = -1L
    private var lastTx = -1L
    private var lastT = 0L
    private var todayWifi = 0L
    private var todayMobile = 0L
    private var lastDataQuery = 0L
    private var meterShown = false
    private var lastChecks = 0L
    private var lastLimitCheck = 0L
    private var lastDay = ""
    private var cpuTemp = -1.0
    private var phoneTemp = -1.0
    private var lastTempRead = 0L

    // alert state, so each alert is logged once until it clears
    private var lowBattery = false
    private var hotBattery = false
    private var lowRam = false
    private var badHealth = false
    private var lastThermal = 0
    private var thermalLoaded = false
    private var lastUsb: String? = null
    private var thermalListener: Any? = null

    private val tick = object : Runnable {
        override fun run() {
            io.execute { work() }
            handler.postDelayed(this, if (Prefs.meterOn(this@MonitorService)) 1000L else 30_000L)
        }
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            io.execute { try { onBroadcast(i) } catch (_: Exception) {} }
        }
    }

    override fun onCreate() {
        super.onCreate()
        SensorLog.start(this)
        nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CH_RECORD, "Background recorder", NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                }
            )
            nm.createNotificationChannel(
                NotificationChannel(CH_ALERT, "Alerts, limits and reminders", NotificationManager.IMPORTANCE_HIGH)
            )
            try { nm.deleteNotificationChannel("speed_meter_v2") } catch (_: Exception) {}
            nm.createNotificationChannel(
                NotificationChannel(CH_METER, "Status bar speed meter", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
            )
        }
        val n = baseNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIF_ID, n)
        }
        running = true

        val f = IntentFilter().apply {
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(NetInfo.USB_STATE)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(BluetoothAdapter.ACTION_STATE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, f, Context.RECEIVER_EXPORTED)
        else registerReceiver(receiver, f)

        if (Build.VERSION.SDK_INT >= 29) {
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            val l = PowerManager.OnThermalStatusChangedListener { s -> io.execute { onThermal(s) } }
            pm.addThermalStatusListener(l)
            thermalListener = l
        }
        io.execute { HistoryStore.cleanup(this) }
        handler.post(tick)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Settings changed: run now so the meter appears/disappears right away.
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        try { unregisterReceiver(receiver) } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= 29) {
            (thermalListener as? PowerManager.OnThermalStatusChangedListener)?.let {
                (getSystemService(POWER_SERVICE) as PowerManager).removeThermalStatusListener(it)
            }
        }
        io.shutdown()
        running = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // ---------- periodic work ----------

    private fun work() {
        try {
            val now = System.currentTimeMillis()
            if (Prefs.recordingOn(this) && now - lastSample >= 59_000) {
                lastSample = now
                HistoryStore.append(this, StatsReader.sampleLine(this))
                checkAlerts()
                try {
                    val b = StatsReader.battery(this)
                    BatteryTracker.onSample(this, b)
                    for ((id, title, text) in BatteryTracker.checkAlerts(this, b)) alert(id, title, text)
                } catch (_: Exception) {}
            }
            if (now - lastChecks >= 60_000) {
                lastChecks = now
                minuteChecks(now)
            }
            if (Prefs.meterOn(this)) {
                updateMeter()
            } else if (meterShown) {
                meterShown = false
                lastRx = -1
                nm.notify(NOTIF_ID, baseNotification())
            }
        } catch (_: Exception) {
        }
    }

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    /** Tapping the speed meter opens a small window with today's data per app. */
    private fun openPopup(): PendingIntent = PendingIntent.getActivity(
        this, 1, Intent(this, UsagePopupActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    private fun alert(id: Int, title: String, text: String, big: Boolean = false) {
        val b = builder(CH_ALERT)
            .setSmallIcon(R.drawable.ic_stat_satas)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp())
            .setAutoCancel(true)
            // on the lock screen show only "Satas" until you unlock (tasks and events are private)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(builder(CH_ALERT).setSmallIcon(R.drawable.ic_stat_satas).setContentTitle("Satas").setContentText("Unlock to see this reminder").build())
        if (big) b.setStyle(Notification.BigTextStyle().bigText(text))
        nm.notify(id, b.build())
    }

    // ---------- once a minute: data plan, screen-time limits, task reminders, music reports ----------

    private fun json(key: String): JSONObject? = try { Prefs.get(this, key)?.let { JSONObject(it) } } catch (_: Exception) { null }

    private var lastMusicSave = 0L

    private fun minuteChecks(now: Long) {
        val day = HistoryStore.dayKey()
        if (day != lastDay) {
            if (lastDay.isNotEmpty()) {
                HistoryStore.daySummary(this, 1) // save yesterday's charging summary
                HistoryStore.cleanup(this)
            }
            lastDay = day
        }
        try { checkPlan(now) } catch (_: Exception) {}
        if (now - lastLimitCheck >= 120_000) {
            lastLimitCheck = now
            try { checkLimits(day) } catch (_: Exception) {}
        }
        try { checkTasks(now) } catch (_: Exception) {}
        try { checkEvents(now) } catch (_: Exception) {}
        try { WifiHistory.tick(this) } catch (_: Exception) {}
        WifiWatch.tick(this, now) { n, names -> handler.post { alert(8801, if (n == 1) "New device on your Wi-Fi" else "$n new devices on your Wi-Fi", "$names. Open Wi-Fi safety to check.") } }
        try { TetherHistory.tick(this) } catch (_: Exception) {}
        // a long mix is saved now and then, so nothing is lost if Android closes Satas
        if (now - lastMusicSave >= 300_000) { lastMusicSave = now; try { MusicTracker.flushAll() } catch (_: Exception) {} }
        try { checkMusicReports(day) } catch (_: Exception) {}
    }

    /** Mobile data pack: warn at 80 % and 100 %. */
    private fun checkPlan(now: Long) {
        val p = json("plan") ?: return
        // pack size plus any extra data bought, and your own correction of the used amount
        val mb = p.optDouble("mb", 0.0) + p.optDouble("extra", 0.0)
        val start = p.optLong("start", 0)
        val days = p.optInt("days", 30)
        if (mb <= 0 || start <= 0) return
        val end = start + days * 86_400_000L
        if (now > end || !DataUsage.hasAccess(this)) return
        val d = DataUsage.deviceTotals(this, start, now)
        val used = ((d[2] + d[3]) / 1048576.0 + p.optDouble("adjust", 0.0)).coerceAtLeast(0.0)
        val pct = used / mb * 100
        val done = Prefs.get(this, "plan_alerts") ?: ""
        for (level in listOf(100, 80)) {
            val tag = "$start:$level"
            if (pct >= level && !done.split(',').contains(tag)) {
                Prefs.put(this, "plan_alerts", "$done,$tag")
                alert(
                    2001, if (level >= 100) "Mobile data pack used up" else "80% of mobile data used",
                    String.format(Locale.US, "%.0f MB of %.0f MB used", used, mb)
                )
                break
            }
        }
    }

    /** Screen-time limits for the whole phone and for single apps. */
    @Suppress("UNCHECKED_CAST")
    private fun checkLimits(day: String) {
        val l = json("limits") ?: return
        val total = l.optInt("total", 0)
        val apps = l.optJSONObject("apps")
        if (total <= 0 && (apps == null || apps.length() == 0)) return
        if (!DataUsage.hasAccess(this)) return
        val d = ScreenActivity.data(this, 0)
        val doneRaw = Prefs.get(this, "limit_alerts") ?: ""
        val done = if (doneRaw.startsWith("$day|")) doneRaw.removePrefix("$day|").split(',').toMutableSet() else mutableSetOf()
        var changed = false
        val screenMin = (d["screenMs"] as Long) / 60_000
        if (total in 1..screenMin && "total" !in done) {
            done += "total"; changed = true
            alert(3000, "You're overusing your phone", "Screen time today: ${MusicReport.fmtDuration(screenMin * 60_000)} (limit ${MusicReport.fmtDuration(total * 60_000L)})")
        }
        if (apps != null) {
            for (a in d["topApps"] as List<Map<String, Any?>>) {
                val pkg = a["pkg"] as String
                val lim = apps.optInt(pkg, 0)
                val min = (a["ms"] as Long) / 60_000
                if (lim in 1..min && pkg !in done) {
                    done += pkg; changed = true
                    alert(3001 + (pkg.hashCode() and 0xfff), "Time limit reached: ${a["name"]}",
                        "${MusicReport.fmtDuration(min * 60_000)} today (limit ${MusicReport.fmtDuration(lim * 60_000L)})")
                }
            }
        }
        if (changed) Prefs.put(this, "limit_alerts", "$day|" + done.joinToString(","))
    }

    /** Daily tasks with a reminder time. */
    /** Calendar events (programs, functions, birthdays): remind at their time, repeating ones on every matching day. */
    private fun checkEvents(now: Long) {
        val raw = Prefs.get(this, "events") ?: return
        val list = try { JSONArray(raw) } catch (_: Exception) { return }
        val done = (Prefs.get(this, "event_alerts") ?: "").split(',').toMutableSet()
        val today = HistoryStore.dayKey()
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
        var changed = false
        for (i in 0 until list.length()) {
            val e = list.optJSONObject(i) ?: continue
            val time = e.optString("time", "")
            val date = e.optString("date", "")
            if (time.isEmpty() || date.length < 10) continue
            val matches = when (e.optString("repeat", "none")) {
                "yearly" -> date.substring(5) == today.substring(5)
                "monthly" -> date.substring(8) == today.substring(8)
                "weekly" -> try {
                    val c1 = java.util.Calendar.getInstance().apply { this.time = SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(date)!! }
                    c1.get(java.util.Calendar.DAY_OF_WEEK) == java.util.Calendar.getInstance().get(java.util.Calendar.DAY_OF_WEEK)
                } catch (_: Exception) { false }
                else -> date == today
            }
            if (!matches || today < date) continue
            val tag = "${e.optString("id")}:$today"
            if (tag in done) continue
            val at: Date = try { fmt.parse("$today $time") } catch (_: Exception) { null } ?: continue
            if (at.time <= now && now - at.time < 6 * 3600_000L) {
                done += tag; changed = true
                alert(4500 + (tag.hashCode() and 0xfff), "Today: ${e.optString("title")}", e.optString("note").ifEmpty { "At $time" })
            }
        }
        if (changed) Prefs.put(this, "event_alerts", done.filter { it.isNotEmpty() }.takeLast(300).joinToString(","))
    }

    private fun checkTasks(now: Long) {
        val raw = Prefs.get(this, "tasks") ?: return
        val list = try { JSONArray(raw) } catch (_: Exception) { return }
        val done = (Prefs.get(this, "task_alerts") ?: "").split(',').toMutableSet()
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
        var changed = false
        for (i in 0 until list.length()) {
            val t = list.optJSONObject(i) ?: continue
            if (t.optBoolean("done")) continue
            val time = t.optString("time", "")
            val date = t.optString("date", "")
            val id = t.optString("id")
            if (time.isEmpty() || date.isEmpty() || id in done) continue
            val at: Date = try { fmt.parse("$date $time") } catch (_: Exception) { null } ?: continue
            if (at.time <= now && now - at.time < 6 * 3600_000L) {
                done += id; changed = true
                alert(4000 + (id.hashCode() and 0xfff), "Reminder: ${t.optString("title")}", t.optString("note").ifEmpty { "Due at $time" })
            }
        }
        if (changed) Prefs.put(this, "task_alerts", done.filter { it.isNotEmpty() }.takeLast(300).joinToString(","))
    }

    /** Daily (10 PM), weekly (Sunday 10 PM) and monthly (last day, 10 PM) music reports. */
    private fun checkMusicReports(day: String) {
        val s = json("music_reports") ?: return
        val c = Calendar.getInstance()
        if (c.get(Calendar.HOUR_OF_DAY) < 22) return
        fun send(kind: String, days: Int, id: Int) {
            val key = "music_last_$kind"
            if (Prefs.get(this, key) == day) return
            Prefs.put(this, key, day)
            val (title, text) = MusicReport.text(this, days) ?: return
            alert(id, title, text, big = true)
        }
        if (s.optBoolean("daily")) send("daily", 1, 5001)
        if (s.optBoolean("weekly") && c.get(Calendar.DAY_OF_WEEK) == Calendar.SUNDAY) send("weekly", 7, 5002)
        if (s.optBoolean("monthly") && c.get(Calendar.DAY_OF_MONTH) == c.getActualMaximum(Calendar.DAY_OF_MONTH)) send("monthly", 30, 5003)
    }

    private fun builder(channel: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channel)
        else @Suppress("DEPRECATION") Notification.Builder(this)

    private fun baseNotification(): Notification = builder(CH_RECORD)
        .setSmallIcon(R.drawable.ic_stat_satas)
        .setContentTitle("Satas is recording")
        .setContentText("Battery, temperature, USB and Bluetooth activity")
        .setContentIntent(openApp())
        .setOngoing(true)
        .setShowWhen(false)
        .build()

    private fun fmtBytes(b: Long): String = when {
        b < 1024 -> "$b B"
        b < 1024 * 1024 -> String.format(Locale.US, "%.0f KB", b / 1024.0)
        b < 1024L * 1024 * 1024 -> String.format(Locale.US, "%.1f MB", b / 1048576.0)
        else -> String.format(Locale.US, "%.2f GB", b / 1073741824.0)
    }

    private fun updateMeter() {
        val rx = TrafficStats.getTotalRxBytes()
        val tx = TrafficStats.getTotalTxBytes()
        val t = SystemClock.elapsedRealtime()
        var down = 0.0
        var up = 0.0
        if (lastRx >= 0 && t > lastT) {
            val s = (t - lastT) / 1000.0
            down = max(0.0, (rx - lastRx) / s)
            up = max(0.0, (tx - lastTx) / s)
        }
        lastRx = rx; lastTx = tx; lastT = t

        val now = System.currentTimeMillis()
        if (now - lastDataQuery > 60_000 && DataUsage.hasAccess(this)) {
            lastDataQuery = now
            val d = DataUsage.deviceTotals(this, DataUsage.startOfDay(0), now)
            todayWifi = d[0] + d[1]
            todayMobile = d[2] + d[3]
        }
        if (t - lastTempRead > 3000) {
            lastTempRead = t
            cpuTemp = StatsReader.temperatures()["CPU"] ?: -1.0
            phoneTemp = StatsReader.phoneTemp(this)
        }
        val icon: Icon = SpeedMeter.icon(this, down + up)
        val speedText = "↓ ${SpeedMeter.text(down)}  ↑ ${SpeedMeter.text(up)}"
        val todayText = "Wi-Fi ${fmtBytes(todayWifi)} · Mobile ${fmtBytes(todayMobile)}"
        // The phone temperature sits small at the end of the speed row (and in the header when expanded).
        val tempText = if (phoneTemp > 0) String.format(Locale.US, "%.0f°C", phoneTemp) else null
        val rv = RemoteViews(packageName, R.layout.notif_meter).apply {
            setTextViewText(R.id.speed, speedText)
            setTextViewText(R.id.today, todayText)
            setTextViewText(R.id.temp, tempText ?: "")
        }
        val n = builder(CH_METER)
            .setSmallIcon(icon)
            .setContentTitle(speedText)
            .setContentText(todayText)
            .setCustomContentView(rv)
            .setStyle(Notification.DecoratedCustomViewStyle())
            .setSubText(tempText)
            .setContentIntent(openPopup())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .build()
        nm.notify(NOTIF_ID, n)
        meterShown = true
    }

    // ---------- alerts ----------

    private fun thermalName(s: Int) = when (s) {
        1 -> "Light"; 2 -> "Moderate"; 3 -> "Severe"; 4 -> "Critical"; 5 -> "Emergency"; 6 -> "Shutdown"
        else -> "Normal"
    }

    private fun onThermal(s: Int) {
        // Remember the last level across restarts/updates so the same heat state is not logged again and again.
        val sp = getSharedPreferences("phone_stats", MODE_PRIVATE)
        if (lastThermal == 0 && !thermalLoaded) {
            thermalLoaded = true
            if (System.currentTimeMillis() - sp.getLong("thermal_at", 0) < 3 * 3600_000L) lastThermal = sp.getInt("thermal", 0)
        }
        if (s != lastThermal) sp.edit().putInt("thermal", s).putLong("thermal_at", System.currentTimeMillis()).apply()
        if (s >= 2 && s > lastThermal) {
            HistoryStore.event(
                this, if (s >= 3) "CRITICAL" else "WARNING",
                "Phone is overheating (${thermalName(s)})",
                "Android started limiting speed to cool down"
            )
        }
        if (s < 2 && lastThermal >= 2) HistoryStore.event(this, "INFO", "Temperature back to normal")
        lastThermal = s
    }

    private fun checkAlerts() {
        val b = StatsReader.battery(this)
        val level = b["level"] as Int
        val plugged = b["plugged"] == true
        val temp = b["tempC"] as Double

        if (!lowBattery && level in 0..15 && !plugged) {
            lowBattery = true
            HistoryStore.event(this, if (level <= 5) "CRITICAL" else "WARNING", "Battery low", "$level% left")
        } else if (lowBattery && (level > 20 || plugged)) lowBattery = false

        if (!hotBattery && temp >= 43) {
            hotBattery = true
            HistoryStore.event(this, if (temp >= 47) "CRITICAL" else "WARNING", "Battery is hot", "${temp}°C")
        } else if (hotBattery && temp < 40) hotBattery = false

        val m = StatsReader.memory(this)
        if (!lowRam && m["low"] == true) {
            lowRam = true
            HistoryStore.event(this, "WARNING", "RAM almost full", "Android is closing background apps")
        } else if (lowRam && m["low"] != true) lowRam = false

        if (!badHealth && b["healthGood"] != true) {
            badHealth = true
            HistoryStore.event(this, "CRITICAL", "Battery health: ${b["health"]}", "Check the battery")
        }
        if (Build.VERSION.SDK_INT >= 29) onThermal(StatsReader.thermalStatus(this))
    }

    // ---------- USB / charger / Bluetooth log ----------

    private fun onBroadcast(i: Intent) {
        when (i.action) {
            Intent.ACTION_POWER_CONNECTED -> {
                Thread.sleep(800) // let the battery report the plug type
                val b = StatsReader.battery(this)
                val type = (b["plugType"] as String).ifEmpty { "Charger" }
                BatteryTracker.onPlug(this, true, b)
                HistoryStore.event(this, "CHARGER", "Charger connected", "$type • battery ${b["level"]}%")
            }
            Intent.ACTION_POWER_DISCONNECTED -> {
                val b = StatsReader.battery(this)
                BatteryTracker.onPlug(this, false, b)
                HistoryStore.event(this, "CHARGER", "Charger disconnected", "Battery ${b["level"]}%")
            }
            NetInfo.USB_STATE -> {
                val connected = i.getBooleanExtra("connected", false)
                val configured = i.getBooleanExtra("configured", false)
                val modes = NetInfo.usbModes(i)
                val state = if (!connected) "off" else if (configured) "on:" + modes.joinToString(",") else return
                if (lastUsb == null) { lastUsb = state; return } // initial state, not an event
                if (state == lastUsb) return
                lastUsb = state
                if (state == "off") {
                    HistoryStore.event(this, "USB", "USB data disconnected")
                } else {
                    HistoryStore.event(
                        this, "USB", "Connected to a computer",
                        if (modes.isEmpty()) "Charging only" else "Mode: " + modes.joinToString(", ")
                    )
                }
            }
            UsbManager.ACTION_USB_DEVICE_ATTACHED, UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                @Suppress("DEPRECATION")
                val d = i.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE)
                val name = listOfNotNull(d?.manufacturerName, d?.productName).joinToString(" ").ifEmpty { "USB device" }
                val attached = i.action == UsbManager.ACTION_USB_DEVICE_ATTACHED
                HistoryStore.event(this, "USB", if (attached) "USB device plugged in (OTG)" else "USB device removed", name)
            }
            BluetoothDevice.ACTION_ACL_CONNECTED, BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                @Suppress("DEPRECATION")
                val d = i.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)
                val connected = i.action == BluetoothDevice.ACTION_ACL_CONNECTED
                try { BtHistory.onConnection(this, d, connected) } catch (_: Exception) {}
                HistoryStore.event(
                    this, "BLUETOOTH",
                    (if (connected) "Connected: " else "Disconnected: ") + NetInfo.btName(d),
                    d?.address ?: ""
                )
            }
            BluetoothAdapter.ACTION_STATE_CHANGED -> {
                when (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                    BluetoothAdapter.STATE_ON -> HistoryStore.event(this, "BLUETOOTH", "Bluetooth turned on")
                    BluetoothAdapter.STATE_OFF -> HistoryStore.event(this, "BLUETOOTH", "Bluetooth turned off")
                }
            }
        }
    }

    companion object {
        const val CH_RECORD = "recorder_v2"
        const val CH_METER = "speed_meter_v3"
        const val CH_ALERT = "alerts_v1"
        const val NOTIF_ID = 1

        @Volatile
        var running = false

        fun start(ctx: Context) {
            val i = Intent(ctx, MonitorService::class.java)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }
    }
}

/** Starts the recorder again after the phone restarts or the app is updated. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (AppSpace.inside(context)) return
        // ignore anything else another app might send here
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            HistoryStore.event(context, "POWER", "Phone started")
        }
        if (Prefs.recordingOn(context) || Prefs.meterOn(context)) {
            try { MonitorService.start(context) } catch (_: Exception) {}
        }
    }
}
