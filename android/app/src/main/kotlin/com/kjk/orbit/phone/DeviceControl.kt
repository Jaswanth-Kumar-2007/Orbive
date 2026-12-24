package com.kjk.orbit.phone

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.telecom.TelecomManager
import com.kjk.orbit.bridge.NativeResult

/**
 * Direct system controls that need no screen at all: volume and (as a last resort) telecom
 * answer / decline. The volume is changed through AudioManager, so the Settings app never opens.
 */
class DeviceControl(private val ctx: Context) {
    private val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun fail(code: String, msg: String) =
        NativeResult(ok = false, errorCode = code, message = msg, data = emptyMap())

    private fun streamOf(name: String?) = when (name) {
        "ring" -> AudioManager.STREAM_RING
        "call" -> AudioManager.STREAM_VOICE_CALL
        "alarm" -> AudioManager.STREAM_ALARM
        "notification" -> AudioManager.STREAM_NOTIFICATION
        else -> AudioManager.STREAM_MUSIC
    }

    private val prefs = ctx.getSharedPreferences("beep_guard", Context.MODE_PRIVATE)
    private val ui = android.os.Handler(android.os.Looper.getMainLooper())

    /**
     * The speech recogniser plays a start and stop sound every time it opens. While Orbive keeps
     * the microphone open, those streams are muted (and given back when it sleeps).
     */
    fun beepGuard(on: Boolean): NativeResult {
        val streams = intArrayOf(AudioManager.STREAM_NOTIFICATION, AudioManager.STREAM_SYSTEM)
        try {
            if (on) {
                val done = mutableSetOf<String>()
                for (st in streams) {
                    if (!audio.isStreamMute(st)) { audio.adjustStreamVolume(st, AudioManager.ADJUST_MUTE, 0); done.add(st.toString()) }
                }
                if (done.isNotEmpty() && prefs.getStringSet("muted", null) == null) prefs.edit().putStringSet("muted", done).apply()
                // The start sound can ride on the media stream: silence it briefly when nothing is playing.
                if (!audio.isMusicActive && !audio.isStreamMute(AudioManager.STREAM_MUSIC)) {
                    audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_MUTE, 0)
                    ui.postDelayed({ runCatching { audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0) } }, 1500)
                }
            } else {
                prefs.getStringSet("muted", null)?.forEach { runCatching { audio.adjustStreamVolume(it.toInt(), AudioManager.ADJUST_UNMUTE, 0) } }
                prefs.edit().remove("muted").apply()
            }
        } catch (_: Exception) {
            // Some phones refuse muting these streams (Do Not Disturb rules): the sounds just stay.
        }
        return NativeResult(ok = true, data = emptyMap())
    }

    /** Gets [stream] to [target], checking the real level each time. vivo/OriginOS ignores some app calls, so try
     *  setStreamVolume, then single adjust steps, then the "suggested stream" call that acts like the volume key. */
    private fun reach(stream: Int, target: Int): Int {
        val max = audio.getStreamMaxVolume(stream)
        val goal = target.coerceIn(0, max)
        if (audio.getStreamVolume(stream) == goal) return goal
        try { audio.setStreamVolume(stream, goal, AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
        sleep(80)
        var guard = 0
        while (audio.getStreamVolume(stream) != goal && guard++ < 20) {
            val was = audio.getStreamVolume(stream)
            val dir = if (was < goal) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER
            try { audio.adjustStreamVolume(stream, dir, AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
            sleep(70)
            if (audio.getStreamVolume(stream) == was) {
                try { audio.adjustSuggestedStreamVolume(dir, stream, AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
                sleep(70)
                if (audio.getStreamVolume(stream) == was) {
                    try { audio.adjustVolume(dir, AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
                    sleep(70)
                    if (audio.getStreamVolume(stream) == was) {
                        try { audio.setStreamVolume(stream, if (dir == AudioManager.ADJUST_RAISE) was + 1 else was - 1, 0) } catch (_: Exception) {}
                        sleep(70)
                        if (audio.getStreamVolume(stream) == was) break
                    }
                }
            }
        }
        return audio.getStreamVolume(stream)
    }

    private fun sleep(ms: Long) { try { Thread.sleep(ms) } catch (_: InterruptedException) {} }

    private fun volResult(s: Int, extra: Map<String, String> = emptyMap()): NativeResult {
        val max = audio.getStreamMaxVolume(s); val now = audio.getStreamVolume(s)
        return NativeResult(ok = true, data = mapOf("volume" to now.toString(), "max" to max.toString(), "percent" to (now * 100 / max).toString()) + extra)
    }

    fun volume(action: String, level: Int?, stream: String?): NativeResult {
        // While a call is ringing or live, "volume" means the call volume.
        val s = if (stream.isNullOrBlank() && audio.mode == AudioManager.MODE_IN_CALL) AudioManager.STREAM_VOICE_CALL else streamOf(stream)
        val max = audio.getStreamMaxVolume(s)
        val steps = (level ?: 1).coerceIn(1, 15)
        val before = audio.getStreamVolume(s)
        val keep = ctx.getSharedPreferences("volume_keep", Context.MODE_PRIVATE)
        try {
            when (action) {
                "up" -> { reach(s, before + steps); if (audio.getStreamVolume(s) == before && before < max) return fail("volume_locked", "The volume setting won't work on this phone: it blocks apps from changing the volume (use the volume keys). On other phones Orbive changes it and says the volume was raised.") }
                "down" -> { reach(s, before - steps); if (audio.getStreamVolume(s) == before && before > 0) return fail("volume_locked", "The volume setting won't work on this phone: it blocks apps from changing the volume (use the volume keys). On other phones Orbive changes it and says the volume was raised.") }
                "max" -> reach(s, max)
                "min" -> reach(s, if (s == AudioManager.STREAM_VOICE_CALL) 1 else 0)
                "mute" -> {
                    if (before > 0) keep.edit().putInt("prev_$s", before).apply()
                    reach(s, 0)
                    try { audio.adjustStreamVolume(s, AudioManager.ADJUST_MUTE, 0) } catch (_: Exception) {}
                    if (s == AudioManager.STREAM_MUSIC) { try { audio.ringerMode = AudioManager.RINGER_MODE_VIBRATE } catch (_: Exception) {} }
                }
                "unmute" -> {
                    if (s == AudioManager.STREAM_MUSIC) { try { audio.ringerMode = AudioManager.RINGER_MODE_NORMAL } catch (_: Exception) {} }
                    try { audio.adjustStreamVolume(s, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
                    reach(s, keep.getInt("prev_$s", 0).takeIf { it > 0 } ?: Math.round(max * 0.5f))
                    if (s == AudioManager.STREAM_MUSIC) {
                        try { audio.ringerMode = AudioManager.RINGER_MODE_NORMAL } catch (_: Exception) {}
                        val rmax = audio.getStreamMaxVolume(AudioManager.STREAM_RING)
                        if (audio.getStreamVolume(AudioManager.STREAM_RING) == 0) reach(AudioManager.STREAM_RING, Math.round(rmax * 0.6f))
                    }
                }
                "set" -> reach(s, Math.round((level ?: return fail("missing_param", "level (0-100) is required")).coerceIn(0, 100) * max / 100f))
                else -> return fail("invalid_action", "Unknown volume action: $action")
            }
        } catch (e: SecurityException) {
            return fail("not_allowed", "Android refused this volume change (Do Not Disturb may be on).")
        }
        return volResult(s)
    }

    /** Ringer mode: vibrate, silent or normal. Silent needs Do Not Disturb access on some phones; vibrate is the fallback. */
    fun ringer(mode: String): NativeResult {
        val want = when (mode) {
            "vibrate" -> AudioManager.RINGER_MODE_VIBRATE
            "silent" -> AudioManager.RINGER_MODE_SILENT
            "normal", "ring" -> AudioManager.RINGER_MODE_NORMAL
            else -> return fail("invalid_mode", "Mode must be vibrate, silent or normal.")
        }
        try { audio.ringerMode = want } catch (_: SecurityException) {}
        sleep(150)
        if (audio.ringerMode != want && want == AudioManager.RINGER_MODE_SILENT) {
            try { audio.ringerMode = AudioManager.RINGER_MODE_VIBRATE } catch (_: SecurityException) {}
            sleep(100)
            if (audio.ringerMode == AudioManager.RINGER_MODE_VIBRATE) return NativeResult(ok = true, data = mapOf("mode" to "vibrate", "note" to "Silent needs Do Not Disturb access, so I set vibrate."))
        }
        if (audio.ringerMode != want) {
            // Last resort: the same thing the side key does.
            val dir = if (want == AudioManager.RINGER_MODE_NORMAL) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER
            var g = 0
            while (audio.ringerMode != want && g++ < 4) {
                try { audio.adjustSuggestedStreamVolume(dir, AudioManager.STREAM_RING, AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
                sleep(120)
            }
        }
        val name = when (audio.ringerMode) { AudioManager.RINGER_MODE_VIBRATE -> "vibrate"; AudioManager.RINGER_MODE_SILENT -> "silent"; else -> "normal" }
        return if (audio.ringerMode == want) NativeResult(ok = true, data = mapOf("mode" to name))
        else fail("ringer_locked", "The phone kept ringer mode $name.")
    }

    fun callState(): NativeResult {
        val ringing = audio.mode == AudioManager.MODE_RINGTONE
        val inCall = audio.mode == AudioManager.MODE_IN_CALL || audio.mode == AudioManager.MODE_IN_COMMUNICATION
        return NativeResult(ok = true, data = mapOf("ringing" to ringing.toString(), "in_call" to inCall.toString()))
    }

    @Suppress("DEPRECATION")
    fun answer(): NativeResult {
        if (ctx.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED)
            return fail("permission_denied", "Allow the Phone permission for Orbive to answer calls.")
        val tm = ctx.getSystemService(Context.TELECOM_SERVICE) as TelecomManager
        return try { tm.acceptRingingCall(); NativeResult(ok = true, data = emptyMap()) }
        catch (e: SecurityException) { fail("not_allowed", "Android refused to answer.") }
    }

    @Suppress("DEPRECATION")
    fun decline(): NativeResult {
        if (ctx.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED)
            return fail("permission_denied", "Allow the Phone permission for Orbive to end calls.")
        val tm = ctx.getSystemService(Context.TELECOM_SERVICE) as TelecomManager
        return try { if (tm.endCall()) NativeResult(ok = true, data = emptyMap()) else fail("no_call", "There is no call to end.") }
        catch (e: SecurityException) { fail("not_allowed", "Android refused to end the call.") }
    }

    /** True/false from Android itself when it exposes the state, otherwise "unknown". */
    fun toggleState(target: String): NativeResult {
        val cr = ctx.contentResolver
        fun g(k: String) = android.provider.Settings.Global.getInt(cr, k, -1)
        val v: Boolean? = try {
            when (target) {
                "bluetooth" -> g("bluetooth_on").takeIf { it >= 0 }?.let { it == 1 }
                "wifi" -> (ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager).isWifiEnabled
                "airplane" -> g("airplane_mode_on").takeIf { it >= 0 }?.let { it == 1 }
                "data" -> g("mobile_data").takeIf { it >= 0 }?.let { it == 1 }
                "dnd" -> g("zen_mode").takeIf { it >= 0 }?.let { it != 0 }
                "rotate" -> android.provider.Settings.System.getInt(cr, "accelerometer_rotation", -1).takeIf { it >= 0 }?.let { it == 1 }
                "location" -> android.provider.Settings.Secure.getInt(cr, "location_mode", -1).takeIf { it >= 0 }?.let { it != 0 }
                "battery saver" -> (ctx.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager).isPowerSaveMode
                else -> null
            }
        } catch (e: Exception) { null }
        return NativeResult(ok = true, data = mapOf("state" to (v?.toString() ?: "unknown")))
    }
}
