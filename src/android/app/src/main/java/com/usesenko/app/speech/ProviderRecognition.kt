package com.usesenko.app.speech

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.provider.voice.VoiceInputRequest
import com.usesenko.app.provider.voice.VoiceProvider
import com.usesenko.app.provider.voice.VoiceProviderException
import com.usesenko.app.provider.voice.VoiceProviderFactory
import java.io.IOException
import java.util.Locale
import kotlin.random.Random
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Every microphone and request belongs to one turn, including late SDK callbacks. */
class ProviderSpeechRecognitionEngine(context: Context) : SpeechRecognitionEngine {
    private val application = context.applicationContext
    private val state = Any()
    private var turn: Turn? = null
    @Volatile private var degraded = false
    @Volatile var useVad = true

    override val id = "provider"
    override val displayName = "Provider transcription"
    override val supportsPartialResults = false
    override val supportedLocales: List<Locale> = emptyList()
    override val isAvailable: Boolean
        get() = !degraded && repository()?.resolveVoiceInputEntry() != null

    override fun markDegraded() { degraded = true }
    override fun clearDegraded() { degraded = false }

    private fun repository(): ProviderRepository? =
        (application as? SenkoApp)?.takeIf { it.subsystemsReady() }?.providerRepository

    private fun message(resource: Int) = LocaleWrap.wrap(application).getString(resource)

    override fun start(locale: Locale, listener: SpeechRecognitionEngine.Listener) {
        val session: Turn?
        val busy: Boolean
        synchronized(state) {
            busy = turn != null
            val repository = repository()
            val candidates = repository?.resolveVoiceInputCandidates(Random.nextInt(Int.MAX_VALUE)).orEmpty()
            session = if (!busy && repository != null && candidates.isNotEmpty())
                Turn(locale, listener, repository, candidates, useVad).also { turn = it }
            else null
        }
        when {
            busy -> listener.onError(RecognitionError.RECOGNIZER_BUSY, "A capture is already in flight.")
            session == null -> listener.onError(RecognitionError.OEM_NO_SERVICE, message(R.string.speech_error_no_provider_model))
            else -> session.begin()
        }
    }

    fun setBackgrounded(backgrounded: Boolean) {
        val session = synchronized(state) { turn }
        session?.background(backgrounded)
    }

    override fun stop() { synchronized(state) { turn }?.finishCapture() }

    override fun cancel() {
        val session = synchronized(state) { turn?.also { turn = null } }
        session?.dispose()
    }

