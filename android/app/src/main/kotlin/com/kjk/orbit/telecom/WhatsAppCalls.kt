package com.kjk.orbit.telecom

import android.app.Notification
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification
import com.kjk.orbit.notifications.OrbitNotificationListener

/**
 * Incoming WhatsApp calls do not go through the phone's call system, so they are answered from their own
 * incoming-call notification: Orbive presses that notification's "Answer" button (needs Notification access,
 * which the user grants). Only notifications Android itself marks as a CALL count; message notifications are
 * never touched. The same rules as normal calls apply: the AI-assistant list first (matched by the saved name
 * or number WhatsApp shows), then the auto-answer policy. Orbive never records call audio.
 */
object WhatsAppCalls {
    val packages = setOf("com.whatsapp", "com.whatsapp.w4b")
    private val answerWords = Regex("^(answer|accept)( (voice|video))?( call)?$", RegexOption.IGNORE_CASE)
    private val hangWords = Regex("^(hang ?up|end|end call|leave)$", RegexOption.IGNORE_CASE)
    private val handled = HashMap<String, Long>()
    private val main = Handler(Looper.getMainLooper())

    private fun button(n: Notification, words: Regex) =
        n.actions?.firstOrNull { words.matches(it.title?.toString()?.trim() ?: "") }

    private fun prefs(c: Context) = c.getSharedPreferences("calls", Context.MODE_PRIVATE)
    private fun note(c: Context, text: String) = prefs(c).edit().putString("last_action", text).apply()

    fun posted(ctx: Context, sbn: StatusBarNotification) {
        val n = sbn.notification
        if (n.category != Notification.CATEGORY_CALL) return
        val answer = button(n, answerWords) ?: return // an ongoing call has no Answer button
        val now = System.currentTimeMillis()
        synchronized(handled) {
            handled.values.removeAll { now - it > 60_000 }
            if (handled.containsKey(sbn.key)) return // the ringing notification is re-posted while it rings
            handled[sbn.key] = now
        }
        val who = (n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: "").trim()

        var delay = -1
        var aiIdx = -1
        if (AiCallRules.enabled(ctx)) AiCallRules.matchByName(ctx, who)?.let { (idx, rule) ->
            val seen = AiCallRules.recordRing(ctx, who, rule.windowMin)
            if (seen < rule.count) { note(ctx, "AI assistant: WhatsApp call $seen of ${rule.count}, not answering yet"); return }
            delay = rule.delaySec
            aiIdx = idx
        }
        if (aiIdx < 0) {
            val policy = CallPolicy.load(ctx)
            if (!policy.enabled || policy.inQuietHours()) return
            val trusted = policy.trusted.any { (name, number) ->
                (name.isNotBlank() && name.trim().equals(who, true)) || (who.any { it.isDigit() } && CallPolicy.same(number, who))
            }
            if (policy.mode != "all" && !trusted) { note(ctx, "skipped WhatsApp call: not a trusted contact"); return }
            delay = policy.delaySec
        }
        note(ctx, "answering WhatsApp call in ${delay}s")
        if (aiIdx >= 0 && System.currentTimeMillis() - com.kjk.orbit.overlay.OverlayBus.lastBeat > 4000) runCatching {
            // The AI lives on the app side: make sure it is running.
            ctx.startActivity(Intent(ctx, com.kjk.orbit.MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(com.kjk.orbit.overlay.OverlayService.EXTRA_BACKGROUND, true))
        }
        main.postDelayed({
            // The caller may have given up during the delay.
            if (!stillRinging(sbn.key)) { note(ctx, "WhatsApp call stopped ringing before it was answered"); return@postDelayed }
            try { answer.actionIntent.send() } catch (e: Exception) { note(ctx, "WhatsApp answer failed: ${e.javaClass.simpleName}"); return@postDelayed }
            AiCallRules.whenConnected(ctx) { up ->
                note(ctx, if (up) "answered WhatsApp call" else "WhatsApp did not connect the call")
                if (up && aiIdx >= 0) {
                    prefs(ctx).edit().putBoolean("ai_active", true).putInt("ai_index", aiIdx).putString("ai_number", who).apply()
                    AiCallRules.emit("answered", aiIdx, who)
                    watchEnd(ctx, aiIdx, who, 0)
                }
            }
        }, delay * 1000L)
    }

    private fun stillRinging(key: String) = runCatching {
        OrbitNotificationListener.instance?.activeNotifications?.any { it.key == key && button(it.notification, answerWords) != null } == true
    }.getOrDefault(false)

    /** WhatsApp swaps its notification when a call connects, so the end is read from the audio mode instead. */
    private fun watchEnd(ctx: Context, idx: Int, who: String, quiet: Int) {
        main.postDelayed({
            if (AiCallRules.inCall(ctx)) watchEnd(ctx, idx, who, 0)
            else if (quiet < 1) watchEnd(ctx, idx, who, quiet + 1)
            else { prefs(ctx).edit().putBoolean("ai_active", false).apply(); AiCallRules.emit("ended", idx, who) }
        }, 1000)
    }

    /** Presses the Hang up button of an ongoing WhatsApp call notification. */
    fun hangUp(): Boolean = runCatching {
        val a = OrbitNotificationListener.instance?.activeNotifications
            ?.filter { it.packageName in packages && it.notification.category == Notification.CATEGORY_CALL }
            ?.firstNotNullOfOrNull { button(it.notification, hangWords) }
        a?.actionIntent?.send()
        a != null
    }.getOrDefault(false)
}
