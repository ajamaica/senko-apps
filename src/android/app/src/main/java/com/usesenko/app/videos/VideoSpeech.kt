package com.usesenko.app.videos

import android.content.Context
import com.usesenko.app.R
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognitionPart
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal class VideoSpeech(private val context: Context) {
    private var recognizer: SpeechRecognizer? = null
    private var stop: (() -> Unit)? = null
    fun cancel() { stop?.invoke() }
    suspend fun transcribe(file: File, language: String, offset: Double, duration: Double): JSONArray = withContext(Dispatchers.Main.immediate) {
        if (Build.VERSION.SDK_INT < 33) videoFail(R.string.videos_err_speech_android)
        videoCheck(SpeechRecognizer.isOnDeviceRecognitionAvailable(context), R.string.videos_err_speech_unavailable)
        withTimeout(90000) {
            coroutineScope {
                val scope = this
                suspendCancellableCoroutine { continuation ->
                    val pipe = ParcelFileDescriptor.createPipe()
                    val reader = pipe[0]; val writer = pipe[1]
                    val speech = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                    recognizer = speech
                    var sending: Job? = null
                    var finished = false
                    val words = JSONArray()
                    fun cleanup() { sending?.cancel(); runCatching { reader.close() }; runCatching { writer.close() }; speech.destroy(); recognizer = null; stop = null }
                    fun complete(error: Exception? = null) {
                        if (finished) return
                        finished = true; cleanup()
                        if (!continuation.isActive) return
                        if (error != null) continuation.resumeWithException(error) else continuation.resume(words)
                    }
                    fun collect(results: Bundle?) {
                        if (results == null) return
                        val parts = if (Build.VERSION.SDK_INT >= 34) results.getParcelableArrayList(SpeechRecognizer.RECOGNITION_PARTS, RecognitionPart::class.java) else null
                        if (Build.VERSION.SDK_INT >= 34 && !parts.isNullOrEmpty()) {
                            parts.forEachIndexed { index, part ->
                                val start = (part.timestampMillis / 1000.0).coerceIn(0.0, duration)
                                val end = (parts.getOrNull(index + 1)?.timestampMillis?.div(1000.0) ?: duration).coerceIn(start, duration)
                                if (part.rawText.isNotBlank() && end > start) words.put(JSONObject().put("text", part.rawText).put("start", ((offset + start) * 254_016_000_000).toLong()).put("end", ((offset + end) * 254_016_000_000).toLong()).put("speaker", 0))
                            }
                        } else {
                            // Providers without word timing return a timed phrase,
                            // never invented per-word timestamps.
                            val text = results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                            if (text.isNotBlank()) words.put(JSONObject().put("text", text).put("start", (offset * 254_016_000_000).toLong()).put("end", ((offset + duration) * 254_016_000_000).toLong()).put("speaker", 0))
                        }
                    }
                    stop = { complete(CancellationException("Transcription cancelled.")) }
                    continuation.invokeOnCancellation { android.os.Handler(android.os.Looper.getMainLooper()).post { if (!finished) { finished = true; cleanup() } } }
                    speech.setRecognitionListener(object : RecognitionListener {
                        override fun onReadyForSpeech(params: Bundle?) {}
                        override fun onBeginningOfSpeech() {}
                        override fun onRmsChanged(rmsdB: Float) {}
                        override fun onBufferReceived(buffer: ByteArray?) {}
                        override fun onEndOfSpeech() {}
                        override fun onError(error: Int) { complete(IllegalStateException("On-device transcription failed ($error). Check the installed language and try a shorter range.")) }
                        override fun onResults(results: Bundle?) { if (words.length() == 0) collect(results); complete() }
                        override fun onPartialResults(partialResults: Bundle?) {}
                        override fun onEvent(eventType: Int, params: Bundle?) {}
                        override fun onSegmentResults(segmentResults: Bundle) { collect(segmentResults) }
                        override fun onEndOfSegmentedSession() { complete() }
                    })
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.forLanguageTag(language.replace('_', '-')).toLanguageTag())
                        putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, reader)
                        putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, 16000)
                        putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                        putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
                        if (Build.VERSION.SDK_INT >= 34) putExtra(RecognizerIntent.EXTRA_REQUEST_WORD_TIMING, true)
                    }
                    try {
                        speech.startListening(intent)
                        sending = scope.launch(Dispatchers.IO) {
                            try {
                                ParcelFileDescriptor.AutoCloseOutputStream(writer).use { output -> file.inputStream().use { input ->
                                    videoCheck(input.skip(44) == 44L, R.string.videos_err_speech_file)
                                    val buffer = ByteArray(8192)
                                    while (isActive) { val count = input.read(buffer); if (count < 0) break; output.write(buffer, 0, count) }
                                } }
                            } catch (error: Exception) { withContext(Dispatchers.Main.immediate) { complete(error) } }
                        }
                    } catch (error: Exception) { complete(error) }
                }
            }
        }
    }
}
