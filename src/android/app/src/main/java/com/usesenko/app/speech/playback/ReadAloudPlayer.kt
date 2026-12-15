package com.usesenko.app.speech

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.widget.Toast
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.voice.VoiceOutputRequest
import com.usesenko.app.provider.voice.VoiceProviderFactory
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume

/** Serial speech playback. Each run owns its synthesis result, media and cache file. */
class ReadAloudPlayer(context: Context, private val sessionId: String? = null) {
    private val appContext = context.applicationContext
    private val lock = Any()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val tts = TextToSpeechManager()
    private val speaking = MutableStateFlow(false)
    val isSpeaking: StateFlow<Boolean> = speaking.asStateFlow()
    private val pending = ArrayDeque<String>()
    private val buffer = StringBuilder()
    private var epoch = 0L
    private var closed = false
    private var capturing = false
    private var worker: Job? = null
    private var media: Playback? = null
    private var unavailableShown = false
    // Set once the system engine accepted an utterance but never reported it finished.
    private var completionUnreported = false
    private val audioManager: AudioManager?

    init {
        tts.init(appContext)
        VoiceOutputState.init(appContext)
        VoiceOutputState.registerPlayer(this)
        audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    }

    fun appendText(chunk: String): Unit = synchronized(lock) {
        if (closed || !VoiceOutputState.canPlay) return@synchronized
        buffer.append(chunk)
        SpeechSentenceSplitter.extractCompleteSentences(buffer).forEach(::enqueue)
    }

    fun flush(): Unit = synchronized(lock) {
        if (closed || !VoiceOutputState.canPlay) return@synchronized
        SpeechSentenceSplitter.extractCompleteSentences(buffer, streaming = false).forEach(::enqueue)
        val tail = buffer.toString()
        buffer.clear()
        enqueue(tail)
    }

    fun speak(text: String): Unit = synchronized(lock) {
        if (closed) return@synchronized
        stop()
        enqueue(text)
    }

    fun speakQueued(text: String): Unit = synchronized(lock) {
        if (!closed) enqueue(text)
    }

    private fun enqueue(raw: String) {
        if (!VoiceOutputState.canPlay) return
        val text = VoiceTextSanitizer.sanitize(raw, VoiceTextSanitizer.LinkPhrases(
            linkToHost = appContext.getString(R.string.voice_link_to_host)))
        if (text.isBlank()) return
        val recognition = SpeechRecognitionManager.state.value
        if (!capturing && (recognition == RecognitionState.STARTING || recognition == RecognitionState.RECORDING)) {
            AppLogger.info("ReadAloud", "enqueue dropped — mic capturing (state=$recognition)")
            return
        }
        pending.addLast(text)
        if (!capturing) {
            showSpeaking(true)
            pump()
        }
    }

