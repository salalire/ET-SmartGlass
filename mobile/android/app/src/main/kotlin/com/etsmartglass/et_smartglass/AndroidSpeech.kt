package com.etsmartglass.et_smartglass

import android.app.Activity
import android.media.AudioAttributes
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/** Binds each Flutter completion to its Android utterance ID. */
internal class AndroidSpeech(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private data class Playback(
        val id: String,
        val text: String,
        val rate: Float,
        val pitch: Float,
        val result: MethodChannel.Result,
    )

    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "et_smartglass/android_speech")
    private var tts: TextToSpeech? = null
    private var ready = false
    private var closed = false
    private var active: Playback? = null
    private var sequence = 0L

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "speak" -> {
                val text = call.argument<String>("text")
                val rate = call.argument<Double>("rate")
                val pitch = call.argument<Double>("pitch")
                if (text.isNullOrBlank() || text.length > TextToSpeech.getMaxSpeechInputLength() ||
                    rate == null || rate !in 0.2..2.0 || pitch == null || pitch !in 0.5..2.0
                ) {
                    result.error("invalid_speech", "Invalid speech parameters.", null)
                    return
                }
                if (active != null) {
                    result.error("speech_busy", "An utterance is already in progress.", null)
                    return
                }
                val playback = Playback((++sequence).toString(), text, rate.toFloat(), pitch.toFloat(), result)
                active = playback
                if (ready) dispatch(playback) else initialize()
            }
            "stop" -> {
                val playback = active
                if (ready && tts?.stop() != TextToSpeech.SUCCESS) {
                    result.error("stop_failed", "Android did not confirm the stop.", null)
                    return
                }
                if (playback != null) complete(playback.id)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun initialize() {
        if (tts != null) return
        tts = TextToSpeech(activity) { status ->
            // Post even on the main thread so the TextToSpeech constructor has returned.
            main.post {
                if (closed) return@post
                val engine = tts ?: return@post
                if (status != TextToSpeech.SUCCESS || !configure(engine)) {
                    engine.shutdown()
                    tts = null
                    active?.let { complete(it.id, "No installed offline speech voice is available.") }
                    return@post
                }
                ready = true
                active?.let(::dispatch)
            }
        }
    }

    private fun configure(engine: TextToSpeech): Boolean {
        val localVoices = engine.voices.orEmpty().filter {
            !it.isNetworkConnectionRequired &&
                !it.features.orEmpty().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)
        }
        val preferred = Locale.getDefault()
        val voice = localVoices.firstOrNull { it.locale == preferred }
            ?: localVoices.firstOrNull { it.locale.language == preferred.language }
            ?: localVoices.firstOrNull { it.locale.language == Locale.ENGLISH.language }
            ?: return false
        if (engine.setVoice(voice) != TextToSpeech.SUCCESS) return false
        engine.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        return engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String) = Unit
            override fun onDone(utteranceId: String) = finishOnMain(utteranceId)
            override fun onStop(utteranceId: String, interrupted: Boolean) = finishOnMain(utteranceId)
            override fun onError(utteranceId: String) =
                finishOnMain(utteranceId, "Android speech playback failed.")
            override fun onError(utteranceId: String, errorCode: Int) = onError(utteranceId)
        }) == TextToSpeech.SUCCESS
    }

    private fun dispatch(playback: Playback) {
        val engine = tts ?: return
        if (engine.setSpeechRate(playback.rate) != TextToSpeech.SUCCESS ||
            engine.setPitch(playback.pitch) != TextToSpeech.SUCCESS ||
            engine.speak(playback.text, TextToSpeech.QUEUE_FLUSH, null, playback.id) != TextToSpeech.SUCCESS
        ) {
            complete(playback.id, "Android could not start speech playback.")
        }
    }

    private fun finishOnMain(id: String, error: String? = null) {
        activity.runOnUiThread { complete(id, error) }
    }

    private fun complete(id: String, error: String? = null) {
        val playback = active?.takeIf { it.id == id } ?: return
        active = null
        if (error == null) playback.result.success(null)
        else playback.result.error("playback_failed", error, null)
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        active?.let { complete(it.id) }
        tts?.shutdown()
        tts = null
        ready = false
    }
}
