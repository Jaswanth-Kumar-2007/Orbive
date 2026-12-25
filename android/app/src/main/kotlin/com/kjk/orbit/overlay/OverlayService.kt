package com.kjk.orbit.overlay

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import com.kjk.orbit.MainActivity

/**
 * Cursor mode. There is no bubble: the on-screen cursor (see [Pointer]) is the whole interface.
 * This foreground service keeps the microphone and the cursor alive while other apps are in
 * front. Its notification carries Pause, Sleep/Wake and Stop, so you can always control it
 * without the app. Needs the user-granted "Display over other apps" access.
 */
class OverlayService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                getSharedPreferences("overlay", MODE_PRIVATE).edit().putBoolean("enabled", false).putBoolean("always_on", true).apply()
                OverlayBus.actions.add("mode_off")
                OverlayBus.live = false; OverlayBus.awake = false; OverlayBus.standby = false; OverlayBus.active = false
                running = false
                Pointer.hide()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RESET -> {
                // From the notification: clear a stuck or doubled cursor without opening the app.
                if (PrivacyMode.on(this)) { stopSelf(); return START_NOT_STICKY }
                OverlayBus.active = false; OverlayBus.paused = false; OverlayBus.actions.clear()
                StopChipState.keep = false; StopChip.hide()
                runCatching { Annotator.clear() }
                Pointer.reset(this, false)
                if (Settings.canDrawOverlays(this)) { startInForeground(); running = true; instance = this; Pointer.reset(this, true) }
                return START_STICKY
            }
            ACTION_PRIVACY -> { PrivacyMode.set(this, true); stopSelf(); return START_NOT_STICKY }
            ACTION_PAUSE -> { OverlayBus.actions.add(if (OverlayBus.paused) "resume" else "pause"); return START_STICKY }
            ACTION_SLEEP -> { OverlayBus.actions.add(if (OverlayBus.awake || OverlayBus.live) "sleep" else "wake"); return START_STICKY }
        }
        if (!Settings.canDrawOverlays(this) || PrivacyMode.on(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        startInForeground()
        running = true
        instance = this
        // The cursor belongs to cursor mode, not to the microphone: it is there from the start, where it last was.
        Pointer.show(this)
        return START_STICKY
    }

    private fun action(code: Int, act: String) = PendingIntent.getService(
        this, code, Intent(this, OverlayService::class.java).setAction(act),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun startInForeground() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Cursor mode", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(
            this, 2, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("Orbive cursor mode")
            .setContentText("Just talk. Say \"sleep\" to stop listening, \"pause\" to hold.")
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Pause / Resume", action(3, ACTION_PAUSE)).build())
            .addAction(Notification.Action.Builder(null, "Sleep / Wake", action(4, ACTION_SLEEP)).build())
            .addAction(Notification.Action.Builder(null, "Stop", action(1, ACTION_STOP)).build())
            .addAction(Notification.Action.Builder(null, "Reset cursor", action(6, ACTION_RESET)).build())
            .addAction(Notification.Action.Builder(null, "Privacy mode", action(5, ACTION_PRIVACY)).build())
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            // Lets the microphone keep working while another app is on screen.
            if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            try { startForeground(1, n, type) } catch (e: Exception) { startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) }
        } else {
            startForeground(1, n)
        }
    }

    override fun onDestroy() {
        instance = null
        running = false
        OverlayBus.live = false; OverlayBus.awake = false; OverlayBus.standby = false
        Pointer.hide()
        runCatching { com.kjk.orbit.phone.DeviceControl(this).beepGuard(false) }
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "com.kjk.orbit.overlay.STOP"
        const val ACTION_PRIVACY = "com.kjk.orbit.overlay.PRIVACY"
        const val ACTION_RESET = "com.kjk.orbit.overlay.RESET"
        const val ACTION_PAUSE = "com.kjk.orbit.overlay.PAUSE"
        const val ACTION_SLEEP = "com.kjk.orbit.overlay.SLEEP"
        const val EXTRA_VOICE = "orbit_voice"
        const val EXTRA_BACKGROUND = "orbit_background"
        private const val CHANNEL = "orbit_cursor"
        @Volatile var running = false
        @Volatile var instance: OverlayService? = null
    }
}
