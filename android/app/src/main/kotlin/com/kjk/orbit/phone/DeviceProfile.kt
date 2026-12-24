package com.kjk.orbit.phone

import android.content.Context
import android.content.Intent
import android.provider.Settings

/** Facts about this phone that decide how gestures and screens behave (brand skin, navigation style, launcher). */
object DeviceProfile {
    private fun prop(name: String): String = runCatching {
        val p = Runtime.getRuntime().exec(arrayOf("getprop", name))
        p.inputStream.bufferedReader().readText().trim()
    }.getOrDefault("")

    fun read(c: Context): Map<String, String> {
        val dm = c.resources.displayMetrics
        val home = c.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)?.activityInfo?.packageName ?: ""
        val nav = runCatching { Settings.Secure.getInt(c.contentResolver, "navigation_mode") }.getOrDefault(-1)
        val bounds = if (android.os.Build.VERSION.SDK_INT >= 30)
            (c.getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager).currentWindowMetrics.bounds
        else android.graphics.Rect(0, 0, dm.widthPixels, dm.heightPixels)
        val disp = runCatching { c.getSystemService(android.hardware.display.DisplayManager::class.java).getDisplay(android.view.Display.DEFAULT_DISPLAY) }.getOrNull()
        val cutout = if (android.os.Build.VERSION.SDK_INT >= 30) disp?.cutout?.boundingRects?.size ?: 0 else 0
        val pm = c.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        val am = c.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        val mi = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val alarm = if (android.os.Build.VERSION.SDK_INT >= 31) (c.getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager).canScheduleExactAlarms() else true
        val listeners = Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners") ?: ""
        val a11y = Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""
        val notifOk = android.os.Build.VERSION.SDK_INT < 33 || c.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED
        val extra = mapOf(
            "release" to android.os.Build.VERSION.RELEASE,
            "codename" to android.os.Build.DEVICE,
            "build_display" to android.os.Build.DISPLAY,
            "screen_w" to bounds.width().toString(),
            "screen_h" to bounds.height().toString(),
            "font_scale" to c.resources.configuration.fontScale.toString(),
            "refresh_hz" to (disp?.refreshRate?.toInt() ?: 0).toString(),
            "orientation" to if (c.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE) "landscape" else "portrait",
            "cutout" to (cutout > 0).toString(),
            "foldable" to c.packageManager.hasSystemFeature("android.hardware.sensor.hinge_angle").toString(),
            "tablet" to (c.resources.configuration.smallestScreenWidthDp >= 600).toString(),
            "ram_mb" to (mi.totalMem / 1048576).toString(),
            "low_ram" to am.isLowRamDevice.toString(),
            "battery_unrestricted" to pm.isIgnoringBatteryOptimizations(c.packageName).toString(),
            "overlay_ok" to Settings.canDrawOverlays(c).toString(),
            "exact_alarm_ok" to alarm.toString(),
            "notification_access" to listeners.contains(c.packageName).toString(),
            "accessibility_on" to a11y.contains(c.packageName).toString(),
            "post_notifications" to notifOk.toString(),
            "has_telephony" to c.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_TELEPHONY).toString(),
            "has_mic" to c.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_MICROPHONE).toString(),
            "oneui" to prop("ro.build.version.oneui"),
            "color_os" to prop("ro.build.version.oplusrom.display"),
        )
        return extra + mapOf(
            "manufacturer" to android.os.Build.MANUFACTURER.lowercase(),
            "brand" to android.os.Build.BRAND.lowercase(),
            "model" to android.os.Build.MODEL,
            "sdk" to android.os.Build.VERSION.SDK_INT.toString(),
            "miui" to prop("ro.miui.ui.version.name"),
            "hyperos" to prop("ro.mi.os.version.name"),
            "vivo_os" to prop("ro.vivo.os.version"),
            "oplus_rom" to prop("ro.build.version.oplusrom"),
            "realme_ui" to prop("ro.build.version.realmeui"),
            "oxygen" to prop("ro.oxygen.version"),
            "nav_mode" to when (nav) { 0 -> "buttons"; 1 -> "two_button"; 2 -> "gestures"; else -> "unknown" },
            "home_package" to home,
            "width" to dm.widthPixels.toString(),
            "height" to dm.heightPixels.toString(),
            "density" to dm.densityDpi.toString(),
        )
    }
}
