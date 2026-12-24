package com.kjk.orbit.reminders

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONArray
import org.json.JSONObject

class ReminderModule(private val context: Context) {
    private fun notifOk() = Build.VERSION.SDK_INT < 33 ||
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    fun status() = NativeResult(ok = true, data = mapOf(
        "notifications_allowed" to notifOk().toString(),
        "exact_alarms" to ReminderStore.canExact(context).toString(),
        "count" to ReminderStore.all(context).size.toString(),
    ))

    fun schedule(id: String, title: String, body: String, atMs: Long, repeat: String, command: String): NativeResult {
        if (atMs <= System.currentTimeMillis()) return NativeResult(ok = false, errorCode = "time_in_past", message = "That time has already passed.", data = emptyMap())
        val item = JSONObject().put("id", id).put("title", title).put("body", body).put("at", atMs)
            .put("repeat", if (repeat == "daily" || repeat == "weekly") repeat else "none").put("command", command)
        val (armed, exact) = ReminderStore.schedule(context, item)
        if (!armed) return NativeResult(ok = false, errorCode = "not_scheduled", message = "Android refused to schedule the alarm.", data = emptyMap())
        return NativeResult(ok = true, data = mapOf("id" to id, "at" to atMs.toString(), "exact" to exact.toString(), "notifications_allowed" to notifOk().toString()))
    }

    fun cancel(id: String) = NativeResult(ok = true, data = mapOf("cancelled" to ReminderStore.cancel(context, id).toString()))

    fun list(): NativeResult {
        val arr = JSONArray()
        ReminderStore.all(context).sortedBy { it.getLong("at") }.forEach { arr.put(it) }
        return NativeResult(ok = true, data = mapOf("items" to arr.toString()))
    }

    fun openExactAlarmSettings(): NativeResult {
        if (Build.VERSION.SDK_INT >= 31) {
            context.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, android.net.Uri.parse("package:${context.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        return NativeResult(ok = true, data = emptyMap())
    }
}
