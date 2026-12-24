package com.kjk.orbit.overlay

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager

/**
 * A small stop tab on the left edge of the screen, shown only while Orbive is carrying out a task
 * (or auto-scrolling). Tapping it cancels the task. It is the only part of the overlay that can be
 * touched, it is tiny and sits on the screen edge so it does not cover what the cursor works on.
 */
/** True while a background loop (auto scroll) wants the chip even though no task is running. */
object StopChipState { @Volatile var keep = false }

object StopChip {
    private val main = Handler(Looper.getMainLooper())
    private var view: View? = null
    private var wm: WindowManager? = null

    fun show(context: Context) = main.post {
        val app = context.applicationContext
        if (view != null || !Settings.canDrawOverlays(app)) return@post
        val w = app.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val d = app.resources.displayMetrics.density
        val v = ChipView(app)
        val lp = WindowManager.LayoutParams(
            (30 * d).toInt(), (64 * d).toInt(),
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            y = (app.resources.displayMetrics.heightPixels * 0.12f).toInt()
        }
        v.contentDescription = "Stop Orbive"
        runCatching { w.addView(v, lp); view = v; wm = w }
        main.postDelayed(watch, 4000)
    }

    // If the app was quit while a task was running, nothing would ever hide the chip: remove it when the app stops answering.
    private val watch = object : Runnable {
        override fun run() {
            if (view == null) return
            if (System.currentTimeMillis() - OverlayBus.lastBeat > 10000) { view?.let { runCatching { wm?.removeView(it) } }; view = null; StopChipState.keep = false }
            else main.postDelayed(this, 4000)
        }
    }

    fun hide() = main.post {
        view?.let { runCatching { wm?.removeView(it) } }
        view = null
    }

    private class ChipView(context: Context) : View(context) {
        private val d = resources.displayMetrics.density
        private val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(200, 24, 24, 24) }
        private val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 1f * d; color = Color.argb(160, 255, 255, 255) }
        private val sq = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(255, 90, 90) }

        override fun onDraw(c: Canvas) {
            val r = RectF(-20 * d, 0f, width.toFloat(), height.toFloat())
            c.drawRoundRect(r, 16 * d, 16 * d, bg)
            c.drawRoundRect(r, 16 * d, 16 * d, edge)
            val s = 10 * d
            c.drawRect(width / 2f - s / 2 + 2 * d, height / 2f - s / 2, width / 2f + s / 2 + 2 * d, height / 2f + s / 2, sq)
        }

        override fun onTouchEvent(e: MotionEvent): Boolean {
            if (e.actionMasked == MotionEvent.ACTION_UP) {
                OverlayBus.actions.add("stop")
                hide()
            }
            return true
        }
    }
}
