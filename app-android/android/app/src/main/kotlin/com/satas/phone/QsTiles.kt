package com.satas.phone

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.annotation.RequiresApi
import org.json.JSONObject

/** Quick Settings tile: turn the movable reels counter on or off without opening Satas. */
@RequiresApi(Build.VERSION_CODES.N)
class ReelCounterTile : TileService() {
    private fun cfg(): JSONObject =
        try { JSONObject(Prefs.get(this, "reel_cfg") ?: "{}") } catch (_: Exception) { JSONObject() }

    override fun onStartListening() = paint()

    override fun onClick() {
        val c = cfg()
        c.put("bubble", !c.optBoolean("bubble"))
        Prefs.put(this, "reel_cfg", c.toString())
        Reels.reloadCfg(this)
        ReelWatch.instance?.onCfgChanged()
        paint()
    }

    private fun paint() {
        val t = qsTile ?: return
        val on = cfg().optBoolean("bubble")
        t.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.label = "Reels counter"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) t.subtitle = if (on) "On" else "Off"
        t.icon = Icon.createWithResource(this, R.drawable.ic_tile_reels)
        t.updateTile()
    }
}

/** Quick Settings tile: open the Satas downloader. A copied link is offered there right away. */
@RequiresApi(Build.VERSION_CODES.N)
class DownloadTile : TileService() {
    override fun onStartListening() {
        val t = qsTile ?: return
        t.state = Tile.STATE_INACTIVE
        t.label = "Satas download"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) t.subtitle = "Copied link"
        t.icon = Icon.createWithResource(this, R.drawable.ic_tile_download)
        t.updateTile()
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    override fun onClick() {
        val i = Intent(this, MainActivity::class.java)
            .putExtra("open", "downloads")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val go = {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(PendingIntent.getActivity(this, 7, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            } else {
                @Suppress("DEPRECATION") startActivityAndCollapse(i)
            }
        }
        if (isLocked) unlockAndRun(go) else go()
    }
}
