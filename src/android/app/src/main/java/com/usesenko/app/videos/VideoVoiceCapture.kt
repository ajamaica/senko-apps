package com.usesenko.app.videos

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class VideoVoiceCapture(private val context: Context) {
    private var recorder: AudioRecord? = null
    private var thread: Thread? = null
    private val active = AtomicBoolean(false)
    private var file: File? = null
    @Volatile private var failure: Exception? = null
    fun start() {
        videoCheck(ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED, R.string.videos_err_mic_permission)
        videoCheck(!active.get() && thread?.isAlive != true, R.string.videos_err_mic_busy)
        if (file != null || recorder != null) discard()
        val minimum = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        videoCheck(minimum > 0, R.string.videos_err_mic_pcm)
        val input = AudioRecord(MediaRecorder.AudioSource.MIC, 16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minimum, 16384))
        if (input.state != AudioRecord.STATE_INITIALIZED) { input.release(); videoFail(R.string.videos_err_mic_start) }
        val output = File(context.cacheDir, "Senko-voice-${UUID.randomUUID()}.wav") // l10n-ok: a file name
        failure = null; file = output; recorder = input
        try { input.startRecording(); check(input.recordingState == AudioRecord.RECORDSTATE_RECORDING); active.set(true) }
        catch (error: Exception) { input.release(); recorder = null; file = null; throw error }
        thread = Thread({
            try {
                RandomAccessFile(output, "rw").use { writer ->
                    writer.write(wavHeader(0)); val buffer = ByteArray(8192); var count = 0L
                    while (active.get()) {
                        val size = input.read(buffer, 0, buffer.size, AudioRecord.READ_BLOCKING)
                        if (size < 0) { if (active.get()) videoFail(R.string.videos_err_mic_failed, size); break }
                        if (size > 0) { count += size; videoCheck(count <= 2L shl 30, R.string.videos_err_mic_limit); writer.write(buffer, 0, size) }
                    }
                    writer.seek(0); writer.write(wavHeader(count)); writer.fd.sync()
                }
            } catch (error: Exception) { failure = error }
            finally { active.set(false); input.release() }
        }, "senko-video-voiceover").apply { start() }
    }
    fun stop(): File? {
        active.set(false); runCatching { recorder?.stop() }; thread?.join(3000)
        videoCheck(thread?.isAlive != true, R.string.videos_err_mic_stopping)
        recorder = null; thread = null
        val output = file; file = null
        failure?.let { output?.delete(); throw it }
        return output
    }
    fun discard() { runCatching { stop()?.delete() } }
    companion object {
        fun wavHeader(size: Long): ByteArray = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt((size + 36).toInt()); put("WAVEfmt ".toByteArray()) // l10n-ok: a WAV chunk id
            ; putInt(16); putShort(1); putShort(1); putInt(16000); putInt(32000); putShort(2); putShort(16); put("data".toByteArray()); putInt(size.toInt())
        }.array()
    }
}
