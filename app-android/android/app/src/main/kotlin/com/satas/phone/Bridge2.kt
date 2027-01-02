package com.satas.phone

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

/** Phone details, DNS, VPN, Secure Folder and app space calls from the Flutter screens. */
class Bridge2(private val a: Activity) {
    private val bg = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var waiting: MethodChannel.Result? = null
    private var vpnId = ""
    private var move = false

    private fun async(r: MethodChannel.Result, f: () -> Any?) = bg.execute {
        try { val v = f(); main.post { r.success(v) } } catch (e: Throwable) { main.post { r.error("ERR", e.message ?: e.toString(), null) } }
    }

    private fun ask(r: MethodChannel.Result, i: Intent, code: Int) {
        waiting?.success(null)
        waiting = r
        try { a.startActivityForResult(i, code) } catch (e: Exception) { waiting = null; r.error("ERR", e.message, null) }
    }

    private fun pick(type: String, many: Boolean) = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
        .setType(type).putExtra(Intent.EXTRA_ALLOW_MULTIPLE, many)

    private fun apkDir() = File(a.cacheDir, "boxapk")
    private fun link(f: File): Uri = androidx.core.content.FileProvider.getUriForFile(a, "${a.packageName}.files", f)

    fun handle(call: MethodCall, r: MethodChannel.Result): Boolean {
        fun s(k: String) = call.argument<String>(k) ?: ""
        fun l(k: String) = call.argument<List<String>>(k) ?: emptyList()
        when (call.method) {
            "phoneInfo" -> async(r) { DeviceInfo.all(a) }
            "selfInfo" -> async(r) { SelfUpdate.info(a) }
            "selfCheck" -> async(r) { SelfUpdate.check(a, s("path"), s("sha"), s("version")) }
            "openSelfInstall" -> bg.execute {
                val bad = try { SelfUpdate.check(a, s("path"), s("sha"), s("version")) } catch (e: Exception) { e.message ?: "The file could not be checked." }
                main.post { r.success(bad ?: try { SelfUpdate.install(a, s("path")) } catch (e: Exception) { "Android did not open its installer. Get the file from the GitHub page." }) }
            }
            "onWifi" -> async(r) { Dl.onWifi(a) }
            "dnsNow" -> async(r) { DnsTool.current(a) }
            "dnsPing" -> async(r) { DnsTool.ping(s("host")) }
            "dnsSet" -> async(r) { DnsTool.set(a, call.argument<String>("host")) }
            "dnsSettings" -> {
                // Samsung and Pixel have Private DNS under "Connections"; there is no public direct link to it
                val ok = listOf("android.settings.WIRELESS_SETTINGS", Settings.ACTION_SETTINGS).any { try { a.startActivity(Intent(it)); true } catch (_: Exception) { false } }
                r.success(ok)
            }
            "vpnState" -> async(r) { SatasVpn.state(a) }
            "vpnAdd" -> async(r) { SatasVpn.add(a, s("name"), s("conf")) }
            "vpnPick" -> ask(r, pick("*/*", false), 90)
            "vpnUp" -> {
                vpnId = s("id")
                val i = VpnService.prepare(a) // Android's own "allow VPN" question, the first time only
                if (i != null) ask(r, i, 91) else async(r) { SatasVpn.up(a, vpnId); true }
            }
            "vpnDown" -> async(r) { SatasVpn.down(a); null }
            "vpnRemove" -> async(r) { SatasVpn.remove(a, s("id")); null }
            "vpnRename" -> async(r) { SatasVpn.edit(a, s("id")) { it.put("name", s("name").take(40)) }; null }
            "vpnSkip" -> async(r) { SatasVpn.edit(a, s("id")) { it.put("skip", org.json.JSONArray(l("pkgs"))) }; null }
            "vpnSettings" -> { try { a.startActivity(Intent(Settings.ACTION_VPN_SETTINGS)) } catch (_: Exception) {}; r.success(null) }

            "boxStatus" -> async(r) {
                mapOf("exists" to SecureBox.exists(a), "open" to SecureBox.isOpen(), "bio" to SecureBox.bioOn(a), "wait" to SecureBox.waitMs(a),
                    "busy" to SecureBox.busy, "pending" to (if (SecureBox.isOpen()) 0 else HiddenFiles.dir(a).listFiles()?.size ?: 0),
                    // the fake folder must look like an ordinary one
                    "decoy" to (SecureBox.isOpen() && !SecureBox.isDecoy() && SecureBox.hasDecoy(a)), "canDecoy" to (SecureBox.isOpen() && !SecureBox.isDecoy()))
            }
            "boxCreate" -> async(r) { SecureBox.create(a, s("pass")); true }
            "boxUnlock" -> async(r) { SecureBox.unlock(a, s("pass")) }
            "boxChange" -> async(r) { SecureBox.changePass(a, s("old"), s("pass")) }
            "boxWipe" -> async(r) { SecureBox.wipe(a); true }
            "boxDecoy" -> async(r) { if (s("pass").isEmpty()) SecureBox.dropDecoy(a) else SecureBox.makeDecoy(a, s("pass")); true }
            "boxLock" -> { SecureBox.lock(); r.success(null) }
            "boxBio" -> SecureBox.bio(a, call.argument<Boolean>("on") == true) { r.success(it) }
            "boxBioOff" -> { SecureBox.bioOff(a); r.success(null) }
            "boxList" -> async(r) { SecureBox.list(a) }
            "boxThumb" -> async(r) { SecureBox.thumb(a, s("id")) }
            "boxImage" -> async(r) { SecureBox.image(a, s("id")) }
            "boxText" -> async(r) { SecureBox.text(a, s("id")) }
            "boxPdf" -> async(r) { SecureBox.pdf(a, s("id"), call.argument<Int>("page") ?: 0) }
            "boxDelete" -> async(r) { SecureBox.delete(a, l("ids")); null }
            "boxOut" -> async(r) { SecureBox.moveOut(a, l("ids")) }
            "boxRename" -> async(r) { SecureBox.rename(a, s("id"), s("name")); null }
            "boxPick" -> {
                move = call.argument<Boolean>("move") == true
                SecureBox.hold = true
                ask(r, pick(s("type").ifEmpty { "*/*" }, true), 92)
            }
            "boxPlay" -> {
                SecureBox.hold = true
                PlayerActivity.boxId = s("id")
                a.startActivity(Intent(a, PlayerActivity::class.java))
                r.success(true)
            }

            "spaceStatus" -> async(r) { AppSpace.status(a) }
            "spaceSetup" -> ask(r, AppSpace.setupIntent(a), 93)
            "spaceOpen" -> r.success(AppSpace.open(a))
            "spaceClone" -> async(r) {
                val i = a.packageManager.getApplicationInfo(s("pkg"), 0)
                val files = listOf(i.sourceDir) + (i.splitSourceDirs?.toList() ?: emptyList())
                AppSpace.open(a, files.map { link(File(it)) })
            }
            "spaceInstall" -> async(r) {
                val id = s("id")
                val name = "${SecureBox.meta(a, id)?.get("name")}".lowercase()
                val d = apkDir().apply { deleteRecursively(); mkdirs() }
                val f = File(d, "app.apk")
                SecureBox.copyTo(a, id, f)
                var out = listOf(f)
                if (!name.endsWith(".apk")) { // a bundle: take the .apk parts out of it
                    val parts = ArrayList<File>()
                    ZipInputStream(f.inputStream().buffered()).use { z ->
                        while (true) {
                            val e = z.nextEntry ?: break
                            if (e.name.endsWith(".apk", true)) File(d, "part${parts.size}.apk").also { p -> p.outputStream().use { z.copyTo(it) }; parts.add(p) }
                        }
                    }
                    f.delete()
                    out = parts
                }
                require(out.isNotEmpty()) { "No app in this file" }
                SecureBox.hold = true
                AppSpace.open(a, out.map { link(it) })
            }
            else -> return false
        }
        return true
    }

