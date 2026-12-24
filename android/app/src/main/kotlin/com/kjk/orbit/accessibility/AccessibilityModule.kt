package com.kjk.orbit.accessibility

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityNodeInfo
import com.kjk.orbit.bridge.NativeResult

/**
 * User-directed UI actions through the AccessibilityService. Safety rules:
 *  - never reads or types into password fields
 *  - never runs unless the user enabled the service in system settings
 *  - screen reads are capped and exclude password fields
 */
class AccessibilityModule(private val context: Context) {
    private val svc get() = OrbitAccessibilityService.instance

    fun status() = NativeResult(ok = true, data = mapOf(
        "enabled" to (svc != null).toString(),
        "system_flag" to enabledInSettings().toString(),
    ))

    fun openSettings(): NativeResult {
        context.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return ok()
    }

    private fun enabledInSettings(): Boolean {
        val s = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return s.contains("${context.packageName}/")
    }

    private fun needService(): NativeResult? =
        if (svc == null) fail("accessibility_disabled", "Turn on Orbive in Settings > Accessibility first.") else null

    private val ocrOut = java.util.concurrent.atomic.AtomicReference<String?>(null)

    /**
     * Reads the text on screen with on-device OCR, for things Accessibility cannot see (video
     * thumbnails, images, custom views). Asynchronous: start it, then poll [ocrResult].
     */
    fun ocrStart(): NativeResult {
        needService()?.let { return it }
        if (Build.VERSION.SDK_INT < 30) return fail("ocr_unsupported", "Reading the screen by OCR needs Android 11 or newer.")
        ocrOut.set(null)
        com.kjk.orbit.overlay.Pointer.setNote("") // the cursor's own label must not be read as screen text
        val shot = object : AccessibilityService.TakeScreenshotCallback {
            override fun onSuccess(r: AccessibilityService.ScreenshotResult) {
                try {
                    val hb = r.hardwareBuffer
                    val hw = android.graphics.Bitmap.wrapHardwareBuffer(hb, r.colorSpace)
                    val bmp = hw?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
                    hb.close()
                    if (bmp == null) { ocrOut.set("error|no_image"); return }
                    val w = bmp.width.toFloat(); val h = bmp.height.toFloat()
                    com.google.mlkit.vision.text.TextRecognition
                        .getClient(com.google.mlkit.vision.text.latin.TextRecognizerOptions.DEFAULT_OPTIONS)
                        .process(com.google.mlkit.vision.common.InputImage.fromBitmap(bmp, 0))
                        .addOnSuccessListener { t ->
                            val sb = StringBuilder("ok\n")
                            for (b in t.textBlocks) for (l in b.lines) {
                                val bx = l.boundingBox ?: continue
                                sb.append(l.text.replace('\n', ' ').replace('|', ' ')).append(" | ")
                                    .append("%.3f,%.3f".format(bx.centerX() / w, bx.centerY() / h)).append('\n')
                            }
                            ocrOut.set(sb.toString().take(9000))
                        }
                        .addOnFailureListener { ocrOut.set("error|ocr_failed") }
                } catch (e: Exception) { ocrOut.set("error|${e.javaClass.simpleName}") }
            }
            override fun onFailure(code: Int) { ocrOut.set("error|screenshot_$code") }
        }
        return try {
            svc!!.takeScreenshot(android.view.Display.DEFAULT_DISPLAY, context.mainExecutor, shot)
            ok()
        } catch (e: Exception) { fail("ocr_failed", e.message ?: "Could not capture the screen.") }
    }

    private val shotOut = java.util.concurrent.atomic.AtomicReference<String?>(null)

