package com.usesenko.app.ui.components

import android.content.Context
import android.media.MediaPlayer
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.Locale
import kotlinx.coroutines.*

internal object ModelProbeAudio {
    /** The owner scope closes the engine/file after success, failure or timeout. */
    suspend fun synthesize(context: Context, text: String): ByteArray? = withContext(Dispatchers.Main.immediate) {
        val file = try { File.createTempFile("senko-probe-", ".wav", context.cacheDir) }
            catch (error: Exception) { warnProbeAudio("Speech clip file failed: ${error.javaClass.simpleName}"); return@withContext null }
        var engine: TextToSpeech? = null
        try {
            withTimeoutOrNull(15_000) {
                val ready = CompletableDeferred<Int>()
                engine = TextToSpeech(context.applicationContext) { ready.complete(it) }
                if (ready.await() != TextToSpeech.SUCCESS) return@withTimeoutOrNull null
                val tts = engine ?: return@withTimeoutOrNull null
                tts.language = Locale.US
                val completion = CompletableDeferred<Boolean>()
                val id = file.name
                tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) = Unit
                    override fun onDone(utteranceId: String?) { if (utteranceId == id) completion.complete(true) }
                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) { if (utteranceId == id) completion.complete(false) }
                    override fun onError(utteranceId: String?, errorCode: Int) { if (utteranceId == id) completion.complete(false) }
                })
                if (tts.synthesizeToFile(text, Bundle(), file, id) != TextToSpeech.SUCCESS) return@withTimeoutOrNull null
                if (completion.await()) withContext(Dispatchers.IO) { file.readBytes() } else null
            }
        } catch (cancelled: CancellationException) { throw cancelled }
          catch (error: Exception) { warnProbeAudio("Speech clip failed: ${error.javaClass.simpleName}"); null }
        finally { engine?.shutdown(); file.delete() }
    }
}

private fun warnProbeAudio(message: String) = AppLogger.warning("QuickTest", message)

internal class ProbePlayback(
    context: Context,
    data: ByteArray,
    private val newPlayer: () -> MediaPlayer = ::MediaPlayer,
    private val warn: (String) -> Unit = ::warnProbeAudio,
) : AutoCloseable {
    private val file = File.createTempFile("senko-probe-play-", ".bin", context.cacheDir)
    private var player: MediaPlayer? = null
    init {
        try { file.writeBytes(data) } catch (error: Exception) { file.delete(); throw error }
    }
    fun play(completed: () -> Unit): Boolean {
        player?.release()
        val next = newPlayer()
        player = next
        return try {
            next.setDataSource(file.absolutePath)
            next.setOnCompletionListener { completed() }
            next.setOnErrorListener { _, what, extra ->
                warn("Audio reply stopped: error $what/$extra")
                completed()
                true
            }
            next.prepare(); next.start(); true
        } catch (error: Exception) {
            warn("Audio reply can't play: ${error.javaClass.simpleName}")
            next.release(); player = null; false
        }
    }
    override fun close() { player?.release(); player = null; file.delete() }
}
