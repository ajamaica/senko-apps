package com.usesenko.app.speech

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.ByteArrayOutputStream
import kotlin.math.log10
import kotlin.math.sqrt

/** Stop can unblock read; only the recording worker releases its recorder. */
internal class ProviderPcmCapture {
    sealed interface Result {
        class Audio(val bytes: ByteArray) : Result
        class Failure(val message: String) : Result
    }

    private val access = Any()
    @Volatile private var stopped = false
    private var recorder: AudioRecord? = null
    private var started = false
    private var stopAttempted = false

    fun stop() = synchronized(access) {
        stopped = true
        stopRecorder()
    }

    private fun stopRecorder() {
        if (started && !stopAttempted) {
            stopAttempted = true
            runCatching { recorder?.stop() }
        }
    }

    fun record(ready: () -> Unit, level: (Float) -> Unit, delivery: VoiceDelivery? = null): Result {
        val pcm = ByteArrayOutputStream()
        try {
            val audio: AudioRecord
            synchronized(access) {
                if (stopped) return Result.Audio(ByteArray(0))
                val minimum: Int
                try {
                    minimum = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                    if (minimum <= 0 || minimum > Int.MAX_VALUE / 4)
                        return Result.Failure("AudioRecord unsupported buffer size.")
                    audio = AudioRecord(MediaRecorder.AudioSource.MIC, 16000, AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT, minimum * 4)
                    recorder = audio
                } catch (error: SecurityException) {
                    return Result.Failure("AudioRecord init failed: ${error.message}")
                } catch (error: Exception) {
                    return Result.Failure("AudioRecord init failed: ${error.message}")
                }
                if (audio.state != AudioRecord.STATE_INITIALIZED) return Result.Failure("AudioRecord not initialized.")
                started = true // Even a partially failed start needs a stop attempt.
                audio.startRecording()
            }
            if (!stopped) ready()
            val buffer = ByteArray(4096)
            while (!stopped) {
                val count = audio.read(buffer, 0, buffer.size)
                if (stopped) break
                if (count < 0) return Result.Failure("AudioRecord read failed: $count")
                if (count == 0) continue
                pcm.write(buffer, 0, count)
                delivery?.samples(buffer, count, 16000)
                var energy = 0.0
                for (offset in 0 until count - 1 step 2) {
                    val sample = ((buffer[offset].toInt() and 255) or (buffer[offset + 1].toInt() shl 8)).toShort().toDouble() / 32768.0
                    energy += sample * sample
                }
                val rms = sqrt(energy / (count / 2).coerceAtLeast(1))
                level((20.0 * log10(rms) + 50.0).coerceIn(0.0, 12.0).toFloat())
            }
            return Result.Audio(pcm.toByteArray())
        } catch (error: Exception) {
            return Result.Failure(error.message ?: "Microphone capture failed.")
        } finally {
            synchronized(access) {
                stopRecorder()
                recorder?.let { runCatching { it.release() } }
                recorder = null
            }
        }
    }
}
