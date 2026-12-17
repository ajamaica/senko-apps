package com.usesenko.app.speech

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import java.util.Locale

/** Platform recognizer adapter with optional microphone streaming on Android 13+. */
class SystemSpeechRecognitionEngine(private val appContext: Context) : SpeechRecognitionEngine {
    override val id = "system"
    override val displayName = "System recognizer"
    override val supportsPartialResults = true
    private val main = Handler(Looper.getMainLooper())
    private var degraded = false
    var preferOffline = false
    override val isAvailable: Boolean
        get() = !degraded && runCatching {
            SpeechRecognizer.isRecognitionAvailable(appContext) && appContext.packageManager.queryIntentServices(Intent(RecognitionService.SERVICE_INTERFACE), 0).isNotEmpty()
        }.getOrDefault(false)
    // The device language leads the fallback list, so a saved locale the system
    // cannot enumerate is still treated as supported.
    private var locales = (listOf(recognizerLanguageTag(Locale.getDefault())) +
        listOf("en-US", "zh-CN", "zh-TW", "ja-JP", "ko-KR", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "ru-RU", "ar-SA", "hi-IN", "id-ID", "th-TH", "vi-VN", "tr-TR"))
        .map(Locale::forLanguageTag).filter { it.language.isNotEmpty() }.distinct()
    override val supportedLocales: List<Locale> get() = locales
    private var localesFetched = false
    @Volatile private var session: Capture? = null

