package com.kjk.orbit.notifications

import android.content.Context
import android.content.Intent
import android.provider.Settings
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONArray

class NotificationModule(private val context: Context) {
    private val prefs = context.getSharedPreferences("notif", Context.MODE_PRIVATE)

    init { OrbitNotificationListener.excluded = prefs.getStringSet("excluded", emptySet()) ?: emptySet() }

    private fun accessGranted(): Boolean =
        (Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: "").contains("${context.packageName}/")

    fun status() = NativeResult(ok = true, data = mapOf(
        "granted" to accessGranted().toString(),
        "connected" to (OrbitNotificationListener.instance != null).toString(),
        "count" to OrbitNotificationListener.store.size.toString(),
    ))

    fun openSettings(): NativeResult {
        context.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return NativeResult(ok = true, data = emptyMap())
    }

    fun list(limit: Int, app: String?): NativeResult {
        if (!accessGranted()) return NativeResult(ok = false, errorCode = "notification_access_disabled", message = "Turn on Orbive under Notification access first.", data = emptyMap())
        val arr = JSONArray()
        OrbitNotificationListener.snapshot(limit, app).forEach { arr.put(it) }
        return NativeResult(ok = true, data = mapOf("count" to arr.length().toString(), "items" to arr.toString()))
    }

    /** Apps that appeared in the captured notifications (for the exclusion picker). */
    fun apps(): NativeResult {
        val seen = LinkedHashMap<String, String>()
        synchronized(OrbitNotificationListener.store) { OrbitNotificationListener.store.forEach { seen[it.optString("package")] = it.optString("app") } }
        OrbitNotificationListener.excluded.forEach { seen.putIfAbsent(it, it) }
        val arr = JSONArray()
        seen.forEach { (p, l) -> arr.put(org.json.JSONObject().put("package", p).put("app", l).put("excluded", OrbitNotificationListener.excluded.contains(p))) }
        return NativeResult(ok = true, data = mapOf("apps" to arr.toString()))
    }

    fun setExcluded(pkg: String, excluded: Boolean): NativeResult {
        val set = OrbitNotificationListener.excluded.toMutableSet()
        if (excluded) set.add(pkg) else set.remove(pkg)
        OrbitNotificationListener.excluded = set
        prefs.edit().putStringSet("excluded", set).apply()
        if (excluded) synchronized(OrbitNotificationListener.store) { OrbitNotificationListener.store.removeAll { it.optString("package") == pkg } }
        return NativeResult(ok = true, data = emptyMap())
    }

    fun clear(): NativeResult { OrbitNotificationListener.clear(); return NativeResult(ok = true, data = emptyMap()) }

    fun dismiss(key: String): NativeResult {
        val l = OrbitNotificationListener.instance ?: return NativeResult(ok = false, errorCode = "notification_access_disabled", message = "Notification access is off.", data = emptyMap())
        return try {
            l.cancelNotification(key)
            synchronized(OrbitNotificationListener.store) { OrbitNotificationListener.store.removeAll { it.optString("key") == key } }
            NativeResult(ok = true, data = emptyMap())
        } catch (e: Exception) { NativeResult(ok = false, errorCode = "dismiss_failed", message = e.message, data = emptyMap()) }
    }
}
