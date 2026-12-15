package com.usesenko.app.videos

import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRouting
import android.media.AudioTimestamp
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.view.Choreographer
import androidx.core.content.ContextCompat
import com.usesenko.app.BuildConfig
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

/**
 * The editor's preview player. FilmCraft renders ahead of the playhead from a snapshot of the
 * project on its own threads (SV_PLAY); this host only pulls. A writer thread feeds an AudioTrack
 * with `playAudio`, which is the clock. The writer hands samples out in bursts, so on each vsync a
 * Choreographer callback works out the frame being heard (the AudioTrack's position extrapolated
 * between reports, less the silence the clock does not count) and copies that frame with
 * `playVideo`; the shown clock never goes back and never passes the engine's. Playback pauses when the activity pauses, on audio focus loss and when the
 * output becomes noisy (headphones unplugged), and never resumes by itself. Main thread only.
 * iOS twin: src/ios/Videos/Core/VideoPlayback.swift.
 */
class VideoPlayback(context: Context, private val engine: suspend (JSONObject) -> JSONObject) {
    sealed interface Phase {
        data object Idle : Phase
        data class Preparing(val progress: Double) : Phase
        data object Playing : Phase
        data class Stalled(val progress: Double) : Phase
        data object Ended : Phase
        data class Failed(val message: String) : Phase
    }
    /** A transport announcement ([announcement]). */
    enum class Announcement { Preparing, Playing }

    private val context = context.applicationContext
    private val phaseFlow = MutableStateFlow<Phase>(Phase.Idle)
    val phase: StateFlow<Phase> = phaseFlow.asStateFlow()
    private val frameFlow = MutableStateFlow<Bitmap?>(null)
    /** The latest displayed frame; kept after a stop until the model's still preview replaces it. */
    val frame: StateFlow<Bitmap?> = frameFlow.asStateFlow()
    private val clockFlow = MutableStateFlow(0L)
    /** The frame being heard: the engine's clock less the audio output latency. */
    val clockFrame: StateFlow<Long> = clockFlow.asStateFlow()
    private val readyFlow = MutableStateFlow<LongRange?>(null)
    val readyRange: StateFlow<LongRange?> = readyFlow.asStateFlow()
    private val maxEdgeFlow = MutableStateFlow(PREVIEW_EDGE)
    val maxEdge: StateFlow<Int> = maxEdgeFlow.asStateFlow()
    /** DEBUG stats: render speed (× real time) and whether a timer stands in for the audio clock. */
    var renderRate = 0.0; private set
    var timerClock = false; private set
    var latencyFrames = 0L; private set
    var gpu = false
    /** Playback stopped by itself (pause triggers, end, failure) at this frame. */
    var onStop: ((Long) -> Unit)? = null
    val isActive: Boolean get() = when (phaseFlow.value) { is Phase.Preparing, Phase.Playing, is Phase.Stalled -> true; else -> false }
    /** Preparing or stalled: how much is ready (0...1), shown as the ring on Play; null otherwise. */
    val waitingProgress: Double? get() = waitingProgress(phaseFlow.value)

    private val main = Handler(Looper.getMainLooper())
    private val audioManager = context.getSystemService(AudioManager::class.java)
    private var generation = 0
    private var player = 0L
    private var startFrame = 0L
    private var fps = 30.0
    private var sampleRate = 48_000
    private var video: ByteBuffer? = null
    private val status: ByteBuffer = ByteBuffer.allocateDirect(NativeVideos.STATUS_BYTES).order(ByteOrder.LITTLE_ENDIAN)
    private val index = LongArray(1)
    /** The frame on screen: the smoothed audible clock, never going back within a run. */
    private var displayClock = 0L
    /** The output's last reported position (sample frames) and the anchor extrapolated from it. */
    private var rawPosition = -1L
    private var anchorPosition = 0L
    private var anchorNanos = 0L
    /** Bitmaps no longer on screen, reused oldest first so the one just replaced is drawn over last. */
    private val spare = ArrayDeque<Bitmap>()
    private var track: AudioTrack? = null
    private var writer: AudioWriter? = null
    private var focus: AudioFocusRequest? = null
    private val timestamp = AudioTimestamp()
    private var scratch: ByteBuffer? = null
    private var lastTick = 0L
    private var owedSamples = 0.0
    private var ticking = false
    private var noisyRegistered = false
    /** Screens showing this player ([attach]/[detach]); playback pauses when none is left. */
    private var hosts = 0
    /** Output rebuilds in this run (a dead AudioTrack); past [MAX_REBUILDS] playback pauses. */
    private var rebuilds = 0

