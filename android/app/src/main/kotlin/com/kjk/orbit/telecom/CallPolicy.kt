package com.kjk.orbit.telecom

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/** User-configured call rules, stored locally. Nothing is on unless the user enables it. */
data class CallPolicy(
    val enabled: Boolean = false,
    val mode: String = "trusted",          // "trusted" = only trusted numbers, "all" = every call
    val delaySec: Int = 2,                  // 0..5
    val quietEnabled: Boolean = false,
    val quietStartMin: Int = 22 * 60,
    val quietEndMin: Int = 7 * 60,
    val trusted: List<Pair<String, String>> = emptyList(), // name, number
    val blocked: List<String> = emptyList(),
) {
    fun toJson(): JSONObject = JSONObject()
        .put("enabled", enabled).put("mode", mode).put("delay_sec", delaySec)
        .put("quiet_enabled", quietEnabled).put("quiet_start", quietStartMin).put("quiet_end", quietEndMin)
        .put("trusted", JSONArray().also { a -> trusted.forEach { a.put(JSONObject().put("name", it.first).put("number", it.second)) } })
        .put("blocked", JSONArray(blocked))

    fun inQuietHours(now: Calendar = Calendar.getInstance()): Boolean {
        if (!quietEnabled) return false
        val m = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        return if (quietStartMin <= quietEndMin) m in quietStartMin until quietEndMin else (m >= quietStartMin || m < quietEndMin)
    }

    fun isTrusted(number: String?) = number != null && trusted.any { same(it.second, number) }
    fun isBlocked(number: String?) = number != null && blocked.any { same(it, number) }

    companion object {
        /** Compare on the last 10 digits so +91 98xxx and 098xxx match. */
        fun same(a: String, b: String): Boolean {
            val x = a.filter { it.isDigit() }.takeLast(10); val y = b.filter { it.isDigit() }.takeLast(10)
            return x.length >= 6 && x == y
        }

        fun fromJson(j: JSONObject): CallPolicy = CallPolicy(
            enabled = j.optBoolean("enabled", false),
            mode = if (j.optString("mode") == "all") "all" else "trusted",
            delaySec = j.optInt("delay_sec", 2).coerceIn(0, 5),
            quietEnabled = j.optBoolean("quiet_enabled", false),
            quietStartMin = j.optInt("quiet_start", 22 * 60).coerceIn(0, 1439),
            quietEndMin = j.optInt("quiet_end", 7 * 60).coerceIn(0, 1439),
            trusted = j.optJSONArray("trusted")?.let { a -> (0 until a.length()).map { a.getJSONObject(it).let { o -> o.optString("name") to o.optString("number") } } } ?: emptyList(),
            blocked = j.optJSONArray("blocked")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList(),
        )

        fun load(c: Context): CallPolicy = runCatching { fromJson(JSONObject(c.getSharedPreferences("calls", Context.MODE_PRIVATE).getString("policy", "{}")!!)) }.getOrDefault(CallPolicy())
        fun save(c: Context, p: CallPolicy) { c.getSharedPreferences("calls", Context.MODE_PRIVATE).edit().putString("policy", p.toJson().toString()).apply() }
    }
}
