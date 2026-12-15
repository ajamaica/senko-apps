package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

/** A terminal command cannot be restarted by a delayed main-thread task or callback. */
internal class SystemDictation(
    private val context: Context,
    private val language: String?,
    private val maximum: Int,
    private val seconds: Int,
) : RecognitionListener {
    private val main = Handler(Looper.getMainLooper())
    private val lifecycle = Any()
    private val completed = CountDownLatch(1)
    private var closed = false
    private var answer: SpeechCommandReply? = null
    private var recognizer: SpeechRecognizer? = null

    fun execute(): SpeechCommandReply {
        try {
            main.post(::begin)
            if (!completed.await(seconds.toLong(), TimeUnit.SECONDS))
                finish(SpeechCommandReply(1, "{\"error\": \"speech recognition timed out after ${seconds}s\"}"))
            return synchronized(lifecycle) { checkNotNull(answer) }
        } finally {
            val abandoned = synchronized(lifecycle) { (!closed).also { closed = true } }
            if (abandoned) releaseOnMain()
        }
    }

    private fun begin() {
        if (synchronized(lifecycle) { closed }) return
        val created = try {
            val local = Build.VERSION.SDK_INT >= 31
            (if (local) runCatching { SpeechRecognizer.createOnDeviceSpeechRecognizer(context) }.getOrNull() else null)
                ?: SpeechRecognizer.createSpeechRecognizer(context)
        } catch (error: Throwable) {
            finish(SpeechCommandReply.error("recognizer_creation_failed", "Could not create SpeechRecognizer: ${error.message}"))
            return
        }
        synchronized(lifecycle) {
            if (closed) {
                runCatching { created.destroy() }
                return
            }
            recognizer = created
            try {
                created.setRecognitionListener(this)
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, maximum)
                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                if (language != null) intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                created.startListening(intent)
            } catch (error: Throwable) {
                finish(SpeechCommandReply.error("recognizer_start_failed", "Could not start SpeechRecognizer: ${error.message}"))
            }
        }
    }

    private fun finish(value: SpeechCommandReply) {
        synchronized(lifecycle) {
            if (closed) return
            closed = true
            answer = value
        }
        releaseOnMain { completed.countDown() }
    }

    private fun releaseOnMain(after: () -> Unit = {}) {
        val task = Runnable {
            val previous = synchronized(lifecycle) { recognizer.also { recognizer = null } }
            try { previous?.let { runCatching { it.destroy() } } } finally { after() }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) task.run() else main.post(task)
    }

    override fun onResults(results: Bundle?) {
        if (synchronized(lifecycle) { closed }) return
        val candidates = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
        val confidence = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
        val value = JSONObject().put("text", candidates.firstOrNull().orEmpty())
        if (candidates.size > 1) {
            val alternatives = JSONArray()
            candidates.forEachIndexed { index, text ->
                val item = JSONObject().put("text", text)
                confidence?.getOrNull(index)?.let { item.put("confidence", String.format(Locale.getDefault(), "%.2f", it)) }
                alternatives.put(item)
            }
            value.put("alternatives", alternatives)
        }
        finish(SpeechCommandReply(0, value.toString(2)))
    }

    override fun onError(error: Int) {
        val detail = when (error) {
            SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Network timeout"
            SpeechRecognizer.ERROR_NETWORK -> "Network error"
            SpeechRecognizer.ERROR_AUDIO -> "Audio recording error"
            SpeechRecognizer.ERROR_SERVER -> "Server error"
            SpeechRecognizer.ERROR_CLIENT -> "Client error"
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech input detected"
            SpeechRecognizer.ERROR_NO_MATCH -> "No speech recognized"
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Recognizer busy"
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Insufficient permissions (RECORD_AUDIO required)"
            SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "Too many recognition requests — the system recognizer service is saturated (orphaned sessions?)"
            SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "Recognition service disconnected"
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "Language not supported by the recognizer (requested: ${language ?: "default"})"
            SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "Language not currently available — model may need downloading (requested: ${language ?: "default"})"
            else -> "Unknown error ($error)"
        }
        finish(SpeechCommandReply(1, JSONObject().put("error", detail).toString(2)))
    }

    override fun onReadyForSpeech(params: Bundle?) {}
    override fun onBeginningOfSpeech() {}
    override fun onRmsChanged(rmsdB: Float) {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onPartialResults(partialResults: Bundle?) {}
    override fun onEvent(eventType: Int, params: Bundle?) {}
}
