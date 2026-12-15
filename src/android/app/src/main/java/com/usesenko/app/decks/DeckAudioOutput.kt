package com.usesenko.app.decks

import android.content.Context
import android.media.AudioManager
import android.media.AudioFocusRequest
import android.os.Handler
import android.os.Looper
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlinx.coroutines.*
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Pull the shared mix on an IO thread. AudioTrack's blocking write supplies the hardware clock. */
class DeckAudioOutput(context: Context) {
    /** Read when a failure is shown, so the words follow the app language at that moment. */
    private val app = context.applicationContext
    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    var onInterruption: () -> Unit = {}
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
        .setWillPauseWhenDucked(true)
        .setOnAudioFocusChangeListener({ change -> if(change < 0) { stop(); onInterruption() } }, Handler(Looper.getMainLooper())).build()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null
    private val generation = java.util.concurrent.atomic.AtomicLong()
    var onFailure: (String) -> Unit = {}
    fun start(provider: (Long, () -> Boolean) -> ByteArray) {
        if(job?.isActive == true) return
        if(manager.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            Handler(Looper.getMainLooper()).post {onFailure("Playback paused because audio output is in use.");onInterruption()};return
        }
        val token=generation.incrementAndGet()
        job = scope.launch {
            var track: AudioTrack? = null
            try {
                track = AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                    .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build())
                    .setTransferMode(AudioTrack.MODE_STREAM).setBufferSizeInBytes(maxOf(4800*2*4*3,AudioTrack.getMinBufferSize(48000,AudioFormat.CHANNEL_OUT_STEREO,AudioFormat.ENCODING_PCM_FLOAT))).build()
                track.play()
                var produced = 0L; var played = 0L; var previousHead = 0L
                while(isActive) {
                    val head = track.playbackHeadPosition.toLong() and 0xffffffffL
                    played += (head-previousHead) and 0xffffffffL; previousHead = head
                    val bytes = provider((produced-played).coerceAtLeast(0)) {token==generation.get()}
                    require(bytes.size == 4800*2*4)
                    val samples = FloatArray(4800*2); ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(samples)
                    var offset = 0
                    while(offset < samples.size && isActive) { val count = track.write(samples,offset,samples.size-offset,AudioTrack.WRITE_BLOCKING); check(count>0) { "Audio output stopped." }; offset += count; produced += count/2 } // l10n-ok: caught below, which shows deck_audio_unavailable instead
                }
            } catch(cancelled: CancellationException) { throw cancelled }
            catch(failure: Exception) {
                withContext(Dispatchers.Main) {onFailure(app.getString(com.usesenko.app.R.string.deck_audio_unavailable))}
                // No hardware output: preserve the shared clock for silent video preview.
                while(isActive) { runCatching { provider(0) {token==generation.get()} }; delay(100) }
            } finally { track?.let { runCatching { it.pause(); it.flush(); it.stop() }; it.release() } }
        }
    }
    fun stop() {generation.incrementAndGet();job?.cancel();job = null;manager.abandonAudioFocusRequest(focus)}
    fun restart(provider: (Long, () -> Boolean) -> ByteArray) {stop();start(provider)}
}
