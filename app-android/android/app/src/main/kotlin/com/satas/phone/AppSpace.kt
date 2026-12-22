package com.satas.phone

import android.app.Activity
import android.app.AlertDialog
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.UserManager
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.GridLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/**
 * App space: a separate Android profile that Satas manages. Apps in it have their own data, files and accounts, kept
 * apart by Android itself. While the space is locked its apps are hidden and cannot run.
 * This same APK runs twice: the normal Satas, and a small part (SpaceActivity) inside the space.
 */
object AppSpace {
    const val ACTION = "com.satas.phone.SPACE"
    fun dpm(c: Context): DevicePolicyManager = c.getSystemService(DevicePolicyManager::class.java)
    fun admin(c: Context) = ComponentName(c, SpaceAdmin::class.java)
    fun inside(c: Context) = try { dpm(c).isProfileOwnerApp(c.packageName) } catch (_: Exception) { false }

    /** Android's own "go to the other profile" entry for our action. It only exists when our space exists. */
    private fun door(c: Context): ComponentName? = c.packageManager
        .queryIntentActivities(Intent(ACTION).addCategory(Intent.CATEGORY_DEFAULT), PackageManager.MATCH_DEFAULT_ONLY)
        .firstOrNull { it.activityInfo.packageName == "android" }?.activityInfo?.let { ComponentName(it.packageName, it.name) }

    fun status(c: Context): Map<String, Any?> = mapOf(
        "ready" to (door(c) != null),
        "can" to dpm(c).isProvisioningAllowed(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE),
        "profiles" to c.getSystemService(UserManager::class.java).userProfiles.size,
    )

    fun setupIntent(c: Context): Intent = Intent(DevicePolicyManager.ACTION_PROVISION_MANAGED_PROFILE)
        .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME, admin(c))
        .putExtra(DevicePolicyManager.EXTRA_PROVISIONING_SKIP_ENCRYPTION, true)

    /** Opens the space. [apks] (content links of one app) are installed there. */
    fun open(a: Activity, apks: List<Uri> = emptyList()): Boolean {
        val d = door(a) ?: return false
        val i = Intent(ACTION).addCategory(Intent.CATEGORY_DEFAULT).setComponent(d)
        if (apks.isNotEmpty()) {
            val clip = android.content.ClipData.newRawUri("apk", apks[0])
            apks.drop(1).forEach { clip.addItem(android.content.ClipData.Item(it)) }
            i.clipData = clip
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        a.startActivity(i)
        return true
    }

    /** Runs once inside the new profile. */
    fun configure(c: Context) {
        if (!inside(c)) return
        val d = dpm(c); val me = admin(c)
        fun safe(f: () -> Unit) = try { f() } catch (_: Exception) {}
        safe { d.setProfileName(me, "Satas Space") }
        safe { d.addCrossProfileIntentFilter(me, IntentFilter(ACTION).apply { addCategory(Intent.CATEGORY_DEFAULT) }, DevicePolicyManager.FLAG_PARENT_CAN_ACCESS_MANAGED) }
        for (r in listOf(UserManager.DISALLOW_CROSS_PROFILE_COPY_PASTE, UserManager.DISALLOW_SHARE_INTO_MANAGED_PROFILE, UserManager.DISALLOW_BLUETOOTH_SHARING, UserManager.DISALLOW_DEBUGGING_FEATURES))
            safe { d.addUserRestriction(me, r) }
        safe { d.setCrossProfileCallerIdDisabled(me, true) }
        safe { d.setCrossProfileContactsSearchDisabled(me, true) }
        safe { d.setBluetoothContactSharingDisabled(me, true) }
        safe { d.setScreenCaptureDisabled(me, true) }
        for (p in listOf("com.android.vending", "com.google.android.gms", "com.google.android.gsf", "com.android.documentsui", "com.google.android.documentsui")) safe { d.enableSystemApp(me, p) }
        // inside the space only the space screen is used, not the whole Satas app
        for (n in listOf(MainActivity::class.java, ShareActivity::class.java, PlayerActivity::class.java))
            safe { c.packageManager.setComponentEnabledSetting(ComponentName(c, n), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP) }
        safe { d.setProfileEnabled(me) }
    }

    private fun mine(c: Context, a: ApplicationInfo) = a.packageName != c.packageName &&
        (a.flags and ApplicationInfo.FLAG_SYSTEM == 0 || a.packageName == "com.android.vending")

    /** Installed apps in this space, also the ones that are hidden now. */
    fun apps(c: Context): List<ApplicationInfo> = c.packageManager.getInstalledApplications(PackageManager.MATCH_UNINSTALLED_PACKAGES)
        .filter { mine(c, it) && (dpm(c).isApplicationHidden(admin(c), it.packageName) || try { c.packageManager.getPackageInfo(it.packageName, 0); true } catch (_: Exception) { false }) }
        .sortedBy { it.loadLabel(c.packageManager).toString().lowercase() }

    fun hideAll(c: Context, hide: Boolean) {
        if (!inside(c)) return
        for (a in apps(c)) try { dpm(c).setApplicationHidden(admin(c), a.packageName, hide) } catch (_: Exception) {}
    }
}

