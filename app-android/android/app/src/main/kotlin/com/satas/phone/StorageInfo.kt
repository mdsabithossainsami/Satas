package com.satas.phone

import android.app.usage.StorageStatsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.Settings
import java.io.File

/** Storage volumes (internal, SD card, USB drive), app sizes and what is running. */
object StorageInfo {

    fun allFilesAccess(): Boolean = if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager() else true

    fun openAllFilesAccess(ctx: Context) {
        val i = if (Build.VERSION.SDK_INT >= 30)
            Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}"))
        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}"))
        ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Internal storage plus any SD card or USB drive that is plugged in. */
    fun volumes(ctx: Context): List<Map<String, Any?>> {
        val sm = ctx.getSystemService(Context.STORAGE_SERVICE) as StorageManager
        val out = ArrayList<Map<String, Any?>>()
        for (v in sm.storageVolumes) {
            val dir: File? = if (Build.VERSION.SDK_INT >= 30) v.directory else null
            val path = dir?.path ?: if (v.isPrimary) Environment.getExternalStorageDirectory().path else null
            var total = 0L
            var free = 0L
            if (path != null && v.state == Environment.MEDIA_MOUNTED) {
                try {
                    val st = StatFs(path)
                    total = st.totalBytes; free = st.availableBytes
                } catch (_: Exception) {}
            }
            out.add(
                mapOf(
                    "path" to path, "name" to v.getDescription(ctx), "primary" to v.isPrimary, "removable" to v.isRemovable,
                    "state" to v.state, "total" to total, "free" to free,
                )
            )
        }
        // whole phone (system + apps + files) for the internal volume
        try {
            val ssm = ctx.getSystemService(Context.STORAGE_STATS_SERVICE) as StorageStatsManager
            val t = ssm.getTotalBytes(StorageManager.UUID_DEFAULT)
            val f = ssm.getFreeBytes(StorageManager.UUID_DEFAULT)
            val i = out.indexOfFirst { it["primary"] == true }
            if (i >= 0) out[i] = out[i] + mapOf("total" to t, "free" to f)
        } catch (_: Exception) {}
        return out
    }

    /** Size of every installed app: the app itself, its data and its cache. */
    fun appSizes(ctx: Context): List<Map<String, Any?>> {
        val pm = ctx.packageManager
        val ssm = ctx.getSystemService(Context.STORAGE_STATS_SERVICE) as StorageStatsManager
        val user = Process.myUserHandle()
        val list = ArrayList<Map<String, Any?>>()
        @Suppress("DEPRECATION")
        for (ai in pm.getInstalledApplications(0)) {
            val system = ai.flags and ApplicationInfo.FLAG_SYSTEM != 0 && ai.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP == 0
            if (system && pm.getLaunchIntentForPackage(ai.packageName) == null) continue
            try {
                val s = ssm.queryStatsForPackage(ai.storageUuid, ai.packageName, user)
                list.add(
                    mapOf(
                        "pkg" to ai.packageName, "name" to pm.getApplicationLabel(ai).toString(), "system" to system,
                        "app" to s.appBytes, "data" to s.dataBytes, "cache" to s.cacheBytes,
                        "total" to s.appBytes + s.dataBytes,
                    )
                )
            } catch (_: Exception) {}
        }
        return list.sortedByDescending { it["total"] as Long }.mapIndexed { i, m ->
            if (i < 60) m + ("icon" to DataUsage.icon(ctx, m["pkg"] as String)) else m
        }
    }

    /** App on screen now, and the apps used in the last [minutes] minutes. */
    fun recentApps(ctx: Context, minutes: Int): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val ev = usm.queryEvents(now - minutes * 60_000L, now)
        val e = UsageEvents.Event()
        val used = HashMap<String, Long>()
        val lastSeen = HashMap<String, Long>()
        var cur: String? = null
        var curStart = 0L
        while (ev.hasNextEvent()) {
            ev.getNextEvent(e)
            when (e.eventType) {
                1 -> { cur?.let { used[it] = (used[it] ?: 0) + (e.timeStamp - curStart) }; cur = e.packageName; curStart = e.timeStamp; lastSeen[e.packageName] = e.timeStamp }
                2 -> if (e.packageName == cur) { used[cur!!] = (used[cur!!] ?: 0) + (e.timeStamp - curStart); lastSeen[cur!!] = e.timeStamp; cur = null }
            }
        }
        cur?.let { used[it] = (used[it] ?: 0) + (now - curStart); lastSeen[it] = now }
        val pm = ctx.packageManager
        fun label(p: String) = try { pm.getApplicationLabel(pm.getApplicationInfo(p, 0)).toString() } catch (_: Exception) { p }
        val skip = setOf(ctx.packageName, "com.android.systemui")
        return mapOf(
            "foreground" to cur?.let { mapOf("pkg" to it, "name" to label(it), "icon" to DataUsage.icon(ctx, it)) },
            "apps" to used.filterKeys { it !in skip }.entries.sortedByDescending { lastSeen[it.key] ?: 0 }.take(20).map { (p, ms) ->
                mapOf("pkg" to p, "name" to label(p), "ms" to ms, "last" to lastSeen[p], "icon" to DataUsage.icon(ctx, p))
            },
        )
    }

    /** Tell the gallery/music apps that files changed (after copy, move or delete). */
    fun mediaScan(ctx: Context, paths: List<String>) {
        if (paths.isEmpty()) return
        MediaScannerConnection.scanFile(ctx, paths.toTypedArray(), null, null)
    }

    @Suppress("unused")
    private fun isLaunchable(pm: PackageManager, pkg: String) = pm.getLaunchIntentForPackage(pkg) != null
}
