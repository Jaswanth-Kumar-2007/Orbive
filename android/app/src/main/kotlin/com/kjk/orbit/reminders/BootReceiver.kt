package com.kjk.orbit.reminders

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == "android.intent.action.MY_PACKAGE_REPLACED") {
            ReminderStore.rearmAll(context)
            com.kjk.orbit.overlay.OverlayAutoStart.run(context)
        }
    }
}