    fun fetchSupportedLocales(onResult: (List<Locale>) -> Unit) {
        if (localesFetched) { onResult(locales); return }
        var delivered = false
        fun deliver(tags: List<String>?) {
            if (delivered) return
            delivered = true
            localesFetched = true
            val found = tags.orEmpty().map(Locale::forLanguageTag).filter { it.language.isNotEmpty() }.distinct()
            if (found.isNotEmpty()) locales = found
            onResult(locales)
        }
        try {
            appContext.sendOrderedBroadcast(Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS), null,
                object : BroadcastReceiver() {
                    override fun onReceive(context: Context, intent: Intent) {
                        deliver(getResultExtras(true)?.getStringArrayList(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES))
                    }
                }, main, 0, null, null)
        } catch (_: Exception) { deliver(null) }
        main.postDelayed({ deliver(null) }, 2500L)
    }

    /** Recognizers reject script subtags such as zh-Hans-CN, so send language and region only. */
    private fun recognizerLanguageTag(locale: Locale): String {
        val language = locale.language
        var region = locale.country
        if (region.isNullOrEmpty() && language == "zh") region = if (locale.script == "Hant") "TW" else "CN"
        return if (region.isNullOrEmpty()) language else "$language-$region"
    }

    override fun markDegraded() { degraded = true }
    override fun clearDegraded() { degraded = false }

    override fun start(locale: Locale, listener: SpeechRecognitionEngine.Listener) {
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            listener.onError(RecognitionError.PERMISSION_DENIED, "RECORD_AUDIO not granted")
            return
        }
        session?.takeUnless { it.finished }?.let { previous ->
            previous.finished = true
            previous.closeMicrophone()
            main.post { previous.cancelAndClose() }
        }
        val capture = Capture(locale, listener)
        session = capture
        capture.openMicrophone()
        capture.queueRecognizer()
    }

    fun setBackgrounded(backgrounded: Boolean) { session?.detector?.isBackgrounded = backgrounded }
    override fun stop() { session?.let(::requestStop) ?: main.post {} }
    private fun requestStop(capture: Capture) {
        capture.stopping = true
        main.post {
            if (capture.live()) {
                capture.closeMicrophone()
                runCatching { capture.recognizer?.stopListening() }
            }
        }
    }
    override fun cancel() {
        val capture = session
        capture?.finished = true
        main.post { capture?.cancelAndClose() }
    }

    private inner class Capture(val locale: Locale, val listener: SpeechRecognitionEngine.Listener) {
        var recognizer: SpeechRecognizer? = null
        var detector: VoiceActivityDetector? = null
        private var pipeRead: ParcelFileDescriptor? = null
        private var output: ParcelFileDescriptor.AutoCloseOutputStream? = null
        var stopping = false
        @Volatile var finished = false
        fun live() = !finished && session === this
        fun cancelAndClose() {
            runCatching { recognizer?.cancel() }
            close()
        }
        private var offlineRetried = false
        private var device = false
        private var committed = ""
        private var partial = ""

        private fun joined(first: String, second: String): String = when {
            first.isEmpty() -> second
            second.isEmpty() -> first
            else -> "$first $second"
        }
        private fun transcript() = joined(committed, partial)
        private fun append(text: String) {
            if (text.isNotEmpty()) committed = joined(committed, text)
            partial = ""
        }
        private fun closePipe() {
            runCatching { output?.close() }; output = null
            runCatching { pipeRead?.close() }; pipeRead = null
        }
        private fun openPipe() {
            val pipe = ParcelFileDescriptor.createPipe()
            pipeRead = pipe[0]
            output = ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])
        }
        fun openMicrophone() {
            if (Build.VERSION.SDK_INT < 33) return
            try {
                openPipe()
                val vad = VoiceActivityDetector(appContext, object : VoiceActivityListener {
                    override val delivery get() = listener.delivery
                    override fun onVoiceStart() = Unit
                    override fun onVoiceEnd(wav: ByteArray, reason: SegmentEndReason, spokenSeconds: Float) {
                        if (live() && reason == SegmentEndReason.SILENCE_DETECTED) main.post { silenceClosed(spokenSeconds) }
                    }
                    override fun onLevel(level: Float) { if (live()) listener.onRmsDb(level * 12f) }
                    override fun onCaptureError(message: String) { if (live()) closeDetector() }
                    override fun onSessionLimit(limit: SessionLimit) { if (live()) requestStop(this@Capture) }
                })
                vad.rawAudioSink = { bytes, length -> if (live()) runCatching { output?.write(bytes, 0, length) }; Unit }
                if (vad.start() == null) detector = vad else closePipe()
            } catch (_: Exception) { closePipe() }
        }
        private var heldSeconds = 0f
        private var holdFlush: Runnable? = null
        private fun dropHold() { holdFlush?.let(main::removeCallbacks); holdFlush = null }
        /** A short burst keeps the session open so stop-start speech can add to it. */
        private fun silenceClosed(spokenSeconds: Float) {
            if (!live() || stopping) return
            dropHold()
            heldSeconds += spokenSeconds
            if (heldSeconds >= (if (SpeechRecognitionManager.conversationalCapture) 0.2f else MIN_SEGMENT_SECONDS)) {
                requestStop(this)
                return
            }
            val flush = Runnable {
                holdFlush = null
                if (!live() || stopping) return@Runnable
                if (heldSeconds <= TOO_SHORT_FLOOR_SECONDS) { requestStop(this); return@Runnable }
                finished = true
                cancelAndClose()
                listener.onError(RecognitionError.NO_MATCH, LocaleWrap.wrap(appContext).getString(R.string.speech_error_too_short_tap))
            }
            holdFlush = flush
            main.postDelayed(flush, HOLD_FLUSH_MS)
        }
        private fun closeDetector() {
            detector?.let { vad ->
                vad.rawAudioSink = null
                runCatching { vad.stop() }
            }
            detector = null
        }
        fun closeMicrophone() { dropHold(); closeDetector(); closePipe() }
        private fun destroyRecognizer() { runCatching { recognizer?.destroy() }; recognizer = null }
        fun close() { destroyRecognizer(); closeMicrophone() }

        private fun intent(): Intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, recognizerLanguageTag(locale))
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, appContext.packageName)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 15000)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 15000)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 1500)
            if (preferOffline) putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            if (Build.VERSION.SDK_INT >= 33) pipeRead?.let {
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, it)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, VoiceActivityDetector.SAMPLE_RATE)
                putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
            }
        }
        fun queueRecognizer(forceRegular: Boolean = false) {
            main.post {
                if (!live()) return@post
                try {
                    device = !forceRegular && preferOffline && !offlineRetried && Build.VERSION.SDK_INT >= 31
                    val engine = if (device && Build.VERSION.SDK_INT >= 31) {
                        try { SpeechRecognizer.createOnDeviceSpeechRecognizer(appContext) }
                        catch (_: Exception) { SpeechRecognizer.createSpeechRecognizer(appContext) }
                    } else SpeechRecognizer.createSpeechRecognizer(appContext)
                    recognizer = engine
                    engine.setRecognitionListener(callbacks())
                    engine.startListening(intent())
                } catch (failure: Exception) {
                    degraded = true
                    close()
                    if (!finished) { finished = true; listener.onError(RecognitionError.UNKNOWN, failure.message) }
                }
            }
        }
        private fun cycle(text: String) {
            append(text)
            destroyRecognizer()
            closePipe()
            try { openPipe() } catch (_: Exception) { closeMicrophone() }
            queueRecognizer(forceRegular = true)
        }
        private fun finish(text: String) {
            if (!live()) return
            finished = true
            close()
            listener.onFinal(text)
        }
        private fun callbacks() = object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) { if (live()) listener.onReadyForSpeech() }
            override fun onBeginningOfSpeech() = Unit
            override fun onRmsChanged(rmsdB: Float) { if (live()) listener.onRmsDb(rmsdB) }
            override fun onBufferReceived(buffer: ByteArray?) = Unit
            override fun onEndOfSpeech() = Unit
            override fun onEvent(eventType: Int, params: Bundle?) = Unit
            private fun first(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            override fun onPartialResults(partialResults: Bundle?) {
                if (!live()) return
                val next = first(partialResults)
                if (next.isEmpty()) return
                if (partial.isNotEmpty() && next.length * 2 < partial.length && !partial.startsWith(next)) append(partial)
                partial = next
                listener.onPartial(listOf(committed, partial).filter { it.isNotBlank() }.joinToString(" "))
            }
            override fun onSegmentResults(segmentResults: Bundle) { if (live()) append(first(segmentResults)) }
            override fun onEndOfSegmentedSession() { finish(transcript()) }
            override fun onResults(results: Bundle?) {
                if (!live()) return
                val next = first(results)
                if (!stopping && detector != null && pipeRead != null) cycle(next.ifEmpty { partial })
                else finish(joined(committed, next.ifEmpty { partial }))
            }
            override fun onError(error: Int) {
                val (category, message) = describe(error)
                if (!live()) return
                if (error in listOf(3, 5, 9)) degraded = true
                if (!stopping && detector != null && pipeRead != null && error in listOf(6, 7)) {
                    cycle(partial)
                    return
                }
                if (device && !offlineRetried && error in listOf(11, 12)) {
                    offlineRetried = true
                    close()
                    queueRecognizer()
                    return
                }
                val text = transcript()
                if (text.isNotEmpty()) finish(text)
                else {
                    finished = true
                    close()
                    listener.onError(category, message)
                }
            }
        }
    }

    private fun describe(code: Int): Pair<RecognitionError, String> {
        val context = LocaleWrap.wrap(appContext)
        val (category, resource) = when (code) {
            1 -> RecognitionError.NETWORK to R.string.speech_error_network_timeout
            2 -> RecognitionError.NETWORK to R.string.speech_error_network
            3 -> RecognitionError.AUDIO_ERROR to R.string.speech_error_audio
            4 -> RecognitionError.NETWORK to R.string.speech_error_server
            5 -> RecognitionError.OEM_NO_SERVICE to R.string.speech_error_client
            6 -> RecognitionError.NO_MATCH to R.string.speech_error_speech_timeout
            7 -> RecognitionError.NO_MATCH to R.string.speech_error_no_match
            8 -> RecognitionError.RECOGNIZER_BUSY to R.string.speech_error_busy
            9 -> return RecognitionError.PERMISSION_DENIED to "RECORD_AUDIO required"
            11 -> RecognitionError.LANGUAGE_UNSUPPORTED to R.string.speech_error_language_not_supported
            12 -> RecognitionError.LANGUAGE_UNSUPPORTED to R.string.speech_error_language_unavailable
            else -> return RecognitionError.UNKNOWN to context.getString(R.string.speech_error_unknown_code, code)
        }
        return category to context.getString(resource)
    }

    private companion object {
        const val MIN_SEGMENT_SECONDS = 2.0f
        const val TOO_SHORT_FLOOR_SECONDS = 0.3f
        const val HOLD_FLUSH_MS = 5_000L
    }
}
