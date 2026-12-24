package com.kjk.orbit.telecom

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.telecom.TelecomManager
import android.telephony.TelephonyManager

/**
 * Applies the user's call rules on incoming calls using documented APIs:
 * TelecomManager.acceptRingingCall / endCall (need ANSWER_PHONE_CALLS, granted by the user).
 * The caller's number is only delivered when READ_CALL_LOG is granted; without it,
 * "trusted contacts" mode cannot identify the caller and will NOT answer.
 * Orbive never records or touches call audio.
 */
class CallStateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        if (com.kjk.orbit.overlay.PrivacyMode.on(context)) return // privacy mode: do nothing on calls
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        val prefs = context.getSharedPreferences("calls", Context.MODE_PRIVATE)
        if (state == TelephonyManager.EXTRA_STATE_IDLE && prefs.getBoolean("ai_active", false)) {
            prefs.edit().putBoolean("ai_active", false).apply()
            AiCallRules.emit("ended", prefs.getInt("ai_index", -1), prefs.getString("ai_number", "") ?: "")
            return
        }
        if (state != TelephonyManager.EXTRA_STATE_RINGING) return

        @Suppress("DEPRECATION")
        val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)?.takeIf { it.isNotBlank() }
        val now = System.currentTimeMillis()
        // The system sends RINGING twice (with and without the number): remember the best info per ring.
        val lastAt = prefs.getLong("last_at", 0)
        val sameRing = now - lastAt < 4000
        // A new ring (not the duplicate broadcast of the previous one) resets the handled flag.
        if (!sameRing) prefs.edit().putBoolean("acted", false).putBoolean("ai_counted", false).remove("last_number").apply()
        if (number != null) prefs.edit().putString("last_number", number).apply()
        prefs.edit().putLong("last_at", now).apply()

        if (handleAiCall(context, prefs, number ?: prefs.getString("last_number", null), sameRing)) return

        val policy = CallPolicy.load(context)
        if (!policy.enabled) return
        val canAnswer = context.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED
        if (!canAnswer) { prefs.edit().putString("last_action", "skipped: ANSWER_PHONE_CALLS not granted").apply(); return }
        val num = number ?: prefs.getString("last_number", null)
        val tm = context.getSystemService(TelecomManager::class.java)

        if (policy.isBlocked(num)) {
            if (number != null && !prefs.getBoolean("acted", false)) {
                prefs.edit().putBoolean("acted", true).putString("last_action", "rejected (blocklist)").apply()
                runCatching { tm.endCall() }
            }
            return
        }
        if (prefs.getBoolean("acted", false)) return
        val allowed = when {
            policy.inQuietHours() -> { prefs.edit().putString("last_action", "skipped: quiet hours").apply(); false }
            policy.mode == "all" -> true
            policy.isTrusted(num) -> true
            else -> { prefs.edit().putString("last_action", if (num == null) "skipped: caller unknown (needs Call log permission)" else "skipped: not a trusted number").apply(); false }
        }
        if (!allowed) return
        prefs.edit().putBoolean("acted", true).putString("last_action", "answering in ${policy.delaySec}s").apply()
        // goAsync() only lives ~10 s; a longer delay just runs while the app process stays alive.
        val pending = if (policy.delaySec <= 6) goAsync() else null
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                tm.acceptRingingCall()
                prefs.edit().putString("last_action", "answered").apply()
            } catch (e: Exception) {
                prefs.edit().putString("last_action", "answer failed: ${e.javaClass.simpleName}").apply()
            } finally {
                pending?.finish()
            }
        }, policy.delaySec * 1000L)
    }

    /**
     * The AI call assistant: a listed number, calling often enough, is answered and handed to the
     * assistant (which talks in the language set for that number). Returns true when it handled the ring.
     */
    private fun handleAiCall(context: Context, prefs: android.content.SharedPreferences, num: String?, sameRing: Boolean): Boolean {
        if (!AiCallRules.enabled(context)) return false
        val (idx, rule) = AiCallRules.match(context, num) ?: return false
        if (num == null) return false
        var seen = 0
        if (!prefs.getBoolean("ai_counted", false)) {
            prefs.edit().putBoolean("ai_counted", true).apply()
            seen = AiCallRules.recordRing(context, num, rule.windowMin)
            prefs.edit().putInt("ai_seen", seen).apply()
        } else seen = prefs.getInt("ai_seen", 0)
        if (seen < rule.count) {
            prefs.edit().putString("last_action", "AI assistant: call $seen of ${rule.count} from ${rule.name.ifBlank { "listed number" }}, not answering yet").apply()
            return true
        }
        if (prefs.getBoolean("acted", false)) return true
        if (context.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
            prefs.edit().putString("last_action", "AI assistant skipped: ANSWER_PHONE_CALLS not granted").apply(); return true
        }
        prefs.edit().putBoolean("acted", true).putString("last_action", "AI assistant answering in ${rule.delaySec}s").apply()
        // Make sure the app side (which holds the AI) is running.
        if (System.currentTimeMillis() - com.kjk.orbit.overlay.OverlayBus.lastBeat > 4000) {
            runCatching {
                context.startActivity(Intent(context, com.kjk.orbit.MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    .putExtra(com.kjk.orbit.overlay.OverlayService.EXTRA_BACKGROUND, true))
            }
        }
        val tm = context.getSystemService(TelecomManager::class.java)
        val pending = if (rule.delaySec <= 5) goAsync() else null
        val main = Handler(Looper.getMainLooper())
        main.postDelayed({
            try {
                tm.acceptRingingCall()
                pending?.finish()
                AiCallRules.whenConnected(context) { up ->
                    if (up) {
                        prefs.edit().putBoolean("ai_active", true).putInt("ai_index", idx).putString("ai_number", num).putString("last_action", "AI assistant answered").apply()
                        AiCallRules.emit("answered", idx, num)
                    } else prefs.edit().putString("last_action", "AI assistant: the call ended before it connected").apply()
                }
            } catch (e: Exception) {
                prefs.edit().putString("last_action", "AI assistant could not answer: ${e.javaClass.simpleName}").apply()
                pending?.finish()
            }
        }, rule.delaySec * 1000L)
        return true
    }
}
