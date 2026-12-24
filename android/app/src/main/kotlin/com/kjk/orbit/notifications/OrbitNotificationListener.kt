package com.kjk.orbit.notifications

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.util.ArrayDeque

/**
 * Keeps the most recent notifications IN MEMORY ONLY (cleared when the service
 * stops or the user taps Clear). Excluded apps are never stored.
 */
class OrbitNotificationListener : NotificationListenerService() {
    override fun onListenerConnected() { super.onListenerConnected(); instance = this }
    override fun onListenerDisconnected() { if (instance === this) instance = null; super.onListenerDisconnected() }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (com.kjk.orbit.overlay.PrivacyMode.on(this)) return // privacy mode: read nothing
        if (sbn.packageName in com.kjk.orbit.telecom.WhatsAppCalls.packages) runCatching { com.kjk.orbit.telecom.WhatsAppCalls.posted(this, sbn) }
        if (sbn.packageName == packageName) return
        if (sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        if (excluded.contains(sbn.packageName)) return
        val ex = sbn.notification.extras
        val title = ex.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = (ex.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: ex.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        if (title.isBlank() && text.isBlank()) return
        val label = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (e: Exception) { sbn.packageName }
        val entry = JSONObject()
            .put("key", sbn.key).put("package", sbn.packageName).put("app", label)
            .put("title", title.take(200)).put("text", text.take(500)).put("time", sbn.postTime)
        synchronized(store) {
            // drop an older version of the same notification (updates/repeats)
            store.removeAll { it.optString("key") == sbn.key }
            store.addFirst(entry)
            while (store.size > MAX) store.removeLast()
        }
    }

    companion object {
        private const val MAX = 200
        @Volatile var instance: OrbitNotificationListener? = null
        @Volatile var excluded: Set<String> = emptySet()
        val store = ArrayDeque<JSONObject>()

        fun snapshot(limit: Int, app: String?): List<JSONObject> = synchronized(store) {
            store.filter { app.isNullOrBlank() || it.optString("app").contains(app, true) || it.optString("package").contains(app, true) }
                .filter { !excluded.contains(it.optString("package")) }
                .take(limit)
        }

        fun clear() = synchronized(store) { store.clear() }
    }
}