    /** A screenshot through the Accessibility service (no screen-share prompt): scaled JPEG, base64. */
    fun shotStart(maxSide: Int, quality: Int): NativeResult {
        needService()?.let { return it }
        if (Build.VERSION.SDK_INT < 30) return fail("shot_unsupported", "Screenshots need Android 11 or newer.")
        shotOut.set(null)
        com.kjk.orbit.overlay.Pointer.setNote("")
        val cb = object : AccessibilityService.TakeScreenshotCallback {
            override fun onSuccess(r: AccessibilityService.ScreenshotResult) {
                try {
                    val hb = r.hardwareBuffer
                    val bmp = android.graphics.Bitmap.wrapHardwareBuffer(hb, r.colorSpace)?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
                    hb.close()
                    if (bmp == null) { shotOut.set("error|no_image"); return }
                    val sc = maxSide.toFloat() / maxOf(bmp.width, bmp.height)
                    val out = if (sc < 1f) android.graphics.Bitmap.createScaledBitmap(bmp, (bmp.width * sc).toInt(), (bmp.height * sc).toInt(), true) else bmp
                    val bos = java.io.ByteArrayOutputStream()
                    out.compress(android.graphics.Bitmap.CompressFormat.JPEG, quality.coerceIn(30, 90), bos)
                    shotOut.set("ok|${out.width}|${out.height}|" + android.util.Base64.encodeToString(bos.toByteArray(), android.util.Base64.NO_WRAP))
                } catch (e: Exception) { shotOut.set("error|${e.javaClass.simpleName}") }
            }
            override fun onFailure(code: Int) { shotOut.set("error|screenshot_$code") }
        }
        return try { svc!!.takeScreenshot(android.view.Display.DEFAULT_DISPLAY, context.mainExecutor, cb); ok() }
        catch (e: Exception) { fail("shot_failed", e.message ?: "Could not capture the screen.") }
    }

    private val progOut = java.util.concurrent.atomic.AtomicReference<String?>(null)

    /**
     * How far the thin red progress line along the bottom of a Short has filled (0..1), found from a
     * screenshot. No pixels leave the phone: only the number. "yellow" means an ad-coloured line.
     */
    fun progressStart(): NativeResult {
        needService()?.let { return it }
        if (Build.VERSION.SDK_INT < 30) return fail("shot_unsupported", "Needs Android 11 or newer.")
        progOut.set(null)
        val cb = object : AccessibilityService.TakeScreenshotCallback {
            override fun onSuccess(r: AccessibilityService.ScreenshotResult) {
                try {
                    val hb = r.hardwareBuffer
                    val bmp = android.graphics.Bitmap.wrapHardwareBuffer(hb, r.colorSpace)?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
                    hb.close()
                    if (bmp == null) { progOut.set("error|no_image"); return }
                    val w = bmp.width; val h = bmp.height
                    var best = 0f; var yellow = 0f
                    var y = (h * 0.88f).toInt()
                    val end = (h * 0.955f).toInt()
                    val row = IntArray(w)
                    while (y < end) {
                        bmp.getPixels(row, 0, w, 0, y, w, 1)
                        var red = 0; var yel = 0
                        for (px in row) {
                            val rr = (px shr 16) and 0xff; val gg = (px shr 8) and 0xff; val bb = px and 0xff
                            if (rr > 200 && gg < 70 && bb < 70) red++
                            else if (rr > 220 && gg > 170 && bb < 70) yel++
                        }
                        best = maxOf(best, red.toFloat() / w); yellow = maxOf(yellow, yel.toFloat() / w)
                        y += maxOf(1, h / 500)
                    }
                    progOut.set("ok|$best|$yellow")
                } catch (e: Exception) { progOut.set("error|${e.javaClass.simpleName}") }
            }
            override fun onFailure(code: Int) { progOut.set("error|screenshot_$code") }
        }
        return try { svc!!.takeScreenshot(android.view.Display.DEFAULT_DISPLAY, context.mainExecutor, cb); ok() }
        catch (e: Exception) { fail("shot_failed", e.message ?: "Could not capture the screen.") }
    }

    fun progressResult(): NativeResult {
        val v = progOut.get() ?: return NativeResult(ok = true, data = mapOf("state" to "pending"))
        if (!v.startsWith("ok|")) return fail("shot_failed", v.substringAfter('|'))
        val p = v.split("|")
        return NativeResult(ok = true, data = mapOf("state" to "done", "red" to p[1], "yellow" to p[2]))
    }

    fun shotResult(): NativeResult {
        val v = shotOut.get() ?: return NativeResult(ok = true, data = mapOf("state" to "pending"))
        if (!v.startsWith("ok|")) return fail("shot_failed", v.substringAfter('|'))
        val p = v.split("|", limit = 4)
        return NativeResult(ok = true, data = mapOf("state" to "done", "width" to p[1], "height" to p[2], "jpeg_b64" to p[3]))
    }