    fun onResult(code: Int, res: Int, data: Intent?): Boolean {
        if (code !in 90..93) return false
        val r = waiting ?: return true
        waiting = null
        val ok = res == Activity.RESULT_OK
        when (code) {
            90 -> {
                val u = data?.data
                if (!ok || u == null) { r.success(null); return true }
                async(r) {
                    val t = a.contentResolver.openInputStream(u)!!.use { i -> val b = ByteArray(65536); var n = 0; while (n < b.size) { val k = i.read(b, n, b.size - n); if (k < 0) break; n += k }; String(b, 0, n) }
                    var name = "VPN"
                    a.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) name = c.getString(0) ?: name }
                    val id = SatasVpn.add(a, name, t)
                    // the plain file holds the secret key, so it should not stay in Downloads
                    val gone = try { DocumentsContract.deleteDocument(a.contentResolver, u) } catch (_: Exception) { false }
                    mapOf("id" to id, "gone" to gone)
                }
            }
            91 -> if (ok) async(r) { SatasVpn.up(a, vpnId); true } else r.success(false)
            92 -> {
                val uris = ArrayList<Uri>()
                data?.clipData?.let { c -> for (i in 0 until c.itemCount) c.getItemAt(i).uri?.let { uris.add(it) } }
                if (uris.isEmpty()) data?.data?.let { uris.add(it) }
                if (!ok || uris.isEmpty()) { SecureBox.hold = false; r.success(null) } else {
                    SecureBox.busy = "Starting"
                    async(r) { SecureBox.import(a, uris, move) }
                }
            }
            93 -> r.success(ok)
        }
        return true
    }

    /** Satas is on screen again. */
    fun onStart() { SecureBox.back(); bg.execute { apkDir().listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 120_000 }?.forEach { it.delete() } } }
    fun onStop() = SecureBox.leave()
}
