package com.kjk.orbit.overlay

import android.content.Context
import android.content.Intent

/**
 * Privacy mode: one switch that stops everything Orbive does by itself. While it is on there is no cursor or floating
 * window, no microphone listening, no notification reading, no call assistant, no screen sharing, no website link and no
 * background service. Only the app itself, opened by you, still works. The state is kept here (not in Dart) so that
 * receivers and services can check it even when the app is closed.
 */
object PrivacyMode {
    private const val FILE = "privacy"
    fun on(c: Context): Boolean = c.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE).getBoolean("on", false)

    fun set(c: Context, on: Boolean) {
        val app = c.applicationContext
        app.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putBoolean("on", on).apply()
        if (on) shutDown(app)
    }

    /** Takes everything down at once. Turning privacy mode off again does not bring the cursor back: you switch it on yourself. */
    fun shutDown(app: Context) {
        app.getSharedPreferences("overlay", Context.MODE_PRIVATE).edit().putBoolean("enabled", false).putBoolean("always_on", true).apply()
        OverlayBus.live = false; OverlayBus.awake = false; OverlayBus.standby = false; OverlayBus.active = false; OverlayBus.paused = false
        OverlayBus.actions.clear()
        Pointer.hide()
        StopChip.hide()
        runCatching { Annotator.clear() }
        runCatching { OverlayService.instance?.stopSelf() }
        runCatching { app.stopService(Intent(app, OverlayService::class.java)) }
        runCatching { app.startService(Intent(app, com.kjk.orbit.capture.ScreenCaptureService::class.java).setAction(com.kjk.orbit.capture.ScreenCaptureService.ACTION_STOP)) }
        runCatching { com.kjk.orbit.telecom.CallVoice.prepare(app, false) }
        runCatching { com.kjk.orbit.phone.DeviceControl(app).beepGuard(false) }
    }
}
