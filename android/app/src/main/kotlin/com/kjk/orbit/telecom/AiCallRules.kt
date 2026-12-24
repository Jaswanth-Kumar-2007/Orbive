package com.kjk.orbit.telecom

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentLinkedQueue

/**
 * Numbers the AI call assistant may answer, and how often each must call first.
 * The rule is checked on the phone with no network: same number (last 10 digits) AND at least
 * [count] calls from it within [windowMin] minutes. Nothing here records or touches call audio.
 */
data class AiCallRule(
    val name: String, val number: String, val lang: String, val topic: String,
    val count: Int, val windowMin: Int, val delaySec: Int,
)

object AiCallRules {
    /** Events for the Dart side: "answered|<index>|<who>|<millis>" and "ended|<index>|<who>|<millis>". */
    val events = ConcurrentLinkedQueue<String>()

    /** Adds an event stamped with the time, so a late reader can tell a live call from an old one. */
    fun emit(kind: String, index: Int, who: String) { events.add("$kind|$index|${who.replace('|', ' ')}|${System.currentTimeMillis()}") }

    /** True while a phone call or an internet (WhatsApp) call is connected. */
    fun inCall(c: Context): Boolean {
        val m = (c.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager).mode
        return m == android.media.AudioManager.MODE_IN_CALL || m == android.media.AudioManager.MODE_IN_COMMUNICATION
    }

    /**
     * Pressing "answer" is not proof of a call: the caller may have hung up first. Reports whether the call
     * really connected within [tries] x 250 ms.
     */
    fun whenConnected(c: Context, tries: Int = 24, done: (Boolean) -> Unit) {
        val h = android.os.Handler(android.os.Looper.getMainLooper())
        fun step(left: Int) {
            if (inCall(c)) done(true) else if (left <= 0) done(false) else h.postDelayed({ step(left - 1) }, 250)
        }
        step(tries)
    }

    fun save(c: Context, json: String) {
        c.getSharedPreferences("calls", Context.MODE_PRIVATE).edit().putString("ai_calls", json).apply()
    }

    private fun root(c: Context) = runCatching { JSONObject(c.getSharedPreferences("calls", Context.MODE_PRIVATE).getString("ai_calls", "{}")!!) }.getOrDefault(JSONObject())

    fun enabled(c: Context) = !com.kjk.orbit.overlay.PrivacyMode.on(c) && root(c).optBoolean("enabled", false)

    fun rules(c: Context): List<AiCallRule> {
        val a: JSONArray = root(c).optJSONArray("rules") ?: return emptyList()
        return (0 until a.length()).map {
            val o = a.getJSONObject(it)
            AiCallRule(o.optString("name"), o.optString("number"), o.optString("lang", "en"), o.optString("topic"),
                o.optInt("count", 1).coerceIn(1, 10), o.optInt("window_min", 5).coerceIn(1, 120), o.optInt("delay_sec", 3).coerceIn(0, 20))
        }
    }

    fun match(c: Context, number: String?): Pair<Int, AiCallRule>? {
        if (number == null) return null
        val list = rules(c)
        val i = list.indexOfFirst { CallPolicy.same(it.number, number) }
        return if (i >= 0) i to list[i] else null
    }

    private fun key(n: String) = n.filter { it.isDigit() }.takeLast(10).ifEmpty { n.trim().lowercase() }

    /** WhatsApp shows the caller's saved name (or number) in the call notification, so match on either. */
    fun matchByName(c: Context, title: String): Pair<Int, AiCallRule>? {
        val t = title.trim()
        if (t.isEmpty()) return null
        val list = rules(c)
        val i = list.indexOfFirst {
            (it.name.isNotBlank() && it.name.trim().equals(t, true)) || (it.number.isNotBlank() && t.any { ch -> ch.isDigit() } && CallPolicy.same(it.number, t))
        }
        return if (i >= 0) i to list[i] else null
    }

    /** Remembers this call; returns how many calls from the number fall in the window (including this one). */
    fun recordRing(c: Context, number: String, windowMin: Int): Int {
        val p = c.getSharedPreferences("calls", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val all = runCatching { JSONObject(p.getString("ai_rings", "{}")!!) }.getOrDefault(JSONObject())
        val k = key(number)
        val old = all.optJSONArray(k) ?: JSONArray()
        val keep = JSONArray()
        // Keep a day of history at most, but count only the window.
        for (i in 0 until old.length()) if (now - old.getLong(i) < 24 * 3600_000L) keep.put(old.getLong(i))
        keep.put(now)
        all.put(k, keep)
        p.edit().putString("ai_rings", all.toString()).apply()
        var n = 0
        for (i in 0 until keep.length()) if (now - keep.getLong(i) <= windowMin * 60_000L) n++
        return n
    }
}
