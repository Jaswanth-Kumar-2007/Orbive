package com.kjk.orbit.telecom

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * The AI call assistant's voice. It is spoken on the in-call (voice communication) audio path at full call volume
 * through the loudspeaker, so it is not muted during the call and the phone's microphone carries it to the caller.
 * Android gives apps no way to inject audio straight into a call, so this is the supported route.
 */
object CallVoice {
    private var tts: TextToSpeech? = null
    private var ready = false
    @Volatile var speaking = false
    private var pending: Triple<String, String, Float>? = null
    @Volatile var inCallPath = false
    private val female = mapOf("en" to listOf("ena", "enc", "eng", "iob", "tpf"), "hi" to listOf("hia", "hid", "hif"), "te" to listOf("tef", "tea", "ted"))

    private fun ensure(ctx: Context) {
        if (tts != null) return
        tts = TextToSpeech(ctx.applicationContext) { st ->
            ready = st == TextToSpeech.SUCCESS
            if (!ready) { speaking = false; pending = null }
            if (ready) {
                tts?.setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) { speaking = true }
                    override fun onDone(id: String?) { speaking = false }
                    @Deprecated("Deprecated in Java") override fun onError(id: String?) { speaking = false }
                    override fun onError(id: String?, code: Int) { speaking = false }
                })
                pending?.let { (t, l, r) -> pending = null; speakNow(t, l, r) }
            }
        }
    }

    /** A wired or USB headset (or audio adapter) is connected. Its jack can carry the assistant's voice into the call as a microphone. */
    fun headsetConnected(ctx: Context): Boolean {
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val types = setOf(AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE)
        return runCatching { am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in types } }.getOrDefault(false)
    }

    fun prepare(ctx: Context, on: Boolean) {
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        // With a headset or adapter plugged in, the call stays on it: no loudspeaker and no volume changes, so the cable carries the voice.
        if (on && headsetConnected(ctx)) { ensure(ctx); return }
        runCatching { am.isSpeakerphoneOn = on }
        if (on && android.os.Build.VERSION.SDK_INT >= 31) runCatching {
            am.availableCommunicationDevices.firstOrNull { it.type == android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }?.let { am.setCommunicationDevice(it) }
        } else if (!on && android.os.Build.VERSION.SDK_INT >= 31) runCatching { am.clearCommunicationDevice() }
        if (on) {
            ensure(ctx)
            for (st in STREAMS) runCatching {
                saved.putIfAbsent(st, am.getStreamVolume(st))
                am.setStreamVolume(st, am.getStreamMaxVolume(st), 0)
            }
        } else {
            stop()
            // Raised only for the assistant's call: put the user's own levels back.
            for ((st, v) in saved) runCatching { am.setStreamVolume(st, v, 0) }
            saved.clear()
            runCatching { tts?.shutdown() }
            tts = null
            ready = false
        }
    }

    private val STREAMS = listOf(AudioManager.STREAM_VOICE_CALL, AudioManager.STREAM_MUSIC)
    private val saved = java.util.concurrent.ConcurrentHashMap<Int, Int>()

    fun say(ctx: Context, text: String, lang: String, rate: Float, inCall: Boolean) {
        // Media volume can be muted, and some phones (vivo) refuse to let apps raise it: the voice would be silent.
        // The call stream always has some volume, so use that instead.
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        // On a headset or adapter, speak as ordinary media: it goes out through the jack, outside the call's echo canceller.
        inCallPath = !headsetConnected(ctx) && (inCall || am.getStreamVolume(AudioManager.STREAM_MUSIC) == 0 || am.isStreamMute(AudioManager.STREAM_MUSIC))
        ensure(ctx)
        speaking = true
        if (!ready) { pending = Triple(text, lang, rate); return }
        speakNow(text, lang, rate)
    }

    private fun speakNow(text: String, lang: String, rate: Float) {
        val t = tts ?: return
        val loc = Locale.forLanguageTag(lang)
        t.language = loc
        runCatching {
            val base = loc.language
            val mine = t.voices.filter { it.locale.toLanguageTag().equals(lang, true) }
            val pick = mine.firstOrNull { it.name.contains("female", true) }
                ?: female[base]?.firstNotNullOfOrNull { h -> mine.firstOrNull { it.name.lowercase().contains("-$h-") } }
            if (pick != null) t.voice = pick
        }
        t.setPitch(1.12f); t.setSpeechRate(rate)
        // Two routes to try, because phones differ: the in-call path, or ordinary media at full volume on the loudspeaker.
        t.setAudioAttributes(AudioAttributes.Builder()
            .setUsage(if (inCallPath) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        val p = Bundle().apply { putInt(TextToSpeech.Engine.KEY_PARAM_STREAM, if (inCallPath) AudioManager.STREAM_VOICE_CALL else AudioManager.STREAM_MUSIC); putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1f) }
        if (t.speak(text.take(800), TextToSpeech.QUEUE_FLUSH, p, "call") != TextToSpeech.SUCCESS) speaking = false
    }

    /** What Android reports for the call audio right now (no call content, only routing facts). */
    fun info(ctx: Context): String {
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val mode = when (am.mode) { AudioManager.MODE_IN_CALL -> "in_call"; AudioManager.MODE_IN_COMMUNICATION -> "in_communication"; AudioManager.MODE_RINGTONE -> "ringtone"; else -> "normal" }
        val dev = if (android.os.Build.VERSION.SDK_INT >= 31) am.communicationDevice?.type?.toString() ?: "none" else "n/a"
        return "mode=$mode speaker=${am.isSpeakerphoneOn} commDevice=$dev micMuted=${am.isMicrophoneMute} voicePath=${if (inCallPath || am.getStreamVolume(AudioManager.STREAM_MUSIC) == 0) "call" else "media"} mediaVol=${am.getStreamVolume(AudioManager.STREAM_MUSIC)} callVol=${am.getStreamVolume(AudioManager.STREAM_VOICE_CALL)}/${am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)}"
    }

    fun stop() { speaking = false; runCatching { tts?.stop() } }
}
