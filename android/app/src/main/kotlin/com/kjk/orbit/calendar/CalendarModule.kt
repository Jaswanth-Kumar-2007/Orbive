package com.kjk.orbit.calendar

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone

/** Reads and edits the on-device calendar (all synced accounts) with the user-granted calendar permission. */
class CalendarModule(private val context: Context) {
    private fun has(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
    private fun denied() = NativeResult(ok = false, errorCode = "calendar_permission_denied", message = "Allow Calendar access for Orbive first (Settings > Permission center).", data = emptyMap())

    fun status() = NativeResult(ok = true, data = mapOf(
        "read" to has(Manifest.permission.READ_CALENDAR).toString(),
        "write" to has(Manifest.permission.WRITE_CALENDAR).toString(),
    ))

    fun events(fromMs: Long, toMs: Long, limit: Int, query: String?): NativeResult {
        if (!has(Manifest.permission.READ_CALENDAR)) return denied()
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, fromMs); ContentUris.appendId(it, toMs)
        }.build()
        val proj = arrayOf(
            CalendarContract.Instances.EVENT_ID, CalendarContract.Instances.TITLE, CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END, CalendarContract.Instances.EVENT_LOCATION, CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
        )
        val arr = JSONArray()
        context.contentResolver.query(uri, proj, null, null, "${CalendarContract.Instances.BEGIN} ASC")?.use { c ->
            while (c.moveToNext() && arr.length() < limit) {
                val title = c.getString(1) ?: ""
                if (!query.isNullOrBlank() && !title.contains(query, true)) continue
                arr.put(JSONObject().put("id", c.getLong(0)).put("title", title).put("begin", c.getLong(2)).put("end", c.getLong(3))
                    .put("location", c.getString(4) ?: "").put("all_day", c.getInt(5) == 1).put("calendar", c.getString(6) ?: ""))
            }
        }
        return NativeResult(ok = true, data = mapOf("count" to arr.length().toString(), "events" to arr.toString()))
    }

    private fun writableCalendarId(): Long? {
        val proj = arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.IS_PRIMARY)
        val sel = "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ${CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR} AND ${CalendarContract.Calendars.VISIBLE} = 1"
        var first: Long? = null
        context.contentResolver.query(CalendarContract.Calendars.CONTENT_URI, proj, sel, null, null)?.use { c ->
            while (c.moveToNext()) {
                if (first == null) first = c.getLong(0)
                if (c.getInt(1) == 1) return c.getLong(0)
            }
        }
        return first
    }

    fun create(title: String, beginMs: Long, endMs: Long, location: String?, description: String?): NativeResult {
        if (!has(Manifest.permission.WRITE_CALENDAR)) return denied()
        val cal = writableCalendarId() ?: return NativeResult(ok = false, errorCode = "no_calendar", message = "No writable calendar found on this phone.", data = emptyMap())
        val v = ContentValues().apply {
            put(CalendarContract.Events.CALENDAR_ID, cal); put(CalendarContract.Events.TITLE, title)
            put(CalendarContract.Events.DTSTART, beginMs); put(CalendarContract.Events.DTEND, endMs)
            put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
            if (!location.isNullOrBlank()) put(CalendarContract.Events.EVENT_LOCATION, location)
            if (!description.isNullOrBlank()) put(CalendarContract.Events.DESCRIPTION, description)
        }
        val uri = context.contentResolver.insert(CalendarContract.Events.CONTENT_URI, v)
            ?: return NativeResult(ok = false, errorCode = "insert_failed", message = "The calendar rejected the event.", data = emptyMap())
        return NativeResult(ok = true, data = mapOf("id" to ContentUris.parseId(uri).toString()))
    }

    fun update(id: Long, title: String?, beginMs: Long?, endMs: Long?, location: String?): NativeResult {
        if (!has(Manifest.permission.WRITE_CALENDAR)) return denied()
        val v = ContentValues().apply {
            if (!title.isNullOrBlank()) put(CalendarContract.Events.TITLE, title)
            if (beginMs != null) put(CalendarContract.Events.DTSTART, beginMs)
            if (endMs != null) put(CalendarContract.Events.DTEND, endMs)
            if (location != null) put(CalendarContract.Events.EVENT_LOCATION, location)
        }
        if (v.size() == 0) return NativeResult(ok = false, errorCode = "nothing_to_update", message = "No changes given.", data = emptyMap())
        val n = context.contentResolver.update(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), v, null, null)
        return if (n > 0) NativeResult(ok = true, data = mapOf("updated" to n.toString()))
        else NativeResult(ok = false, errorCode = "not_found", message = "Event not found (or it is read-only).", data = emptyMap())
    }

    fun delete(id: Long): NativeResult {
        if (!has(Manifest.permission.WRITE_CALENDAR)) return denied()
        val n = context.contentResolver.delete(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), null, null)
        return if (n > 0) NativeResult(ok = true, data = mapOf("deleted" to n.toString()))
        else NativeResult(ok = false, errorCode = "not_found", message = "Event not found (or it is read-only).", data = emptyMap())
    }
}