    /** Pauses on loss, transient loss included. A "can duck" loss keeps playing on purpose: Android 8+
     *  ducks movie audio itself, and iOS likewise does not treat mix-with-others ducking as an
     *  interruption. */
    internal val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) interrupt()
    }
    /** Headphones unplugged or a Bluetooth output gone: pause rather than play out of the speaker. */
    internal val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) interrupt() }
    }
    /** A new observer for one screen's lifecycle (one per host, so removing one host's never removes
     *  another's): ON_PAUSE pauses; nothing resumes. */
    fun lifecycleObserver(): LifecycleEventObserver = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_PAUSE) interrupt() }
    /** A new route reports positions afresh: re-anchor on the next one. */
    private val routing = AudioRouting.OnRoutingChangedListener { rawPosition = -1 }
    private val memory = object : ComponentCallbacks2 {
        // Only real memory pressure, as on iOS: the process is in the background LRU list (40 and up)
        // or memory is critical (15). UI_HIDDEN (20) on every app switch keeps the look-ahead.
        override fun onTrimMemory(level: Int) { if (level >= TRIM_BACKGROUND || level == TRIM_RUNNING_CRITICAL) clearCache() }
        @Deprecated("Deprecated in Java") override fun onLowMemory() = clearCache() // l10n-ok: an annotation
        override fun onConfigurationChanged(newConfig: Configuration) {}
    }
    private val display = Choreographer.FrameCallback { tick() }
    /** Runs a frame after the last screen detached: still no screen means the editor is gone. */
    private val orphanCheck = Choreographer.FrameCallback { if (hosts == 0) interrupt() }

    init { this.context.registerComponentCallbacks(memory) }

    /** Starts the engine's player at [frame] (action 21), then the audio clock and the display callback. */
    suspend fun start(frame: Long) = launch(begin(frame), frame)

    /** The synchronous half of [start]: stops what was playing and shows Preparing at once, so a
     *  second tap right after Play cancels. Returns the token [launch] checks after its await. */
    fun begin(frame: Long): Int {
        halt(releasingFocus = false)
        startFrame = frame; displayClock = frame; clockFlow.value = frame; readyFlow.value = null; renderRate = 0.0; timerClock = false; rebuilds = 0
        phaseFlow.value = Phase.Preparing(0.0)
        return generation
    }

    suspend fun launch(token: Int, frame: Long) {
        if (token != generation) return
        // Test seam (DEBUG only): a slow device. Preparing lasts about 30 s with the ring filling, so
        // the waiting UI can be seen and cancelled. Set by tests, or for a tour through
        // `adb shell run-as com.usesenko.app touch files/videos-playback-slow`.
        if (BuildConfig.DEBUG && (slowStart || java.io.File(context.filesDir, SLOW_FLAG).exists())) {
            for (step in 1..120) {
                kotlinx.coroutines.delay(250)
                if (token != generation) return
                phaseFlow.value = Phase.Preparing(step / 130.0)
            }
        }
        val reply = try { engine(JSONObject().put("frame", frame).put("maxEdge", PREVIEW_EDGE).put("gpu", gpu)) }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { if (token == generation) { releaseFocus(); phaseFlow.value = Phase.Failed(e.localizedMessage ?: failure()) }; return }
        val id = reply.optLong("player")
        if (token != generation) {
            // Cancelled while the engine was starting.
            if (id != 0L) stopPlayer(id)
            return
        }
        val width = reply.optInt("width")
        val height = reply.optInt("height")
        val rate = reply.optInt("sampleRate")
        if (id == 0L || width <= 0 || height <= 0 || rate <= 0) {
            if (id != 0L) stopPlayer(id)
            releaseFocus(); phaseFlow.value = Phase.Failed(failure()); return
        }
        player = id
        video = ByteBuffer.allocateDirect(width * height * 4)
        fps = reply.optLong("rateNum", 30).coerceAtLeast(1).toDouble() / reply.optLong("rateDen", 1).coerceAtLeast(1)
        sampleRate = rate
        startFrame = reply.optLong("startFrame", frame); displayClock = startFrame; clockFlow.value = startFrame
        if (!startAudio()) {
            // No audio focus or no output: the display callback hands out the samples instead, so the
            // clock still runs at the sequence's speed, silently.
            timerClock = true; latencyFrames = 0
            scratch = ByteBuffer.allocateDirect(CHUNK * 8).order(ByteOrder.nativeOrder())
        }
        if (!noisyRegistered) {
            ContextCompat.registerReceiver(context, noisyReceiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
            noisyRegistered = true
        }
        lastTick = SystemClock.uptimeMillis(); owedSamples = 0.0
        ticking = true
        tick()
    }

    /** Stops playback (playStop off the main thread) and returns the frame to commit. */
    fun stop(): Long {
        val frame = halt()
        phaseFlow.value = Phase.Idle
        return frame
    }

    /** A screen shows this player. Pair with [detach]; recomposition may move the screen between
     *  layouts (rotation), so a detach only pauses when no screen re-attaches by the next frame. */
    fun attach() {
        hosts++
        Choreographer.getInstance().removeFrameCallback(orphanCheck)
    }

    fun detach() {
        hosts = (hosts - 1).coerceAtLeast(0)
        if (hosts == 0) {
            Choreographer.getInstance().removeFrameCallback(orphanCheck)
            Choreographer.getInstance().postFrameCallback(orphanCheck)
        }
    }

    /** Lets the model's still preview take over the monitor. */
    fun clearFrame() { if (!isActive) { frameFlow.value = null; spare.clear() } }

    /** Ends playback for good: the model is going away. */
    fun release() {
        Choreographer.getInstance().removeFrameCallback(orphanCheck)
        halt()
        phaseFlow.value = Phase.Idle
        runCatching { context.unregisterComponentCallbacks(memory) }
    }

    val stats: String get() = "${maxEdgeFlow.value} px · ${"%.1f".format(renderRate)}× · ${if (timerClock) "timer clock" else "audio clock"} · $latencyFrames frames latency" // l10n-ok: DEBUG stats

    private fun failure() = context.getString(com.usesenko.app.R.string.videos_preview_failed)

    private fun interrupt() {
        if (!isActive) return
        val frame = stop()
        onStop?.invoke(frame)
    }

    private fun finish(end: Phase, frame: Long) {
        halt()
        clockFlow.value = frame
        phaseFlow.value = end
        onStop?.invoke(frame)
    }

    /** Tears everything down; the writer thread stops pulling before the player id is released.
     *  Gives audio focus back (other apps' audio resumes) unless a new start follows at once. */
    private fun halt(releasingFocus: Boolean = true): Long {
        generation++
        if (ticking) { Choreographer.getInstance().removeFrameCallback(display); ticking = false }
        stopAudio()
        if (player != 0L) { stopPlayer(player); player = 0 }
        video = null; scratch = null
        if (noisyRegistered) { runCatching { context.unregisterReceiver(noisyReceiver) }; noisyRegistered = false }
        if (releasingFocus) releaseFocus()
        return clockFlow.value
    }

    private fun stopPlayer(id: Long) { thread(name = "Senko video stop", priority = Thread.NORM_PRIORITY - 1) { NativeVideos.playStop(id) } } // l10n-ok: a thread name

    private fun clearCache() { thread(name = "Senko video cache") { NativeVideos.playClearCache() } } // l10n-ok: a thread name

    private fun startAudio(): Boolean {
        val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
        val request = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attributes)
            .setOnAudioFocusChangeListener(focusListener, main).build()
        if (audioManager.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = request
        // From here every failure gives focus back: a silent timer clock must not keep others paused.
        val format = AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
        val minimum = AudioTrack.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_FLOAT)
        if (minimum <= 0) { releaseFocus(); return false }
        val track = try {
            AudioTrack.Builder().setAudioAttributes(attributes).setAudioFormat(format).setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(minimum, CHUNK * 8 * 2)).build()
        } catch (e: Exception) { releaseFocus(); return false }
        if (track.state != AudioTrack.STATE_INITIALIZED) { track.release(); releaseFocus(); return false }
        track.addOnRoutingChangedListener(routing, main)
        val writer = AudioWriter(player, track, startFrame, sampleRate / fps)
        try { track.play() } catch (e: IllegalStateException) { track.removeOnRoutingChangedListener(routing); track.release(); releaseFocus(); return false }
        writer.start()
        this.track = track; this.writer = writer
        latencyFrames = 0; rawPosition = -1
        return true
    }

    /** The writer stops (and its last blocking write returns) before the track is released and
     *  before another stream may pull from a player. */
    private fun stopAudio() {
        val writer = writer ?: return
        val track = track
        this.writer = null; this.track = null
        writer.running = false
        track?.removeOnRoutingChangedListener(routing)
        // stop() interrupts a blocked WRITE_BLOCKING write in the client proxy (pause + flush alone
        // depends on the mixer cycle); after the flush it has no tail to play. A join timeout is
        // safe: a stale id answers silence and a write on a released track errors out.
        runCatching { track?.pause(); track?.flush(); track?.stop() }
        writer.join(100)
        track?.release()
    }

    /** The output died (audioserver restart, some Bluetooth or offload route switches): rebuild the
     *  track and writer on the same player and keep playing, as iOS rebuilds its engine. The old
     *  writer has stopped before the new one pulls. */
    internal fun restartAudio() {
        if (!isActive || player == 0L || timerClock) return
        stopAudio()
        if (++rebuilds > MAX_REBUILDS || !startAudio()) interrupt()
    }

    /** Test hook: the running track, to tell a rebuilt output from the old one. */
    internal val audioTrack: AudioTrack? get() = track

    private fun releaseFocus() { focus?.let { audioManager.abandonAudioFocusRequest(it) }; focus = null }

    /**
     * Sample frames the output has played by now. The AudioTrack timestamp (or, without one, the
     * head position) moves in bursts on some outputs (about 70 ms on the emulator), so the last
     * reported position is the anchor and monotonic time since then extrapolates it at the
     * sample rate, for at most [MAX_EXTRAPOLATION_NANOS] (a position that stops moving, as on a
     * stalled output, does not run on); each new report re-anchors. Never past what was written.
     */
    private fun playedNow(track: AudioTrack, written: Long): Double {
        val now = System.nanoTime()
        val stamped = track.getTimestamp(timestamp)
        val position = if (stamped) timestamp.framePosition else track.playbackHeadPosition.toLong() and 0xffffffffL
        if (position != rawPosition) {
            rawPosition = position; anchorPosition = position
            anchorNanos = if (stamped) timestamp.nanoTime else now
        }
        val played = anchorPosition + (now - anchorNanos).coerceIn(0L, MAX_EXTRAPOLATION_NANOS) * sampleRate / 1e9
        return minOf(played, written.toDouble())
    }

    private fun tick() {
        val id = player
        val video = video
        if (id == 0L || video == null) { ticking = false; return }
        if (timerClock) scratch?.let { scratch ->
            val now = SystemClock.uptimeMillis()
            // A long hitch (debugger, backgrounding) is not owed to the clock.
            owedSamples += minOf(now - lastTick, 250L) / 1000.0 * sampleRate
            lastTick = now
            while (owedSamples >= 1) {
                val count = minOf(owedSamples.toInt(), CHUNK)
                NativeVideos.playAudio(id, scratch, count)
                owedSamples -= count
            }
        }
        // The output died (a write error): rebuild it on the same player.
        if (writer?.isAlive == false) { restartAudio(); if (player == 0L) return }
        video.clear()
        if (NativeVideos.playStatus(id, status) != 0) { interrupt(); return }
        val state = status.getInt(0)
        val progress = status.getFloat(4).toDouble()
        val readyFrom = status.getLong(8)
        val readyTo = status.getLong(16)
        val clock = status.getLong(24)
        val rate = status.getFloat(32).toDouble()
        val edge = status.getInt(44)
        val ended = state == 3
        // The frame being heard: what the output has played, less the silence the engine clock
        // does not count. Without an AudioTrack (timer clock) or at the end it is the clock.
        val writer = writer; val track = track
        val heard = if (ended || writer == null || track == null) clock
            else startFrame + floor((playedNow(track, writer.handed.get()) - writer.silent.get()) * fps / sampleRate).toLong()
        // Monotonic, and never past the clock (frames whose sound was not handed out yet).
        displayClock = maxOf(displayClock, heard, startFrame).coerceAtMost(maxOf(clock, startFrame))
        val audible = displayClock
        latencyFrames = (clock - audible).coerceAtLeast(0)
        val copied = NativeVideos.playVideo(id, audible, video, index)
        if (copied == -1) { interrupt(); return }
        if (copied == -2) { finish(Phase.Failed(failure()), clockFlow.value); return }
        // The status holds the copied frame's size only after the copy (it shrinks on a downscale).
        if (copied == 1 && NativeVideos.playStatus(id, status) == 0) bitmap(status.getInt(36), status.getInt(40))?.let { next ->
            frameFlow.value?.let { spare.addLast(it) }
            frameFlow.value = next
        }
        clockFlow.value = audible
        readyFlow.value = if (readyTo >= readyFrom) readyFrom..readyTo else null
        if (edge > 0) maxEdgeFlow.value = edge
        if (abs(renderRate - rate) >= 0.05) renderRate = rate
        val next = when (state) {
            0 -> Phase.Preparing(progress)
            1 -> Phase.Playing
            2 -> Phase.Stalled(progress)
            3 -> { finish(Phase.Ended, audible); return }
            else -> { finish(Phase.Failed(failure()), audible); return }
        }
        phaseFlow.value = next
        Choreographer.getInstance().postFrameCallback(display)
    }

    /** Copies the opaque RGBA8 frame out of the reused buffer (ARGB_8888 is RGBA in memory). */
    private fun bitmap(width: Int, height: Int): Bitmap? {
        val video = video ?: return null
        if (width <= 0 || height <= 0 || width.toLong() * height * 4 > video.capacity()) return null
        spare.removeAll { it.width != width || it.height != height }
        // A spare is reused only after two more frames replaced it: the RenderThread may still draw
        // the bitmap that left the screen on the last tick (SkiaVulkan reads pixels while drawing).
        val bitmap = (if (spare.size > 2) spare.removeFirst() else null) ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { setHasAlpha(false) }
        video.position(0).limit(width * height * 4)
        bitmap.copyPixelsFromBuffer(video)
        return bitmap
    }

    /** Pulls samples for the AudioTrack: only `playAudio`, into a direct buffer allocated before the
     *  track started; blocking writes pace it at the output's rate. */
    private class AudioWriter(private val player: Long, private val track: AudioTrack, private val startFrame: Long, private val samplesPerFrame: Double) : Thread("Senko video audio") { // l10n-ok: a thread name
        @Volatile var running = true
        /** Sample frames written to this track (silence included). */
        val handed = AtomicLong()
        /**
         * Sample frames written to this track that the engine clock does not count: silence while
         * preparing or stalled (and, after a rebuild, minus the samples older tracks played). The
         * clock is `startFrame + floor(engineSamples / samplesPerFrame)`, so each chunk narrows
         * `handed - engineSamples` to an interval; the upper end is kept, so the display never
         * runs ahead of the sound. A contradiction (a stall wrote more silence) starts over.
         */
        val silent = AtomicLong()
        private var low = Double.NEGATIVE_INFINITY
        private var high = Double.POSITIVE_INFINITY
        private val status = ByteBuffer.allocateDirect(NativeVideos.STATUS_BYTES).order(ByteOrder.LITTLE_ENDIAN)
        private val buffer = ByteBuffer.allocateDirect(CHUNK * 8).order(ByteOrder.nativeOrder())
        override fun run() {
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
            while (running) {
                NativeVideos.playAudio(player, buffer, CHUNK)
                val written = handed.addAndGet(CHUNK.toLong())
                // The audio thread may read the status (wait-free); only this thread moves the clock.
                if (NativeVideos.playStatus(player, status) == 0) {
                    // Preparing or stalled, the clock stands still while silence is written: start
                    // the estimate over, so it narrows only on chunks the clock counted.
                    if (status.getInt(0) != 1) { low = Double.NEGATIVE_INFINITY; high = Double.POSITIVE_INFINITY }
                    val frames = (status.getLong(24) - startFrame).toDouble()
                    val from = written - (frames + 1) * samplesPerFrame
                    val to = written - frames * samplesPerFrame
                    var l = maxOf(low, from); var h = minOf(high, to)
                    if (l > h) { l = from; h = to }
                    low = l; high = h
                    silent.set(ceil(h).toLong())
                }
                buffer.clear()
                while (running && buffer.hasRemaining()) {
                    if (track.write(buffer, buffer.remaining(), AudioTrack.WRITE_BLOCKING) < 0) { running = false; break }
                }
            }
        }
    }

    companion object {
        const val PREVIEW_EDGE = 640
        /** How far past the output's last position report the display clock extrapolates. */
        private const val MAX_EXTRAPOLATION_NANOS = 150_000_000L
        /** The engine's playback scale steps (`player::SCALE_STEPS`): frames are cached at one of these edges. */
        val SCALE_STEPS = listOf(640, 480, 360)
        /** DEBUG test seam: hold Preparing for about 30 s before the real start. */
        @Volatile internal var slowStart = false
        private const val SLOW_FLAG = "videos-playback-slow"
        /** What TalkBack hears for a phase change: preparing when a start or a stall begins,
         *  playing once it plays (after preparing or a stall); null for no announcement. */
        fun announcement(old: Phase, new: Phase): Announcement? = when {
            new is Phase.Preparing && (old == Phase.Idle || old == Phase.Ended || old is Phase.Failed) -> Announcement.Preparing
            // A stall: playback waits on the current frame until enough is ready again.
            new is Phase.Stalled && old == Phase.Playing -> Announcement.Preparing
            new == Phase.Playing && (old is Phase.Preparing || old is Phase.Stalled) -> Announcement.Playing
            else -> null
        }
        fun waitingProgress(phase: Phase): Double? = when (phase) {
            is Phase.Preparing -> phase.progress.coerceIn(0.0, 1.0)
            is Phase.Stalled -> phase.progress.coerceIn(0.0, 1.0)
            else -> null
        }
        /** Sample frames per `playAudio` call (about 21 ms at 48 kHz). */
        private const val CHUNK = 1024
        private const val MAX_REBUILDS = 3
        /** ComponentCallbacks2.TRIM_MEMORY_BACKGROUND / TRIM_MEMORY_RUNNING_CRITICAL (the latter deprecated in API 34). */
        private const val TRIM_BACKGROUND = 40
        private const val TRIM_RUNNING_CRITICAL = 15
    }
}