    private inner class Turn(
        val locale: Locale,
        val listener: SpeechRecognitionEngine.Listener,
        val repository: ProviderRepository,
        val candidates: List<Pair<ProviderInstance, ModelEntry>>,
        val vadMode: Boolean,
    ) : VoiceActivityListener {
        override val delivery get() = listener.delivery
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        private val microphone = Any()
        private var detector: VoiceActivityDetector? = null
        private val raw = if (vadMode) null else ProviderPcmCapture()
        private val segments = mutableListOf<ByteArray>()
        private var collecting = true
        private var hold: Job? = null
        private var holdRevision = 0L

        private fun current() = synchronized(state) { turn === this }
        private fun accepting() = synchronized(state) { turn === this && collecting }

        fun begin() {
            if (!vadMode) {
                scope.launch {
                    val result = raw!!.record(
                        delivery = delivery,
                        ready = { if (accepting()) listener.onReadyForSpeech() },
                        level = { if (accepting()) listener.onRmsDb(it) },
                    )
                    if (!current()) return@launch
                    synchronized(state) { collecting = false }
                    when (result) {
                        is ProviderPcmCapture.Result.Failure -> fail(RecognitionError.AUDIO_ERROR, result.message)
                        is ProviderPcmCapture.Result.Audio -> {
                            if (result.bytes.isEmpty()) fail(RecognitionError.NO_MATCH, message(R.string.speech_error_no_audio))
                            else transcribe(VoiceProvider.wrapPcm16InWav(result.bytes, 16000))
                        }
                    }
                }
                return
            }
            val error = synchronized(microphone) {
                if (!accepting()) return
                VoiceActivityDetector(application, this).also {
                    detector = it
                    it.maxSegmentSeconds = 300
                }.start()
            }
            if (error != null) fail(RecognitionError.AUDIO_ERROR, error)
            else if (accepting()) listener.onReadyForSpeech()
        }

        fun background(value: Boolean) {
            val target = synchronized(microphone) { detector }
            if (current()) target?.isBackgrounded = value
        }

        private fun closeMicrophone() {
            val previous = synchronized(microphone) { detector.also { detector = null } }
            previous?.stop()
            raw?.stop()
        }

        fun dispose() {
            synchronized(state) { collecting = false; holdRevision++; hold?.cancel(); hold = null }
            closeMicrophone()
            scope.cancel()
        }

        override fun onVoiceStart() {
            synchronized(state) {
                if (turn !== this || !collecting) return
                holdRevision++
                hold?.cancel()
                hold = null
            }
        }

        override fun onVoiceEnd(wavData: ByteArray, reason: SegmentEndReason, spokenSeconds: Float) {
            val finish = synchronized(state) {
                if (turn !== this || !collecting) return
                segments.add(wavData.copyOf())
                holdRevision++
                hold?.cancel()
                if (WavSegmentMerger.totalSeconds(segments) >= 2f) true
                else {
                    val revision = holdRevision
                    hold = scope.launch {
                        delay(5000)
                        finishCapture(revision)
                    }
                    false
                }
            }
            if (finish) finishCapture()
        }

        override fun onLevel(level: Float) { if (accepting()) listener.onRmsDb(level * 12f) }
        override fun onCaptureError(message: String) {
            complete(onlyWhileCollecting = true) { listener.onError(RecognitionError.AUDIO_ERROR, message) }
        }
        override fun onSessionLimit(limit: SessionLimit) { finishCapture() }

        fun finishCapture(expectedHold: Long? = null) {
            val audio: List<ByteArray>
            synchronized(state) {
                if (turn !== this || !collecting || (expectedHold != null && expectedHold != holdRevision)) return
                collecting = false
                holdRevision++
                hold?.cancel()
                hold = null
                audio = segments.toList()
                segments.clear()
            }
            closeMicrophone()
            if (!vadMode) return // The raw reader owns its buffer until read unwinds.
            scope.launch {
                if (!current()) return@launch
                val wav = WavSegmentMerger.merge(audio)
                if (wav == null) fail(RecognitionError.NO_MATCH, message(R.string.speech_error_no_audio))
                else if (WavSegmentMerger.totalSeconds(audio) < 2f)
                    fail(RecognitionError.NO_MATCH, message(R.string.speech_error_too_short_hold))
                else transcribe(wav)
            }
        }

        private suspend fun transcribe(wav: ByteArray) {
            var last: Exception? = null
            for ((instance, entry) in candidates) {
                if (!current()) return
                val text: String
                try {
                    val provider = VoiceProviderFactory.make(instance, repository.loadApiKey(instance.id)) ?: continue
                    text = provider.transcribe(VoiceInputRequest(
                        audioData = wav, model = entry.model.id, language = locale.toLanguageTag(), resolvedModel = entry.model,
                    )).text.trim()
                } catch (_: CancellationException) {
                    retire()?.invoke()
                    return
                } catch (error: Exception) {
                    last = error
                    continue
                }
                if (text.isEmpty()) fail(RecognitionError.NO_MATCH, message(R.string.speech_error_empty_transcription))
                else complete { listener.onFinal(text) }
                return
            }
            val kind = when (last) {
                is VoiceProviderException.Auth -> RecognitionError.PERMISSION_DENIED
                is IOException -> RecognitionError.NETWORK
                else -> RecognitionError.UNKNOWN
            }
            fail(kind, last?.message ?: message(R.string.speech_error_all_candidates_failed))
        }

        // Reserve completion under the state lock; native cleanup and user callbacks
        // stay outside it to avoid lock inversion with the VAD SDK's callback lock.
        private fun retire(onlyWhileCollecting: Boolean = false): (() -> Unit)? = synchronized(state) {
            if (turn !== this || (onlyWhileCollecting && !collecting)) null else {
                turn = null
                { dispose() }
            }
        }

        private fun complete(onlyWhileCollecting: Boolean = false, callback: () -> Unit) {
            val cleanup = retire(onlyWhileCollecting) ?: return
            cleanup()
            callback()
        }

        private fun fail(error: RecognitionError, detail: String) = complete { listener.onError(error, detail) }
    }
}
