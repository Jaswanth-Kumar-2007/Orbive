package com.kjk.orbit.phone

import android.content.Context
import android.app.SearchManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.CalendarContract
import android.provider.Settings
import android.content.pm.PackageManager
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONArray
import org.json.JSONObject

/**
 * Phone-control native module. Uses only documented APIs:
 * PackageManager launcher queries and getLaunchIntentForPackage.
 */
class PhoneModule(private val context: Context) {

    fun listApplications(query: String?, limit: Int): NativeResult {
        val pm = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val q = query?.trim()?.lowercase().orEmpty()
        val apps = pm.queryIntentActivities(launcher, 0)
            .map { it.loadLabel(pm).toString() to it.activityInfo.packageName }
            .distinctBy { it.second }
            .filter { q.isEmpty() || it.first.lowercase().contains(q) || it.second.lowercase().contains(q) }
            .sortedBy { it.first.lowercase() }
            .take(limit)
        val arr = JSONArray()
        apps.forEach { (label, pkg) -> arr.put(JSONObject().put("label", label).put("package", pkg)) }
        return NativeResult(
            ok = true,
            data = mapOf("count" to apps.size.toString(), "apps" to arr.toString()),
        )
    }

    fun openApplication(packageName: String): NativeResult {
        if (!PACKAGE_REGEX.matches(packageName)) {
            return fail("invalid_package", "Not a valid package name.")
        }
        val pm = context.packageManager
        val intent = pm.getLaunchIntentForPackage(packageName)
            ?: return fail("app_not_found", "No launchable app with package $packageName is installed or visible.")
        return try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            val label = try {
                pm.getApplicationLabel(pm.getApplicationInfo(packageName, 0)).toString()
            } catch (_: PackageManager.NameNotFoundException) {
                packageName
            }
            NativeResult(ok = true, data = mapOf("package" to packageName, "label" to label))
        } catch (e: Exception) {
            fail("launch_failed", e.message ?: "Could not launch the app.")
        }
    }


    /** http/https only. Optional preferred browser package; falls back to the default browser. */
    fun openUrl(url: String, pkg: String?): NativeResult {
        val uri = Uri.parse(url)
        if ((uri.scheme != "http" && uri.scheme != "https") || uri.host.isNullOrEmpty()) {
            return fail("invalid_url", "Only http/https links can be opened.")
        }
        val pm = context.packageManager
        val wanted = pkg?.takeIf { it.isNotBlank() && PACKAGE_REGEX.matches(it) }
        val installed = wanted != null && pm.getLaunchIntentForPackage(wanted) != null
        fun intent() = Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent().also { if (installed) it.setPackage(wanted) })
            NativeResult(ok = true, data = mapOf("url" to url, "browser" to if (installed) wanted!! else "default", "browser_fallback" to (wanted != null && !installed).toString()))
        } catch (e: ActivityNotFoundException) {
            try {
                context.startActivity(intent())
                NativeResult(ok = true, data = mapOf("url" to url, "browser" to "default", "browser_fallback" to "true"))
            } catch (e2: Exception) { fail("no_browser", "No app can open web links.") }
        }
    }

    fun openSettings(page: String): NativeResult {
        val action = when (page) {
            "main" -> Settings.ACTION_SETTINGS
            "wifi" -> Settings.ACTION_WIFI_SETTINGS
            "bluetooth" -> Settings.ACTION_BLUETOOTH_SETTINGS
            "location" -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
            "display" -> Settings.ACTION_DISPLAY_SETTINGS
            "sound" -> Settings.ACTION_SOUND_SETTINGS
            "battery" -> Settings.ACTION_BATTERY_SAVER_SETTINGS
            "apps" -> Settings.ACTION_APPLICATION_SETTINGS
            "accessibility" -> Settings.ACTION_ACCESSIBILITY_SETTINGS
            "nfc" -> Settings.ACTION_NFC_SETTINGS
            "airplane" -> Settings.ACTION_AIRPLANE_MODE_SETTINGS
            "data" -> Settings.ACTION_DATA_ROAMING_SETTINGS
            "date" -> Settings.ACTION_DATE_SETTINGS
            "language" -> Settings.ACTION_LOCALE_SETTINGS
            "storage" -> Settings.ACTION_INTERNAL_STORAGE_SETTINGS
            "network" -> Settings.ACTION_WIRELESS_SETTINGS
            "hotspot" -> "android.settings.TETHER_SETTINGS"
            "security" -> Settings.ACTION_SECURITY_SETTINGS
            "privacy" -> Settings.ACTION_PRIVACY_SETTINGS
            "vpn" -> Settings.ACTION_VPN_SETTINGS
            "keyboard" -> Settings.ACTION_INPUT_METHOD_SETTINGS
            "developer" -> Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
            "about" -> Settings.ACTION_DEVICE_INFO_SETTINGS
            "notifications" -> Settings.ACTION_ALL_APPS_NOTIFICATION_SETTINGS
            "dnd" -> "android.settings.ZEN_MODE_SETTINGS"
            "default apps" -> Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS
            "accounts" -> Settings.ACTION_SYNC_SETTINGS
            "cast" -> Settings.ACTION_CAST_SETTINGS
            "print" -> Settings.ACTION_PRINT_SETTINGS
            "usage" -> Settings.ACTION_USAGE_ACCESS_SETTINGS
            "home" -> Settings.ACTION_HOME_SETTINGS
            "memory" -> Settings.ACTION_MEMORY_CARD_SETTINGS
            "all apps" -> Settings.ACTION_MANAGE_ALL_APPLICATIONS_SETTINGS
            else -> return fail("unknown_page", "Unknown settings page: $page")
        }
        return try {
            context.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            NativeResult(ok = true, data = mapOf("page" to page))
        } catch (e: Exception) { fail("launch_failed", e.message ?: "Could not open settings.") }
    }

    fun deviceInfo(): NativeResult {
        val bat = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = bat?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = bat?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val status = bat?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
        val st = StatFs(Environment.getDataDirectory().path)
        val gb = 1024.0 * 1024 * 1024
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
        val net = when {
            caps == null -> "offline"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile data"
            else -> "connected"
        }
        return NativeResult(ok = true, data = mapOf(
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "app_version" to (runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull() ?: ""),
            "android" to "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "battery_percent" to (if (level >= 0) level * 100 / scale else -1).toString(),
            "charging" to charging.toString(),
            "storage_free_gb" to "%.1f".format(st.availableBytes / gb),
            "storage_total_gb" to "%.1f".format(st.totalBytes / gb),
            "network" to net,
        ))
    }

    /**
     * Official Android battery screens only (no vendor-private components, which change between
     * versions): the per-app exemption prompt, the system list, the app's own info page.
     */
    fun batterySettings(kind: String): NativeResult {
        val pkg = context.packageName
        val intent = when (kind) {
            "exempt" -> Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$pkg"))
            "list" -> Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            "saver" -> Intent(android.provider.Settings.ACTION_BATTERY_SAVER_SETTINGS)
            else -> Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$pkg"))
        }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try { context.startActivity(intent); NativeResult(ok = true, data = mapOf("opened" to kind)) }
        catch (e: Exception) {
            if (kind != "details") batterySettings("details")
            else fail("launch_failed", "This phone has no page for that setting.")
        }
    }

    /** Opens the dialer on its keypad / call-log page with nothing typed (never places a call). */
    fun openDialer(): NativeResult = try {
        context.startActivity(Intent(Intent.ACTION_DIAL).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        NativeResult(ok = true, data = emptyMap())
    } catch (e: Exception) { fail("launch_failed", e.message ?: "No dialer available.") }

    /** Opens the dialer with the number filled in. The user presses call - no CALL_PHONE permission used. */
    fun dial(number: String): NativeResult {
        if (!Regex("^[+0-9*#() -]{3,20}$").matches(number)) return fail("invalid_number", "That does not look like a phone number.")
        return try {
            context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + Uri.encode(number))).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            NativeResult(ok = true, data = mapOf("number" to number))
        } catch (e: Exception) { fail("launch_failed", e.message ?: "No dialer available.") }
    }

    /** Shares text (optionally straight to one app). The user still taps Send inside that app. */
    fun shareText(text: String, pkg: String?): NativeResult {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        val wanted = pkg?.takeIf { it.isNotBlank() && PACKAGE_REGEX.matches(it) }
        val installed = wanted != null && context.packageManager.getLaunchIntentForPackage(wanted) != null
        if (wanted != null && !installed) return fail("app_not_found", "$wanted is not installed.")
        return try {
            if (installed) {
                context.startActivity(send.setPackage(wanted).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } else {
                context.startActivity(Intent.createChooser(send, "Share with").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            NativeResult(ok = true, data = mapOf("shared_to" to (if (installed) wanted!! else "chooser")))
        } catch (e: Exception) { fail("launch_failed", e.message ?: "Could not share.") }
    }

    /** Opens the calendar's "new event" screen prefilled. The user taps Save. */
    fun calendarInsert(title: String, beginMs: Long, endMs: Long, location: String?, description: String?): NativeResult {
        val i = Intent(Intent.ACTION_INSERT).setData(CalendarContract.Events.CONTENT_URI)
            .putExtra(CalendarContract.Events.TITLE, title)
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, beginMs)
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, endMs)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (!location.isNullOrBlank()) i.putExtra(CalendarContract.Events.EVENT_LOCATION, location)
        if (!description.isNullOrBlank()) i.putExtra(CalendarContract.Events.DESCRIPTION, description)
        return try {
            context.startActivity(i)
            NativeResult(ok = true, data = mapOf("title" to title))
        } catch (e: Exception) { fail("launch_failed", "No calendar app available.") }
    }

    private fun fail(code: String, msg: String) =
        NativeResult(ok = false, errorCode = code, message = msg, data = emptyMap())

    private companion object {
        val PACKAGE_REGEX = Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$")
    }
}
