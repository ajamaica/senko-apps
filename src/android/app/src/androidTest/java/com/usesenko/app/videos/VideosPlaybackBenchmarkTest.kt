package com.usesenko.app.videos

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The V1 playback gate: a light project starts playing within 1 s of Play. The project is a
 * 1920×1080 30 fps sequence of three 4 s H.264 1080p30 clips (made here with VideoNativeEncoder: a
 * moving gradient and a 440 Hz tone), a title over clip 2 and 1 s cross dissolves between the
 * clips. The test plays it through VideosModel from frame 0 and prints one line:
 *
 *     VIDEOS_BENCH ttf_ms=… fps=… stalls=… max_edge=… renderer=gpu|cpu hw_frames=… load=…
 *
 * The monitor is on screen (a Compose test activity). ttf_ms is Play → Playing; fps is the frames the monitor received over the next 3 s; stalls counts
 * Playing → Stalled in that window; load is the host's 1-minute load average, passed in by the
 * runner as the `hostLoad` argument (the emulator cannot see the host's). A VIDEOS_BENCH_DETAIL
 * line breaks the start up for diagnosis.
 *
 * [filmstripsOnScreenStartWithinOneSecond] runs the same project with the timeline under the monitor, waits for the three
 * clips' filmstrips to fill, then plays: filmstrip reads must stay out of playback's way (none while preparing or
 * playing). Its lines carry `filmstrips=<tiles>`.
 *
 * [playRightAfterOpenWithFilmstripsUnread] puts the timeline on screen and presses Play as soon as the first tile read is
 * sent, with the clips' filmstrips still unread: tile reads share the engine's worker with Play, so this is the start they
 * could hold up most. It checks the 600 ms gate, no stalls, and that no tile read is sent after Play. Its lines carry
 * `unread=<clips without tiles at Play> queued=<tile reads waiting at Play>`.
 *
 * A perf gate, not a CI test: it runs only with the instrumentation argument SENKO_VIDEOS_BENCH=1.
 * `softwareCodecs=true` lets the engine use software/emulator MediaCodec decoders, which it declines
 * by default (`hwDecodingTest`). iOS twin: src/ios/SenkoTests/Videos/VideosPlaybackBenchmarkTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideosPlaybackBenchmarkTest {
    // Keep the editor's monitor on screen, as in the app, so the display path measured is the one
    // users see.
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val arguments = InstrumentationRegistry.getArguments()
    private val app = instrumentation.targetContext.applicationContext as Application

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(10)
        }
        return true
    }

    /** A raw engine session on a project folder (create or open). */
    private class Session(input: JSONObject, action: Int) {
        var session = 0L
        var revision = 0L
        init { call(action, input) }
        fun call(action: Int, params: JSONObject = JSONObject()): ByteArray {
            val reply = NativeVideos.call(action, session, revision, params.toString().toByteArray())
            assertEquals(String(reply.bytes), 0, reply.status)
            if (reply.session != 0L) session = reply.session
            if (reply.revision != 0L) revision = reply.revision
            return reply.bytes
        }
        fun json(action: Int, params: JSONObject = JSONObject()) = JSONObject(String(call(action, params)))
        fun edit(id: String, params: JSONObject) = json(5, JSONObject().put("id", id).put("params", params))
        fun host(params: JSONObject) = json(17, params)
        fun close() { NativeVideos.call(10, session, 0, "{}".toByteArray()) }
    }

    @Test fun lightProjectStartsWithinOneSecond() = benchmark(filmstrips = false)

    @Test fun filmstripsOnScreenStartWithinOneSecond() = benchmark(filmstrips = true)

    @Test fun playRightAfterOpenWithFilmstripsUnread() = benchmark(filmstrips = true, immediately = true)

    /** [filmstrips]: the timeline is on screen under the monitor and its three clips' filmstrips have filled before Play.
     *  [immediately]: Play is pressed as soon as the first tile read is sent instead, the strips unread. */
    private fun benchmark(filmstrips: Boolean, immediately: Boolean = false) {
        assumeTrue("Pass SENKO_VIDEOS_BENCH=1 to run the playback benchmark.", arguments.getString("SENKO_VIDEOS_BENCH") == "1")
        val softwareCodecs = arguments.getString("softwareCodecs") == "true"
        val load = arguments.getString("hostLoad") ?: "-"
        val clips = clips()
        val root = project(clips)
        // Process-wide decoder choices, set through a scratch session before the project opens so
        // its sources open with them.
        val scratch = Session(JSONObject().put("root", File(app.cacheDir, "bench-host-" + UUID.randomUUID()).path).put("params", JSONObject().put("name", "Bench host").put("width", 320).put("height", 180).put("fps", 30)), 1)
        val store = ViewModelStore()
        try {
            scratch.host(JSONObject().put("op", "hwDecodingTest").put("softwareCodecs", if (softwareCodecs) true else JSONObject.NULL))
            val model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
            main { model.open(VideoProject(root, "Playback benchmark", root.lastModified(), 3.0 * CLIP_SECONDS, File(root, "thumbnail.png"))) }
            assertTrue(model.error ?: "open timed out", waitFor(60.0) { model.open && !model.busy })
            assertEquals(3L * CLIP_FRAMES, main { model.sequence.optLong("durationFrames") })
            val renderer = if (main { model.useGPU }) "gpu" else "cpu"
            val hwBefore = scratch.host(JSONObject().put("op", "gpu")).getJSONObject("hw")
            compose.setContent {
                if (filmstrips) {
                    androidx.compose.foundation.layout.Column(Modifier.fillMaxWidth()) {
                        Monitor(model, Modifier.fillMaxWidth().height(240.dp))
                        Timeline(model, scrollsTracks = true)
                    }
                } else Monitor(model, Modifier.fillMaxWidth().height(240.dp))
            }
            if (!immediately) compose.waitForIdle()
            var tiles = 0; var unread = 0; var queuedAtPlay = 0
            if (filmstrips) {
                val ids = main { (0 until model.sequence.getJSONArray("video").getJSONObject(0).getJSONArray("items").length()).map { model.sequence.getJSONArray("video").getJSONObject(0).getJSONArray("items").getJSONObject(it).getLong("clip") } }
                assertEquals(3, ids.size)
                if (immediately) {
                    // No waiting for the strips: Play right behind the first tile read.
                    assertTrue("no filmstrip read started", waitFor(10.0) { model.filmstrips.fetches > 0 })
                    main {
                        unread = ids.count { model.filmstrips.last(it).isEmpty() }
                        queuedAtPlay = model.filmstrips.queued
                    }
                    assertTrue("several clips' strips unread at Play ($unread)", unread >= 2)
                } else {
                    assertTrue("the three clips' filmstrips did not fill", waitFor(30.0) { ids.all { model.filmstrips.last(it).isNotEmpty() } })
                    // Let the last batches land and the view settle.
                    Thread.sleep(500)
                    compose.waitForIdle()
                }
                tiles = main { ids.sumOf { id -> model.filmstrips.last(id).sumOf { it.images.size } } }
            }
            // Frames cached by an earlier player in this process would make the start look faster.
            if (!immediately) NativeVideos.playClearCache()

            val playback = model.playback
            var fetchesBefore = 0
            val began = SystemClock.elapsedRealtimeNanos()
            main { fetchesBefore = model.filmstrips.fetches; model.togglePlay() }
            val startClock = playback.clockFrame.value
            var firstFrame = -1L; var clockStart = -1L; var playing = -1L
            while (playing < 0) {
                val now = SystemClock.elapsedRealtimeNanos()
                if (firstFrame < 0 && playback.frame.value != null) firstFrame = now
                if (clockStart < 0 && playback.clockFrame.value > startClock) clockStart = now
                when (val phase = playback.phase.value) {
                    VideoPlayback.Phase.Playing -> playing = now
                    is VideoPlayback.Phase.Failed -> throw AssertionError("playback failed: ${phase.message}")
                    else -> {}
                }
                if (playing < 0) {
                    check(now - began < 20_000_000_000) { "not playing 20 s after Play: ${playback.phase.value}" }
                    Thread.sleep(2)
                }
            }
            val ttf = (playing - began) / 1e6

            // The next 3 s: every new frame the monitor gets, and every stall.
            var frames = 0; var stalls = 0; var wasStalled = false
            var last = playback.frame.value
            val window = SystemClock.elapsedRealtimeNanos()
            val clockAtStart = playback.clockFrame.value
            // Diagnosis: how often the Choreographer runs (the host shows at most one frame per
            // callback) and how far the rendered run reaches past the clock.
            val vsyncs = java.util.concurrent.atomic.AtomicInteger()
            val shownOnMain = java.util.concurrent.atomic.AtomicInteger()
            val counting = java.util.concurrent.atomic.AtomicBoolean(true)
            var samples = 0
            var clockSteps = 0; var maxStep = 0L; var lastClock = playback.clockFrame.value
            main {
                val choreographer = android.view.Choreographer.getInstance()
                var seen = playback.frame.value
                choreographer.postFrameCallback(object : android.view.Choreographer.FrameCallback {
                    override fun doFrame(frameTimeNanos: Long) {
                        if (!counting.get()) return
                        vsyncs.incrementAndGet()
                        playback.frame.value.let { if (it != null && it !== seen) { shownOnMain.incrementAndGet(); seen = it } }
                        choreographer.postFrameCallback(this)
                    }
                })
            }
            var minAhead = Long.MAX_VALUE
            while (SystemClock.elapsedRealtimeNanos() - window < 3_000_000_000) {
                val now = SystemClock.elapsedRealtimeNanos()
                val bitmap = playback.frame.value
                if (bitmap != null && bitmap !== last) { frames++; last = bitmap }
                if (firstFrame < 0 && bitmap != null) firstFrame = now
                if (clockStart < 0 && playback.clockFrame.value > startClock) clockStart = now
                val phase = playback.phase.value
                val stalled = phase is VideoPlayback.Phase.Stalled
                if (stalled && !wasStalled) stalls++
                samples++
                playback.clockFrame.value.let { if (it != lastClock) { clockSteps++; maxStep = maxOf(maxStep, it - lastClock); lastClock = it } }
                playback.readyRange.value?.let { minAhead = minOf(minAhead, it.last - playback.clockFrame.value) }
                wasStalled = stalled
                if (phase !is VideoPlayback.Phase.Playing && phase !is VideoPlayback.Phase.Stalled) break
                Thread.sleep(2)
            }
            val elapsed = (SystemClock.elapsedRealtimeNanos() - window) / 1e9
            counting.set(false)
            val vsyncHz = vsyncs.get() / elapsed
            val delivered = frames / elapsed
            val clockFps = (playback.clockFrame.value - clockAtStart) / elapsed
            val maxEdge = playback.maxEdge.value
            val renderRate = main { playback.renderRate }; val timerClock = main { playback.timerClock }; val latency = main { playback.latencyFrames }
            // Filmstrip reads started while preparing or playing (the gate allows none).
            val readsWhilePlaying = main { model.filmstrips.fetches } - fetchesBefore
            main { model.pausePlayback() }
            waitFor(10.0) { !model.busy }
            val hwAfter = scratch.host(JSONObject().put("op", "gpu")).getJSONObject("hw")
            // Pictures from the hardware decoder; platform decoders running in software (allowed with
            // softwareCodecs=true) are counted apart.
            val hwFrames = hwAfter.optLong("frames") - hwBefore.optLong("frames")
            val platformSoftwareFrames = hwAfter.optLong("softwareFrames") - hwBefore.optLong("softwareFrames")
            main { model.close() }
            waitFor(10.0) { !model.open && !model.busy }
            main { store.clear() }

            val engine = engineStart(root)
            fun ms(at: Long) = if (at < 0) "-" else ((at - began) / 1e6).roundToInt().toString()
            val line = "VIDEOS_BENCH ttf_ms=${ttf.roundToInt()} fps=${"%.1f".format(delivered)} stalls=$stalls max_edge=$maxEdge renderer=$renderer hw_frames=$hwFrames load=$load${if (filmstrips) " filmstrips=$tiles filmstrip_reads_playing=$readsWhilePlaying" else ""}${if (immediately) " unread=$unread queued=$queuedAtPlay" else ""}"
            val detail = "VIDEOS_BENCH_DETAIL platform=android codecs=${if (softwareCodecs) "software-allowed" else "default"} platform_sw_frames=$platformSoftwareFrames first_frame_ms=${ms(firstFrame)} clock_start_ms=${ms(clockStart)} clock_fps=${"%.1f".format(clockFps)} render_rate=${"%.1f".format(renderRate)} clock=${if (timerClock) "timer" else "audio"} latency_frames=$latency vsync_hz=${"%.1f".format(vsyncHz)} main_thread_fps=${"%.1f".format(shownOnMain.get() / elapsed)} poll_hz=${"%.1f".format(samples / elapsed)} clock_steps_hz=${"%.1f".format(clockSteps / elapsed)} max_clock_step=$maxStep min_ready_ahead=${if (minAhead == Long.MAX_VALUE) "-" else minAhead} $engine hw_before=$hwBefore hw_after=$hwAfter"
            println(line)
            println(detail)
            android.util.Log.i("VIDEOS_BENCH", line)
            android.util.Log.i("VIDEOS_BENCH", detail)
            assertTrue(line, ttf <= if (immediately) 600 else 1000)
            assertEquals(line, 0, stalls)
            assertTrue(line, delivered >= 24)
            if (filmstrips) assertEquals(line, 0, readsWhilePlaying)
        } finally {
            runCatching { main { store.clear() } }
            scratch.host(JSONObject().put("op", "hwDecodingTest").put("softwareCodecs", JSONObject.NULL))
            scratch.close()
            root.deleteRecursively()
        }
    }

    /**
     * Start-up breakdown straight through the C ABI on a fresh session (cold sources, empty frame
     * cache): the SV_PLAY call, the engine's first rendered frame and the engine reaching Playing
     * (1 s ready ahead), without the host's AudioTrack or Choreographer.
     */
    private fun engineStart(root: File): String {
        NativeVideos.playClearCache()
        val opened = SystemClock.elapsedRealtimeNanos()
        val session = Session(JSONObject().put("root", root.path), 2)
        val openMs = (SystemClock.elapsedRealtimeNanos() - opened) / 1e6
        try {
            val began = SystemClock.elapsedRealtimeNanos()
            val reply = session.json(NativeVideos.PLAY, JSONObject().put("frame", 0).put("maxEdge", VideoPlayback.PREVIEW_EDGE).put("gpu", false))
            val callMs = (SystemClock.elapsedRealtimeNanos() - began) / 1e6
            val player = reply.getLong("player")
            val status = ByteBuffer.allocateDirect(48).order(ByteOrder.LITTLE_ENDIAN)
            var firstRender = -1.0; var ready = -1.0; var rate = 0f
            try {
                while (SystemClock.elapsedRealtimeNanos() - began < 20_000_000_000) {
                    if (NativeVideos.playStatus(player, status) != 0) break
                    val now = (SystemClock.elapsedRealtimeNanos() - began) / 1e6
                    val state = status.getInt(0)
                    if (firstRender < 0 && status.getFloat(32) > 0) firstRender = now
                    if (state == 1) { ready = now; rate = status.getFloat(32); break }
                    if (state > 2) break
                    Thread.sleep(1)
                }
            } finally { NativeVideos.playStop(player) }
            fun ms(value: Double) = if (value < 0) "-" else value.roundToInt().toString()
            return "engine_open_ms=${openMs.roundToInt()} play_call_ms=${callMs.roundToInt()} engine_first_render_ms=${ms(firstRender)} engine_playing_ms=${ms(ready)} engine_render_rate=${"%.1f".format(rate)}"
        } finally { session.close() }
    }

    /** 1920×1080 at 30 fps in the app's Videos library: the clips back to back on V1 (their tone on
     *  A1), a title over clip 2 and 1 s cross dissolves at both cuts. The playhead is at frame 0. */
    private fun project(clips: List<File>): File {
        val folder = File(File(app.filesDir, "Videos").apply { mkdirs() }, UUID.randomUUID().toString())
        val project = Session(JSONObject().put("root", folder.path).put("params", JSONObject().put("name", "Playback benchmark").put("width", WIDTH).put("height", HEIGHT).put("fps", FPS).put("video", 2).put("audio", 1)), 1)
        try {
            clips.forEachIndexed { index, clip ->
                val name = "bench-${index + 1}.mp4"
                clip.copyTo(File(folder, "assets/$name"), overwrite = true)
                val item = project.json(7, JSONObject().put("name", name)).getJSONObject("output").getJSONArray("items").getLong(0)
                project.edit("timeline.place", JSONObject().put("item", item).put("track", "V1").put("frame", index * CLIP_FRAMES))
            }
            val placed = project.json(3).getJSONObject("sequence").getJSONArray("video").getJSONObject(0).getJSONArray("items")
            assertEquals(3, placed.length())
            for (index in 1 until placed.length()) {
                project.edit("sequence.applyVideoTransition", JSONObject().put("clip", placed.getJSONObject(index).get("clip")).put("edge", "in").put("effect", "cross_dissolve").put("frames", FPS))
            }
            project.edit("playhead.set", JSONObject().put("frame", CLIP_FRAMES))
            project.edit("graphics.newText", JSONObject().put("text", "Senko").put("size", 96).put("seconds", CLIP_SECONDS).put("position", JSONArray(listOf(WIDTH / 2, HEIGHT / 2))))
            project.edit("playhead.set", JSONObject().put("frame", 0))
            val transitions = project.json(3).getJSONObject("sequence").getJSONArray("video").getJSONObject(0).getJSONArray("transitions")
            assertEquals("two cross dissolves", 2, transitions.length())
            project.call(13)
        } finally { project.close() }
        return folder
    }

    /** The three clips, encoded once per app install and kept in the cache directory. */
    private fun clips(): List<File> {
        val folder = File(app.cacheDir, "videos-bench-v1").apply { mkdirs() }
        return (0 until 3).map { index ->
            File(folder, "clip-${index + 1}.mp4").also { file ->
                if (!file.exists()) {
                    // Encoded under another name and renamed once complete, so a failed run leaves nothing.
                    val partial = File(folder, "partial-${index + 1}.mp4").apply { delete() }
                    val began = SystemClock.elapsedRealtime()
                    encodeClip(partial, index)
                    check(partial.renameTo(file))
                    println("VideosPlaybackBenchmark: encoded ${file.name} in ${(SystemClock.elapsedRealtime() - began) / 1000.0} s")
                }
            }
        }
    }

    /** CLIP_SECONDS of H.264 1080p30 through the app's platform encoder: a gradient that moves right
     *  8 px per frame (a different tint per clip) and a 440 Hz tone. */
    private fun encodeClip(file: File, hue: Int) {
        val info = JSONObject().put("width", WIDTH).put("height", HEIGHT).put("frames", CLIP_FRAMES).put("rateNum", FPS).put("rateDen", 1).put("sampleRate", SAMPLE_RATE).put("revision", 0)
        val picture = ByteArray(8 + WIDTH * HEIGHT * 4)
        ByteBuffer.wrap(picture).order(ByteOrder.LITTLE_ENDIAN).putInt(WIDTH).putInt(HEIGHT)
        val row = ByteArray(WIDTH * 4)
        fun call(action: Int, input: JSONObject): ByteArray = when (action) {
            18 -> {
                val frame = input.getLong("frame").toInt()
                for (y in 0 until HEIGHT) {
                    val green = (y * 255 / (HEIGHT - 1)).toByte()
                    for (x in 0 until WIDTH) {
                        row[x * 4] = (x / 8 + frame * 8).toByte()
                        row[x * 4 + 1] = green
                        row[x * 4 + 2] = (60 + hue * 80 + x / 16).toByte()
                        row[x * 4 + 3] = -1
                    }
                    System.arraycopy(row, 0, picture, 8 + y * WIDTH * 4, row.size)
                }
                picture
            }
            19 -> {
                val start = input.getLong("start"); val count = input.getInt("frames")
                val block = ByteBuffer.allocate(8 + count * 4).order(ByteOrder.LITTLE_ENDIAN).putInt(SAMPLE_RATE).putInt(2)
                for (i in 0 until count) {
                    val value = (sin((start + i) * 2 * PI * 440 / SAMPLE_RATE) * 8000).toInt().toShort()
                    block.putShort(value).putShort(value)
                }
                block.array()
            }
            else -> error("unexpected action $action")
        }
        VideoTransfer().use { VideoNativeEncoder.encode(file, info, false, it, ::call, scale = 1.0) }
        assertTrue(file.length() > 1000)
    }

    private companion object {
        const val WIDTH = 1920
        const val HEIGHT = 1080
        const val FPS = 30
        const val CLIP_SECONDS = 4
        const val CLIP_FRAMES = CLIP_SECONDS * FPS
        const val SAMPLE_RATE = 48_000
    }
}
