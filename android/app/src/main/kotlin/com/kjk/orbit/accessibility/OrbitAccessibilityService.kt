package com.kjk.orbit.accessibility

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent

/**
 * Holds the connection to the system. It deliberately ignores all events:
 * Orbive only acts when the user asks (see [AccessibilityModule]).
 */
class OrbitAccessibilityService : AccessibilityService() {
    override fun onServiceConnected() { super.onServiceConnected(); instance = this }
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (com.kjk.orbit.overlay.PrivacyMode.on(this)) return // privacy mode: ignore everything
        if (event?.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            AccessibilityModule.noteForeground((event.packageName ?: "").toString())
            return
        }
        // The user touched the screen while Orbive is running something: stop and hand control back.
        if (event?.eventType != AccessibilityEvent.TYPE_TOUCH_INTERACTION_START) return
        if (!com.kjk.orbit.overlay.OverlayBus.active || com.kjk.orbit.overlay.OverlayBus.paused) return
        if (System.currentTimeMillis() < AccessibilityModule.ownGestureUntil) return
        if ((rootInActiveWindow?.packageName ?: "").toString() == packageName) return // touching Orbive itself (approvals, Stop)
        com.kjk.orbit.overlay.OverlayBus.status = "You took over (paused)"
        com.kjk.orbit.overlay.OverlayBus.actions.add("pause")
    }
    override fun onInterrupt() {}
    override fun onDestroy() { if (instance === this) instance = null; super.onDestroy() }

    companion object {
        @Volatile var instance: OrbitAccessibilityService? = null
    }
}