    fun ocrResult(): NativeResult {
        val v = ocrOut.get() ?: return NativeResult(ok = true, data = mapOf("state" to "pending"))
        return if (v.startsWith("ok")) NativeResult(ok = true, data = mapOf("state" to "done", "lines" to v.removePrefix("ok\n")))
        else fail("ocr_failed", v.substringAfter('|'))
    }

    fun typeText(text: String, append: Boolean): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window to type into.")
        val target = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.takeIf { it.isEditable }
            ?: firstEditable(root)
            ?: return fail("no_input_field", "No text field found on screen.")
        if (target.isPassword) return fail("password_field", "Refusing to type into a password field.")
        val existing = if (append) (target.text?.toString() ?: "") else ""
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, existing + text)
        }
        if (!target.performAction(AccessibilityNodeInfo.ACTION_FOCUS)) { /* may already be focused */ }
        return if (target.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) {
            NativeResult(ok = true, data = mapOf("typed_chars" to text.length.toString()))
        } else fail("type_failed", "The app did not accept the text.")
    }

    /** Presses the keyboard's action key (search/send/go) on the focused field. */
    /** The on-screen keyboard's rectangle (null when it is not showing). */
    private fun imeRect(): android.graphics.Rect? {
        val ws = svc?.windows ?: return null
        for (w in ws) if (w.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_INPUT_METHOD) {
            val r = android.graphics.Rect(); w.getBoundsInScreen(r)
            if (r.height() > 100) return r
        }
        return null
    }

    fun submit(): NativeResult {
        needService()?.let { return it }
        if (Build.VERSION.SDK_INT < 30) return fail("unsupported", "Needs Android 11 or newer.")
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val t = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.takeIf { it.isEditable } ?: firstEditable(root)
            ?: return fail("no_input_field", "No text field found on screen.")
        if (t.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)) return ok()
        // The field ignored the enter action: press the keyboard's own action key (bottom-right, above the nav bar).
        val k = imeRect()
        if (k != null) {
            val scr = com.kjk.orbit.overlay.Annotator.screen(context)
            val x = scr.width() * 0.92f
            val y = k.top + k.height() * 0.80f
            return tap(x, y, false)
        }
        return fail("submit_failed", "The field did not accept the enter action.")
    }

    fun clickText(label: String): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val matches = root.findAccessibilityNodeInfosByText(label).filter { !it.isPassword }
        val node = matches.firstOrNull { it.text?.toString().equals(label, true) || it.contentDescription?.toString().equals(label, true) }
            ?: matches.firstOrNull()
            ?: return fail("not_found", "Nothing on screen matches \"$label\".")
        var n: AccessibilityNodeInfo? = node
        while (n != null && !n.isClickable) n = n.parent
        return if (n != null && n.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
            NativeResult(ok = true, data = mapOf("clicked" to (node.text ?: node.contentDescription ?: label).toString()))
        } else fail("click_failed", "Found \"$label\" but it could not be tapped.")
    }

    /** Where something is on screen (for highlights). "text field" finds the first input. */
    fun findBounds(label: String): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val node = if (label.equals("text field", true) || label.equals("input", true)) firstEditable(root)
        else {
            val m = root.findAccessibilityNodeInfosByText(label).filter { !it.isPassword && it.isVisibleToUser }
            m.firstOrNull { it.text?.toString().equals(label, true) || it.contentDescription?.toString().equals(label, true) } ?: m.firstOrNull()
        } ?: return fail("not_found", "Nothing on screen matches \"$label\".")
        val r = android.graphics.Rect()
        node.getBoundsInScreen(r)
        return NativeResult(ok = true, data = mapOf("left" to "${r.left}", "top" to "${r.top}", "right" to "${r.right}", "bottom" to "${r.bottom}"))
    }

    /**
     * Where the on-screen keyboard's keys are for [text], so the pointer can visit them while typing.
     * Uses the real key nodes when the keyboard exposes them, otherwise a QWERTY layout inside the
     * keyboard window. Visual only: the text itself is still set through the accessibility service.
     */
    fun keyboardPath(text: String): NativeResult {
        needService()?.let { return it }
        val ime = svc!!.windows.firstOrNull { it.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            ?: return fail("no_keyboard", "The keyboard is not showing.")
        val area = android.graphics.Rect(); ime.getBoundsInScreen(area)
        if (area.width() < 100 || area.height() < 100) return fail("no_keyboard", "The keyboard is not showing.")
        val keys = HashMap<String, android.graphics.Point>()
        fun walk(n: AccessibilityNodeInfo?, depth: Int) {
            if (n == null || depth > 12) return
            val l = (n.text ?: n.contentDescription)?.toString()?.trim()?.lowercase()
            if (l != null && l.length == 1 && n.isVisibleToUser) {
                val r = android.graphics.Rect(); n.getBoundsInScreen(r)
                if (r.width() > 0 && !keys.containsKey(l)) keys[l] = android.graphics.Point(r.centerX(), r.centerY())
            }
            for (i in 0 until n.childCount) walk(n.getChild(i), depth + 1)
        }
        walk(ime.root, 0)
        val rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
        // The letter rows sit in the lower part of the keyboard; the top strip is suggestions.
        val top = area.top + area.height() * 0.22f
        val rowH = (area.height() - (top - area.top)) / 5f
        fun guess(c: Char): android.graphics.Point? {
            if (c == ' ') return android.graphics.Point(area.centerX(), (top + rowH * 4.5f).toInt())
            val ri = rows.indexOfFirst { it.indexOf(c) >= 0 }
            if (ri < 0) return null
            val row = rows[ri]
            val keyW = area.width() / 10f
            val left = area.left + (area.width() - row.length * keyW) / 2f
            return android.graphics.Point((left + (row.indexOf(c) + 0.5f) * keyW).toInt(), (top + rowH * (ri + 1.5f)).toInt())
        }
        val pts = ArrayList<String>()
        for (ch in text.lowercase().take(28)) {
            val p = keys[ch.toString()] ?: guess(ch) ?: continue
            pts.add("${p.x},${p.y},$ch")
        }
        return NativeResult(ok = true, data = mapOf("points" to pts.joinToString(";"), "exact" to keys.isNotEmpty().toString()))
    }

    // ---- One observation with element ids (so the agent can tap icons that have no label) ----
    private class Obs(val epoch: Long, val pkg: String, val windowId: Int, val rects: Map<String, android.graphics.Rect>, val labels: Map<String, String>)
    @Volatile private var lastObs: Obs? = null
    private var epochCounter = 0L

    fun observe(): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val screen = com.kjk.orbit.overlay.Annotator.screen(context)
        val rects = LinkedHashMap<String, android.graphics.Rect>()
        val labels = HashMap<String, String>()
        val sb = StringBuilder()
        var count = 0
        fun walk(n: AccessibilityNodeInfo?, depth: Int) {
            if (n == null || count >= MAX_ELEMENTS || depth > 45) return
            if (n.isPassword) return
            if (n.isVisibleToUser) {
                val idHint = n.viewIdResourceName?.substringAfter(":id/")?.replace('_', ' ')
                val label = (n.text ?: n.contentDescription ?: n.hintText)?.toString()?.trim().orEmpty()
                val interactive = n.isClickable || n.isEditable || n.isScrollable || n.isCheckable || n.isLongClickable
                if (label.isNotEmpty() || (interactive && !idHint.isNullOrBlank()) || interactive) {
                    val r = android.graphics.Rect()
                    n.getBoundsInScreen(r)
                    if (r.width() > 4 && r.height() > 4) {
                        count++
                        val id = "e$count"
                        rects[id] = r
                        labels[id] = label.ifEmpty { idHint.orEmpty() }.take(80)
                        val role = n.className?.toString()?.substringAfterLast('.') ?: ""
                        val flags = buildList {
                            if (n.isClickable) add("tap")
                            if (n.isEditable) add("edit")
                            if (n.isScrollable) add("scroll")
                            if (n.isChecked) add("checked")
                            if (n.isSelected) add("selected")
                        }.joinToString(",")
                        val shown = label.ifEmpty { idHint.orEmpty() }.take(70).replace('\n', ' ')
                        sb.append(id).append(" | ").append(shown).append(" | ").append(role).append(" | ").append(flags)
                            .append(" | ").append("%.2f,%.2f".format(r.centerX().toFloat() / screen.width(), r.centerY().toFloat() / screen.height()))
                            .append('\n')
                    }
                }
            }
            for (i in 0 until n.childCount) walk(n.getChild(i), depth + 1)
        }
        walk(root, 0)
        val epoch = ++epochCounter
        val pkg = (root.packageName ?: "").toString()
        lastObs = Obs(epoch, pkg, root.windowId, rects, labels)
        return NativeResult(ok = true, data = mapOf(
            "epoch" to epoch.toString(), "package" to pkg, "count" to count.toString(),
            "screen" to "${screen.width()}x${screen.height()}",
            "ime_top" to (imeRect()?.let { "%.3f".format(it.top.toFloat() / screen.height()) } ?: ""),
            "elements" to sb.toString().take(11000),
        ))
    }

    /** Elements of floating windows that sit above the app (heads-up notifications, caller-ID cards, other overlays). */
    fun overlayScan(): NativeResult {
        needService()?.let { return it }
        val screen = com.kjk.orbit.overlay.Annotator.screen(context)
        val active = svc!!.rootInActiveWindow?.packageName?.toString().orEmpty()
        val sb = StringBuilder()
        val pkgs = LinkedHashSet<String>()
        var count = 0
        for (w in svc!!.windows) {
            if (w.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_INPUT_METHOD) continue
            val root = w.root ?: continue
            val pkg = root.packageName?.toString().orEmpty()
            if (pkg == context.packageName) continue
            val floating = w.type != android.view.accessibility.AccessibilityWindowInfo.TYPE_APPLICATION || pkg != active
            if (!floating || (pkg == active && w.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_APPLICATION)) continue
            val wr = android.graphics.Rect(); w.getBoundsInScreen(wr)
            fun walk(n: AccessibilityNodeInfo?, depth: Int) {
                if (n == null || count >= 120 || depth > 40) return
                if (n.isPassword) return
                if (n.isVisibleToUser) {
                    val idHint = n.viewIdResourceName?.substringAfter(":id/")?.replace('_', ' ').orEmpty()
                    val label = (n.text ?: n.contentDescription)?.toString()?.trim().orEmpty()
                    val interactive = n.isClickable || n.isLongClickable
                    if (label.isNotEmpty() || interactive) {
                        val r = android.graphics.Rect(); n.getBoundsInScreen(r)
                        if (r.width() > 4 && r.height() > 4) {
                            count++
                            pkgs.add(pkg)
                            val role = (n.className?.toString()?.substringAfterLast('.') ?: "") + "@" + pkg
                            val flags = if (n.isClickable) "tap" else ""
                            sb.append("o$count | ").append(label.ifEmpty { idHint }.take(70).replace('\n', ' ')).append(" | ").append(role).append(" | ").append(flags)
                                .append(" | ").append("%.2f,%.2f".format(r.centerX().toFloat() / screen.width(), r.centerY().toFloat() / screen.height())).append('\n')
                        }
                    }
                }
                for (i in 0 until n.childCount) walk(n.getChild(i), depth + 1)
            }
            walk(root, 0)
        }
        return NativeResult(ok = true, data = mapOf("epoch" to "0", "package" to pkgs.joinToString(","), "count" to count.toString(), "elements" to sb.toString().take(9000)))
    }

    private fun resolve(id: String, epoch: String?): Pair<android.graphics.Rect?, NativeResult?> {
        val obs = lastObs ?: return null to fail("no_observation", "Call ui_observe first.")
        if (epoch != null && epoch != obs.epoch.toString()) return null to fail("stale_observation", "The screen was observed again. Use ids from the latest ui_observe.")
        val r = obs.rects[id] ?: return null to fail("unknown_element", "No element $id in the last observation.")
        val root = svc?.rootInActiveWindow
        if (root == null || (root.packageName ?: "").toString() != obs.pkg || root.windowId != obs.windowId)
            return null to fail("screen_changed", "The app or window changed since ui_observe. Observe again.")
        return r to null
    }

    fun elementBounds(id: String, epoch: String?): NativeResult {
        needService()?.let { return it }
        val (r, err) = resolve(id, epoch)
        if (err != null) return err
        return NativeResult(ok = true, data = mapOf("left" to "${r!!.left}", "top" to "${r.top}", "right" to "${r.right}", "bottom" to "${r.bottom}", "label" to (lastObs?.labels?.get(id) ?: "")))
    }

    fun tapElement(id: String, epoch: String?, hold: Boolean): NativeResult {
        needService()?.let { return it }
        val (r, err) = resolve(id, epoch)
        if (err != null) return err
        val cx = r!!.centerX(); val cy = r.centerY()
        val res = tap(cx.toFloat(), cy.toFloat(), hold)
        if (res.ok || hold) return res
        // Some players cancel injected touches; fall back to the node's own click action.
        val root = svc?.rootInActiveWindow ?: return res
        fun hit(n: AccessibilityNodeInfo?, depth: Int): AccessibilityNodeInfo? {
            if (n == null || depth > 45) return null
            val b = android.graphics.Rect(); n.getBoundsInScreen(b)
            if (!b.contains(cx, cy)) return null
            for (i in n.childCount - 1 downTo 0) hit(n.getChild(i), depth + 1)?.let { return it }
            return if (n.isClickable && n.isEnabled) n else null
        }
        val node = hit(root, 0) ?: return res
        return if (node.performAction(AccessibilityNodeInfo.ACTION_CLICK)) ok() else res
    }

    /** Where a video/slider handle is and where to drag it to reach [fraction] (0..1) of the bar. */
    fun seekPlan(fraction: Float?): NativeResult {
        needService()?.let { return it }
        val f = fraction?.takeIf { it in 0f..1f } ?: return fail("invalid_arguments", "fraction must be between 0 and 1.")
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        fun find(n: AccessibilityNodeInfo?, depth: Int): AccessibilityNodeInfo? {
            if (n == null || depth > 45) return null
            if (n.isVisibleToUser && !n.isPassword) {
                val cls = n.className?.toString() ?: ""
                val desc = (n.contentDescription ?: n.text ?: "").toString()
                val r = android.graphics.Rect(); n.getBoundsInScreen(r)
                val wide = r.width() > r.height() * 3 && r.height() > 0
                val looks = cls.contains("SeekBar") || n.rangeInfo != null || desc.contains("seek", true) || desc.contains("progress", true) || desc.contains("slider", true)
                if (looks && wide) return n
            }
            for (i in 0 until n.childCount) find(n.getChild(i), depth + 1)?.let { return it }
            return null
        }
        val bar = find(root, 0) ?: return fail("no_seekbar", "No progress bar is exposed. Tap the video once so the controls show, then try again, or use screen_look and ui_swipe.")
        val r = android.graphics.Rect(); bar.getBoundsInScreen(r)
        val info = bar.rangeInfo
        val startFrac = if (info != null && info.max > info.min) ((info.current - info.min) / (info.max - info.min)).coerceIn(0f, 1f) else 0f
        val pad = r.width() * 0.01f
        fun xAt(p: Float) = r.left + pad + p * (r.width() - 2 * pad)
        val y = r.centerY().toFloat()
        return NativeResult(ok = true, data = mapOf(
            "x1" to "${xAt(startFrac).toInt()}", "y1" to "${y.toInt()}", "x2" to "${xAt(f).toInt()}", "y2" to "${y.toInt()}",
            "known_start" to (info != null).toString(),
        ))
    }

    private val gestureThread by lazy { android.os.HandlerThread("orbit-gesture").also { it.start() } }

    /** A touch gesture anywhere on screen (taps, long presses, swipes, drags). Needs the Accessibility service. */
    private fun gesture(path: android.graphics.Path, durationMs: Long): NativeResult {
        needService()?.let { return it }
        ownGestureUntil = System.currentTimeMillis() + durationMs + 1800
        val g = android.accessibilityservice.GestureDescription.Builder()
            .addStroke(android.accessibilityservice.GestureDescription.StrokeDescription(path, 0, durationMs.coerceAtLeast(1)))
            .build()
        // The bridge runs on the main thread, and Android delivers the gesture result on that same
        // thread, so waiting for it here would block it and always look like "cancelled".
        // The gesture is injected regardless; callers wait for its duration themselves.
        val accepted = svc!!.dispatchGesture(g, null, null)
        if (!accepted) return fail("gesture_refused", "Android refused the gesture. Gestures need the Accessibility service to be re-enabled once after this update.")
        return NativeResult(ok = true, data = mapOf("dispatched" to "true", "ms" to durationMs.toString()))
    }

    fun tap(x: Float, y: Float, hold: Boolean): NativeResult =
        gesture(android.graphics.Path().apply { moveTo(x, y); lineTo(x + 1f, y + 1f) }, if (hold) 800 else 90)

    fun swipe(x1: Float, y1: Float, x2: Float, y2: Float, ms: Long): NativeResult =
        gesture(android.graphics.Path().apply { moveTo(x1, y1); lineTo(x2, y2) }, ms.coerceIn(80, 3000))

    fun press(key: String): NativeResult {
        needService()?.let { return it }
        val action = when (key) {
            "back" -> AccessibilityService.GLOBAL_ACTION_BACK
            "home" -> AccessibilityService.GLOBAL_ACTION_HOME
            "recents" -> AccessibilityService.GLOBAL_ACTION_RECENTS
            "notifications" -> AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS
            "quick_settings" -> AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS
            else -> return fail("unknown_key", "Unknown key: $key")
        }
        return if (svc!!.performGlobalAction(action)) ok() else fail("press_failed", "System refused the action.")
    }

    fun scroll(direction: String): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val node = findScrollable(root) ?: return fail("not_scrollable", "Nothing scrollable on screen.")
        val a = if (direction == "up") AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD else AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
        return if (node.performAction(a)) ok() else fail("scroll_failed", "Could not scroll further.")
    }

    fun readScreen(): NativeResult {
        needService()?.let { return it }
        val root = svc!!.rootInActiveWindow ?: return fail("no_window", "No active window.")
        val sb = StringBuilder()
        fun walk(n: AccessibilityNodeInfo?, depth: Int) {
            if (n == null || sb.length > MAX_CHARS || depth > 40) return
            if (n.isPassword) return
            if (n.isVisibleToUser) {
                val t = n.text?.toString()?.takeIf { it.isNotBlank() } ?: n.contentDescription?.toString()?.takeIf { it.isNotBlank() }
                if (t != null) sb.append(t.take(200)).append('\n')
            }
            for (i in 0 until n.childCount) walk(n.getChild(i), depth + 1)
        }
        walk(root, 0)
        return NativeResult(ok = true, data = mapOf("package" to (root.packageName ?: "").toString(), "text" to sb.toString().take(MAX_CHARS)))
    }

    private fun firstEditable(n: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (n == null) return null
        if (n.isEditable && !n.isPassword && n.isVisibleToUser) return n
        for (i in 0 until n.childCount) firstEditable(n.getChild(i))?.let { return it }
        return null
    }

    private fun findScrollable(n: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (n == null) return null
        if (n.isScrollable) return n
        for (i in 0 until n.childCount) findScrollable(n.getChild(i))?.let { return it }
        return null
    }

    private fun ok() = NativeResult(ok = true, data = emptyMap())
    private fun fail(code: String, msg: String) = NativeResult(ok = false, errorCode = code, message = msg, data = emptyMap())
    companion object {
        private const val MAX_CHARS = 4000
        private const val MAX_ELEMENTS = 170
        /** Touches before this time are Orbive's own gestures, not the user taking over. */
        @Volatile var ownGestureUntil = 0L

        /** Apps that were in front, newest first (launcher, system UI and keyboards left out). */
        private val history = java.util.ArrayDeque<String>()
        private val ignore = Regex("(systemui|inputmethod|keyboard|\\.ime\\b|launcher|permissioncontroller|packageinstaller)", RegexOption.IGNORE_CASE)

        @Synchronized fun noteForeground(pkg: String) {
            if (pkg.isEmpty() || ignore.containsMatchIn(pkg)) return
            if (history.peekFirst() == pkg) return
            history.remove(pkg)
            history.addFirst(pkg)
            while (history.size > 12) history.removeLast()
        }
        @Synchronized fun recentApps(): String = history.joinToString(",")
    }
}
