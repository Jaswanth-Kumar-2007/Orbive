package com.kjk.orbit.reminders

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/**
 * Reminders and scheduled agent actions, kept in SharedPreferences and armed
 * with AlarmManager. Android delivers alarms to the app even when it is closed;
 * after a reboot [BootReceiver] re-arms them. Exact timing needs the user to
 * allow "Alarms & reminders"; without it Android may delay by a few minutes.
 */
object ReminderStore {
    private const val PREFS = "reminders"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun all(c: Context): List<JSONObject> {
        val arr = JSONArray(prefs(c).getString("items", "[]"))
        return (0 until arr.length()).map { arr.getJSONObject(it) }
    }

    private fun save(c: Context, items: List<JSONObject>) {
        prefs(c).edit().putString("items", JSONArray(items).toString()).apply()
    }

    fun canExact(c: Context): Boolean {
        val am = c.getSystemService(AlarmManager::class.java)
        return Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()
    }

    private fun pending(c: Context, id: String): PendingIntent = PendingIntent.getBroadcast(
        c, id.hashCode(), Intent(c, ReminderReceiver::class.java).setAction("com.kjk.orbit.REMINDER").putExtra("id", id),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Arms the alarm. Returns whether Android accepted it and whether it is exact. */
    fun arm(c: Context, item: JSONObject): Pair<Boolean, Boolean> {
        val am = c.getSystemService(AlarmManager::class.java) ?: return false to false
        val at = item.getLong("at")
        return try {
            val exact = canExact(c)
            if (exact) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending(c, item.getString("id")))
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending(c, item.getString("id")))
            true to exact
        } catch (e: SecurityException) {
            false to false
        }
    }

    fun schedule(c: Context, item: JSONObject): Pair<Boolean, Boolean> {
        val items = all(c).filter { it.getString("id") != item.getString("id") } + item
        save(c, items)
        return arm(c, item)
    }

    fun cancel(c: Context, id: String): Boolean {
        val had = all(c).any { it.getString("id") == id }
        save(c, all(c).filter { it.getString("id") != id })
        c.getSystemService(AlarmManager::class.java)?.cancel(pending(c, id))
        return had
    }

    fun find(c: Context, id: String) = all(c).firstOrNull { it.getString("id") == id }

    /** After firing: repeat or remove. */
    fun advance(c: Context, item: JSONObject) {
        val step = when (item.optString("repeat")) {
            "daily" -> 24L * 3600 * 1000
            "weekly" -> 7L * 24 * 3600 * 1000
            else -> 0L
        }
        if (step == 0L) { cancel(c, item.getString("id")); return }
        var next = item.getLong("at")
        val now = System.currentTimeMillis()
        while (next <= now) next += step
        item.put("at", next)
        schedule(c, item)
    }

    fun rearmAll(c: Context) {
        val now = System.currentTimeMillis()
        for (i in all(c)) {
            if (i.getLong("at") <= now) {
                // Missed while off: fire once soon, then continue the repeat.
                i.put("at", now + 5000)
            }
            arm(c, i)
        }
    }
}
