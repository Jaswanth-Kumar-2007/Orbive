package com.kjk.orbit.overlay

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import com.kjk.orbit.bridge.NativeResult

/**
 * A highlight drawn over the screen so the user can see what Orbive is about to
 * use. It cannot be touched (taps go straight through), disappears by itself
 * and needs the same "Display over other apps" access as the floating orb.
 */
object Annotator {
    private val main = Handler(Looper.getMainLooper())
    private var view: View? = null
    private var wm: WindowManager? = null

    fun screen(context: Context): Rect {
        val m = DisplayMetrics()
        @Suppress("DEPRECATION")
        (context.getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay.getRealMetrics(m)
        return Rect(0, 0, m.widthPixels, m.heightPixels)
    }

    fun show(context: Context, target: Rect, note: String, ms: Long): NativeResult {
        val app = context.applicationContext
        if (!Settings.canDrawOverlays(app)) return NativeResult(ok = false, errorCode = "overlay_permission", message = "Allow \"Display over other apps\" for Orbive to show highlights.", data = emptyMap())
        main.post {
            clear()
            val w = app.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val v = AnnotationView(app, target, note)
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT,
            ).apply { gravity = Gravity.TOP or Gravity.START }
            runCatching { w.addView(v, lp); view = v; wm = w; main.postDelayed({ clear() }, ms.coerceIn(500, 15000)) }
        }
        return NativeResult(ok = true, data = emptyMap())
    }

    fun clear() {
        view?.let { v -> (v as? AnnotationView)?.stop(); runCatching { wm?.removeView(v) } }
        view = null
    }

    private class AnnotationView(context: Context, private val target: Rect, private val note: String) : View(context) {
        private val d = resources.displayMetrics.density
        private var phase = 0f
        private val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1100; repeatCount = ValueAnimator.INFINITE
            addUpdateListener { phase = it.animatedValue as Float; invalidate() }
            start()
        }
        private val dark = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 7 * d; color = Color.argb(170, 0, 0, 0) }
        private val light = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 3 * d; color = Color.WHITE }
        private val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.WHITE }
        private val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.argb(235, 16, 16, 16) }
        private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 14 * d }

        fun stop() { anim.cancel() }

        override fun onDraw(c: Canvas) {
            val pad = (4 + 3 * phase) * d
            val r = RectF(target).apply { inset(-pad, -pad) }
            val corner = 10 * d
            light.alpha = (140 + 115 * (1 - phase)).toInt()
            c.drawRoundRect(r, corner, corner, dark)
            c.drawRoundRect(r, corner, corner, light)
            dot.alpha = (255 * (1 - phase)).toInt()
            c.drawCircle(r.centerX(), r.centerY(), (6 + 14 * phase) * d, dot)
            if (note.isNotBlank()) {
                val label = if (note.length > 60) note.take(60) + "…" else note
                val tw = text.measureText(label)
                val px = 12 * d; val py = 8 * d
                val h = text.textSize + py * 2
                val x = (r.centerX() - tw / 2 - px).coerceIn(8 * d, width - tw - 2 * px - 8 * d)
                val above = r.top - h - 8 * d
                val y = if (above > 24 * d) above else r.bottom + 8 * d
                c.drawRoundRect(RectF(x, y, x + tw + 2 * px, y + h), h / 2, h / 2, pill)
                c.drawText(label, x + px, y + py + text.textSize * 0.8f, text)
            }
        }
    }
}

/**
 * The visible "agent cursor". It launches out of the floating orb (when the orb
 * is on screen), flies to where Orbive is about to tap or swipe along a curved
 * path with a glowing trail, ripples on arrival, and flies back into the orb
 * when it is done. Purely visual and untouchable.
 */
object Pointer {
    private val main = Handler(Looper.getMainLooper())
    private var view: PointerView? = null
    private var wm: WindowManager? = null
    // Every cursor window ever added and not yet removed. If one is ever lost track of (the cause of "two cursors"),
    // hide() still removes it, because it removes all of these, not only the current one.
    private val windows = mutableListOf<PointerView>()
    // While cursor mode or a voice session is on the arrow stays on screen, also when the microphone sleeps.
    // A "live"/"awake" flag only counts while the app's Dart side is alive (it beats every second or so). If the user quit the app,
    // those flags are stale and must not keep the arrow on screen. This also re-checks itself while the arrow is shown.
    private fun wanted(): Boolean {
        val dartAlive = System.currentTimeMillis() - OverlayBus.lastBeat < 6000
        return OverlayService.running || ((OverlayBus.live || OverlayBus.awake) && dartAlive)
    }
    private val sleep = object : Runnable {
        override fun run() {
            if (view == null) return
            if (!wanted()) goHome() else main.postDelayed(this, 3000)
        }
    }

