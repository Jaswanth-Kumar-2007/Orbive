package com.kjk.orbit.capture

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.HandlerThread
import android.util.Base64
import com.kjk.orbit.bridge.NativeResult
import java.io.ByteArrayOutputStream

/**
 * User-approved screen sharing for one Live session. Nothing is captured until
 * the user accepts Android's own consent dialog, a foreground notification and
 * the system sharing indicator stay visible, and [stop] ends it at once.
 * Frames are kept only as the single latest downscaled bitmap in memory.
 */
object ScreenCapture {
    private var projection: MediaProjection? = null
    private var reader: ImageReader? = null
    private var display: VirtualDisplay? = null
    private var thread: HandlerThread? = null
    @Volatile private var latest: Bitmap? = null
    @Volatile private var lastAt = 0L
    @Volatile var startedAt = 0L
        private set

    /** Set by the foreground service so that any end of sharing also removes its notification. */
    @Volatile var onEnded: (() -> Unit)? = null

    val active: Boolean get() = projection != null

    fun consentIntent(context: Context): Intent =
        (context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager).createScreenCaptureIntent()

    /** Must run after the foreground service (type mediaProjection) has started. */
    fun start(context: Context, resultCode: Int, data: Intent) {
        stop()
        val mpm = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val p = mpm.getMediaProjection(resultCode, data) ?: return
        p.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() { release() }
        }, Handler(context.mainLooper))
        val dm = context.resources.displayMetrics
        val scale = 0.75f
        val w = (dm.widthPixels * scale).toInt().coerceAtLeast(2)
        val h = (dm.heightPixels * scale).toInt().coerceAtLeast(2)
        val t = HandlerThread("orbit-capture").also { it.start() }
        val r = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        r.setOnImageAvailableListener({ rd ->
            val img = rd.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                val now = System.currentTimeMillis()
                if (now - lastAt < 250) return@setOnImageAvailableListener
                lastAt = now
                val pl = img.planes[0]
                val rowPad = pl.rowStride - pl.pixelStride * img.width
                val bmp = Bitmap.createBitmap(img.width + rowPad / pl.pixelStride, img.height, Bitmap.Config.ARGB_8888)
                bmp.copyPixelsFromBuffer(pl.buffer)
                val cropped = Bitmap.createBitmap(bmp, 0, 0, img.width, img.height)
                if (cropped !== bmp) bmp.recycle()
                latest?.recycle()
                latest = cropped
            } finally {
                img.close()
            }
        }, Handler(t.looper))
        display = p.createVirtualDisplay("orbit-live", w, h, dm.densityDpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, r.surface, null, null)
        projection = p; reader = r; thread = t
        startedAt = System.currentTimeMillis()
    }

    fun frame(maxSide: Int, quality: Int): NativeResult {
        if (!active) return NativeResult(ok = false, errorCode = "not_sharing", message = "Screen sharing is off. Start it in the Live Agent screen.", data = emptyMap())
        val b = latest ?: return NativeResult(ok = false, errorCode = "no_frame", message = "No frame yet. Try again in a moment.", data = emptyMap())
        val k = maxSide.toFloat() / maxOf(b.width, b.height)
        val s = if (k < 1f) Bitmap.createScaledBitmap(b, (b.width * k).toInt(), (b.height * k).toInt(), true) else b
        val out = ByteArrayOutputStream()
        s.compress(Bitmap.CompressFormat.JPEG, quality, out)
        val w = s.width; val h = s.height
        if (s !== b) s.recycle()
        return NativeResult(ok = true, data = mapOf("jpeg_b64" to Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP), "width" to "$w", "height" to "$h"))
    }

    fun stop() {
        val p = projection
        release()
        try { p?.stop() } catch (_: Throwable) {}
    }

    private fun release() {
        display?.release(); display = null
        reader?.close(); reader = null
        thread?.quitSafely(); thread = null
        latest?.recycle(); latest = null
        val had = projection != null
        projection = null
        startedAt = 0L
        if (had) onEnded?.invoke()
    }

    fun status(): NativeResult = NativeResult(ok = true, data = mapOf("sharing" to active.toString()))
}