class SpaceAdmin : DeviceAdminReceiver() {
    override fun onProfileProvisioningComplete(c: Context, i: Intent) = AppSpace.configure(c)
}

/** Answers Android's setup questions while the space is being made. */
class SpaceSetupActivity : Activity() {
    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        when (intent.action) {
            "android.app.action.GET_PROVISIONING_MODE" ->
                setResult(RESULT_OK, Intent().putExtra("android.app.extra.PROVISIONING_MODE", 2)) // 2 = managed profile
            else -> { AppSpace.configure(this); setResult(RESULT_OK) }
        }
        finish()
    }
}

/** While the space is open: hides and stops its apps as soon as the screen goes off. */
class SpaceGuard : Service() {
    private val off = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) { AppSpace.hideAll(c, true); SpaceActivity.open = false; stopSelf() }
    }

    override fun onBind(i: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel("space", "Satas Space", NotificationManager.IMPORTANCE_LOW))
        @Suppress("DEPRECATION") val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "space") else Notification.Builder(this)
        val stop = PendingIntent.getService(this, 1, Intent(this, SpaceGuard::class.java).setAction("lock"), PendingIntent.FLAG_IMMUTABLE)
        val n = b.setSmallIcon(R.drawable.ic_tile_vpn).setContentTitle("Satas Space is open").setContentText("Locks when the screen goes off. Tap to lock now.")
            .setContentIntent(stop).setOngoing(true).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(61, n, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(61, n)
        registerReceiver(off, IntentFilter(Intent.ACTION_SCREEN_OFF))
    }

    override fun onStartCommand(i: Intent?, f: Int, id: Int): Int {
        if (i?.action == "lock") { AppSpace.hideAll(this, true); SpaceActivity.open = false; stopSelf() }
        return START_NOT_STICKY
    }

    override fun onDestroy() { unregisterReceiver(off); super.onDestroy() }
}

