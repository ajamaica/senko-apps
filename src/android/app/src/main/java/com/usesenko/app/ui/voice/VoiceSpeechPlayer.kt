package com.usesenko.app.ui.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Splits spoken replies into quick first audio and bounded subsequent chunks under the 5,000-char limit. */
internal object VoiceSpeechChunks {
    const val FIRST_MAX_CHARS = 220
    const val NEXT_MAX_CHARS = 800
    private val CUT_ENDERS = setOf('。', '！', '？', '.', '!', '?', '；', ';')

    fun chunks(text: String): List<String> {
        var remaining = text.trim()
        if (remaining.isEmpty()) return emptyList()
        val result = mutableListOf<String>()
        while (remaining.isNotEmpty()) {
            val maxChars = if (result.isEmpty()) FIRST_MAX_CHARS else NEXT_MAX_CHARS
            if (remaining.length <= maxChars) {
                result.add(remaining)
                break
            }
            val cut = coherentCutIndex(remaining, maxChars)
            val head = remaining.substring(0, cut).trim()
            val tail = remaining.substring(cut).trim()
            if (head.isEmpty()) {
                result.add(remaining)
                break
            }
            result.add(head)
            remaining = tail
        }
        return result
    }

    private fun coherentCutIndex(text: String, maxChars: Int): Int {
        var afterParagraph: Int? = null
        var afterSentence: Int? = null
        val limit = minOf(maxChars, text.length)
        for (i in 0 until limit) {
            when (text[i]) {
                '\n' -> afterParagraph = i + 1
                in CUT_ENDERS -> afterSentence = i + 1
            }
        }
        return afterParagraph ?: afterSentence ?: limit
    }
}

/**
 * Plays synthesized Senko voice clips sequentially for the Voice workspace, prefetching the next
 * chunk only while the current clip plays so at most one backend speech request is in flight.
 */
