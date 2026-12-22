package com.satas.phone

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import java.io.File

/**
 * Lock chosen apps with the phone's own fingerprint / face / screen lock.
 * Uses the Satas reel counter (Accessibility) to notice when a chosen app opens. Nothing leaves the phone.
 * Setting: sealed pref "applock" = {on: bool, apps: {pkg: name}}.
 */
object AppLock {
    private const val GRACE = 30_000L // leave the app for longer than this and it locks again
    private val seen = HashMap<String, Long>()
    private val open = HashSet<String>()
    @Volatile var showing: String? = null
    private var lastLaunch = 0L
    private var cfg = JSONObject()
    private var loaded = false

    fun cfg(ctx: Context): JSONObject {
        if (!loaded) reload(ctx)
        return cfg
    }

    fun reload(ctx: Context) {
        cfg = try { JSONObject(Prefs.get(ctx, "applock") ?: "{}") } catch (_: Exception) { JSONObject() }
        loaded = true
    }

    fun save(ctx: Context, on: Boolean, apps: Map<String, String>) {
        val o = JSONObject().put("on", on).put("apps", JSONObject(apps))
        Prefs.put(ctx, "applock", o.toString())
        cfg = o
        loaded = true
        clear()
    }

    fun lockedPkgs(ctx: Context): Set<String> {
        val c = cfg(ctx)
        if (!c.optBoolean("on")) return emptySet()
        val a = c.optJSONObject("apps") ?: return emptySet()
        return a.keys().asSequence().toSet()
    }

    fun clear() = synchronized(this) { open.clear(); seen.clear() }

    fun unlock(pkg: String) = synchronized(this) { open.add(pkg); seen[pkg] = System.currentTimeMillis() }

    /** Called for every event from a locked app. Opens the lock screen when needed. */
    fun onEvent(ctx: Context, pkg: String) {
        val now = System.currentTimeMillis()
        val needLock = synchronized(this) {
            val last = seen[pkg] ?: 0L
            seen[pkg] = now
            if (pkg in open && now - last > GRACE) open.remove(pkg)
            pkg !in open
        }
        if (!needLock || showing == pkg || now - lastLaunch < 1200) return
        lastLaunch = now
        val name = cfg(ctx).optJSONObject("apps")?.optString(pkg) ?: pkg
        try {
            ctx.startActivity(Intent(ctx, AppLockActivity::class.java)
                .putExtra("pkg", pkg).putExtra("name", name)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS))
        } catch (_: Exception) {}
    }

    /** Apps you can open from the home screen, for the picker. */
    fun launchable(ctx: Context): List<Map<String, String>> {
        val pm = ctx.packageManager
        val i = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val list = if (Build.VERSION.SDK_INT >= 33) pm.queryIntentActivities(i, PackageManager.ResolveInfoFlags.of(0))
        else @Suppress("DEPRECATION") pm.queryIntentActivities(i, 0)
        return list.map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
            .filter { it.first != ctx.packageName }
            .distinctBy { it.first }
            .sortedBy { it.second.lowercase() }
            .map { mapOf("pkg" to it.first, "name" to it.second) }
    }
}