/** The screen inside the space: its apps, install, uninstall, lock. Always asks for fingerprint or phone PIN first. */
class SpaceActivity : Activity() {
    companion object { @Volatile var open = false }
    private lateinit var body: LinearLayout
    private var asking = false
    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        if (!AppSpace.inside(this)) { finish(); return }
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= 31) window.setHideOverlayWindows(true)
        window.statusBarColor = Color.rgb(10, 14, 32); window.navigationBarColor = Color.rgb(10, 14, 32)
        body = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(48), dp(18), dp(40)) }
        setContentView(ScrollView(this).apply { setBackgroundColor(Color.rgb(10, 14, 32)); isFillViewport = true; addView(body) })
        if (open) show() else ask()
    }

    override fun onNewIntent(i: Intent) { super.onNewIntent(i); intent = i; if (open) show() else ask() }
    override fun onResume() { super.onResume(); if (AppSpace.inside(this) && open && !asking) show(false) }

    private fun text(s: String, sp: Float, bold: Boolean = false, c: Int = Color.WHITE) = TextView(this).apply {
        text = s; textSize = sp; setTextColor(c); if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
    }

    private fun button(s: String, f: () -> Unit) = Button(this).apply {
        text = s; isAllCaps = false; setTextColor(Color.WHITE); textSize = 15f
        background = GradientDrawable().apply { cornerRadius = dp(18).toFloat(); setColor(Color.argb(40, 255, 255, 255)); setStroke(dp(1), Color.argb(60, 255, 255, 255)) }
        setOnClickListener { f() }
    }

    private fun lp(top: Int) = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(top) }

    private fun ask() {
        body.removeAllViews()
        body.addView(text("Satas Space", 28f, true))
        body.addView(text("Locked. Apps in here are hidden and stopped.", 14f, c = Color.argb(180, 255, 255, 255)), lp(4))
        body.addView(button("Unlock") { ask() }, lp(24))
        if (asking || Build.VERSION.SDK_INT < 28) return
        if (!getSystemService(android.app.KeyguardManager::class.java).isDeviceSecure) {
            body.addView(text("Set a screen lock on the phone first. Without one, nothing here is safe.", 14f, c = Color.rgb(255, 200, 87)), lp(16)); return
        }
        asking = true
        val p = android.hardware.biometrics.BiometricPrompt.Builder(this).setTitle("Open Satas Space")
        if (Build.VERSION.SDK_INT >= 30) p.setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        else @Suppress("DEPRECATION") p.setDeviceCredentialAllowed(true)
        p.build().authenticate(android.os.CancellationSignal(), mainExecutor, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) {
                asking = false; open = true
                AppSpace.hideAll(this@SpaceActivity, false)
                val s = Intent(this@SpaceActivity, SpaceGuard::class.java)
                if (Build.VERSION.SDK_INT >= 26) startForegroundService(s) else startService(s)
                show()
            }
            override fun onAuthenticationError(code: Int, m: CharSequence?) { asking = false }
        })
    }

    private fun lock() {
        AppSpace.hideAll(this, true); open = false
        stopService(Intent(this, SpaceGuard::class.java))
        finishAndRemoveTask()
    }

    private fun show(install: Boolean = true) {
        body.removeAllViews()
        body.addView(text("Satas Space", 28f, true))
        body.addView(text("Separate from the rest of the phone. Locks when the screen goes off.", 14f, c = Color.argb(180, 255, 255, 255)), lp(4))
        val grid = GridLayout(this).apply { columnCount = 4 }
        val w = (resources.displayMetrics.widthPixels - dp(36)) / 4
        for (a in AppSpace.apps(this)) {
            val cell = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; setPadding(dp(4), dp(10), dp(4), dp(10)) }
            cell.addView(ImageView(this).apply { setImageDrawable(a.loadIcon(packageManager)) }, LinearLayout.LayoutParams(dp(52), dp(52)))
            cell.addView(text(a.loadLabel(packageManager).toString(), 12f).apply { gravity = Gravity.CENTER; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }, lp(6))
            cell.setOnClickListener {
                packageManager.getLaunchIntentForPackage(a.packageName)?.let { i -> startActivity(i) } ?: Toast.makeText(this, "This app has no screen to open", Toast.LENGTH_SHORT).show()
            }
            if (a.flags and ApplicationInfo.FLAG_SYSTEM == 0) cell.setOnLongClickListener {
                @Suppress("DEPRECATION") startActivity(Intent(Intent.ACTION_DELETE, Uri.parse("package:${a.packageName}"))); true
            }
            grid.addView(cell, ViewGroup.LayoutParams(w, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        body.addView(grid, lp(18))
        body.addView(text("Hold an app to uninstall it. Get more from the Play Store here, or send one in from Satas › Secure Folder › Apps.", 12.5f, c = Color.argb(150, 255, 255, 255)), lp(10))
        body.addView(button("Lock now") { lock() }, lp(20))
        body.addView(button("Delete this space") {
            AlertDialog.Builder(this).setTitle("Delete Satas Space?").setMessage("Every app in here and all its data is erased. This cannot be undone.")
                .setNegativeButton("Cancel", null).setPositiveButton("Delete") { _, _ -> AppSpace.dpm(this).wipeData(0) }.show()
        }, lp(10))
        val clip = intent.clipData
        if (install && clip != null && clip.itemCount > 0) {
            intent.clipData = null
            install((0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri })
        }
    }

    private fun install(uris: List<Uri>) {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            Toast.makeText(this, "Allow installs for Satas here, then send the app again", Toast.LENGTH_LONG).show()
            startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            return
        }
        Toast.makeText(this, "Copying the app…", Toast.LENGTH_SHORT).show()
        Thread {
            try {
                val pi = packageManager.packageInstaller
                val sid = pi.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL))
                pi.openSession(sid).use { s ->
                    uris.forEachIndexed { i, u -> contentResolver.openInputStream(u)!!.use { inp -> s.openWrite("p$i.apk", 0, -1).use { o -> inp.copyTo(o); s.fsync(o) } } }
                    val f = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    s.commit(PendingIntent.getBroadcast(this, sid, Intent(this, SpaceInstalled::class.java), f).intentSender)
                }
            } catch (e: Exception) { runOnUiThread { Toast.makeText(this, "Could not install: ${e.message}", Toast.LENGTH_LONG).show() } }
        }.start()
    }
}

/** Android's answer to an install: it asks you to confirm, then says how it went. */
class SpaceInstalled : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        when (val st = i.getIntExtra(PackageInstaller.EXTRA_STATUS, -1)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION ->
                @Suppress("DEPRECATION") (i.getParcelableExtra<Intent>(Intent.EXTRA_INTENT))?.let { c.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            PackageInstaller.STATUS_SUCCESS -> Toast.makeText(c, "Installed in Satas Space", Toast.LENGTH_SHORT).show()
            else -> Toast.makeText(c, i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "Install failed ($st)", Toast.LENGTH_LONG).show()
        }
    }
}