    // Where the cursor was, as fractions of the screen, so it comes back to the same place.
    @Volatile private var lastFx = 0.5f
    @Volatile private var lastFy = 0.58f
    const val GRID_COLS = 5
    const val GRID_ROWS = 10
    @Volatile private var gridOn = false

    fun show(context: Context) {
        val s = Annotator.screen(context.applicationContext)
        if (view?.isAttachedToWindow != true) move(context, lastFx * s.width(), lastFy * s.height(), 500, "")
    }

    /** Numbered boxes over the screen, so any spot can be named by voice. */
    fun grid(context: Context, on: Boolean) {
        gridOn = on
        if (on) show(context)
        main.post { view?.showGrid(on) }
    }

    /** Android blocks touches under a too-solid overlay; stay at the limit the phone allows. */
    private fun safeAlpha(app: Context): Float = if (android.os.Build.VERSION.SDK_INT >= 31)
        runCatching { app.getSystemService(android.hardware.input.InputManager::class.java).maximumObscuringOpacityForTouch }.getOrDefault(0.8f) else 1f

    private fun orbOrBottom(app: Context): Triple<Float, Float, Boolean> {
        val s = Annotator.screen(app)
        return Triple(s.width() / 2f, s.height() * 0.92f, false)
    }

    fun move(context: Context, x: Float, y: Float, ms: Long, note: String): NativeResult {
        val app = context.applicationContext
        if (PrivacyMode.on(app)) return NativeResult(ok = false, errorCode = "privacy_mode", message = "Privacy mode is on.", data = emptyMap())
        if (!Settings.canDrawOverlays(app)) return NativeResult(ok = false, errorCode = "overlay_permission", message = "Allow \"Display over other apps\" to show the pointer.", data = emptyMap())
        main.post {
            if (view == null) {
                val w = app.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                removeStray() // never two cursors: anything left over from before goes first
                val (ox, oy, fromOrb) = orbOrBottom(app)
                val v = PointerView(app, ox, oy)
                val lp = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                    PixelFormat.TRANSLUCENT,
                ).apply {
                    gravity = Gravity.TOP or Gravity.START
                    alpha = safeAlpha(app)
                    if (android.os.Build.VERSION.SDK_INT >= 30) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                }
                runCatching { w.addView(v, lp); view = v; wm = w; windows.add(v); v.showGrid(gridOn) }
                // Emerges from the orb: tiny and transparent, growing as it flies out.
                view?.fly(x, y, maxOf(ms, 650), note, fromScale = 0.25f, fromAlpha = 0f, curve = 0.28f)
            } else {
                view?.fly(x, y, ms.coerceIn(120, 3000), note, fromScale = 1f, fromAlpha = 1f, curve = 0.12f)
            }
            main.removeCallbacks(sleep)
            main.postDelayed(sleep, ms + 2400)
        }
        return NativeResult(ok = true, data = emptyMap())
    }

    /** Where the cursor is now, as fractions of the screen. */
    fun position(context: Context): NativeResult {
        val sc = Annotator.screen(context.applicationContext)
        val v = view
        // isAttachedToWindow is false for the first moments after addView; treating that as "gone" dropped the reference
        // to a live window, and the next move then added a second cursor. A view that was added has a parent at once.
        val attached = v != null && (v.isAttachedToWindow || v.parent != null)
        if (!attached) { view = null }
        if (v != null && attached) {
            lastFx = (v.x() / sc.width()).coerceIn(0f, 1f)
            lastFy = (v.y() / sc.height()).coerceIn(0f, 1f)
        }
        val fx = lastFx
        val fy = lastFy
        return NativeResult(ok = true, data = mapOf("fx" to fx.toString(), "fy" to fy.toString(), "shown" to attached.toString(), "mode" to OverlayService.running.toString()))
    }

    /** Updates the words beside the cursor (what was heard, what it is doing) without moving it. */
    fun setNote(raw: String) {
        // At rest the cursor is just the arrow, without a label over the app below.
        val text = if (raw == "Idle") "" else raw
        if (raw == "Idle") lastStatus = ""
        if (text.isNotEmpty()) lastStatus = text
        main.post { view?.setLabel(text) }
    }

    @Volatile private var lastStatus = ""

    /** A green tick (done) or an alert mark (could not) beside the cursor for a couple of seconds. */
    fun result(context: Context, ok: Boolean, note: String) {
        val app = context.applicationContext
        main.post {
            if (view == null) return@post
            view?.showResult(ok, note)
            main.removeCallbacks(clearResult)
            main.postDelayed(clearResult, 2600)
        }
    }

    private val clearResult = Runnable { view?.clearResult(lastStatus) }

    /** Fly back into the orb (or fade out) and remove the window. */
    private fun goHome() {
        val v = view ?: return
        val app = v.context.applicationContext
        val (ox, oy, toOrb) = orbOrBottom(app)
        v.home(ox, oy, toOrb) { hide() }
    }

    /** Removes the arrow at once, from any thread. */
    fun hide() {
        if (Looper.myLooper() != Looper.getMainLooper()) { main.post { hide() }; return }
        main.removeCallbacks(sleep)
        view?.let {
            val s = Annotator.screen(it.context.applicationContext)
            if (it.isAttachedToWindow && s.width() > 0) { lastFx = (it.x() / s.width()).coerceIn(0f, 1f); lastFy = (it.y() / s.height()).coerceIn(0f, 1f) }
            it.stopAll(); runCatching { wm?.removeView(it) } }
        view = null
        removeStray()
    }

    /** Removes every cursor window still on screen, including ones this object lost track of. */
    private fun removeStray() {
        val w = wm
        for (v in windows.toList()) { runCatching { v.stopAll() }; runCatching { (w ?: v.context.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v) } }
        windows.clear()
    }

    /** Hard reset of the cursor: everything removed from any thread, then (if cursor mode is on) one fresh cursor. */
    fun reset(context: Context, showAgain: Boolean) {
        val app = context.applicationContext
        hide()
        main.post {
            main.removeCallbacks(clearResult)
            lastStatus = ""
            if (showAgain && !PrivacyMode.on(app) && Settings.canDrawOverlays(app)) show(app)
        }
    }

    private class PointerView(context: Context, private var px: Float, private var py: Float) : View(context) {
        private val d = resources.displayMetrics.density
        private var note = ""
        private var scale = 0.25f
        private var fade = 0f
        private var ripple = 0f
        private var pulse = 0f
        private val trail = ArrayDeque<Pair<Float, Float>>()
        private var flight: ValueAnimator? = null
        private val breathe = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1400; repeatCount = ValueAnimator.INFINITE; repeatMode = ValueAnimator.REVERSE
            addUpdateListener { pulse = it.animatedValue as Float; invalidate() }
            start()
        }

        private val body = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        private val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 2f * d; color = Color.argb(255, 20, 20, 20); strokeJoin = Paint.Join.ROUND }
        private val shade = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.argb(70, 0, 0, 0) }
        private val glow = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        private val dotP = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.WHITE }
        private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 2.5f * d; color = Color.WHITE }
        private val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.argb(238, 18, 18, 18) }
        private val pillEdge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 1f * d; color = Color.argb(120, 255, 255, 255) }
        private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 13 * d }
        private val arrow = android.graphics.Path().apply {
            // Tip at (0,0); a softly rounded pointer.
            moveTo(0f, 0f)
            lineTo(0f, 25 * d); lineTo(6.2f * d, 19.4f * d); lineTo(10.6f * d, 29 * d)
            lineTo(15.2f * d, 27 * d); lineTo(10.9f * d, 17.8f * d); lineTo(19 * d, 17.8f * d)
            close()
        }

        // Always on screen must not mean always redrawing: the halo stops breathing when nothing happens.
        private val calm = Runnable { breathe.pause() }
        private fun stir() { removeCallbacks(calm); if (breathe.isPaused) breathe.resume(); postDelayed(calm, 5000) }
        override fun onAttachedToWindow() { super.onAttachedToWindow(); stir() }

        /** The phone was turned or unfolded: keep the same relative place. */
        override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
            if (ow <= 0 || oh <= 0) return
            flight?.cancel()
            px = px / ow * w; py = py / oh * h
            fade = 1f; scale = 1f
            invalidate()
        }

        private var grid = false
        fun showGrid(on: Boolean) { grid = on; invalidate() }
        private fun drawGrid(c: Canvas) {
            val s = Annotator.screen(context)
            val cw = s.width().toFloat() / GRID_COLS; val ch = s.height().toFloat() / GRID_ROWS
            val line = Paint().apply { color = Color.argb(150, 255, 255, 255); strokeWidth = d }
            val dark = Paint().apply { color = Color.argb(150, 0, 0, 0); strokeWidth = 3 * d }
            for (p in listOf(dark, line)) {
                for (i in 1 until GRID_COLS) c.drawLine(i * cw, 0f, i * cw, s.height().toFloat(), p)
                for (i in 1 until GRID_ROWS) c.drawLine(0f, i * ch, s.width().toFloat(), i * ch, p)
            }
            val num = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 15 * d; textAlign = Paint.Align.CENTER; isFakeBoldText = true }
            val back = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(200, 18, 18, 18) }
            for (r in 0 until GRID_ROWS) for (k in 0 until GRID_COLS) {
                val x = (k + 0.5f) * cw; val y = (r + 0.5f) * ch
                c.drawCircle(x, y, 14 * d, back)
                c.drawText("${r * GRID_COLS + k + 1}", x, y + 5 * d, num)
            }
        }

        private var resultState = 0 // 0 none, 1 done, 2 problem
        fun showResult(ok: Boolean, text: String) { stir(); resultState = if (ok) 1 else 2; note = text; invalidate() }
        fun clearResult(status: String) { resultState = 0; note = status; invalidate() }
        fun x() = px
        fun y() = py
        fun setLabel(t: String) { if (t != note) { note = t; stir() }; invalidate() }

        fun stopAll() { removeCallbacks(calm); flight?.cancel(); breathe.cancel() }

        /** Move along a curve (a quadratic Bézier bowed sideways by [curve] * distance). */
        fun fly(x: Float, y: Float, ms: Long, label: String, fromScale: Float, fromAlpha: Float, curve: Float) {
            note = label
            stir()
            flight?.cancel()
            val sx = px; val sy = py
            val dx = x - sx; val dy = y - sy
            val cx = sx + dx / 2 - dy * curve; val cy = sy + dy / 2 + dx * curve
            scale = fromScale; fade = fromAlpha
            val s0 = fromScale; val a0 = fromAlpha
            flight = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = ms
                interpolator = android.view.animation.AccelerateDecelerateInterpolator()
                addUpdateListener { f ->
                    val t = f.animatedValue as Float
                    val u = 1 - t
                    px = u * u * sx + 2 * u * t * cx + t * t * x
                    py = u * u * sy + 2 * u * t * cy + t * t * y
                    scale = s0 + (1f - s0) * minOf(1f, t * 2.2f)
                    fade = a0 + (1f - a0) * minOf(1f, t * 3f)
                    trail.addLast(px to py); if (trail.size > 16) trail.removeFirst()
                    invalidate()
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    override fun onAnimationEnd(a: android.animation.Animator) { arrive() }
                })
                start()
            }
        }

        fun home(x: Float, y: Float, toOrb: Boolean, done: () -> Unit) {
            flight?.cancel(); note = ""
            val sx = px; val sy = py; val s0 = scale; val a0 = fade
            val cx = sx + (x - sx) / 2 - (y - sy) * 0.2f; val cy = sy + (y - sy) / 2 + (x - sx) * 0.2f
            flight = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 520
                interpolator = android.view.animation.AccelerateInterpolator(1.2f)
                addUpdateListener { f ->
                    val t = f.animatedValue as Float; val u = 1 - t
                    if (toOrb) { px = u * u * sx + 2 * u * t * cx + t * t * x; py = u * u * sy + 2 * u * t * cy + t * t * y }
                    scale = s0 * (1 - 0.75f * t); fade = a0 * (1 - t)
                    trail.addLast(px to py); if (trail.size > 16) trail.removeFirst()
                    invalidate()
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    override fun onAnimationEnd(a: android.animation.Animator) { done() }
                })
                start()
            }
        }

        private fun arrive() {
            trail.clear()
            ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 650
                addUpdateListener { ripple = it.animatedValue as Float; invalidate() }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    override fun onAnimationEnd(a: android.animation.Animator) { ripple = 0f; invalidate() }
                })
                start()
            }
        }

        private val origin = IntArray(2)

        override fun onDraw(c: Canvas) {
            // Our window may sit below the status bar; draw in true screen coordinates.
            getLocationOnScreen(origin)
            c.translate(-origin[0].toFloat(), -origin[1].toFloat())
            if (grid) drawGrid(c)
            val a = (255 * fade).toInt().coerceIn(0, 255)
            // Comet trail.
            val n = trail.size
            trail.forEachIndexed { i, p ->
                val k = (i + 1f) / n
                glow.shader = null
                glow.color = Color.argb((70 * k * fade).toInt(), 255, 255, 255)
                c.drawCircle(p.first, p.second, (2f + 7f * k) * d * scale, glow)
            }
            // Arrival ripples (two rings).
            if (ripple > 0f) {
                for (r in 0..1) {
                    val t = (ripple - r * 0.2f).coerceIn(0f, 1f)
                    if (t <= 0f) continue
                    ring.alpha = (230 * (1 - t) * fade).toInt()
                    c.drawCircle(px, py, (8 + 40 * t) * d, ring)
                }
                dotP.alpha = (255 * (1 - ripple)).toInt()
                c.drawCircle(px, py, 5 * d, dotP)
            }
            // Soft halo that breathes.
            val hr = (26 + 6 * pulse) * d * scale
            glow.shader = android.graphics.RadialGradient(px, py, hr, intArrayOf(Color.argb((90 * fade).toInt(), 255, 255, 255), Color.TRANSPARENT), null, android.graphics.Shader.TileMode.CLAMP)
            c.drawCircle(px, py, hr, glow)
            // Cursor body with a soft drop shadow.
            c.save(); c.translate(px, py); c.scale(scale, scale)
            c.save(); c.translate(2.5f * d, 3.5f * d); shade.alpha = (70 * fade).toInt(); c.drawPath(arrow, shade); c.restore()
            body.shader = android.graphics.LinearGradient(0f, 0f, 0f, 29 * d, Color.WHITE, Color.argb(255, 205, 205, 210), android.graphics.Shader.TileMode.CLAMP)
            body.alpha = a; edge.alpha = a
            c.drawPath(arrow, body); c.drawPath(arrow, edge)
            c.restore()
            if (resultState != 0) {
                val bx = px + 30 * d; val by = py - 4 * d; val rad = 13 * d
                val bp = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = if (resultState == 1) Color.rgb(34, 160, 72) else Color.rgb(224, 112, 24) }
                c.drawCircle(bx, by, rad, bp)
                val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 3f * d; color = Color.WHITE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
                if (resultState == 1) {
                    val tick = android.graphics.Path().apply { moveTo(bx - 6 * d, by + 0.5f * d); lineTo(bx - 1.5f * d, by + 5 * d); lineTo(bx + 6.5f * d, by - 5 * d) }
                    c.drawPath(tick, mark)
                } else {
                    c.drawLine(bx, by - 6 * d, bx, by + 1.5f * d, mark)
                    mark.style = Paint.Style.FILL
                    c.drawCircle(bx, by + 6 * d, 1.8f * d, mark)
                }
            }
            if (note.isNotBlank() && scale > 0.85f) {
                val label = if (note.length > 70) note.take(70) + "…" else note
                val tw = text.measureText(label)
                val x = (px + 20 * d).coerceAtMost(width - tw - 34 * d).coerceAtLeast(6 * d)
                val y = py + 32 * d
                pill.alpha = (238 * fade).toInt(); pillEdge.alpha = (120 * fade).toInt(); text.alpha = a
                val r = RectF(x, y, x + tw + 28 * d, y + 28 * d)
                c.drawRoundRect(r, 14 * d, 14 * d, pill); c.drawRoundRect(r, 14 * d, 14 * d, pillEdge)
                dotP.alpha = a
                c.drawCircle(x + 12 * d, y + 14 * d, 3 * d, dotP)
                c.drawText(label, x + 20 * d, y + 19 * d, text)
            }
        }
    }
}
