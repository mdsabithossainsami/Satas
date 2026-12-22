package com.satas.phone

import android.accessibilityservice.AccessibilityService
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.RemoteViews
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Reel counter data. Everything stays on the phone in sealed prefs:
 *  - "reels"      {days: {"yyyy-MM-dd": {n, s, apps:{pkg:n}, h:[24]}}}  (kept 90 days)
 *  - "reel_cfg"   settings written by the Reels screen
 *  - "reel_state" lock/pass state owned by this side
 */
object Reels {
    const val TAG = "SatasReels"

    /** Apps with short videos. The value is the name shown in Satas. */
    val APPS = linkedMapOf(
        "com.instagram.android" to "Instagram",
        "com.instagram.lite" to "Instagram Lite",
        "com.google.android.youtube" to "YouTube Shorts",
        "com.facebook.katana" to "Facebook",
        "com.facebook.lite" to "Facebook Lite",
        "com.zhiliaoapp.musically" to "TikTok",
        "com.ss.android.ugc.trill" to "TikTok",
        "com.zhiliaoapp.musically.go" to "TikTok Lite",
        "com.snapchat.android" to "Snapchat",
        "video.like" to "Likee",
        "com.kwai.video" to "Kwai",
        "in.mohalla.video" to "Moj",
        "com.eterno.shortvideos" to "Josh",
    )

    private var days = JSONObject()
    private var loaded = false
    var cfg = JSONObject()
    var state = JSONObject()
    private val main = Handler(Looper.getMainLooper())
    private var appCtx: Context? = null

    private val dayFmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    fun dayKey(t: Long = System.currentTimeMillis()): String = dayFmt.format(Date(t))

    @Synchronized
    fun load(ctx: Context) {
        appCtx = ctx.applicationContext
        if (loaded) return
        days = try { JSONObject(Prefs.get(ctx, "reels") ?: "{}").optJSONObject("days") ?: JSONObject() } catch (_: Exception) { JSONObject() }
        reloadCfg(ctx)
        state = try { JSONObject(Prefs.get(ctx, "reel_state") ?: "{}") } catch (_: Exception) { JSONObject() }
        loaded = true
    }

    fun reloadCfg(ctx: Context) {
        cfg = try { JSONObject(Prefs.get(ctx, "reel_cfg") ?: "{}") } catch (_: Exception) { JSONObject() }
    }

    private fun day(k: String = dayKey()): JSONObject {
        var d = days.optJSONObject(k)
        if (d == null) {
            d = JSONObject().put("n", 0).put("s", 0).put("apps", JSONObject()).put("h", JSONArray(IntArray(24).toList()))
            days.put(k, d)
            prune()
        }
        return d
    }

    private fun prune() {
        val cut = dayKey(System.currentTimeMillis() - 90L * 86400000)
        val drop = ArrayList<String>()
        for (k in days.keys()) if (k < cut) drop.add(k)
        drop.forEach { days.remove(it) }
    }

    @Synchronized fun today(): Int = day().optInt("n")
    @Synchronized fun todaySeconds(): Int = day().optInt("s")
    @Synchronized fun count(k: String): Int = days.optJSONObject(k)?.optInt("n") ?: 0

    @Synchronized
    fun addReel(pkg: String) {
        val d = day()
        d.put("n", d.optInt("n") + 1)
        val apps = d.optJSONObject("apps") ?: JSONObject().also { d.put("apps", it) }
        apps.put(pkg, apps.optInt(pkg) + 1)
        val h = d.optJSONArray("h") ?: JSONArray(IntArray(24).toList()).also { d.put("h", it) }
        val hr = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        h.put(hr, h.optInt(hr) + 1)
        if (state.optInt("pass") > 0) state.put("pass", state.optInt("pass") - 1)
        saveSoon()
    }

    @Synchronized
    fun addSeconds(pkg: String, s: Int) {
        if (s <= 0) return
        val d = day()
        d.put("s", d.optInt("s") + s)
        val t = d.optJSONObject("t") ?: JSONObject().also { d.put("t", it) }
        t.put(pkg, t.optInt(pkg) + s)
        saveSoon()
    }

    private val saver = Runnable { saveNow() }
    private fun saveSoon() {
        main.removeCallbacks(saver)
        main.postDelayed(saver, 3000)
    }

    @Synchronized
    fun saveNow() {
        val c = appCtx ?: return
        Prefs.put(c, "reels", JSONObject().put("days", days).toString())
        Prefs.put(c, "reel_state", state.toString())
        try { ReelWidget.updateAll(c) } catch (_: Exception) {}
    }

    @Synchronized
    fun snapshot(ctx: Context): Map<String, Any?> {
        load(ctx)
        return mapOf(
            "days" to JSONObject().put("days", days).toString(),
            "state" to state.toString(),
            "on" to isOn(ctx),
            "apps" to APPS.entries.filter { installed(ctx, it.key) }.associate { it.key to it.value },
        )
    }

