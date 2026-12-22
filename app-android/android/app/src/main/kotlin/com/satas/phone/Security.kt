package com.satas.phone

import android.Manifest
import android.app.AppOpsManager
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.Process
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec

/**
 * Encrypts what you type into Satas (notes, medicines, budget, Wi-Fi passwords, tasks…) with an
 * AES-256 key that lives in the phone's secure hardware (Android Keystore). The key can't be copied
 * out of the phone, so a copied data folder or backup is unreadable.
 */
object Vault {
    const val PREFIX = "e1:" // sealed directly by the Keystore key (older values)
    const val PREFIX2 = "e2:" // sealed by the data key, which is itself sealed by the Keystore key
    private const val ALIAS = "satas_vault_v1"

    @Volatile private var cached: SecretKey? = null
    @Volatile private var dek: javax.crypto.spec.SecretKeySpec? = null
    private val rnd = SecureRandom()

    private fun key(): SecretKey {
        cached?.let { return it }
        synchronized(this) {
            cached?.let { return it }
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val k = (ks.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.secretKey ?: run {
                val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                g.init(
                    KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build()
                )
                g.generateKey()
            }
            cached = k
            return k
        }
    }

    /**
     * The data key: a random AES-256 key kept only in memory and, on disk, sealed by the Keystore key
     * (envelope encryption, like Google Tink). Fast enough to seal every line of the history files.
     */
    private fun dataKey(ctx: Context): javax.crypto.spec.SecretKeySpec {
        dek?.let { return it }
        synchronized(this) {
            dek?.let { return it }
            val sp = ctx.applicationContext.getSharedPreferences("satas_vault", Context.MODE_PRIVATE)
            val wrapped = sp.getString("dek", null)
            var raw: ByteArray? = wrapped?.let { w -> keystoreOpen(w)?.let { Base64.decode(it, Base64.NO_WRAP) } }
            if (raw == null || raw.size != 32) {
                raw = ByteArray(32).also { rnd.nextBytes(it) }
                sp.edit().putString("dek", keystoreSeal(Base64.encodeToString(raw, Base64.NO_WRAP))).commit()
            }
            val k = javax.crypto.spec.SecretKeySpec(raw, "AES")
            dek = k
            return k
        }
    }

    private lateinit var app: Context
    fun init(ctx: Context) { if (!::app.isInitialized) app = ctx.applicationContext }

    fun ready(): Boolean = try { key(); true } catch (_: Exception) { false }

    fun hardwareBacked(): Boolean = try {
        val f = SecretKeyFactory.getInstance(key().algorithm, "AndroidKeyStore")
        val info = f.getKeySpec(key(), android.security.keystore.KeyInfo::class.java) as android.security.keystore.KeyInfo
        if (Build.VERSION.SDK_INT >= 31) info.securityLevel != KeyProperties.SECURITY_LEVEL_SOFTWARE
        else @Suppress("DEPRECATION") info.isInsideSecureHardware
    } catch (_: Exception) {
        false
    }

    private fun keystoreSeal(plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        return PREFIX + Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun keystoreOpen(sealed: String): String? = try {
        val all = Base64.decode(sealed.removePrefix(PREFIX), Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, all, 0, 12))
        String(c.doFinal(all, 12, all.size - 12), Charsets.UTF_8)
    } catch (_: Exception) {
        null
    }

    fun seal(plain: String): String {
        val iv = ByteArray(12).also { rnd.nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, dataKey(app), GCMParameterSpec(128, iv))
        return PREFIX2 + Base64.encodeToString(iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    fun isSealed(s: String) = s.startsWith(PREFIX2) || s.startsWith(PREFIX)

    fun open(sealed: String): String? {
        if (sealed.startsWith(PREFIX)) return keystoreOpen(sealed)
        return try {
            val all = Base64.decode(sealed.removePrefix(PREFIX2), Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, dataKey(app), GCMParameterSpec(128, all, 0, 12))
            String(c.doFinal(all, 12, all.size - 12), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    /** Plain text passes through, so files written before encryption still read fine. */
    fun openAny(s: String): String? = if (isSealed(s)) open(s.trim()) else s

    fun sealBytes(b: ByteArray): ByteArray = seal(Base64.encodeToString(b, Base64.NO_WRAP)).toByteArray(Charsets.US_ASCII)
    fun openBytes(b: ByteArray): ByteArray? {
        val s = String(b, Charsets.ISO_8859_1)
        if (!isSealed(s)) return b
        return open(s.trim())?.let { Base64.decode(it, Base64.NO_WRAP) }
    }

    fun deleteKey() {
        try {
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(ALIAS)
        } catch (_: Exception) {}
        cached = null
        dek = null
    }

    /** Seals every recorded file that is still plain (history, usage, notifications, music, caches). */
    fun sealFiles(ctx: Context): Int {
        var n = 0
        ctx.filesDir.walkTopDown().filter { it.isFile }.forEach { f ->
            try {
                when {
                    f.name.endsWith(".csv") || f.name.endsWith(".tsv") -> synchronized(HistoryStore) {
                        val lines = f.readLines()
                        if (lines.any { it.isNotBlank() && !isSealed(it) }) {
                            f.writeText(lines.filter { it.isNotBlank() }.joinToString("") { (if (isSealed(it)) it else seal(it)) + "\n" })
                            n++
                        }
                    }
                    f.name.endsWith(".json") -> {
                        val t = f.readText()
                        if (t.isNotBlank() && !isSealed(t)) { f.writeText(seal(t)); n++ }
                    }
                    f.name == "ls_key.der" -> {
                        val b = f.readBytes()
                        if (!isSealed(String(b, Charsets.ISO_8859_1))) { f.writeBytes(sealBytes(b)); n++ }
                    }
                }
            } catch (_: Exception) {}
        }
        return n
    }

    /** {sealed, plain} counts of recorded files. */
    fun fileCounts(ctx: Context): Pair<Int, Int> {
        var sealed = 0
        var plain = 0
        ctx.filesDir.walkTopDown().filter { it.isFile && (it.name.endsWith(".csv") || it.name.endsWith(".tsv") || it.name.endsWith(".json")) }.forEach { f ->
            try {
                val head = f.bufferedReader().use { r -> CharArray(3).let { c -> String(c, 0, maxOf(0, r.read(c))) } }
                if (head == PREFIX2 || head == PREFIX) sealed++ else if (f.length() > 0) plain++
            } catch (_: Exception) {}
        }
        return sealed to plain
    }
}

// ---- sealed file helpers: every line (or the whole file) is AES-256-GCM encrypted ----

fun File.sAppend(line: String) = appendText(Vault.seal(line) + "\n")
fun File.sLines(): List<String> = readLines().mapNotNull { if (it.isBlank()) null else Vault.openAny(it) }
fun File.sRead(): String = Vault.openAny(readText()) ?: ""
fun File.sWrite(text: String) = writeText(Vault.seal(text))
fun File.sWriteLines(lines: List<String>) = writeText(lines.filter { it.isNotBlank() }.joinToString("") { Vault.seal(it) + "\n" })

/** App lock PIN: only a slow, salted hash is kept (PBKDF2, 120 000 rounds), and that hash is itself sealed by [Vault]. */
object AppPin {
    private fun sp(ctx: Context) = ctx.getSharedPreferences("satas_lock", Context.MODE_PRIVATE)

    private fun hash(pin: String, salt: ByteArray): ByteArray {
        val spec = PBEKeySpec(pin.toCharArray(), salt, 120_000, 256)
        return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded.also { spec.clearPassword() }
    }

    fun has(ctx: Context) = sp(ctx).getString("h", null) != null

    fun set(ctx: Context, pin: String) {
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val h = Base64.encodeToString(hash(pin, salt), Base64.NO_WRAP)
        sp(ctx).edit()
            .putString("s", Base64.encodeToString(salt, Base64.NO_WRAP))
            .putString("h", try { Vault.seal(h) } catch (_: Exception) { h })
            .putInt("fails", 0).putLong("until", 0)
            .apply()
    }

    fun clear(ctx: Context) = sp(ctx).edit().clear().apply()

    /** {ok, waitMs, fails}. After 5 wrong PINs you must wait 30 s, doubling each time (max 30 min). */
    fun check(ctx: Context, pin: String): Map<String, Any> {
        val p = sp(ctx)
        val now = System.currentTimeMillis()
        val until = p.getLong("until", 0)
        if (until > now) return mapOf("ok" to false, "waitMs" to (until - now), "fails" to p.getInt("fails", 0))
        val salt = Base64.decode(p.getString("s", "") ?: "", Base64.NO_WRAP)
        val stored = p.getString("h", null) ?: return mapOf("ok" to true, "waitMs" to 0L, "fails" to 0)
        val h = if (Vault.isSealed(stored)) Vault.open(stored) else stored
        val given = Base64.encodeToString(hash(pin, salt), Base64.NO_WRAP)
        val ok = h != null && MessageDigest.isEqual(h.toByteArray(), given.toByteArray())
        if (ok) {
            p.edit().putInt("fails", 0).putLong("until", 0).apply()
            return mapOf("ok" to true, "waitMs" to 0L, "fails" to 0)
        }
        val fails = p.getInt("fails", 0) + 1
        val wait = if (fails >= 5) minOf(30_000L shl minOf(fails - 5, 6), 30 * 60_000L) else 0L
        p.edit().putInt("fails", fails).putLong("until", if (wait > 0) now + wait else 0).apply()
        return mapOf("ok" to false, "waitMs" to wait, "fails" to fails)
    }

    fun waitMs(ctx: Context): Long = maxOf(0L, sp(ctx).getLong("until", 0) - System.currentTimeMillis())
}

/** Phone safety check and "who can access what". Everything is read on the phone; nothing is sent anywhere. */
object PhoneSafety {
    private fun prop(name: String): String = try {
        val p = ProcessBuilder("getprop", name).redirectErrorStream(true).start()
        p.inputStream.bufferedReader().use { it.readText().trim() }.also { p.waitFor() }
    } catch (_: Exception) {
        ""
    }

    private fun installed(pm: PackageManager, pkg: String) = try { pm.getPackageInfo(pkg, 0); true } catch (_: Exception) { false }

    private fun label(pm: PackageManager, pkg: String): String = try {
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        pkg
    }

    private fun pkgsFromSetting(raw: String?): List<String> =
        (raw ?: "").split(':').mapNotNull { it.substringBefore('/').trim().takeIf { s -> s.isNotEmpty() } }.distinct()

    fun check(ctx: Context): Map<String, Any?> {
        val cr = ctx.contentResolver
        val pm = ctx.packageManager
        val km = ctx.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        val patch = Build.VERSION.SECURITY_PATCH ?: ""
        val patchDays = try {
            val d = SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(patch)!!
            ((System.currentTimeMillis() - d.time) / 86_400_000L).toInt()
        } catch (_: Exception) {
            -1
        }
        val dev = Settings.Global.getInt(cr, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1
        val adb = Settings.Global.getInt(cr, Settings.Global.ADB_ENABLED, 0) == 1
        val adbWifi = try { Settings.Global.getInt(cr, "adb_wifi_enabled", 0) == 1 } catch (_: Exception) { false }

        val suPaths = listOf("/system/bin/su", "/system/xbin/su", "/sbin/su", "/su/bin/su", "/data/local/xbin/su", "/data/local/bin/su", "/system/app/Superuser.apk", "/data/adb/magisk")
        val rootApps = listOf("com.topjohnwu.magisk", "eu.chainfire.supersu", "me.weishu.kernelsu", "com.koushikdutta.superuser")
        val rooted = suPaths.any { File(it).exists() } || rootApps.any { installed(pm, it) } || (Build.TAGS ?: "").contains("test-keys")

        val boot = prop("ro.boot.verifiedbootstate") // green = locked and verified
        val flashLocked = prop("ro.boot.flash.locked")

        val dpm = ctx.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        val encrypted = dpm.storageEncryptionStatus.let {
            it == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE || it == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_PER_USER ||
                it == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_DEFAULT_KEY
        }

        val a11y = if (Settings.Secure.getInt(cr, Settings.Secure.ACCESSIBILITY_ENABLED, 0) == 1)
            pkgsFromSetting(Settings.Secure.getString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)) else emptyList()
        val admins = (dpm.activeAdmins ?: emptyList()).map { it.packageName }.distinct()
        val listeners = pkgsFromSetting(Settings.Secure.getString(cr, "enabled_notification_listeners"))
        val ime = Settings.Secure.getString(cr, Settings.Secure.DEFAULT_INPUT_METHOD)?.substringBefore('/') ?: ""
        val imeSystem = try { (pm.getApplicationInfo(ime, 0).flags and ApplicationInfo.FLAG_SYSTEM) != 0 } catch (_: Exception) { true }

        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val net = cm.activeNetwork
        val vpn = cm.getNetworkCapabilities(net)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        val lp = cm.getLinkProperties(net)
        val privateDns = if (Build.VERSION.SDK_INT >= 28) lp?.isPrivateDnsActive == true else false
        val privateDnsName = if (Build.VERSION.SDK_INT >= 28) lp?.privateDnsServerName else null

        val unknownSources = try {
            pm.getInstalledApplications(0).filter { ai ->
                (ai.flags and ApplicationInfo.FLAG_SYSTEM) == 0 && ai.packageName != ctx.packageName &&
                    appOp(ctx, "android:request_install_packages", ai.uid, ai.packageName)
            }.map { it.packageName }
        } catch (_: Exception) {
            emptyList()
        }

        fun apps(l: List<String>) = l.map { mapOf("pkg" to it, "name" to label(pm, it)) }

        return mapOf(
            "screenLock" to km.isDeviceSecure,
            "android" to Build.VERSION.RELEASE,
            "sdk" to Build.VERSION.SDK_INT,
            "patch" to patch,
            "patchDays" to patchDays,
            "devOptions" to dev,
            "usbDebug" to adb,
            "wifiDebug" to adbWifi,
            "rooted" to rooted,
            "bootState" to boot,
            "bootLocked" to (flashLocked == "1" || boot == "green"),
            "encrypted" to encrypted,
            "accessibility" to apps(a11y),
            "admins" to apps(admins.filter { it != "com.google.android.gms" }),
            "listeners" to apps(listeners.filter { it != ctx.packageName }),
            "keyboard" to mapOf("pkg" to ime, "name" to label(pm, ime), "system" to imeSystem),
            "vpn" to vpn,
            "privateDns" to privateDns,
            "privateDnsName" to privateDnsName,
            "unknownSources" to apps(unknownSources),
            "vaultHardware" to Vault.hardwareBacked(),
        )
    }

    private fun appOp(ctx: Context, op: String, uid: Int, pkg: String): Boolean = try {
        val ao = ctx.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val m = if (Build.VERSION.SDK_INT >= 29) ao.unsafeCheckOpNoThrow(op, uid, pkg) else @Suppress("DEPRECATION") ao.checkOpNoThrow(op, uid, pkg)
        m == AppOpsManager.MODE_ALLOWED
    } catch (_: Exception) {
        false
    }

    private val GROUPS = listOf(
        Triple("camera", "Camera", listOf(Manifest.permission.CAMERA)),
        Triple("mic", "Microphone", listOf(Manifest.permission.RECORD_AUDIO)),
        Triple("location", "Location", listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)),
        Triple("contacts", "Contacts", listOf(Manifest.permission.READ_CONTACTS)),
        Triple("sms", "SMS messages", listOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS, Manifest.permission.SEND_SMS)),
        Triple("calls", "Calls and call log", listOf(Manifest.permission.READ_CALL_LOG, Manifest.permission.CALL_PHONE)),
        Triple("photos", "Photos and videos", listOf("android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO", Manifest.permission.READ_EXTERNAL_STORAGE)),
        Triple("calendar", "Calendar", listOf(Manifest.permission.READ_CALENDAR)),
        Triple("body", "Body sensors", listOf(Manifest.permission.BODY_SENSORS)),
        Triple("nearby", "Nearby devices", listOf("android.permission.BLUETOOTH_SCAN", "android.permission.NEARBY_WIFI_DEVICES")),
    )

    /** For each sensitive permission: which apps have it turned on right now. */
    fun audit(ctx: Context, withSystem: Boolean): Map<String, Any?> {
        val pm = ctx.packageManager
        val pkgs: List<PackageInfo> = if (Build.VERSION.SDK_INT >= 33)
            pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()))
        else @Suppress("DEPRECATION") pm.getInstalledPackages(PackageManager.GET_PERMISSIONS)

        val groups = GROUPS.associate { it.first to ArrayList<Map<String, Any?>>() }.toMutableMap()
        for (k in listOf("allfiles", "overlay", "usage", "install", "bglocation")) groups[k] = ArrayList()
        val icons = HashMap<String, ByteArray?>()
        var userApps = 0

        for (pi in pkgs) {
            val ai = pi.applicationInfo ?: continue
            val system = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0 && (ai.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0
            if (pi.packageName == ctx.packageName) continue
            // apps you can't open (pure system parts) are skipped unless asked
            if (system && !withSystem) continue
            if (!system) userApps++
            val req = pi.requestedPermissions ?: emptyArray()
            val flags = pi.requestedPermissionsFlags ?: IntArray(0)
            val granted = HashSet<String>()
            for (i in req.indices) if (i < flags.size && (flags[i] and PackageInfo.REQUESTED_PERMISSION_GRANTED) != 0) granted.add(req[i])
            val name = ai.loadLabel(pm).toString()
            val entry = mapOf("pkg" to pi.packageName, "name" to name, "system" to system)
            var any = false
            for ((id, _, perms) in GROUPS) if (perms.any { it in granted }) { groups[id]!!.add(entry); any = true }
            if (Manifest.permission.ACCESS_BACKGROUND_LOCATION in granted) { groups["bglocation"]!!.add(entry); any = true }
            if ("android.permission.MANAGE_EXTERNAL_STORAGE" in req && appOp(ctx, "android:manage_external_storage", ai.uid, pi.packageName)) { groups["allfiles"]!!.add(entry); any = true }
            if (Manifest.permission.SYSTEM_ALERT_WINDOW in req && appOp(ctx, AppOpsManager.OPSTR_SYSTEM_ALERT_WINDOW, ai.uid, pi.packageName)) { groups["overlay"]!!.add(entry); any = true }
            if (Manifest.permission.PACKAGE_USAGE_STATS in req && appOp(ctx, AppOpsManager.OPSTR_GET_USAGE_STATS, ai.uid, pi.packageName)) { groups["usage"]!!.add(entry); any = true }
            if (Manifest.permission.REQUEST_INSTALL_PACKAGES in req && appOp(ctx, "android:request_install_packages", ai.uid, pi.packageName)) { groups["install"]!!.add(entry); any = true }
            if (any && !system && icons.size < 250) icons[pi.packageName] = DataUsage.icon(ctx, pi.packageName)
        }
        val names = GROUPS.associate { it.first to it.second } + mapOf(
            "bglocation" to "Location all the time",
            "allfiles" to "All files",
            "overlay" to "Draw over other apps",
            "usage" to "Usage access",
            "install" to "Install other apps",
        )
        val order = listOf("camera", "mic", "location", "bglocation", "contacts", "sms", "calls", "photos", "allfiles", "calendar", "body", "nearby", "overlay", "usage", "install")
        return mapOf(
            "groups" to order.map { id -> mapOf("id" to id, "name" to names[id], "apps" to groups[id]!!.sortedBy { (it["name"] as String).lowercase() }) },
            "icons" to icons,
            "userApps" to userApps,
        )
    }
}

/** Copy a password so it is hidden from clipboard previews and cleared after a minute. */
object SecretClip {
    private val main = Handler(Looper.getMainLooper())

    fun copy(ctx: Context, text: String) {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText("Satas", text)
        if (Build.VERSION.SDK_INT >= 24) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean(if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE", true)
            }
        }
        cm.setPrimaryClip(clip)
        main.postDelayed({
            try {
                val now = cm.primaryClip
                // clear it only if it is still our password (or Android won't let us look while in the background)
                val same = now == null || (now.itemCount > 0 && now.getItemAt(0).text?.toString() == text)
                if (same && Build.VERSION.SDK_INT >= 28) cm.clearPrimaryClip()
            } catch (_: Exception) {}
        }, 60_000)
    }
}

/** Erases everything Satas has saved (like Settings › Apps › Satas › Clear data), then closes the app. */
object Wipe {
    fun all(ctx: Context) {
        try { (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).cancelAll() } catch (_: Exception) {}
        Vault.deleteKey()
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        if (!am.clearApplicationUserData()) {
            ctx.filesDir.parentFile?.listFiles()?.forEach { if (it.name != "lib") it.deleteRecursively() }
            Process.killProcess(Process.myPid())
        }
    }
}