internal class VoiceSpeechPlayer(
    private val appContext: Context? = null,
    private val playClip: (suspend (ByteArray) -> Unit)? = null,
) {
    private val lock = Any()
    private val audioManager: AudioManager? = appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private var epoch = 0L
    private var activeJob: Job? = null
    private var activePlayback: ClipPlayback? = null

    /**
     * Speaks [text] through [synthesize].
     * Returns unsaid text to fall back to device TTS on error, or null when finished or explicitly stopped.
     */
    suspend fun speak(text: String, synthesize: suspend (String) -> ByteArray): String? {
        val chunks = VoiceSpeechChunks.chunks(text)
        if (chunks.isEmpty()) return null
        val run = synchronized(lock) { ++epoch }
        val result = try {
            coroutineScope {
                val job = coroutineContext[Job]
                synchronized(lock) {
                    if (run != epoch) return@coroutineScope null
                    activeJob = job
                }
                var nextPrefetch: Deferred<Result<ByteArray>>? = null
                try {
                    for (index in chunks.indices) {
                        if (!owns(run)) return@coroutineScope null
                        val data = try {
                            val current = nextPrefetch
                            nextPrefetch = null
                            if (current != null) current.await().getOrThrow()
                            else withContext(Dispatchers.IO) { synthesize(chunks[index]) }
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (failure: Exception) {
                            if (!owns(run)) return@coroutineScope null
                            AppLogger.info("Voice", "Senko voice synthesis unavailable, falling back to device TTS: ${failure.javaClass.simpleName}")
                            return@coroutineScope chunks.drop(index).joinToString(" ")
                        }
                        if (!owns(run)) return@coroutineScope null
                        if (data.isEmpty()) {
                            return@coroutineScope chunks.drop(index).joinToString(" ")
                        }
                        if (index + 1 < chunks.size) {
                            val upcoming = chunks[index + 1]
                            nextPrefetch = async(Dispatchers.IO) {
                                try {
                                    Result.success(synthesize(upcoming))
                                } catch (cancelled: CancellationException) {
                                    throw cancelled
                                } catch (failure: Exception) {
                                    Result.failure(failure)
                                }
                            }
                        }
                        try {
                            play(data, run)
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (failure: Exception) {
                            nextPrefetch?.cancel()
                            if (!owns(run)) return@coroutineScope null
                            AppLogger.info("Voice", "Senko voice clip playback failed, falling back to device TTS: ${failure.javaClass.simpleName}")
                            return@coroutineScope chunks.drop(index).joinToString(" ")
                        }
                    }
                    null
                } finally {
                    nextPrefetch?.cancel()
                    synchronized(lock) {
                        if (activeJob === job) activeJob = null
                    }
                }
            }
        } catch (cancelled: CancellationException) {
            if (!currentCoroutineContext().isActive) throw cancelled
            null
        }
        return result
    }

    fun stop() {
        val job: Job?
        val playback: ClipPlayback?
        synchronized(lock) {
            epoch++
            job = activeJob
            activeJob = null
            playback = activePlayback
            activePlayback = null
        }
        playback?.finish(stop = true)
        job?.cancel()
    }

    private fun owns(run: Long): Boolean = synchronized(lock) { run == epoch }

    private suspend fun play(bytes: ByteArray, run: Long) {
        if (playClip != null) {
            playClip.invoke(bytes)
            return
        }
        val context = requireNotNull(appContext) { "VoiceSpeechPlayer requires a Context for MediaPlayer playback" }
        suspendCancellableCoroutine { continuation ->
            synchronized(lock) {
                if (run != epoch) {
                    if (continuation.isActive) continuation.resume(Unit)
                    return@synchronized
                }
                val file = reserveFile(context)
                try {
                    file.writeBytes(bytes)
                    val playback = ClipPlayback(MediaPlayer(), file, continuation)
                    activePlayback = playback
                    continuation.invokeOnCancellation { synchronized(lock) { playback.finish(stop = true) } }
                    playback.prepare()
                } catch (failure: Exception) {
                    activePlayback?.finish(stop = true)
                    file.delete()
                    if (continuation.isActive) continuation.resumeWithException(failure)
                }
            }
        }
    }

    private fun reserveFile(context: Context): File {
        val folder = context.cacheDir
        for (suffix in 0 until 10_000) {
            val name = if (suffix == 0) "voice_senko_tts.audio" else "voice_senko_tts-$suffix.audio"
            val file = File(folder, name)
            if (file.createNewFile()) return file
        }
        throw IOException("Cannot reserve a voice cache file")
    }

    private inner class ClipPlayback(
        val player: MediaPlayer,
        val file: File,
        val continuation: CancellableContinuation<Unit>,
    ) {
        private var finished = false
        private var focus: AudioFocusRequest? = null

        fun prepare() {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            player.setAudioAttributes(attributes)
            focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener { }
                .build()
            audioManager?.requestAudioFocus(focus!!)
            player.setDataSource(file.absolutePath)
            player.setOnCompletionListener { synchronized(lock) { finish(stop = false) } }
            player.setOnErrorListener { _, what, extra ->
                synchronized(lock) {
                    if (!finished) {
                        AppLogger.error("Voice", "MediaPlayer error what=$what extra=$extra")
                        finish(stop = true, error = IOException("MediaPlayer error ($what/$extra)"))
                    }
                }
                true
            }
            player.prepare()
            player.start()
        }

        fun finish(stop: Boolean, error: Throwable? = null) {
            if (finished) return
            finished = true
            if (activePlayback === this) activePlayback = null
            if (stop) runCatching { if (player.isPlaying) player.stop() }
            runCatching { player.release() }
            focus?.let { request -> runCatching { audioManager?.abandonAudioFocusRequest(request) } }
            file.delete()
            if (continuation.isActive) {
                if (error != null) continuation.resumeWithException(error) else continuation.resume(Unit)
            }
        }
    }
}