    private fun installed(ctx: Context, p: String) = try { ctx.packageManager.getPackageInfo(p, 0); true } catch (_: Exception) { false }

    fun isOn(ctx: Context): Boolean {
        val s = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(ctx, ReelWatch::class.java)
        return s.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    // ---- locks

    @Synchronized
    fun lockFor(minutes: Int) {
        val until = if (minutes < 0) {
            Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 1); set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0) }.timeInMillis
        } else System.currentTimeMillis() + minutes * 60000L
        state.put("lockUntil", until).put("pass", 0)
        saveNow()
    }

    @Synchronized
    fun endLock() {
        state.put("lockUntil", 0L)
        state.put("nightOff", nightKey(System.currentTimeMillis()))
        saveNow()
    }

    @Synchronized
    fun givePass(n: Int) {
        state.put("pass", n)
        saveNow()
    }

    private fun mins(s: String?): Int? {
        val p = s?.split(':') ?: return null
        if (p.size != 2) return null
        return (p[0].toIntOrNull() ?: return null) * 60 + (p[1].toIntOrNull() ?: return null)
    }

    /** The night a time belongs to (a 01:00 time belongs to the night that started the day before). */
    fun nightKey(t: Long): String {
        val from = mins(cfg.optJSONObject("night")?.optString("from")) ?: 23 * 60
        val c = Calendar.getInstance().apply { timeInMillis = t }
        val m = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        return if (m < from) dayKey(t - 86400000) else dayKey(t)
    }

    private fun inNight(t: Long, key: String = "night"): Boolean {
        val n = cfg.optJSONObject(key) ?: return false
        if (!n.optBoolean("on")) return false
        val from = mins(n.optString("from")) ?: return false
        val to = mins(n.optString("to")) ?: return false
        val c = Calendar.getInstance().apply { timeInMillis = t }
        val m = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        return if (from <= to) m in from until to else m >= from || m < to
    }

    private fun hm(t: Long): String = android.text.format.DateFormat.getTimeFormat(appCtx).format(Date(t))

    /** Reels switched off for this app (the app itself still works). */
    fun blocked(pkg: String) = cfg.optJSONObject("block")?.optBoolean(pkg) == true

    fun appLimit(pkg: String) = cfg.optJSONObject("appLimits")?.optInt(pkg) ?: 0

    @Synchronized fun todayIn(pkg: String): Int = day().optJSONObject("apps")?.optInt(pkg) ?: 0

    /** Why reels are locked right now, or null. [pkg] adds that app's own daily limit. */
    @Synchronized
    fun lockReason(pkg: String? = null): String? {
        if (state.optInt("pass") > 0) return null
        val now = System.currentTimeMillis()
        val until = state.optLong("lockUntil")
        if (until > now) return "Locked until ${hm(until)}."
        if (inNight(now) && state.optString("nightOff") != nightKey(now)) {
            val n = cfg.optJSONObject("night")!!
            return "Night lock is on, ${n.optString("from")} to ${n.optString("to")}. Sleep beats one more reel."
        }
        if (inNight(now, "focus")) {
            val f = cfg.optJSONObject("focus")!!
            return "Focus hours, ${f.optString("from")} to ${f.optString("to")}. Reels can wait, your work can't."
        }
        val limit = cfg.optInt("limit")
        val t = today()
        if (limit > 0 && cfg.optBoolean("lockAtLimit") && t >= limit) return "You watched $t reels today. Your limit is $limit."
        if (pkg != null) {
            val al = appLimit(pkg)
            val n = todayIn(pkg)
            if (al > 0 && n >= al) return "You watched $n reels in ${APPS[pkg] ?: "this app"} today. Its limit is $al."
        }
        return null
    }
}

/**
 * Counts reels / shorts you swipe in Instagram, YouTube, Facebook, TikTok and other short-video apps.
 * It only listens to those apps (see res/xml/reel_watch.xml), never reads what you type, and keeps
 * everything on the phone.
 */
class ReelWatch : AccessibilityService() {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var wm: WindowManager
    private var screenH = 2400
    private var screenW = 1080

    private var inReels = false
    private var reelPkg = ""
    private var lastCountAt = 0L
    private var lastTick = 0L
    private var lastProbe = 0L
    private var pausedOk = 0L