    private fun pump() {
        if (closed || capturing || worker?.isActive == true || pending.isEmpty()) return
        val run = epoch
        worker = scope.launch {
            try {
                while (true) {
                    val text = synchronized(lock) {
                        if (!owns(run) || pending.isEmpty()) null else pending.removeFirst()
                    } ?: break
                    try {
                        utter(text, run)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (failure: Exception) {
                        AppLogger.error("ReadAloud", "utterance failed: ${failure.javaClass.simpleName}")
                    }
                }
            } finally {
                synchronized(lock) {
                    if (run == epoch) {
                        worker = null
                        showSpeaking(false)
                        showSynthesizing(false)
                    }
                }
            }
        }
    }

    private fun owns(run: Long): Boolean = !closed && !capturing && run == epoch
    private fun requireRun(run: Long) {
        if (!owns(run)) throw CancellationException("Playback retired")
    }
    private fun showSpeaking(value: Boolean) {
        speaking.value = value
        if (VoiceOutputState.isActivePlayer(this)) VoiceOutputState.isSpeaking.value = value
    }
    private fun showSynthesizing(value: Boolean) {
        if (VoiceOutputState.isActivePlayer(this)) VoiceOutputState.isSynthesizing.value = value
    }
    private fun showLabel(value: String?) {
        if (VoiceOutputState.isActivePlayer(this)) VoiceOutputState.activeModelLabel.value = value
    }

    fun suspendForCapture(): Unit = synchronized(lock) {
        if (closed || capturing) return@synchronized
        capturing = true
        retire()
        AppLogger.info("ReadAloud", "suspended for mic capture — held ${pending.size} utterance(s)")
    }

    fun resumeAfterCapture(): Unit = synchronized(lock) {
        if (closed || !capturing) return@synchronized
        capturing = false
        if (pending.isNotEmpty()) {
            AppLogger.info("ReadAloud", "resumed after mic capture — re-queued ${pending.size} utterance(s)")
            showSpeaking(true)
            pump()
        }
    }

    fun stop(): Unit = synchronized(lock) {
        if (closed) return@synchronized
        pending.clear()
        buffer.clear()
        retire()
    }

    private fun retire() {
        epoch++
        val old = worker
        worker = null
        media?.finish(stop = true)
        old?.cancel()
        tts.stop()
        showSpeaking(false)
        showSynthesizing(false)
    }

    fun shutdown(): Unit = synchronized(lock) {
        if (closed) return@synchronized
        stop()
        closed = true
        scope.cancel()
        tts.shutdown()
        VoiceOutputState.unregisterPlayer(this)
    }

    private suspend fun utter(text: String, run: Long) {
        val app = appContext as? SenkoApp
        val selection = app?.providerRepository?.voiceOutputEntryForSession(sessionId)
        synchronized(lock) { requireRun(run) }
        if (selection != null && app != null) {
            val (instance, entry) = selection
            if (!app.subsystemsReady()) {
                AppLogger.error("ReadAloud", "provider TTS skipped: repository unavailable")
            } else {
                val provider = VoiceProviderFactory.make(instance, app.providerRepository.loadApiKey(instance.id))
                when {
                    provider == null -> AppLogger.error("ReadAloud", "provider TTS skipped: no voice adapter for ${instance.providerType}/${com.usesenko.app.util.SecretRedaction.address(instance.customBaseURL.orEmpty())}")
                    !provider.supportsVoiceOutput -> AppLogger.error("ReadAloud", "provider TTS skipped: ${provider.javaClass.simpleName} does not support output")
                    else -> {
                        try {
                            synchronized(lock) { requireRun(run); showLabel(entry.model.displayName); showSynthesizing(true) }
                            val bytes = withContext(Dispatchers.IO) {
                                provider.synthesize(VoiceOutputRequest(input = text, model = entry.model.id, voice = entry.model.id))
                            }
                            synchronized(lock) { requireRun(run); showSynthesizing(false) }
                            if (bytes.isNotEmpty()) {
                                play(bytes, run)
                                return
                            }
                            AppLogger.error("ReadAloud", "provider TTS returned empty audio (model=${entry.model.id})")
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (failure: Exception) {
                            synchronized(lock) { requireRun(run) }
                            AppLogger.error("ReadAloud", "provider TTS failed (model=${entry.model.id} vendor=${instance.providerType}), falling back to system engine: ${failure.javaClass.simpleName}")
                        } finally {
                            synchronized(lock) { if (run == epoch) showSynthesizing(false) }
                        }
                    }
                }
            }
        }
        val ready = tts.awaitReady()
        synchronized(lock) {
            requireRun(run)
            if (!ready) {
                AppLogger.error("ReadAloud", "read-aloud produced NO audio: providerConfigured=${selection != null} systemEngine=${if (tts.initFailed) "init-failed" else "unavailable"}")
                if (!unavailableShown) {
                    unavailableShown = true
                    // style: exception (System alerts, menus and lists: a toast with no screen; the read-aloud player runs in the background on the application context)
                    Toast.makeText(appContext, R.string.read_aloud_unavailable, Toast.LENGTH_SHORT).show()
                }
                return
            }
            showLabel(VoiceOutputState.systemVoiceLabel.value)
            tts.speechRate = VoiceOutputState.speed.value
            tts.preferredVoiceName = VoiceOutputState.systemVoiceName.value
            tts.speak(text)
        }
        // Some engines never report completion. Wait a bounded time once, then
        // pace later sentences by length and let the engine keep speaking.
        if (completionUnreported) {
            val end = System.currentTimeMillis() + (text.length * 90L + 400L).coerceIn(600L, 30_000L)
            while (System.currentTimeMillis() < end) {
                delay(80)
                synchronized(lock) { requireRun(run) }
            }
            return
        }
        val budget = (text.length * 600L + 10_000L).coerceAtMost(180_000L)
        val deadline = System.currentTimeMillis() + budget
        while (tts.isSpeaking.value) {
            if (System.currentTimeMillis() > deadline) {
                AppLogger.error("ReadAloud", "system TTS completion never reported (len=${text.length}, waited ${budget}ms); moving on")
                completionUnreported = true
                return
            }
            delay(80)
            synchronized(lock) { requireRun(run) }
        }
    }

    private suspend fun play(bytes: ByteArray, run: Long): Unit = suspendCancellableCoroutine { continuation ->
        synchronized(lock) {
            requireRun(run)
            val file = reserveFile()
            try {
                file.writeBytes(bytes)
                val playback = Playback(MediaPlayer(), file, continuation)
                media = playback
                continuation.invokeOnCancellation { synchronized(lock) { playback.finish(stop = true) } }
                playback.prepare()
            } catch (failure: Exception) {
                AppLogger.error("ReadAloud", "MediaPlayer setup failed: ${failure.javaClass.simpleName}")
                media?.finish(stop = true)
                file.delete()
                if (continuation.isActive) continuation.resume(Unit)
            }
        }
    }

    private fun reserveFile(): File {
        val folder = appContext.cacheDir
        for (suffix in 0 until 10_000) {
            val name = if (suffix == 0) "readaloud_tts.audio" else "readaloud_tts-$suffix.audio"
            val file = File(folder, name)
            if (file.createNewFile()) return file
        }
        throw IOException("Cannot reserve a speech cache file")
    }

    private inner class Playback(val player: MediaPlayer, val file: File, val continuation: CancellableContinuation<Unit>) {
        private var finished = false
        private var focus: AudioFocusRequest? = null
        fun prepare() {
            val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
            player.setAudioAttributes(attributes)
            focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(attributes).setOnAudioFocusChangeListener { }.build()
            audioManager?.requestAudioFocus(focus!!)?.let { result ->
                if (result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                    AppLogger.info("ReadAloud", "audio focus not granted ($result) — playing anyway")
                }
            }
            player.setDataSource(file.absolutePath)
            player.setOnCompletionListener { synchronized(lock) { finish(stop = false) } }
            player.setOnErrorListener { _, what, extra ->
                synchronized(lock) {
                    if (!finished) {
                        AppLogger.error("ReadAloud", "MediaPlayer error what=$what extra=$extra")
                        finish(stop = true)
                    }
                }
                true
            }
            player.prepare()
            player.start()
            val rate = VoiceOutputState.speed.value
            if (rate != 1f) runCatching { player.playbackParams = player.playbackParams.setSpeed(rate) }
        }
        fun finish(stop: Boolean) {
            if (finished) return
            finished = true
            if (media === this) media = null
            if (stop) runCatching { if (player.isPlaying) player.stop() }
            runCatching { player.release() }
            focus?.let { request -> runCatching { audioManager?.abandonAudioFocusRequest(request) } }
            file.delete()
            if (continuation.isActive) continuation.resume(Unit)
        }
    }
}