/** The lock screen over a locked app. */
class AppLockActivity : Activity() {
    private var pkg = ""

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        pkg = intent.getStringExtra("pkg") ?: run { finish(); return }
        AppLock.showing = pkg
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= 31) window.setHideOverlayWindows(true)
        val d = resources.displayMetrics.density
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#0B1020"))
            setPadding((32 * d).toInt(), 0, (32 * d).toInt(), 0)
        }
        fun t(s: String, size: Float, c: Int = Color.WHITE, bold: Boolean = false) = TextView(this).apply {
            text = s; textSize = size; setTextColor(c); gravity = Gravity.CENTER
            if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        fun btn(s: String, primary: Boolean, on: () -> Unit) = TextView(this).apply {
            text = s; textSize = 16f; gravity = Gravity.CENTER
            setTextColor(if (primary) Color.parseColor("#0B1020") else Color.WHITE)
            setPadding(0, (14 * d).toInt(), 0, (14 * d).toInt())
            background = GradientDrawable().apply {
                cornerRadius = 40 * d
                if (primary) setColor(Color.parseColor("#4FE3D0")) else { setColor(Color.TRANSPARENT); setStroke((1.5f * d).toInt(), Color.parseColor("#55FFFFFF")) }
            }
            setOnClickListener { on() }
        }
        val lp = { top: Int -> LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = (top * d).toInt() } }
        col.addView(t("🔒", 52f))
        col.addView(t(intent.getStringExtra("name") ?: "App", 26f, bold = true), lp(14))
        col.addView(t("Locked by Satas", 15f, Color.parseColor("#B8E6E9FF")), lp(6))
        col.addView(btn("Unlock", true) { ask() }, lp(36))
        col.addView(btn("Go home", false) { home() }, lp(12))
        setContentView(col)
        ask()
    }

    private fun ask() {
        if (Build.VERSION.SDK_INT < 28) { done(); return }
        try {
            val bp = android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle("Unlock ${intent.getStringExtra("name") ?: "app"}")
            if (Build.VERSION.SDK_INT >= 30) {
                bp.setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL)
            } else {
                @Suppress("DEPRECATION") bp.setDeviceCredentialAllowed(true)
            }
            bp.build().authenticate(android.os.CancellationSignal(), mainExecutor, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) = done()
            })
        } catch (_: Exception) {}
    }

    private fun done() {
        AppLock.unlock(pkg)
        finish()
        overridePendingTransition(0, 0)
    }

    private fun home() {
        startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    @Deprecated("Back goes home, not into the locked app")
    override fun onBackPressed() = home()

    override fun onDestroy() {
        if (AppLock.showing == pkg) AppLock.showing = null
        super.onDestroy()
    }
}

/** Downloads hidden inside Satas (app-private folder): not in Gallery or the Files app. */
object HiddenFiles {
    fun dir(ctx: Context) = File(ctx.filesDir, "vault").apply { mkdirs() }

    fun add(ctx: Context, f: File): File {
        var dest = File(dir(ctx), f.name)
        var k = 1
        while (dest.exists()) dest = File(dir(ctx), "${f.nameWithoutExtension} ($k).${f.extension}").also { k++ }
        if (!f.renameTo(dest)) { f.copyTo(dest); f.delete() }
        return dest
    }
}

/** Satas' own player: subtitles on/off, sound track and speed are in its buttons. */
class PlayerActivity : Activity() {
    companion object {
        @Volatile var boxId: String? = null
        @Volatile var ownPath: String? = null
    }

    private var player: androidx.media3.exoplayer.ExoPlayer? = null

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        // other apps may only send a link to their own file; a path or a Secure Folder item comes from Satas itself
        val box = boxId.takeIf { intent.data == null }
        val uri: Uri = intent.data ?: box?.let { Uri.parse("box://$it") } ?: ownPath?.let { Uri.fromFile(File(it)) } ?: run { finish(); return }
        boxId = null; ownPath = null
        if (intent.data?.scheme == "file" && File(uri.path ?: "").canonicalPath.startsWith(File(applicationInfo.dataDir).canonicalPath)) { finish(); return }
        if (box != null) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val p = androidx.media3.exoplayer.ExoPlayer.Builder(this).build()
        player = p
        val v = androidx.media3.ui.PlayerView(this).apply {
            setBackgroundColor(Color.BLACK)
            this.player = p
            setShowSubtitleButton(true)
            setShowNextButton(false)
            setShowPreviousButton(false)
            setFullscreenButtonClickListener { full ->
                requestedOrientation = if (full) android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                else android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
        }
        setContentView(v)
        val item = androidx.media3.common.MediaItem.fromUri(uri)
        if (box == null) p.setMediaItem(item)
        else p.setMediaSource(androidx.media3.exoplayer.source.ProgressiveMediaSource.Factory({ BoxSource(applicationContext, box) }).createMediaSource(item))
        p.prepare()
        p.playWhenReady = true
    }

    override fun onStop() {
        super.onStop()
        player?.pause()
    }

    override fun onDestroy() {
        player?.release()
        player = null
        super.onDestroy()
    }
}
