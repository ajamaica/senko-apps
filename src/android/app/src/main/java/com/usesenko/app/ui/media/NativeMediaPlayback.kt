package com.usesenko.app.ui.media

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.view.SurfaceHolder
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.Closeable
import java.io.File

/** A single native playback lifetime. All methods and callbacks run on the main thread. */
internal class NativeMediaPlayback(context: Context, source: String, private val video: Boolean) : Closeable {
    enum class Phase { Loading, Ready, Playing, Ended, Failed, Closed }
    var phase by mutableStateOf(Phase.Loading); private set
    var duration by mutableStateOf(0); private set
    var position by mutableStateOf(0); private set
    var aspect by mutableStateOf(16f / 9f); private set
    var error by mutableStateOf<String?>(null); private set
    val ready get() = phase in setOf(Phase.Ready, Phase.Playing, Phase.Ended)
    val playing get() = phase == Phase.Playing
    private var player: MediaPlayer? = null
    private var surface: SurfaceHolder? = null
    private var wanted = video
    private var foreground = true

    init {
        try {
            val native = MediaPlayer()
            player = native
            native.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            native.setOnPreparedListener { active ->
                if (player === active) {
                    duration = active.duration.coerceAtLeast(0)
                    if (active.videoWidth > 0 && active.videoHeight > 0) aspect = active.videoWidth.toFloat() / active.videoHeight
                    phase = Phase.Ready
                    if (wanted && foreground && (!video || surface != null)) play()
                }
            }
            native.setOnVideoSizeChangedListener { active, width, height ->
                if (player === active && width > 0 && height > 0) aspect = width.toFloat() / height
            }
            native.setOnCompletionListener { active ->
                if (player === active) { phase = Phase.Ended; wanted = false; position = if (video) duration else 0 }
            }
            native.setOnSeekCompleteListener { active -> if (player === active && ready) position = active.currentPosition.coerceIn(0, duration) }
            native.setOnErrorListener { active, what, extra ->
                if (player === active) fail("Media error $what ($extra)")
                true
            }
            val uri = if (Uri.parse(source).scheme == null) Uri.fromFile(File(source)) else Uri.parse(source)
            native.setDataSource(context.applicationContext, uri)
            native.prepareAsync()
        } catch (failure: Exception) { fail(failure.message ?: failure.javaClass.simpleName) }
    }

    fun attach(holder: SurfaceHolder?) {
        if (phase == Phase.Closed || phase == Phase.Failed) return
        surface = holder
        if (!act { setDisplay(holder) }) return
        if (holder == null && playing) {
            if (act { pause() }) phase = Phase.Ready
        } else if (holder != null && wanted && foreground && ready) play()
    }
    fun setForeground(active: Boolean) {
        foreground = active
        if (!active) pause()
        else if (wanted && ready && (!video || surface != null)) play()
    }
    fun play() {
        if (!ready || !foreground || (video && surface == null)) return
        if (phase == Phase.Ended) seek(0)
        if (act { start() }) { wanted = true; phase = Phase.Playing }
    }
    fun pause() {
        wanted = false
        if (playing && act { pause() }) phase = Phase.Ready
    }
    fun stop() { pause(); seek(0) }
    fun seek(milliseconds: Int) {
        if (!ready) return
        val target = milliseconds.coerceIn(0, duration)
        if (act { seekTo(target.toLong(), MediaPlayer.SEEK_CLOSEST) }) {
            position = target
            if (phase == Phase.Ended) phase = Phase.Ready
        }
    }
    fun refresh() {
        if (playing) act { position = currentPosition.coerceIn(0, duration) }
    }
    private inline fun act(operation: MediaPlayer.() -> Unit): Boolean {
        val native = player ?: return false
        return try { native.operation(); true } catch (failure: Exception) {
            fail(failure.message ?: failure.javaClass.simpleName); false
        }
    }
    private fun fail(message: String) {
        if (phase == Phase.Closed) return
        error = message; wanted = false; phase = Phase.Failed
        release()
    }
    private fun release() {
        val native = player
        player = null
        native?.setOnPreparedListener(null)
        native?.setOnCompletionListener(null)
        native?.setOnSeekCompleteListener(null)
        native?.setOnVideoSizeChangedListener(null)
        native?.setOnErrorListener(null)
        native?.release()
    }
    override fun close() {
        wanted = false; surface = null
        release(); phase = Phase.Closed
    }
}
