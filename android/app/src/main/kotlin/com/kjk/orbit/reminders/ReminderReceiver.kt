package com.kjk.orbit.reminders

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.kjk.orbit.MainActivity

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        val item = ReminderStore.find(context, id) ?: return
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Reminders and scheduled actions", NotificationManager.IMPORTANCE_HIGH))
        val command = item.optString("command")
        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .apply { if (command.isNotBlank()) putExtra(EXTRA_COMMAND, command).putExtra(EXTRA_TOKEN, token(context)) }
        val pi = PendingIntent.getActivity(context, id.hashCode(), open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val body = item.optString("body").ifBlank { if (command.isNotBlank()) "Tap to run: $command" else "" }
        val n = Notification.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(item.optString("title", "Orbive reminder"))
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(pi)
            .setAutoCancel(true)
            .build()
        // Without the notification permission Android drops this silently; Dart checks and asks for it.
        runCatching { nm.notify(id.hashCode(), n) }
        ReminderStore.advance(context, item)
    }

    companion object {
        const val CHANNEL = "orbit_reminders"
        const val EXTRA_COMMAND = "orbit_command"
        private const val EXTRA_TOKEN = "orbit_token"

        private fun token(c: Context): String {
            val p = c.getSharedPreferences("reminder_auth", Context.MODE_PRIVATE)
            return p.getString("t", null) ?: java.util.UUID.randomUUID().toString().also { p.edit().putString("t", it).commit() }
        }

        /** The launcher activity is open to every app, so a command counts only with this install's private token. */
        fun commandFrom(c: Context, i: Intent?): String? =
            i?.getStringExtra(EXTRA_COMMAND)?.takeIf { i.getStringExtra(EXTRA_TOKEN) == token(c) }
    }
}
