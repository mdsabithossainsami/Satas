package com.satas.phone

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import java.security.MessageDigest

/** The new Satas file: checked here, then handed to Android's own installer, which asks the user. */
object SelfUpdate {
    fun dir(ctx: Context) = File(ctx.cacheDir, "update")

    fun info(ctx: Context) = mapOf("version" to (ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName ?: ""), "dir" to dir(ctx).path)

    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    @Suppress("DEPRECATION")
    private val flag = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun signers(p: PackageInfo): Set<String> {
        val s = if (Build.VERSION.SDK_INT >= 28) p.signingInfo?.apkContentsSigners else p.signatures
        return s.orEmpty().filterNotNull().map { hex(MessageDigest.getInstance("SHA-256").digest(it.toByteArray())) }.toSet()
    }

    /** Null when the file is the one GitHub lists, is Satas, is newer and has the same signer. Else a plain sentence. */
    fun check(ctx: Context, path: String, sha: String, version: String): String? {
        val f = File(path)
        if (f.canonicalFile.parentFile != dir(ctx).canonicalFile || !f.isFile) return "The file is not there. Try again."
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { i -> val b = ByteArray(1 shl 16); while (true) { val n = i.read(b); if (n < 0) break; md.update(b, 0, n) } }
        if (hex(md.digest()) != sha) return "The download is not the file GitHub lists, so it was thrown away. Try again."
        val pm = ctx.packageManager
        val new = pm.getPackageArchiveInfo(path, flag) ?: return "Android cannot read the file, so it was thrown away. Try again."
        val old = pm.getPackageInfo(ctx.packageName, flag)
        if (new.packageName != ctx.packageName || new.versionName != version) return "The file is not the Satas it should be, so it was thrown away."
        val a = signers(new); val b = signers(old)
        // some phones do not show the signer of a file; Android's installer compares it once more in any case
        if (a.isNotEmpty() && a != b) return "The file is signed by someone else, so it was thrown away. Get Satas from its GitHub page."
        return null
    }

    fun install(ctx: Context, path: String): String? {
        if (Build.VERSION.SDK_INT >= 26 && !ctx.packageManager.canRequestPackageInstalls()) {
            ctx.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}")))
            return "Allow installs from Satas on the page that opened, come back, and tap Install again. This is needed only once."
        }
        val u = androidx.core.content.FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", File(path))
        ctx.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(u, "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return null
    }
}
