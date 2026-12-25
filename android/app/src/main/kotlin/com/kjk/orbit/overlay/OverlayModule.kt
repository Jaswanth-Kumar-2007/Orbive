package com.kjk.orbit.overlay

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import com.kjk.orbit.bridge.NativeResult

/** UI-only controls for the floating orb. Not exposed to the AI as tools. */
class OverlayModule(private val context: Context) {
    @Volatile var pendingVoice = false
    @Volatile var pendingCommand: String? = null

    @Volatile var pendingLive = false

    fun configure(sizeDp: Int?, alpha: Float?): NativeResult {
        val e = context.getSharedPreferences("overlay", Context.MODE_PRIVATE).edit()
        sizeDp?.let { e.putInt("size_dp", it.coerceIn(40, 96)) }
        alpha?.let { e.putFloat("alpha", alpha.coerceIn(0.3f, 1f)) }
        e.apply()
        val p = context.getSharedPreferences("overlay", Context.MODE_PRIVATE)
        return NativeResult(ok = true, data = mapOf("size_dp" to p.getInt("size_dp", 62).toString(), "alpha" to p.getFloat("alpha", 1f).toString()))
    }

    fun consumeLive(): NativeResult {
        val v = pendingLive
        pendingLive = false
        return NativeResult(ok = true, data = mapOf("live" to v.toString()))
    }

    fun consumeCommand(): NativeResult {
        val c = pendingCommand
        pendingCommand = null
        return NativeResult(ok = true, data = mapOf("command" to (c ?: "")))
    }

    fun status() = NativeResult(
        ok = true,
        data = mapOf(
            "granted" to Settings.canDrawOverlays(context).toString(),
            "running" to OverlayService.running.toString(),
            "dart_alive" to (System.currentTimeMillis() - OverlayBus.lastBeat < 4000).toString(),
        ),
    )

    fun start(): NativeResult {
        if (!Settings.canDrawOverlays(context)) {
            return NativeResult(ok = false, errorCode = "permission_denied", message = "Allow 'Display over other apps' first.", data = emptyMap())
        }
        context.getSharedPreferences("overlay", Context.MODE_PRIVATE).edit().putBoolean("enabled", true).apply()
        context.startForegroundService(Intent(context, OverlayService::class.java))
        return NativeResult(ok = true, data = emptyMap())
    }

    fun stop(): NativeResult {
        // "always_on" records that the user has made their own choice, so the default of "cursor on" never turns it back on.
        context.getSharedPreferences("overlay", Context.MODE_PRIVATE).edit().putBoolean("enabled", false).putBoolean("always_on", true).apply()
        OverlayBus.live = false; OverlayBus.awake = false; OverlayBus.standby = false
        Pointer.hide() // gone immediately, even if the service cannot be reached
        runCatching { context.startService(Intent(context, OverlayService::class.java).setAction(OverlayService.ACTION_STOP)) }
        OverlayService.instance?.stopSelf()
        return NativeResult(ok = true, data = emptyMap())
    }

    /**
     * Hard reset for a stuck or doubled cursor: removes every cursor, the stop tab and all drawings, clears any half-finished
     * task state and the queue of commands, restarts the cursor service and puts back one clean cursor. Does nothing while
     * privacy mode is on.
     */
    fun reset(): NativeResult {
        if (PrivacyMode.on(context)) return NativeResult(ok = false, errorCode = "privacy_mode", message = "Privacy mode is on.", data = emptyMap())
        val wanted = context.getSharedPreferences("overlay", Context.MODE_PRIVATE).getBoolean("enabled", false)
        OverlayBus.active = false; OverlayBus.paused = false; OverlayBus.steps = 0; OverlayBus.status = "Idle"
        OverlayBus.actions.clear()
        StopChipState.keep = false
        StopChip.hide()
        runCatching { Annotator.clear() }
        Pointer.reset(context, false)
        if (wanted && Settings.canDrawOverlays(context)) {
            runCatching { context.stopService(Intent(context, OverlayService::class.java)) }
            OverlayService.instance?.let { runCatching { it.stopSelf() } }
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                runCatching { if (!PrivacyMode.on(context)) context.startForegroundService(Intent(context, OverlayService::class.java)) }
            }, 500)
        }
        return NativeResult(ok = true, data = emptyMap())
    }

    /** Opens the system screen where the user grants the access. We cannot grant it ourselves. */
    fun openPermissionScreen(): NativeResult {
        context.startActivity(
            Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        return NativeResult(ok = true, data = emptyMap())
    }

    fun consumeVoiceRequest(): NativeResult {
        val v = pendingVoice
        pendingVoice = false
        return NativeResult(ok = true, data = mapOf("voice" to v.toString()))
    }
}

/** Brings the floating orb back after the app starts, the phone reboots or Orbive is updated. */
object OverlayAutoStart {
    fun run(context: Context) {
        try {
            val p = context.getSharedPreferences("overlay", Context.MODE_PRIVATE)
            // The cursor is always on unless the user turns it off after this default was introduced.
            if (PrivacyMode.on(context)) return
            if (!p.getBoolean("always_on", false) && Settings.canDrawOverlays(context)) p.edit().putBoolean("always_on", true).putBoolean("enabled", true).apply()
            val on = p.getBoolean("enabled", false)
            if (on && !PrivacyMode.on(context) && Settings.canDrawOverlays(context) && !OverlayService.running) {
                context.startForegroundService(Intent(context, OverlayService::class.java))
            }
        } catch (_: Exception) {
            // Android may refuse a background start (for example right after boot); the app start retries.
        }
    }
}

/** State shared between Dart (via the bridge) and the floating panel. */
object OverlayBus {
    @Volatile var status = "Idle"
    @Volatile var active = false
    @Volatile var paused = false
    @Volatile var mic = false
    @Volatile var live = false
    @Volatile var steps = 0
    @Volatile var lastBeat = 0L
    @Volatile var awake = false
    @Volatile var standby = false
    val actions = java.util.concurrent.ConcurrentLinkedQueue<String>()
}