    private var lockView: View? = null
    private var bubble: TextView? = null
    private var pauseView: View? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        val m = resources.displayMetrics
        screenH = maxOf(m.heightPixels, m.widthPixels)
        screenW = minOf(m.heightPixels, m.widthPixels)
        Reels.load(this)
        if (Build.VERSION.SDK_INT >= 26) {
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(
                NotificationChannel(CH, "Reels limit", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        registerReceiver(screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF))
        instance = this
        watchPkgs()
    }

    /** Short-video apps, plus the apps you locked in Satas (App lock). */
    fun watchPkgs() {
        try {
            val info = serviceInfo ?: return
            info.packageNames = (Reels.APPS.keys + AppLock.lockedPkgs(this)).toTypedArray()
            serviceInfo = info
        } catch (_: Exception) {}
    }

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) { AppLock.clear(); leave() }
    }

    override fun onDestroy() {
        instance = null
        try { unregisterReceiver(screenOff) } catch (_: Exception) {}
        leave()
        Reels.saveNow()
        super.onDestroy()
    }

    override fun onInterrupt() {}

    private val debug get() = Reels.cfg.optBoolean("debug")

    override fun onAccessibilityEvent(e: AccessibilityEvent) {
        val pkg = e.packageName?.toString() ?: return
        if (pkg in AppLock.lockedPkgs(this)) AppLock.onEvent(this, pkg)
        if (pkg !in Reels.APPS) return
        when (e.eventType) {
            AccessibilityEvent.TYPE_VIEW_SCROLLED -> onScroll(pkg, e)
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED, AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED -> {
                val now = System.currentTimeMillis()
                if (e.eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED && now - lastProbe < 900) return
                lastProbe = now
                probe(pkg)
            }
        }
    }

    // ---- detecting the reel player

    /** View ids of the full-screen reel players. Found by looking at the apps with Satas' debug log. */
    private val playerIds = mapOf(
        "com.instagram.android" to listOf("clips_viewer_view_pager", "clips_viewer_pager", "clips_swipe_refresh_container"),
        "com.google.android.youtube" to listOf("reel_recycler", "reel_watch_player", "reel_player_page_container"),
        "com.facebook.katana" to listOf("reels_viewer", "video_home_reels"),
    )

    /** Whole app is short videos (any full-screen vertical pager counts). */
    private val allShort = setOf("com.zhiliaoapp.musically", "com.ss.android.ugc.trill", "com.zhiliaoapp.musically.go", "video.like",
        "com.kwai.video", "in.mohalla.video", "com.eterno.shortvideos")

    private fun idOf(n: AccessibilityNodeInfo?): String = n?.viewIdResourceName?.substringAfter(":id/") ?: ""

    private fun bigPager(n: AccessibilityNodeInfo): Boolean {
        val r = Rect()
        n.getBoundsInScreen(r)
        return r.height() >= screenH * 0.72 && r.width() >= screenW * 0.9
    }

    /** Apps whose reel player has no stable view id: find it by its shape instead. */
    private fun byShape(pkg: String) = pkg in allShort || pkg == "com.facebook.katana" || pkg == "com.facebook.lite" || pkg == "com.snapchat.android"

    /**
     * A reel player looks like a full-screen list that shows exactly one item at a time and moves up and down.
     * oneItem = the list shows one item (from the scroll event, or by counting its visible children).
     */
    private fun reelShaped(n: AccessibilityNodeInfo, oneItem: Boolean?): Boolean {
        val cls = n.className?.toString() ?: ""
        if (!(cls.contains("ViewPager") || cls.contains("RecyclerView"))) return false
        if (!bigPager(n)) return false
        val r = Rect().also { n.getBoundsInScreen(it) }
        if (r.top > screenH * 0.06) return false // a list under a toolbar is a feed, not the reel player
        val ci = n.collectionInfo
        if (ci != null && ci.columnCount > 1 && ci.rowCount <= 1) return false // sideways (stories, photo albums)
        if (oneItem != null) return oneItem
        var big = 0
        for (i in 0 until n.childCount) {
            val c = n.getChild(i) ?: continue
            if (!c.isVisibleToUser) continue
            val cr = Rect().also { c.getBoundsInScreen(it) }
            if (cr.height() >= r.height() * 0.3) big++
        }
        return big == 1
    }

    private fun isPlayer(pkg: String, n: AccessibilityNodeInfo, e: AccessibilityEvent? = null): Boolean {
        val id = idOf(n)
        playerIds[pkg]?.let { ids -> if (ids.any { id == it }) return true }
        if (byShape(pkg)) {
            val one = if (e != null && e.fromIndex >= 0) e.fromIndex == e.toIndex else null
            return reelShaped(n, one)
        }
        return false
    }

    /** Looks for the reel player on screen (when a screen opens or changes). */
    private fun probe(pkg: String) {
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() != pkg) return
        val found = findPlayer(pkg, root)
        if (debug) Log.d(Reels.TAG, "probe $pkg found=$found")
        if (found) enter(pkg) else if (inReels && reelPkg == pkg) leave()
    }

    private fun findPlayer(pkg: String, root: AccessibilityNodeInfo): Boolean {
        playerIds[pkg]?.forEach { id ->
            val l = root.findAccessibilityNodeInfosByViewId("$pkg:id/$id")
            if (l.any { it.isVisibleToUser }) return true
        }
        if (pkg in allShort) return true
        if (byShape(pkg)) {
            // look through the screen for a full-screen one-at-a-time list
            val q = ArrayDeque<AccessibilityNodeInfo>()
            q.add(root)
            var seen = 0
            while (q.isNotEmpty() && seen < 300) {
                val n = q.removeFirst()
                seen++
                if (!n.isVisibleToUser) continue
                if (reelShaped(n, null)) return true
                for (i in 0 until n.childCount) n.getChild(i)?.let { q.add(it) }
            }
        }
        return false
    }

    private fun onScroll(pkg: String, e: AccessibilityEvent) {
        val src = e.source ?: return
        val r = Rect().also { src.getBoundsInScreen(it) }
        if (debug) {
            Log.d(Reels.TAG, "scroll $pkg id=${idOf(src)} cls=${src.className} from=${e.fromIndex} to=${e.toIndex} items=${e.itemCount} " +
                "sy=${e.scrollY} dy=${if (Build.VERSION.SDK_INT >= 28) e.scrollDeltaY else 0} bounds=$r")
        }
        val inPlayer = isPlayer(pkg, src, e) || (inReels && reelPkg == pkg && r.height() >= screenH * 0.6 && r.width() >= screenW * 0.9)
        if (!inPlayer) return
        enter(pkg)
        // Only a real swipe counts: the page moved a good part of the screen, or the pager moved to another item.
        // Small moves (captions, buttons, a finger resting on the screen) are ignored.
        val dy = if (Build.VERSION.SDK_INT >= 28) e.scrollDeltaY else -1
        val idx = e.fromIndex
        if (dy > 0) movedPx += dy else if (dy < 0 && dy != -1) movedPx += -dy
        val bigMove = movedPx >= screenH * 0.12
        val cls = src.className?.toString() ?: ""
        if (idx >= 0 && e.itemCount > 1 && (cls.contains("Pager") || cls.contains("Recycler"))) {
            // The player is a pager that says which reel is showing (Instagram, TikTok…): a higher number = a new reel.
            if (lastFrom < 0) {
                lastFrom = idx
                if (bigMove) newReel(pkg) // first swipe away from the reel you opened
            } else if (idx > lastFrom) {
                // a fast flick can skip past a reel between two events: count each one (but not a big jump)
                val skipped = minOf(idx - lastFrom, 3)
                lastFrom = idx
                repeat(skipped) { i -> if (i == 0) newReel(pkg) else { lastCountAt = 0; countReel(pkg) } }
            }
            if (bigMove) movedPx = 0
            return
        }
        val unknown = dy == -1
        if (!(bigMove || unknown)) {
            // A quick flick can report only a small move before the reel snaps over.
            // Look once more after it settles, but only count when most labels changed.
            if (dy != 0) {
                main.removeCallbacks(sigCheckStrict)
                main.postDelayed(sigCheckStrict, 1500)
            }
            return
        }
        movedPx = 0
        // A swipe sends several scroll events. Wait until it settles, then see if a different reel is showing.
        main.removeCallbacks(sigCheck)
        main.removeCallbacks(sigCheckLate)
        main.removeCallbacks(sigCheckStrict)
        main.postDelayed(sigCheck, 700)
        main.postDelayed(sigCheckLate, 1800)
    }

    // ---- telling reels apart
    // After a swipe, Satas looks at the short labels on screen (the creator's name, the caption, the song).
    // When several of them are new, a new reel is showing. The labels are only compared in memory, never saved.

    private var lastSig: Set<String>? = null
    private var movedPx = 0
    private var lastFrom = -1
    private val sigCheck = Runnable { checkSig() }
    private val sigCheckLate = Runnable { checkSig() }
    private val sigCheckStrict = Runnable { checkSig(strict = true) }
    private val numberLike = Regex("^[\\d.,:%+\\-\\s]*[KMBkmb]?$")

    private fun signature(): Set<String> {
        val root = rootInActiveWindow ?: return emptySet()
        if (root.packageName?.toString() != reelPkg) return emptySet()
        val out = HashSet<String>()
        val stack = ArrayDeque<Pair<AccessibilityNodeInfo, Int>>()
        stack.add(root to 0)
        var seen = 0
        while (stack.isNotEmpty() && seen < 400) {
            val (n, depth) = stack.removeLast()
            seen++
            if (!n.isVisibleToUser) continue
            for (t in listOf(n.text, n.contentDescription)) {
                val v = t?.toString()?.trim() ?: continue
                // skip counters (likes, views, time) and tiny labels that look the same on every reel
                if (v.length < 4 || v.length > 300 || numberLike.matches(v)) continue
                out.add(v.take(80))
            }
            if (depth < 30) for (i in 0 until n.childCount) n.getChild(i)?.let { stack.add(it to depth + 1) }
        }
        return out
    }

    private fun newReel(pkg: String) {
        if (debug) Log.d(Reels.TAG, "pager moved to $lastFrom")
        main.removeCallbacks(sigCheck)
        main.removeCallbacks(sigCheckLate)
        main.removeCallbacks(sigCheckStrict)
        lastSig = null
        countReel(pkg)
        main.postDelayed(sigCheck, 900)
    }

    private fun checkSig(strict: Boolean = false) {
        if (!inReels) return
        val sig = signature()
        if (sig.isEmpty()) return
        val old = lastSig
        if (old == null) {
            lastSig = sig
            return
        }
        // Buttons like "Share" stay the same on every reel, so look at how many labels are new
        val fresh = sig.filter { it !in old }
        val changed = if (strict) fresh.size >= 3 && fresh.size >= sig.size * 0.5 else fresh.size >= 2 && fresh.size >= sig.size * 0.35
        if (debug) Log.d(Reels.TAG, "sig ${sig.size} labels, ${fresh.size} new, changed=$changed")
        if (changed) {
            lastSig = sig
            countReel(reelPkg)
        }
    }

    private var blockedAt = 0L

    private fun enter(pkg: String) {
        if (inReels && reelPkg == pkg) return
        if (Reels.blocked(pkg)) {
            val now = System.currentTimeMillis()
            if (now - blockedAt < 1500) return
            blockedAt = now
            if (inReels) leave()
            reelPkg = pkg
            if (debug) Log.d(Reels.TAG, "blocked $pkg")
            try { android.widget.Toast.makeText(this, "Reels are off in ${Reels.APPS[pkg] ?: "this app"} (Satas)", android.widget.Toast.LENGTH_SHORT).show() } catch (_: Exception) {}
            exitReels()
            return
        }
        if (inReels) leave()
        inReels = true
        reelPkg = pkg
        lastSig = null
        movedPx = 0
        lastFrom = -1
        lastTick = System.currentTimeMillis()
        if (debug) Log.d(Reels.TAG, "enter $pkg")
        countReel(pkg) // the reel that is showing when you open the player
        main.postDelayed(sigCheck, 900) // remember what it looks like
        main.removeCallbacks(ticker)
        main.postDelayed(ticker, 1500)
        if (Reels.lockReason(pkg) == null && Reels.cfg.optBoolean("pause") && System.currentTimeMillis() - pausedOk > 10 * 60000) showPause()
    }

    private fun leave() {
        if (!inReels) return
        if (debug) Log.d(Reels.TAG, "leave $reelPkg")
        addTime()
        inReels = false
        bubbleUi?.dismissed = false
        lastSig = null
        main.removeCallbacks(ticker)
        main.removeCallbacks(sigCheck)
        main.removeCallbacks(sigCheckLate)
        main.removeCallbacks(sigCheckStrict)
        hideBubble()
        hideLock()
        hidePause()
    }

    private fun addTime() {
        val now = System.currentTimeMillis()
        val s = ((now - lastTick) / 1000).toInt()
        lastTick = now
        if (s in 1..120) Reels.addSeconds(reelPkg, s)
    }

    private val ticker = object : Runnable {
        override fun run() {
            if (!inReels) return
            val root = rootInActiveWindow
            val p = root?.packageName?.toString()
            if (p == null || p != reelPkg || !findPlayer(reelPkg, root)) {
                leave()
                return
            }
            addTime()
            checkLock()
            main.postDelayed(this, 1500)
        }
    }

    private fun countReel(pkg: String) {
        val now = System.currentTimeMillis()
        if (now - lastCountAt < 350) return
        lastCountAt = now
        Reels.addReel(pkg)
        val n = Reels.today()
        if (debug) Log.d(Reels.TAG, "count $pkg -> $n")
        updateBubble(n)
        nudge(n)
        checkLock()
    }

    // ---- nudges

    private fun nudge(n: Int) {
        val limit = Reels.cfg.optInt("limit")
        if (limit <= 0 || !Reels.cfg.optBoolean("nudges", true)) return
        val d = Reels.dayKey()
        val st = Reels.state
        val msg = when {
            n >= limit && st.optString("nudgedHit") != d -> { st.put("nudgedHit", d); "You hit $limit reels today." to "A new day starts at midnight." }
            limit >= 10 && n == limit - 5 && st.optString("nudgedNear") != d -> { st.put("nudgedNear", d); "5 more reels left" to "Your limit is $limit. Stop here today?" }
            else -> null
        } ?: return
        val pi = PendingIntent.getActivity(this, 41, Intent(this, MainActivity::class.java).putExtra("open", "reels"), PendingIntent.FLAG_IMMUTABLE)
        val b = (if (Build.VERSION.SDK_INT >= 26) android.app.Notification.Builder(this, CH) else @Suppress("DEPRECATION") android.app.Notification.Builder(this))
            .setSmallIcon(R.drawable.ic_stat_satas).setContentTitle(msg.first).setContentText(msg.second).setAutoCancel(true).setContentIntent(pi)
        try { (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(4501, b.build()) } catch (_: Exception) {}
    }

    // ---- overlays (accessibility overlays need no extra permission)

    private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    private fun text(s: String, size: Float, color: Int = Color.WHITE, bold: Boolean = false) = TextView(this).apply {
        text = s
        setTextColor(color)
        textSize = size
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
    }

    private fun button(label: String, primary: Boolean, onClick: () -> Unit) = TextView(this).apply {
        text = label
        textSize = 16f
        gravity = Gravity.CENTER
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        setTextColor(if (primary) Color.parseColor("#07101F") else Color.WHITE)
        background = GradientDrawable().apply {
            cornerRadius = dp(28f).toFloat()
            if (primary) {
                orientation = GradientDrawable.Orientation.LEFT_RIGHT
                colors = intArrayOf(Color.parseColor("#3EE6C8"), Color.parseColor("#4C8DFF"))
            } else {
                setColor(Color.parseColor("#22FFFFFF"))
                setStroke(dp(1f), Color.parseColor("#33FFFFFF"))
            }
        }
        setPadding(dp(20f), dp(15f), dp(20f), dp(15f))
        setOnClickListener { onClick() }
    }

    private fun card(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setPadding(dp(28f), dp(28f), dp(28f), dp(28f))
    }

    private fun fullScreen(content: View): FrameLayout = FrameLayout(this).apply {
        background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(Color.parseColor("#F00B1430"), Color.parseColor("#F5140B2A")))
        addView(content, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        isClickable = true
    }

    private fun overlayParams(full: Boolean) = WindowManager.LayoutParams(
        if (full) WindowManager.LayoutParams.MATCH_PARENT else WindowManager.LayoutParams.WRAP_CONTENT,
        if (full) WindowManager.LayoutParams.MATCH_PARENT else WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        if (full) WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        else WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
        PixelFormat.TRANSLUCENT,
    )

    private fun lp(top: Int = 0) = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(top.toFloat()) }

    private fun exitReels() {
        performGlobalAction(GLOBAL_ACTION_BACK)
        main.postDelayed({
            val r = rootInActiveWindow
            if (r != null && r.packageName?.toString() == reelPkg && findPlayer(reelPkg, r)) performGlobalAction(GLOBAL_ACTION_HOME)
        }, 700)
    }

    // ---- live counter over the reels (movable, can be hidden, several looks: see ReelBubble)
    private var bubbleUi: ReelBubble? = null

    private fun updateBubble(n: Int, animate: Boolean = true) {
        val until = Reels.state.optLong("bubbleHiddenUntil")
        if (until > System.currentTimeMillis()) return
        val b = bubbleUi ?: ReelBubble(this, wm).also { bubbleUi = it }
        b.update(n, Reels.cfg.optInt("limit"), animate)
    }

    private fun hideBubble() {
        bubbleUi?.hide()
    }

    /** Settings changed in Satas: redraw the counter in its new look right away. */
    fun onCfgChanged() {
        main.post {
            if (inReels) updateBubble(Reels.today(), animate = false) else hideBubble()
        }
    }

    fun resetBubble() {
        main.post { bubbleUi?.resetPosition() }
    }

    // "Still want reels?" pause
    private fun showPause() {
        if (pauseView != null) return
        val c = card()
        val n = Reels.today()
        c.addView(text("🤔", 48f))
        c.addView(text("Still want reels?", 26f, bold = true), lp(12))
        c.addView(text("You watched $n today. Take 5 seconds to think.", 15f, Color.parseColor("#B8E6E9FF")), lp(8))
        val watch = button("Wait 5", false) {}
        c.addView(button("Go back", true) { hidePause(); exitReels() }, lp(30))
        c.addView(watch, lp(12))
        val v = fullScreen(c)
        try { wm.addView(v, overlayParams(true)); pauseView = v } catch (_: Exception) { return }
        var left = 5
        val r = object : Runnable {
            override fun run() {
                if (pauseView == null) return
                left--
                if (left > 0) { watch.text = "Wait $left"; main.postDelayed(this, 1000) }
                else {
                    watch.text = "Watch anyway"
                    watch.setOnClickListener { pausedOk = System.currentTimeMillis(); hidePause() }
                }
            }
        }
        main.postDelayed(r, 1000)
    }

    private fun hidePause() {
        pauseView?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        pauseView = null
    }

    // lock screen over the reel player
    private fun checkLock() {
        if (!inReels) return
        val why = Reels.lockReason(reelPkg)
        if (why == null) { hideLock(); return }
        hidePause()
        if (lockView == null) showLock(why)
    }

    private fun showLock(why: String) {
        val c = card()
        c.addView(text("🔒", 52f))
        c.addView(text("Reels are locked", 28f, bold = true), lp(12))
        c.addView(text(why, 15f, Color.parseColor("#B8E6E9FF")), lp(10))
        c.addView(button("Exit reels", true) { hideLock(); exitReels() }, lp(32))
        if (!Reels.cfg.optBoolean("strict")) {
            c.addView(button("Unlock a few reels", false) { startChallenge(c) }, lp(12))
        } else {
            c.addView(text("Strict lock is on. It can't be ended early.", 13f, Color.parseColor("#73E6E9FF")), lp(16))
        }
        val v = fullScreen(c)
        try { wm.addView(v, overlayParams(true)); lockView = v } catch (_: Exception) {}
        try {
            val vib = getSystemService(VIBRATOR_SERVICE) as Vibrator
            if (Build.VERSION.SDK_INT >= 26) vib.vibrate(VibrationEffect.createOneShot(60, 120))
        } catch (_: Exception) {}
    }

    private fun hideLock() {
        stopSensors()
        lockView?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        lockView = null
    }

    // ---- unlock challenges

    private var sensorListener: SensorEventListener? = null
    private fun stopSensors() {
        sensorListener?.let { (getSystemService(SENSOR_SERVICE) as SensorManager).unregisterListener(it) }
        sensorListener = null
    }

    private fun startChallenge(c: LinearLayout) {
        val kind = Reels.cfg.optString("challenge", "facedown")
        c.removeAllViews()
        val title = text("", 24f, bold = true)
        val hint = text("", 15f, Color.parseColor("#B8E6E9FF"))
        val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply { max = 100; progress = 0 }
        c.addView(title)
        c.addView(hint, lp(10))
        c.addView(bar, lp(22))
        c.addView(button("Cancel", false) { hideLock(); checkLock() }, lp(28))
        val done = { onChallengeDone(c) }
        val sm = getSystemService(SENSOR_SERVICE) as SensorManager
        when (kind) {
            "hold" -> {
                val need = 20
                title.text = "Hold two fingers here"
                hint.text = "Keep two fingers on the screen for $need seconds."
                var start = 0L
                val tick = object : Runnable {
                    override fun run() {
                        if (start == 0L || lockView == null) return
                        val s = ((System.currentTimeMillis() - start) / 1000).toInt()
                        bar.progress = s * 100 / need
                        hint.text = "${need - s} seconds left. Don't let go."
                        if (s >= need) { start = 0; done() } else main.postDelayed(this, 250)
                    }
                }
                lockView?.setOnTouchListener { _, ev ->
                    when (ev.actionMasked) {
                        MotionEvent.ACTION_POINTER_DOWN -> if (ev.pointerCount >= 2 && start == 0L) { start = System.currentTimeMillis(); main.post(tick) }
                        MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> if (start != 0L) {
                            start = 0; bar.progress = 0; hint.text = "You let go. Start again with two fingers."
                        }
                    }
                    true
                }
            }
            "walk" -> {
                val need = 40
                val det = sm.getDefaultSensor(Sensor.TYPE_STEP_DETECTOR)
                if (det == null || (Build.VERSION.SDK_INT >= 29 && checkSelfPermission(android.Manifest.permission.ACTIVITY_RECOGNITION) != android.content.pm.PackageManager.PERMISSION_GRANTED)) {
                    waitChallenge(title, hint, bar, done)
                    return
                }
                title.text = "Walk $need steps"
                hint.text = "Get up and walk it off."
                var steps = 0
                val l = object : SensorEventListener {
                    override fun onSensorChanged(ev: SensorEvent) {
                        steps++
                        bar.progress = steps * 100 / need
                        hint.text = "${need - steps} steps to go"
                        if (steps >= need) { stopSensors(); done() }
                    }
                    override fun onAccuracyChanged(s: Sensor?, a: Int) {}
                }
                sensorListener = l
                sm.registerListener(l, det, SensorManager.SENSOR_DELAY_NORMAL)
            }
            "wait" -> waitChallenge(title, hint, bar, done)
            "math" -> mathChallenge(c, title, hint, bar, done)
            else -> {
                val need = 30
                title.text = "Put the phone face down"
                hint.text = "Keep it face down for $need seconds. It buzzes when you're done."
                val acc = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: run { waitChallenge(title, hint, bar, done); return }
                var start = 0L
                val l = object : SensorEventListener {
                    override fun onSensorChanged(ev: SensorEvent) {
                        val now = System.currentTimeMillis()
                        if (ev.values[2] < -7.5f) {
                            if (start == 0L) start = now
                            val s = ((now - start) / 1000).toInt()
                            bar.progress = s * 100 / need
                            if (s >= need) {
                                stopSensors()
                                try {
                                    val vib = getSystemService(VIBRATOR_SERVICE) as Vibrator
                                    if (Build.VERSION.SDK_INT >= 26) vib.vibrate(VibrationEffect.createOneShot(400, 200))
                                } catch (_: Exception) {}
                                done()
                            }
                        } else if (start != 0L) {
                            start = 0
                            bar.progress = 0
                            hint.text = "You picked it up. Face down again to restart."
                        }
                    }
                    override fun onAccuracyChanged(s: Sensor?, a: Int) {}
                }
                sensorListener = l
                sm.registerListener(l, acc, SensorManager.SENSOR_DELAY_UI)
            }
        }
    }

    /** Three sums in a row, each with four answers to tap. A wrong answer starts it over. */
    private fun mathChallenge(c: LinearLayout, title: TextView, hint: TextView, bar: ProgressBar, done: () -> Unit) {
        val need = 3
        var right = 0
        val rnd = java.util.Random()
        val row1 = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val row2 = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        c.addView(row1, c.indexOfChild(bar) + 1, lp(22))
        c.addView(row2, c.indexOfChild(row1) + 1, lp(10))
        fun next() {
            val a = 12 + rnd.nextInt(28)
            val b = 3 + rnd.nextInt(7)
            val ans = a * b
            title.text = "$a × $b = ?"
            hint.text = if (right == 0) "Solve $need in a row." else "${need - right} more to go"
            bar.progress = right * 100 / need
            val opts = linkedSetOf(ans)
            while (opts.size < 4) opts.add(ans + (if (rnd.nextBoolean()) 1 else -1) * (1 + rnd.nextInt(3)) * (if (rnd.nextBoolean()) b else 10))
            val list = opts.shuffled(rnd)
            row1.removeAllViews(); row2.removeAllViews()
            list.forEachIndexed { i, v ->
                val btn = button("$v", false) {
                    if (v == ans) {
                        right++
                        if (right >= need) { bar.progress = 100; row1.removeAllViews(); row2.removeAllViews(); done() } else next()
                    } else {
                        right = 0
                        try {
                            val vib = getSystemService(VIBRATOR_SERVICE) as Vibrator
                            if (Build.VERSION.SDK_INT >= 26) vib.vibrate(VibrationEffect.createOneShot(120, 180))
                        } catch (_: Exception) {}
                        next()
                        hint.text = "Wrong. Start again: $need in a row."
                    }
                }
                (if (i < 2) row1 else row2).addView(btn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = dp(5f); marginEnd = dp(5f) })
            }
        }
        next()
    }

    private fun waitChallenge(title: TextView, hint: TextView, bar: ProgressBar, done: () -> Unit) {
        val need = 120
        title.text = "Wait 2 minutes"
        val start = System.currentTimeMillis()
        val r = object : Runnable {
            override fun run() {
                if (lockView == null) return
                val s = ((System.currentTimeMillis() - start) / 1000).toInt()
                bar.progress = s * 100 / need
                hint.text = "Keep this screen open. ${need - s} seconds left."
                if (s >= need) done() else main.postDelayed(this, 500)
            }
        }
        main.post(r)
    }

    private fun onChallengeDone(c: LinearLayout) {
        lockView?.setOnTouchListener(null)
        c.removeAllViews()
        c.addView(text("Done 💪", 28f, bold = true))
        c.addView(text("How many reels do you want to watch?", 15f, Color.parseColor("#B8E6E9FF")), lp(10))
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        for (n in listOf(5, 10, 20)) {
            row.addView(button("$n", n == 5) { Reels.givePass(n); hideLock() },
                LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = dp(5f); marginEnd = dp(5f) })
        }
        c.addView(row, lp(24))
        c.addView(button("Never mind, exit", false) { hideLock(); exitReels() }, lp(14))
    }

    companion object {
        const val CH = "reels"
        @Volatile var instance: ReelWatch? = null
    }
}

/** Home-screen widget: today's reels and yesterday's. */
class ReelWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) = updateAll(ctx)

    companion object {
        fun updateAll(ctx: Context) {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, ReelWidget::class.java))
            if (ids.isEmpty()) return
            Reels.load(ctx)
            val n = Reels.today()
            val y = Reels.count(Reels.dayKey(System.currentTimeMillis() - 86400000))
            val limit = Reels.cfg.optInt("limit")
            val v = RemoteViews(ctx.packageName, R.layout.reel_widget)
            v.setTextViewText(R.id.rw_count, n.toString())
            v.setTextViewText(R.id.rw_label, if (limit > 0) "reels today · limit $limit" else "reels today")
            v.setTextViewText(R.id.rw_sub, when {
                !Reels.isOn(ctx) -> "Counting is off. Tap to fix."
                y == 0 -> "Satas is counting"
                n < y -> "${y - n} fewer than yesterday ($y)"
                else -> "vs $y yesterday"
            })
            val pi = PendingIntent.getActivity(ctx, 42, Intent(ctx, MainActivity::class.java).putExtra("open", "reels"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            v.setOnClickPendingIntent(R.id.rw_root, pi)
            mgr.updateAppWidget(ids, v)
        }
    }
}
