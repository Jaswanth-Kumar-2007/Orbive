package com.kjk.orbit

import android.content.Intent
import com.kjk.orbit.bridge.BridgeImpl
import com.kjk.orbit.bridge.NativeBridge
import com.kjk.orbit.capture.ScreenCapture
import com.kjk.orbit.capture.ScreenCaptureService
import com.kjk.orbit.files.FilesModule
import com.kjk.orbit.overlay.OverlayModule
import com.kjk.orbit.reminders.ReminderReceiver
import com.kjk.orbit.overlay.OverlayService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private lateinit var overlay: OverlayModule
    private lateinit var files: FilesModule

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        overlay = OverlayModule(applicationContext)
        com.kjk.orbit.overlay.OverlayAutoStart.run(applicationContext)
        overlay.pendingVoice = intent?.getBooleanExtra(OverlayService.EXTRA_VOICE, false) == true
        files = FilesModule(applicationContext)
        overlay.pendingCommand = ReminderReceiver.commandFrom(this, intent)
        overlay.pendingLive = intent?.getBooleanExtra(com.kjk.orbit.tile.LiveTileService.EXTRA_LIVE, false) == true
        NativeBridge.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            BridgeImpl(
                this, overlay, files,
                { perms -> requestPermissions(perms.toTypedArray(), 4242) },
                { startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION), REQ_FOLDER) },
                { startActivityForResult(ScreenCapture.consentIntent(this), REQ_CAPTURE) },
                { requestTile() },
            ),
        )
    }

    private fun requestTile() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        val sbm = getSystemService(android.app.StatusBarManager::class.java)
        sbm.requestAddTileService(
            android.content.ComponentName(this, com.kjk.orbit.tile.LiveTileService::class.java),
            "Live Agent",
            android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_tile_orbit),
            mainExecutor,
        ) { }
    }

    private fun sendBackIfAsked(i: Intent?) {
        // Started by the floating orb only to get the engine running: go straight back to the previous app.
        if (i?.getBooleanExtra(OverlayService.EXTRA_BACKGROUND, false) == true) {
            i.removeExtra(OverlayService.EXTRA_BACKGROUND)
            android.os.Handler(mainLooper).postDelayed({ moveTaskToBack(true) }, 1400)
        }
    }

    override fun onPostResume() {
        super.onPostResume()
        sendBackIfAsked(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Tapped the floating orb while the app was already running.
        if (intent.getBooleanExtra(OverlayService.EXTRA_VOICE, false)) overlay.pendingVoice = true
        ReminderReceiver.commandFrom(this, intent)?.let { overlay.pendingCommand = it }
        if (intent.getBooleanExtra(com.kjk.orbit.tile.LiveTileService.EXTRA_LIVE, false)) overlay.pendingLive = true
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_FOLDER && resultCode == RESULT_OK) data?.data?.let { files.saveRoot(it) }
        if (requestCode == REQ_CAPTURE && resultCode == RESULT_OK && data != null) {
            startForegroundService(
                Intent(this, ScreenCaptureService::class.java)
                    .putExtra(ScreenCaptureService.EXTRA_CODE, resultCode)
                    .putExtra(ScreenCaptureService.EXTRA_DATA, data),
            )
        }
    }

    companion object { private const val REQ_FOLDER = 4343
        private const val REQ_CAPTURE = 4344 }
}
