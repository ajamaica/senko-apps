package com.usesenko.app.speech

import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import io.codeconcept.realtimecutvadlibrary.VADCallback
import io.codeconcept.realtimecutvadlibrary.VADWrapper

interface VoiceActivityListener {
    val delivery: VoiceDelivery? get() = null
    fun onVoiceStart()
    fun onVoiceEnd(wavData: ByteArray, reason: SegmentEndReason, spokenSeconds: Float)
    fun onLevel(level: Float)
    fun onCaptureError(message: String) {}
    fun onSessionLimit(limit: SessionLimit) {}
}

enum class SegmentEndReason { SILENCE_DETECTED, MAX_LENGTH_REACHED, MANUAL_FLUSH }
enum class SessionLimit { IDLE, BACKGROUNDED, MAX_DURATION }

/** A capture owns its native resources until its worker has completely unwound. */
class VoiceActivityDetector(context: Context, private val listener: VoiceActivityListener) {
    private val application = context.applicationContext
    private val lifecycle = Any()
    @Volatile private var capture: Capture? = null
    @Volatile var maxSegmentSeconds: Int = 59
    @Volatile var rawAudioSink: ((ByteArray, Int) -> Unit)? = null
    @Volatile private var background = false
    private var backgroundSince = 0L

    val isRunning: Boolean get() = capture != null
    val isSpeaking: Boolean get() = capture?.speaking == true
    var isBackgrounded: Boolean
        get() = background
        set(value) = synchronized(lifecycle) {
            background = value
            backgroundSince = if (value) System.currentTimeMillis() else 0L
        }

