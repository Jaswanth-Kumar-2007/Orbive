package com.kjk.orbit.bridge

import android.content.Context
import com.kjk.orbit.accessibility.AccessibilityModule
import com.kjk.orbit.calendar.CalendarModule
import com.kjk.orbit.files.FilesModule
import com.kjk.orbit.media.MediaModule
import com.kjk.orbit.overlay.OverlayBus
import com.kjk.orbit.overlay.PrivacyMode
import com.kjk.orbit.reminders.ReminderModule
import com.kjk.orbit.notifications.NotificationModule
import com.kjk.orbit.overlay.OverlayModule
import com.kjk.orbit.telecom.CallModule
import com.kjk.orbit.phone.PhoneModule

/**
 * Single entry point from Dart. Only (skill, action) pairs listed in
 * [dispatch] are executable; anything else is rejected. This is the native
 * half of the tool allowlist - Dart validates too, but never trust the caller.
 */
class BridgeImpl(
    context: Context,
    val overlay: OverlayModule,
    val files: FilesModule,
    private val askPermissions: (List<String>) -> Unit,
    private val askFolder: () -> Unit,
    private val askCapture: () -> Unit,
    private val askTile: () -> Unit,
) : NativeBridge {
    private val appContext = context.applicationContext
    private val phone = PhoneModule(context.applicationContext)
    private val a11y = AccessibilityModule(context.applicationContext)
    private val notif = NotificationModule(context.applicationContext)
    private val calls = CallModule(context.applicationContext)
    private val reminders = ReminderModule(context.applicationContext)
    private val calendar = CalendarModule(context.applicationContext)
    private val media = MediaModule(context.applicationContext)
    private val device = com.kjk.orbit.phone.DeviceControl(context.applicationContext)

    override fun ping(): String = "orbit-native-ok"

    /** Allowed while privacy mode is on: reading what is switched on, and the privacy switch itself. Everything else is refused. */
    private val allowedInPrivacy = setOf(
        "system" to "privacy_status", "system" to "privacy_set", "system" to "overlay_status", "system" to "permission_status",
        "system" to "accessibility_status", "system" to "notification_status", "system" to "accessibility_settings",
        "system" to "notification_settings", "system" to "overlay_permission", "phone-control" to "device_info",
    )

    override fun execute(request: NativeRequest): NativeResult {
        val key = request.skill to request.action
        if (key == ("system" to "privacy_set")) PrivacyMode.set(appContext, request.params["on"] == "true")
        if (key == ("system" to "privacy_status") || key == ("system" to "privacy_set"))
            return NativeResult(ok = true, data = mapOf("on" to PrivacyMode.on(appContext).toString()))
        if (PrivacyMode.on(appContext) && key !in allowedInPrivacy) {
            return NativeResult(ok = false, errorCode = "privacy_mode", message = "Privacy mode is on, so Orbive is not acting on the phone. Turn it off in Settings to continue.", data = emptyMap())
        }
        return run(request)
    }

    private fun run(request: NativeRequest): NativeResult =
        when (request.skill to request.action) {
            "phone-control" to "list_applications" -> phone.listApplications(
                request.params["query"],
                (request.params["limit"]?.toIntOrNull() ?: 50).coerceIn(1, 200),
            )
            "phone-control" to "open_application" -> {
                val pkg = request.params["package_name"]
                if (pkg.isNullOrBlank()) {
                    reject("missing_param", "package_name is required")
                } else {
                    phone.openApplication(pkg)
                }
            }
            "phone-control" to "open_url" -> req(request, "url") { phone.openUrl(it, request.params["browser"]) }
            "phone-control" to "open_settings" -> req(request, "page") { phone.openSettings(it) }
            "phone-control" to "device_info" -> phone.deviceInfo()
            "system" to "battery_settings" -> phone.batterySettings(request.params["kind"] ?: "details")
            "phone-control" to "open_dialer" -> phone.openDialer()
            "phone-control" to "dial" -> req(request, "number") { phone.dial(it) }
            "phone-control" to "share_text" -> req(request, "text") { phone.shareText(it, request.params["package_name"]) }
            "phone-control" to "calendar_insert" -> req(request, "title") {
                val b = request.params["begin_ms"]?.toLongOrNull()
                val e = request.params["end_ms"]?.toLongOrNull()
                if (b == null || e == null || e <= b) reject("invalid_time", "begin_ms/end_ms are required and end must be after begin")
                else phone.calendarInsert(it, b, e, request.params["location"], request.params["description"])
            }
            "accessibility-control" to "status" -> a11y.status()
            "accessibility-control" to "type_text" -> req(request, "text") { a11y.typeText(it, request.params["append"] == "true") }
            "accessibility-control" to "submit" -> a11y.submit()
            "accessibility-control" to "click_text" -> req(request, "label") { a11y.clickText(it) }
            "accessibility-control" to "press" -> req(request, "key") { a11y.press(it) }
            "accessibility-control" to "scroll" -> req(request, "direction") { a11y.scroll(it) }
            "accessibility-control" to "read_screen" -> a11y.readScreen()
            "system" to "accessibility_status" -> a11y.status()
            "system" to "accessibility_settings" -> a11y.openSettings()
            "notification-management" to "status" -> notif.status()
            "notification-management" to "list" -> notif.list((request.params["limit"]?.toIntOrNull() ?: 20).coerceIn(1, 50), request.params["app"])
            "notification-management" to "dismiss" -> req(request, "key") { notif.dismiss(it) }
            "system" to "notification_status" -> notif.status()
            "system" to "notification_settings" -> notif.openSettings()
            "system" to "notification_apps" -> notif.apps()
            "system" to "notification_exclude" -> req(request, "package") { notif.setExcluded(it, request.params["excluded"] == "true") }
            "system" to "notification_clear" -> notif.clear()
            "system" to "call_status" -> calls.status()
            "system" to "call_ai_set" -> req(request, "config") { com.kjk.orbit.telecom.AiCallRules.save(appContext, it); NativeResult(ok = true, data = emptyMap()) }
            "system" to "call_ai_poll" -> NativeResult(ok = true, data = mapOf("event" to (com.kjk.orbit.telecom.AiCallRules.events.poll() ?: "")))
            "system" to "call_ai_speaker" -> {
                com.kjk.orbit.telecom.CallVoice.prepare(appContext, request.params["on"] == "true")
                NativeResult(ok = true, data = emptyMap())
            }
            "system" to "call_show" -> {
                // Bring the Phone app's own call screen to the front (documented Telecom call, READ_PHONE_STATE).
                runCatching { appContext.getSystemService(android.telecom.TelecomManager::class.java).showInCallScreen(false) }
                NativeResult(ok = true, data = emptyMap())
            }
            "system" to "call_ai_say" -> {
                com.kjk.orbit.telecom.CallVoice.say(appContext, request.params["text"] ?: "", request.params["lang"] ?: "en-IN", request.params["rate"]?.toFloatOrNull() ?: 0.95f, request.params["route"] == "call")
                NativeResult(ok = true, data = emptyMap())
            }
            "system" to "call_ai_say_state" -> NativeResult(ok = true, data = mapOf("speaking" to com.kjk.orbit.telecom.CallVoice.speaking.toString()))
            "system" to "call_ai_audio_info" -> NativeResult(ok = true, data = mapOf("info" to com.kjk.orbit.telecom.CallVoice.info(appContext)))
            "system" to "call_ai_stop_voice" -> { com.kjk.orbit.telecom.CallVoice.stop(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "call_set_policy" -> req(request, "policy") { calls.setPolicy(it) }
            "system" to "request_permissions" -> req(request, "permissions") { askPermissions(it.split(",")); NativeResult(ok = true, data = emptyMap()) }
            "reminders" to "status" -> reminders.status()
            "reminders" to "schedule" -> req(request, "id") { id ->
                val at = request.params["at_ms"]?.toLongOrNull()
                if (at == null) reject("invalid_time", "at_ms is required")
                else reminders.schedule(id, request.params["title"] ?: "Orbive reminder", request.params["body"] ?: "", at, request.params["repeat"] ?: "none", request.params["command"] ?: "")
            }
            "reminders" to "cancel" -> req(request, "id") { reminders.cancel(it) }
            "reminders" to "list" -> reminders.list()
            "system" to "exact_alarm_settings" -> reminders.openExactAlarmSettings()
            "calendar" to "status" -> calendar.status()
            "calendar" to "events" -> {
                val f = request.params["from_ms"]?.toLongOrNull(); val t = request.params["to_ms"]?.toLongOrNull()
                if (f == null || t == null || t <= f) reject("invalid_time", "from_ms/to_ms required")
                else calendar.events(f, t, (request.params["limit"]?.toIntOrNull() ?: 50).coerceIn(1, 200), request.params["query"])
            }
            "calendar" to "create" -> req(request, "title") {
                val b = request.params["begin_ms"]?.toLongOrNull(); val e = request.params["end_ms"]?.toLongOrNull()
                if (b == null || e == null || e <= b) reject("invalid_time", "begin_ms/end_ms required") else calendar.create(it, b, e, request.params["location"], request.params["description"])
            }
            "calendar" to "update" -> req(request, "id") { id ->
                id.toLongOrNull()?.let { calendar.update(it, request.params["title"], request.params["begin_ms"]?.toLongOrNull(), request.params["end_ms"]?.toLongOrNull(), request.params["location"]) } ?: reject("invalid_id", "id must be a number")
            }
            "calendar" to "delete" -> req(request, "id") { id -> id.toLongOrNull()?.let { calendar.delete(it) } ?: reject("invalid_id", "id must be a number") }
            "media" to "key" -> req(request, "action") { media.key(it) }
            "media" to "now_playing" -> media.nowPlaying()
            "media" to "spotify_search" -> req(request, "query") { media.spotifySearch(it) }
            "maps" to "search" -> req(request, "query") { media.mapsSearch(it) }
            "maps" to "directions" -> req(request, "destination") { media.mapsDirections(it, request.params["mode"] ?: "drive") }
            "files" to "status" -> files.status()
            "files" to "list" -> files.list(request.params["path"] ?: "", (request.params["limit"]?.toIntOrNull() ?: 100).coerceIn(1, 500))
            "files" to "search" -> req(request, "query") { files.search(it, (request.params["limit"]?.toIntOrNull() ?: 30).coerceIn(1, 100)) }
            "files" to "read_text" -> req(request, "path") { files.readText(it, (request.params["max_chars"]?.toIntOrNull() ?: 12000).coerceIn(200, 20000)) }
            "files" to "create_folder" -> req(request, "name") { files.createFolder(request.params["parent"] ?: "", it) }
            "files" to "create_file" -> req(request, "name") { files.createFile(request.params["parent"] ?: "", it, request.params["content"] ?: "") }
            "files" to "rename" -> req(request, "path") { p -> req(request, "new_name") { files.rename(p, it) } }
            "files" to "delete" -> req(request, "path") { files.delete(it) }
            "files" to "move" -> req(request, "path") { p -> req(request, "destination") { files.move(p, it) } }
            "files" to "open" -> req(request, "path") { files.open(it, false) }
            "files" to "share" -> req(request, "path") { files.open(it, true) }
            "system" to "files_pick_folder" -> { askFolder(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "screen_share_start" -> { askCapture(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "screen_share_stop" -> { com.kjk.orbit.capture.ScreenCapture.stop(); NativeResult(ok = true, data = emptyMap()) }
            "screen" to "status" -> com.kjk.orbit.capture.ScreenCapture.status()
            "screen" to "frame" -> com.kjk.orbit.capture.ScreenCapture.frame(
                (request.params["max_side"]?.toIntOrNull() ?: 1024).coerceIn(256, 2048),
                (request.params["quality"]?.toIntOrNull() ?: 65).coerceIn(30, 90),
            )
            "accessibility-control" to "keyboard_path" -> req(request, "text") { a11y.keyboardPath(it) }
            "accessibility-control" to "observe" -> a11y.observe()
            "accessibility-control" to "overlay_scan" -> a11y.overlayScan()
            "accessibility-control" to "recent_apps" -> NativeResult(ok = true, data = mapOf("apps" to AccessibilityModule.recentApps()))
            "system" to "device_profile" -> NativeResult(ok = true, data = com.kjk.orbit.phone.DeviceProfile.read(appContext))
            "accessibility-control" to "progress_start" -> a11y.progressStart()
            "accessibility-control" to "progress_result" -> a11y.progressResult()
            "accessibility-control" to "shot_start" -> a11y.shotStart(request.params["max_side"]?.toIntOrNull() ?: 1024, request.params["quality"]?.toIntOrNull() ?: 65)
            "accessibility-control" to "shot_result" -> a11y.shotResult()
            "accessibility-control" to "ocr_start" -> a11y.ocrStart()
            "accessibility-control" to "ocr_result" -> a11y.ocrResult()
            "accessibility-control" to "element_bounds" -> req(request, "id") { a11y.elementBounds(it, request.params["epoch"]) }
            "accessibility-control" to "tap_element" -> req(request, "id") { a11y.tapElement(it, request.params["epoch"], request.params["hold"] == "true") }
            "accessibility-control" to "seek_plan" -> req(request, "fraction") { a11y.seekPlan(it.toFloatOrNull()) }
            "accessibility-control" to "find_bounds" -> req(request, "label") { a11y.findBounds(it) }
            "system" to "annotate" -> {
                val p = request.params
                val scr = com.kjk.orbit.overlay.Annotator.screen(appContext)
                fun px(k: String, total: Int): Int? = p[k]?.toIntOrNull()
                fun fr(k: String, total: Int): Int? = p[k]?.toFloatOrNull()?.let { (it.coerceIn(0f, 1f) * total).toInt() }
                val rect = if (p["left"] != null) android.graphics.Rect(px("left", 0) ?: 0, px("top", 0) ?: 0, px("right", 0) ?: 0, px("bottom", 0) ?: 0)
                else android.graphics.Rect(fr("fl", scr.width()) ?: 0, fr("ft", scr.height()) ?: 0, fr("fr", scr.width()) ?: 0, fr("fb", scr.height()) ?: 0)
                if (rect.width() < 4 || rect.height() < 4) reject("invalid_region", "The region is empty.")
                else com.kjk.orbit.overlay.Annotator.show(appContext, rect, p["note"] ?: "", p["ms"]?.toLongOrNull() ?: 3500)
            }
            "accessibility-control" to "tap" -> point(request.params, "x", "y", "fx", "fy")?.let { (x, y) -> a11y.tap(x, y, request.params["hold"] == "true") }
                ?: reject("invalid_point", "x,y or fx,fy is required.")
            "accessibility-control" to "swipe" -> {
                val p = request.params
                val from = point(p, "x1", "y1", "fx1", "fy1"); val to = point(p, "x2", "y2", "fx2", "fy2")
                if (from == null || to == null) reject("invalid_point", "A start and an end point are required.")
                else a11y.swipe(from.first, from.second, to.first, to.second, p["ms"]?.toLongOrNull() ?: 450)
            }
            "system" to "pointer_move" -> point(request.params, "x", "y", "fx", "fy")?.let { (x, y) ->
                com.kjk.orbit.overlay.Pointer.move(appContext, x, y, request.params["ms"]?.toLongOrNull() ?: 550, request.params["note"] ?: "")
            } ?: reject("invalid_point", "x,y or fx,fy is required.")
            "system" to "pointer_hide" -> { com.kjk.orbit.overlay.Pointer.hide(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "annotate_clear" -> { com.kjk.orbit.overlay.Annotator.clear(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "overlay_config" -> overlay.configure(request.params["size_dp"]?.toIntOrNull(), request.params["alpha"]?.toFloatOrNull())
            "system" to "consume_live_request" -> overlay.consumeLive()
            "system" to "tile_request" -> { askTile(); NativeResult(ok = true, data = emptyMap()) }
            "system" to "files_forget" -> files.forget()
            "system" to "overlay_update" -> {
                request.params["status"]?.let { com.kjk.orbit.overlay.Pointer.setNote(it) }
                // Only what was sent changes: a status-only update must not end the voice session.
                request.params["mic"]?.let { OverlayBus.mic = it == "true" }
                request.params["live"]?.let { OverlayBus.live = it == "true" }
                request.params["steps"]?.toIntOrNull()?.let { OverlayBus.steps = it }
                request.params["status"]?.let { OverlayBus.status = it }
                request.params["active"]?.let { OverlayBus.active = it == "true" }
                if (OverlayBus.active) com.kjk.orbit.overlay.StopChip.show(appContext) else if (!com.kjk.orbit.overlay.StopChipState.keep) com.kjk.orbit.overlay.StopChip.hide()
                request.params["paused"]?.let { OverlayBus.paused = it == "true" }
                request.params["awake"]?.let { OverlayBus.awake = it == "true" }
                request.params["standby"]?.let { OverlayBus.standby = it == "true" }
                NativeResult(ok = true, data = emptyMap())
            }
            "system" to "stop_chip" -> {
                com.kjk.orbit.overlay.StopChipState.keep = request.params["on"] == "true"
                if (request.params["on"] == "true") com.kjk.orbit.overlay.StopChip.show(appContext) else com.kjk.orbit.overlay.StopChip.hide()
                NativeResult(ok = true, data = emptyMap())
            }
            "system" to "overlay_consume_action" -> { OverlayBus.lastBeat = System.currentTimeMillis(); NativeResult(ok = true, data = mapOf("action" to (OverlayBus.actions.poll() ?: ""))) }
            "system" to "beep_guard" -> device.beepGuard(request.params["on"] == "true")
            "system" to "pointer_result" -> { com.kjk.orbit.overlay.Pointer.result(appContext, request.params["ok"] == "true", request.params["note"] ?: ""); NativeResult(ok = true, data = emptyMap()) }
            "system" to "pointer_grid" -> { com.kjk.orbit.overlay.Pointer.grid(appContext, request.params["on"] == "true"); NativeResult(ok = true, data = emptyMap()) }
            "system" to "pointer_pos" -> com.kjk.orbit.overlay.Pointer.position(appContext)
            "system" to "ringer" -> req(request, "mode") { device.ringer(it) }
            "system" to "volume" -> req(request, "action") { device.volume(it, request.params["level"]?.toIntOrNull(), request.params["stream"]) }
            "system" to "permission_status" -> req(request, "permissions") { list ->
                NativeResult(ok = true, data = list.split(",").map { it.trim() }.filter { it.isNotEmpty() }.associateWith {
                    (appContext.checkSelfPermission(it) == android.content.pm.PackageManager.PERMISSION_GRANTED).toString()
                })
            }
            "system" to "call_state" -> device.callState()
            "system" to "toggle_state" -> req(request, "target") { device.toggleState(it) }
            "system" to "call_answer" -> device.answer()
            "system" to "call_decline" -> {
                val r = device.decline()
                // WhatsApp calls are not phone calls: press the "Hang up" button of their call notification instead.
                if (!r.ok && com.kjk.orbit.telecom.WhatsAppCalls.hangUp()) NativeResult(ok = true, data = emptyMap()) else r
            }
            "system" to "consume_command" -> overlay.consumeCommand()
            "system" to "overlay_status" -> overlay.status()
            "system" to "overlay_start" -> overlay.start()
            "system" to "overlay_stop" -> overlay.stop()
            "system" to "overlay_reset" -> overlay.reset()
            "system" to "overlay_permission" -> overlay.openPermissionScreen()
            "system" to "consume_voice_request" -> overlay.consumeVoiceRequest()
            else -> reject("unknown_action", "Rejected: ${request.skill}/${request.action} is not allowlisted.")
        }

    private fun req(r: NativeRequest, key: String, block: (String) -> NativeResult): NativeResult {
        val v = r.params[key]
        return if (v.isNullOrBlank()) reject("missing_param", "$key is required") else block(v)
    }

    /** A screen point from pixels (x,y) or from fractions of the screen (fx,fy). */
    private fun point(p: Map<String, String>, x: String, y: String, fx: String, fy: String): Pair<Float, Float>? {
        val scr = com.kjk.orbit.overlay.Annotator.screen(appContext)
        val px = p[x]?.toFloatOrNull(); val py = p[y]?.toFloatOrNull()
        if (px != null && py != null) return px.coerceIn(0f, scr.width().toFloat()) to py.coerceIn(0f, scr.height().toFloat())
        val ax = p[fx]?.toFloatOrNull(); val ay = p[fy]?.toFloatOrNull()
        if (ax != null && ay != null) return (ax.coerceIn(0f, 1f) * scr.width()) to (ay.coerceIn(0f, 1f) * scr.height())
        return null
    }

    private fun reject(code: String, msg: String) =
        NativeResult(ok = false, errorCode = code, message = msg, data = emptyMap())
}
