package com.kjk.orbit.media

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.session.MediaSessionManager
import android.net.Uri
import android.view.KeyEvent
import com.kjk.orbit.bridge.NativeResult
import com.kjk.orbit.notifications.OrbitNotificationListener

/** Media keys, Spotify search link, Maps links. All through public intents / platform APIs. */
class MediaModule(private val context: Context) {
    fun key(action: String): NativeResult {
        val code = when (action) {
            "play_pause" -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            "play" -> KeyEvent.KEYCODE_MEDIA_PLAY
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> return NativeResult(ok = false, errorCode = "invalid_action", message = "Unknown media action.", data = emptyMap())
        }
        val am = context.getSystemService(AudioManager::class.java)
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        return NativeResult(ok = true, data = mapOf("sent" to action))
    }

    /** Needs Notification access (the listener is what Android lets read media sessions). */
    fun nowPlaying(): NativeResult {
        return try {
            val msm = context.getSystemService(MediaSessionManager::class.java)
            val s = msm.getActiveSessions(ComponentName(context, OrbitNotificationListener::class.java)).firstOrNull()
                ?: return NativeResult(ok = true, data = mapOf("playing" to "false"))
            val md = s.metadata
            NativeResult(ok = true, data = mapOf(
                "playing" to ((s.playbackState?.state == android.media.session.PlaybackState.STATE_PLAYING).toString()),
                "title" to (md?.getString(android.media.MediaMetadata.METADATA_KEY_TITLE) ?: ""),
                "artist" to (md?.getString(android.media.MediaMetadata.METADATA_KEY_ARTIST) ?: ""),
                "app" to s.packageName,
            ))
        } catch (e: SecurityException) {
            NativeResult(ok = false, errorCode = "notification_access_disabled", message = "Turn on Notification access to see what is playing.", data = emptyMap())
        }
    }

    fun spotifySearch(query: String): NativeResult {
        val i = Intent(Intent.ACTION_VIEW, Uri.parse("spotify:search:${Uri.encode(query)}")).setPackage("com.spotify.music").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(i); NativeResult(ok = true, data = mapOf("opened" to "spotify"))
        } catch (e: Exception) {
            NativeResult(ok = false, errorCode = "app_not_installed", message = "Spotify is not installed.", data = emptyMap())
        }
    }

    private fun view(uri: String, pkg: String?): NativeResult {
        val i = Intent(Intent.ACTION_VIEW, Uri.parse(uri)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            if (pkg != null) i.setPackage(pkg)
            context.startActivity(i); NativeResult(ok = true, data = emptyMap())
        } catch (e: Exception) {
            try {
                i.setPackage(null); context.startActivity(i); NativeResult(ok = true, data = mapOf("fallback" to "true"))
            } catch (e2: Exception) {
                NativeResult(ok = false, errorCode = "no_handler", message = "No app can open maps links.", data = emptyMap())
            }
        }
    }

    fun mapsSearch(query: String) = view("geo:0,0?q=${Uri.encode(query)}", "com.google.android.apps.maps")
    fun mapsDirections(dest: String, mode: String): NativeResult {
        val m = when (mode) { "walk" -> "w"; "bike" -> "b"; "transit" -> "r"; else -> "d" }
        return view("google.navigation:q=${Uri.encode(dest)}&mode=$m", "com.google.android.apps.maps")
    }
}
