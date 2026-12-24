package com.kjk.orbit.tile

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.kjk.orbit.MainActivity
import com.kjk.orbit.overlay.OverlayBus

/**
 * Quick Settings tile: start or end a Live Agent session from anywhere.
 * Starting opens Orbive on the Live screen; stopping ends the voice session.
 * Screen sharing is never started from here: it always needs Android's consent dialog.
 */
class LiveTileService : TileService() {
    override fun onStartListening() = refresh()

    private fun refresh() {
        val t = qsTile ?: return
        t.state = if (OverlayBus.live) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.label = "Live Agent"
        if (Build.VERSION.SDK_INT >= 29) t.subtitle = if (OverlayBus.live) "On" else "Off"
        t.updateTile()
    }

    override fun onClick() {
        if (OverlayBus.live) {
            OverlayBus.actions.add("live_stop")
            OverlayBus.live = false
            refresh()
            return
        }
        val i = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_LIVE, true)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 7, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(i)
        }
    }

    companion object { const val EXTRA_LIVE = "orbit_live" }
}