    fun start(): String? = synchronized(lifecycle) {
        if (capture != null) return null
        var detector: VADWrapper? = null
        try {
            detector = VADWrapper(application)
            detector.setVADModel(VADWrapper.SileroModelVersion.V5)
            detector.setVADSampleRate(VADWrapper.SampleRate.SAMPLERATE_48)
            detector.setVADThreshold(0.5f, 0.5f, 0.5f, 0.95f, 10,
                if (SpeechRecognitionManager.conversationalCapture) 47 else 156)
        } catch (error: Throwable) {
            detector?.let { runCatching { it.release() } }
            return "Voice detection unavailable: ${error.javaClass.simpleName}"
        }
        val session = Capture(detector)
        try {
            detector.setVADCallback(session)
        } catch (error: Throwable) {
            runCatching { detector.release() }
            return "Voice detection unavailable: ${error.javaClass.simpleName}"
        }
        val minimum: Int
        val recorder: AudioRecord
        try {
            minimum = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            if (minimum <= 0) {
                detector.release()
                return "AudioRecord unsupported buffer size."
            }
            recorder = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(8192, minimum * 4))
        } catch (error: SecurityException) {
            runCatching { detector.release() }
            return "AudioRecord init failed: ${error.message}"
        } catch (error: Throwable) {
            runCatching { detector.release() }
            return "AudioRecord init failed: ${error.message}"
        }
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            runCatching { recorder.release() }
            runCatching { detector.release() }
            return "AudioRecord not initialized."
        }
        session.recorder = recorder
        capture = session
        try {
            Thread({ session.run() }, "Senko microphone capture").start()
        } catch (error: Throwable) {
            capture = null
            session.closeResources()
            return "Microphone unavailable: ${error.message}"
        }
        null
    }

    fun stop() {
        val previous = synchronized(lifecycle) {
            capture?.also { it.speaking = false; capture = null }
        }
        // Stop unblocks a pending AudioRecord.read. The worker releases VAD only
        // after processAudio (including any reentrant listener) has returned.
        previous?.stopRecorder()
    }

    fun cancel() = stop()

    private inner class Capture(private val detector: VADWrapper) : VADCallback {
        lateinit var recorder: AudioRecord
        private val recorderAccess = Any()
        private var recorderStarted = false
        private var recorderStopped = false
        private var recorderReleased = false
        @Volatile var speaking = false
        private val beganAt = System.currentTimeMillis()
        private var idleSince = beganAt
        private var segmentSamples = 0L
        private var maximumReached = false
        private val signal = CaptureSignal()
        private val pcm = ShortArray(512)
        private val raw = ByteArray(1024)

        private fun isCurrent() = capture === this

        override fun onVoiceStart() = synchronized(lifecycle) {
            if (!isCurrent()) return
            speaking = true
            segmentSamples = 0
            maximumReached = false
            listener.onVoiceStart()
        }

        override fun onVoiceEnd(wavData: ByteArray?) = synchronized(lifecycle) {
            if (!isCurrent()) return
            speaking = false
            idleSince = System.currentTimeMillis()
            val reason = if (maximumReached) SegmentEndReason.MAX_LENGTH_REACHED else SegmentEndReason.SILENCE_DETECTED
            maximumReached = false
            segmentSamples = 0
            if (wavData != null && wavData.isNotEmpty()) {
                listener.onVoiceEnd(wavData, reason, (wavData.size - WAV_HEADER_BYTES).coerceAtLeast(0) / 32000f)
            }
        }

        override fun onVoiceDidContinue(pcmFloatData: ByteArray?) = Unit

        private fun end(notify: () -> Unit) = synchronized(lifecycle) {
            if (isCurrent()) {
                capture = null
                speaking = false
                notify()
            }
        }

        fun stopRecorder() = synchronized(recorderAccess) {
            if (recorderStarted && !recorderStopped) {
                recorderStopped = true
                runCatching { recorder.stop() }
            }
        }

        fun closeResources() {
            synchronized(recorderAccess) {
                stopRecorder()
                if (!recorderReleased) {
                    recorderReleased = true
                    runCatching { recorder.release() }
                }
            }
            runCatching { detector.release() }
        }

        fun run() {
            try {
                try {
                    synchronized(recorderAccess) {
                        if (!isCurrent()) return
                        recorder.startRecording()
                        recorderStarted = true
                    }
                } catch (error: Throwable) {
                    end { listener.onCaptureError("Microphone unavailable: ${error.message}") }
                    return
                }
                while (isCurrent()) {
                    val limit = synchronized(lifecycle) {
                        val now = System.currentTimeMillis()
                        when {
                            !speaking && now - idleSince >= IDLE_TIMEOUT_MS -> SessionLimit.IDLE
                            background && now - backgroundSince >= BACKGROUND_TIMEOUT_MS -> SessionLimit.BACKGROUNDED
                            now - beganAt >= MAX_TOTAL_RECORDING_MS -> SessionLimit.MAX_DURATION
                            else -> null
                        }
                    }
                    if (limit != null) {
                        end { listener.onSessionLimit(limit) }
                        break
                    }
                    val count = recorder.read(pcm, 0, pcm.size)
                    if (!isCurrent()) break
                    if (count <= 0) continue
                    for (index in 0 until count) {
                        raw[index * 2] = pcm[index].toByte()
                        raw[index * 2 + 1] = (pcm[index].toInt() shr 8).toByte()
                    }
                    runCatching { rawAudioSink?.invoke(raw, count * 2) }
                    listener.delivery?.samples(raw, count * 2, SAMPLE_RATE)
                    val frame = signal.process(pcm, count, speaking)
                    synchronized(lifecycle) { if (isCurrent()) listener.onLevel(signal.level) }
                    if (!isCurrent()) break
                    try {
                        detector.processAudio(frame)
                    } catch (error: Throwable) {
                        end { listener.onCaptureError("Voice detection failed") }
                        break
                    }
                    synchronized(lifecycle) {
                        if (isCurrent() && speaking) {
                            segmentSamples += count
                            if (segmentSamples >= maxSegmentSeconds.toLong() * SAMPLE_RATE) maximumReached = true
                        }
                    }
                }
            } catch (error: Throwable) {
                end { listener.onCaptureError("Microphone unavailable: ${error.message}") }
            } finally {
                synchronized(lifecycle) {
                    if (isCurrent()) { capture = null; speaking = false }
                }
                closeResources()
            }
        }
    }

    companion object {
        const val SAMPLE_RATE = 48000
        const val WAV_SAMPLE_RATE = 16000
        const val WAV_HEADER_BYTES = 44
        const val IDLE_TIMEOUT_MS = 30000L
        const val BACKGROUND_TIMEOUT_MS = 15000L
        const val MAX_TOTAL_RECORDING_MS = 300000L
    }
}
