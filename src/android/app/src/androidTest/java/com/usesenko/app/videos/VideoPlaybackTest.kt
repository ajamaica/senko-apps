package com.usesenko.app.videos

import android.app.Application
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewModelScope
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The Senko preview player through VideosModel and the production JNI: a 4 s color matte under a
 * 2 s title, 320×180 at 24 fps, playhead at frame 6. No media decode, so playback starts as soon as
 * frames render. iOS twin: src/ios/SenkoTests/Videos/VideoPlaybackTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideoPlaybackTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    /** Polls on the main thread (the Choreographer keeps running) until [done] or [seconds] pass. */
    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(10)
        }
        return true
    }

    @Before fun setUp() {
        root = videoFixture(app, "Playback fixture", 6, fps = FPS)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Playback fixture", root.lastModified(), 4.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(10.0) { model.open && !model.busy })
        assertEquals(6L, main { model.frame })
    }

    @After fun tearDown() {
        main { model.playback.stop() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    private fun committedFrame() = main { model.sequence.optLong("playhead") / model.ticksPerFrame }

    private fun playUntilPlaying() {
        main { model.togglePlay() }
        assertTrue(main { model.isPlaying })
        assertTrue("phase ${main { model.playback.phase.value }} after 3 s", waitFor(3.0) { model.playback.phase.value == VideoPlayback.Phase.Playing })
    }

    /** Never auto-play: opening a project leaves playback idle and starts no player. */
    @Test fun openDoesNotPlay() {
        Thread.sleep(300)
        assertEquals(VideoPlayback.Phase.Idle, main { model.playback.phase.value })
        assertFalse(main { model.isPlaying })
        assertEquals("SV_PLAY after open", 0, model.playCalls.get())
    }

    /** Never auto-play: an import leaves playback idle and starts no player. */
    @Test fun importDoesNotPlay() {
        val folder = File(app.cacheDir, "share").apply { mkdirs() }
        val still = File(folder, "still-${UUID.randomUUID()}.png")
        try {
            val bitmap = android.graphics.Bitmap.createBitmap(32, 18, android.graphics.Bitmap.Config.ARGB_8888).apply { eraseColor(0xffb5633d.toInt()) }
            still.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
            val uri = androidx.core.content.FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", still)
            val before = main { model.media.size }
            val clips = main { model.tracks.sumOf { it.optJSONArray("items")?.length() ?: 0 } }
            main { model.importMedia(uri) }
            assertTrue(model.error ?: "import timed out", waitFor(10.0) { !model.busy && model.media.size > before })
            assertEquals("the import is placed on the timeline", clips + 1, main { model.tracks.sumOf { it.optJSONArray("items")?.length() ?: 0 } })
            Thread.sleep(300)
            assertEquals(VideoPlayback.Phase.Idle, main { model.playback.phase.value })
            assertFalse(main { model.isPlaying })
            assertEquals("SV_PLAY after import", 0, model.playCalls.get())
        } finally { still.delete() }
    }

    /** Item and clip ids restart per project, so the filmstrip store is cleared when a project opens or closes and after a
     *  relink: no strip or clip header shows another project's (or the old file's) pictures. iOS twin:
     *  `testFilmstripStoreClearsWithTheProjectAndOnRelink`. */
    @Test fun filmstripStoreClearsWithTheProjectAndOnRelink() {
        val tiles = model.filmstrips
        val clip = main { model.tracks.flatMap { it.optJSONArray("items").objects() }.first() }
        val id = clip.getLong("clip")
        val span = VideoFilmstripSpan(clip.getLong("item"), 0, 1, 2, 48)
        fun seed() {
            var images: List<androidx.compose.ui.graphics.ImageBitmap>? = null
            var done = false
            main {
                model.viewModelScope.launch {
                    images = tiles.frames(VideoFilmstripRequest(id, clip.optLong("start"), model.ticksPerFrame * 24, 2, 48), span); done = true
                }
            }
            assertTrue("the matte's tiles", waitFor(10.0) { done })
            assertEquals(2, images?.size)
            main { tiles.remember(id, listOf(span)) }
            assertFalse(main { tiles.last(id).isEmpty() })
        }
        seed()
        var generation = main { tiles.generation }
        main { model.close() }
        assertTrue(waitFor(10.0) { !model.open && !model.busy })
        assertTrue("closing clears", main { tiles.generation } > generation)
        assertTrue(main { tiles.last(id).isEmpty() })
        generation = main { tiles.generation }
        main { model.open(VideoProject(root, "Playback fixture", root.lastModified(), 4.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(10.0) { model.open && !model.busy })
        assertTrue("opening clears", main { tiles.generation } > generation)
        seed()
        val folder = File(app.cacheDir, "share").apply { mkdirs() }
        fun still(color: Long): File = File(folder, "still-${UUID.randomUUID()}.png").also { file ->
            val bitmap = android.graphics.Bitmap.createBitmap(32, 18, android.graphics.Bitmap.Config.ARGB_8888).apply { eraseColor(color.toInt()) }
            file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        }
        val a = still(0xffb5633d); val b = still(0xff3d8fb5)
        try {
            fun uri(file: File) = androidx.core.content.FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", file)
            val before = main { model.media.size }
            main { model.importMedia(uri(a)) }
            assertTrue(model.error ?: "import timed out", waitFor(10.0) { !model.busy && model.media.size > before })
            assertFalse("an import keeps the tiles", main { tiles.last(id).isEmpty() })
            val item = main { model.media.last().getLong("item") }
            generation = main { tiles.generation }
            main { model.importMedia(uri(b), relink = item, force = true) }
            assertTrue(model.error ?: "relink timed out", waitFor(10.0) { !model.busy && tiles.generation > generation })
            assertTrue("a relink clears", main { tiles.last(id).isEmpty() })
        } finally { a.delete(); b.delete() }
    }

    /** TalkBack hears "Playing" when playback starts and when it resumes after a stall. */
    @Test fun announcements() {
        val preparing = VideoPlayback.Announcement.Preparing
        val playing = VideoPlayback.Announcement.Playing
        assertEquals(preparing, VideoPlayback.announcement(VideoPlayback.Phase.Idle, VideoPlayback.Phase.Preparing(0.0)))
        assertEquals(preparing, VideoPlayback.announcement(VideoPlayback.Phase.Playing, VideoPlayback.Phase.Stalled(0.2)))
        assertEquals(playing, VideoPlayback.announcement(VideoPlayback.Phase.Preparing(0.9), VideoPlayback.Phase.Playing))
        assertEquals(playing, VideoPlayback.announcement(VideoPlayback.Phase.Stalled(0.9), VideoPlayback.Phase.Playing))
        assertNull(VideoPlayback.announcement(VideoPlayback.Phase.Preparing(0.1), VideoPlayback.Phase.Preparing(0.2)))
        assertNull(VideoPlayback.announcement(VideoPlayback.Phase.Playing, VideoPlayback.Phase.Idle))
    }

    @Test fun playStartsAndAdvancesClock() {
        playUntilPlaying()
        assertTrue("the monitor shows a rendered frame", waitFor(1.0) { model.playback.frame.value != null })
        val bitmap = main { model.playback.frame.value }!!
        val pixel = bitmap.getPixel(4, 4)
        // The matte (#c03020) under the title, opaque: the RGBA bytes landed in the ARGB bitmap.
        assertTrue("pixel %08x".format(pixel), android.graphics.Color.red(pixel) in 0xb0..0xd0 && android.graphics.Color.blue(pixel) in 0x10..0x30 && android.graphics.Color.alpha(pixel) == 255)
        println("VideoPlaybackTest clock: ${if (main { model.playback.timerClock }) "timer" else "audio track"}, ${main { model.playback.stats }}")
        assertTrue(main { model.playback.maxEdge.value } in listOf(640, 480, 360))
        val first = main { model.playback.clockFrame.value }
        assertTrue("plays from the playhead ($first)", first >= 6)
        // The engine's clock (audible frame + output latency), so a latency re-read in between does
        // not count. Measured, not nominal, time: a loaded emulator may oversleep.
        val engineFirst = main { model.playback.clockFrame.value + model.playback.latencyFrames }
        val began = SystemClock.uptimeMillis()
        Thread.sleep(1000)
        val audibleAdvanced = main { model.playback.clockFrame.value } - first
        val advanced = (main { model.playback.clockFrame.value + model.playback.latencyFrames } - engineFirst).toDouble()
        val expected = (SystemClock.uptimeMillis() - began) / 1000.0 * FPS
        assertTrue("clock advanced $advanced frames in 1 s", advanced >= FPS * 0.8)
        // The audible clock the ruler shows: a plausible output latency (half a second at most on the
        // emulator) and real progress, so a ballooning estimate cannot hide behind the engine clock.
        val latency = main { model.playback.latencyFrames }
        assertTrue("latency $latency frames", latency in 0..FPS / 2)
        assertTrue("audible clock advanced $audibleAdvanced frames in 1 s", audibleAdvanced >= FPS * 0.6)
        assertEquals("clock advanced $advanced frames, expected $expected", expected, advanced, expected * 0.25)
        // One read: a frame may pass between two.
        main { assertEquals("the ruler follows the playback clock", model.playback.clockFrame.value, model.frame) }
        // The ready run starts at the engine's clock, which leads the audible frame by the latency.
        main { model.playback.readyRange.value?.let { assertTrue("ready $it", it.first <= model.playback.clockFrame.value + model.playback.latencyFrames + 1) } }
    }

    /** The AudioTrack takes samples in bursts (about 70 ms on the emulator); the display clock is
     *  extrapolated between them, so every vsync can show the frame being heard. */
    @Test fun displayFollowsTheAudioSmoothly() {
        compose.setContent { Box { VideoPlaybackHost(model.playback) } }
        compose.waitForIdle()
        playUntilPlaying()
        val frames = java.util.concurrent.atomic.AtomicInteger()
        val backwards = java.util.concurrent.atomic.AtomicInteger()
        val counting = java.util.concurrent.atomic.AtomicBoolean(true)
        main {
            val choreographer = android.view.Choreographer.getInstance()
            var seen = model.playback.frame.value
            var clock = model.playback.clockFrame.value
            choreographer.postFrameCallback(object : android.view.Choreographer.FrameCallback {
                override fun doFrame(frameTimeNanos: Long) {
                    if (!counting.get()) return
                    model.playback.frame.value.let { if (it != null && it !== seen) { frames.incrementAndGet(); seen = it } }
                    model.playback.clockFrame.value.let { if (it < clock) backwards.incrementAndGet(); clock = it }
                    choreographer.postFrameCallback(this)
                }
            })
        }
        val began = SystemClock.uptimeMillis()
        Thread.sleep(2000)
        counting.set(false)
        val seconds = (SystemClock.uptimeMillis() - began) / 1000.0
        assertTrue("still playing", main { model.playback.phase.value == VideoPlayback.Phase.Playing })
        val rate = frames.get() / seconds
        assertTrue("shown frames $rate per second", rate >= FPS * 0.8)
        assertEquals("the shown clock went back", 0, backwards.get())
    }

    @Test fun toggleWhilePreparingCancels() {
        main {
            model.togglePlay()
            assertTrue("phase ${model.playback.phase.value} right after Play", model.playback.phase.value is VideoPlayback.Phase.Preparing)
            model.togglePlay()
            assertEquals(VideoPlayback.Phase.Idle, model.playback.phase.value)
            assertFalse(model.isPlaying)
        }
        assertTrue(waitFor(5.0) { !model.busy })
        assertEquals("the playhead stays where playback was asked to start", 6L, committedFrame())
        Thread.sleep(500)
        assertEquals("a cancelled start never comes back", VideoPlayback.Phase.Idle, main { model.playback.phase.value })
        assertNull(main { model.error })
    }

    @Test fun pauseCommitsPlayhead() {
        playUntilPlaying()
        Thread.sleep(500)
        val stopped = main { model.togglePlay(); assertEquals(VideoPlayback.Phase.Idle, model.playback.phase.value); model.frame }
        assertTrue("stopped at $stopped", stopped > 6)
        assertTrue("playhead ${committedFrame()}, stopped at $stopped", waitFor(5.0) { !model.busy && model.sequence.optLong("playhead") / model.ticksPerFrame == stopped })
        assertEquals(stopped, main { model.frame })
    }

    @Test fun externalChangeStopsPlayback() {
        val media = main { model.media.size }
        playUntilPlaying()
        Thread.sleep(500)
        val library = File(app.filesDir, "Videos").path
        fun agent(vararg args: String): JSONObject {
            val reply = NativeVideos.call(16, 0, 0, JSONObject().put("library", library).put("args", JSONArray(args.toList())).toString().toByteArray())
            assertEquals(String(reply.bytes), 0, reply.status)
            return JSONObject(String(reply.bytes))
        }
        val inspected = agent("inspect", root.name)
        val version = inspected.optString("version").ifEmpty { inspected.optJSONObject("output")?.optString("version").orEmpty() }
        agent("run", root.name, JSONObject().put("version", version).put("id", "file.newColorMatte").put("params", JSONObject().put("color", "#2040c0").put("seconds", 1)).toString())
        // What VideosOffloadHandler posts after the agent tool runs.
        VideoUpdates.changed()
        assertTrue("phase ${main { model.playback.phase.value }}", waitFor(5.0) { model.playback.phase.value == VideoPlayback.Phase.Idle && !model.busy })
        assertEquals("the agent's matte is in Media", media + 1, main { model.media.size })
        assertTrue("the playhead was committed where playback stopped", committedFrame() > 6)
    }

    @Test fun onPausePausesWithoutResume() {
        playUntilPlaying()
        val owner = object : LifecycleOwner { val registry = LifecycleRegistry(this); override val lifecycle: Lifecycle get() = registry }
        val paused = main {
            owner.registry.currentState = Lifecycle.State.RESUMED
            owner.registry.addObserver(model.playback.lifecycleObserver())
            assertTrue(model.isPlaying)
            owner.registry.currentState = Lifecycle.State.STARTED // ON_PAUSE
            assertEquals(VideoPlayback.Phase.Idle, model.playback.phase.value)
            owner.registry.currentState = Lifecycle.State.RESUMED
            model.frame
        }
        Thread.sleep(500)
        assertEquals("never resumes by itself", VideoPlayback.Phase.Idle, main { model.playback.phase.value })
        assertTrue(waitFor(5.0) { !model.busy })
        assertEquals(paused, committedFrame())
    }

    @Test fun audioFocusLossPauses() {
        playUntilPlaying()
        assertFalse("the emulator should grant audio focus", main { model.playback.timerClock })
        // Another player (here: this test) takes transient focus, then gives it back.
        val audio = app.getSystemService(AudioManager::class.java)
        val other = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
            .setOnAudioFocusChangeListener {}.build()
        try {
            assertEquals(AudioManager.AUDIOFOCUS_REQUEST_GRANTED, audio.requestAudioFocus(other))
            assertTrue("phase ${main { model.playback.phase.value }}", waitFor(2.0) { model.playback.phase.value == VideoPlayback.Phase.Idle })
        } finally { audio.abandonAudioFocusRequest(other) }
        Thread.sleep(500)
        assertEquals("never resumes when focus comes back", VideoPlayback.Phase.Idle, main { model.playback.phase.value })
        assertTrue(waitFor(5.0) { !model.busy })
        // Headphones unplugged pauses too.
        playUntilPlaying()
        assertTrue(waitFor(1.0) { model.playback.frame.value != null })
        main { model.playback.noisyReceiver.onReceive(app, Intent(AudioManager.ACTION_AUDIO_BECOMING_NOISY)) }
        assertEquals(VideoPlayback.Phase.Idle, main { model.playback.phase.value })
        assertNotNull("the monitor keeps the paused frame", main { model.playback.frame.value })
    }

    @Test fun screenGoneStopsPlayback() {
        var layout by mutableIntStateOf(0)
        compose.setContent {
            when (layout) {
                0 -> Box { VideoPlaybackHost(model.playback) }
                1 -> Column { VideoPlaybackHost(model.playback) }
                else -> {}
            }
        }
        compose.waitForIdle()
        playUntilPlaying()
        // Moving between layouts (rotation, a wider window) keeps playing.
        main { layout = 1 }
        compose.waitForIdle()
        Thread.sleep(300)
        assertTrue("phase ${main { model.playback.phase.value }}", main { model.isPlaying })
        // The editor leaves composition (navigation drops the Production dialog): playback pauses.
        main { layout = 2 }
        compose.waitForIdle()
        assertTrue("phase ${main { model.playback.phase.value }}", waitFor(2.0) { model.playback.phase.value == VideoPlayback.Phase.Idle })
        assertTrue(waitFor(5.0) { !model.busy })
        assertTrue("the playhead was committed", committedFrame() >= 6)
    }

    @Test fun deadOutputRebuildsAndKeepsPlaying() {
        playUntilPlaying()
        val old = main { model.playback.audioTrack }
        assertNotNull(old)
        // What the display callback does once the writer dies on ERROR_DEAD_OBJECT.
        main { model.playback.restartAudio() }
        assertTrue("phase ${main { model.playback.phase.value }}", main { model.isPlaying })
        val rebuilt = main { model.playback.audioTrack }
        assertNotNull(rebuilt)
        assertTrue("a new track pulls from the same player", rebuilt !== old)
        val before = main { model.playback.clockFrame.value }
        Thread.sleep(500)
        assertTrue("the clock keeps running", main { model.playback.clockFrame.value } > before)
        assertTrue(main { model.isPlaying })
    }

    /** Runs [action] and returns the still and scrub renders it caused, once the model is idle. */
    private fun renders(action: () -> Unit): List<Pair<Long, Int?>> {
        val before = main { model.previewLog.toList() }
        main(action)
        assertTrue(waitFor(10.0) { !model.busy })
        val after = main { model.previewLog.toList() }
        // The log keeps the last 256: compare the tail past what was there before.
        return after.drop(before.size.coerceAtMost(after.size))
    }

    @Test fun updateSkipsUnchangedPreview() {
        // Nothing the still shows changed: two refreshes render nothing.
        val on = main { model.hardwareDecoding }
        assertEquals(emptyList<Pair<Long, Int?>>(), renders { model.setHardwareDecodingEnabled(on) })
        assertEquals(emptyList<Pair<Long, Int?>>(), renders { model.setHardwareDecodingEnabled(on) })
        // Selecting a clip is picture-neutral.
        val clip = main { model.tracks.flatMap { it.optJSONArray("items").objects() }.first().getLong("clip") }
        assertEquals(emptyList<Pair<Long, Int?>>(), renders { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(clip))) })
        assertEquals(clip, main { model.selected?.getLong("clip") })
        // The playhead moved: exactly one full-size still.
        assertEquals(listOf(10L to null), renders { model.run("playhead.set", JSONObject().put("frame", 10)) })
        assertEquals(listOf(11L to null), renders { model.run("playhead.step", JSONObject().put("frames", 1)) })
        // An edit changes the picture: it renders even at the same frame.
        assertEquals(listOf(11L to null), renders { model.run("edit.clear") })
    }

    @Test fun scrubRequestsSmallLatestWins() {
        main { for (frame in listOf(10L, 20L, 30L, 40L, 50L)) model.scrub(frame) }
        assertEquals("the playhead follows the drag", 50L, main { model.frame })
        assertTrue(waitFor(10.0) { model.previewLog.lastOrNull() == (50L to SCRUB_EDGE) && model.scrubImage != null })
        Thread.sleep(300)
        val requests = main { model.previewLog.takeLast(2) }
        assertEquals("the first touch, then only the newest", listOf(10L to SCRUB_EDGE, 50L to SCRUB_EDGE), requests)
        val image = main { model.scrubImage }!!
        assertTrue("scrub frame ${image.width}x${image.height}", maxOf(image.width, image.height) <= SCRUB_EDGE)
        // Release: the playhead commits, the full still renders and the small frame clears.
        assertTrue(main { model.endScrub(50) })
        assertTrue(waitFor(10.0) { !model.busy && model.scrubImage == null })
        assertEquals(50L, committedFrame())
        assertEquals(50L to null, main { model.previewLog.last() })
    }

    @Test fun cancelledDragCommitsOnceAndClears() {
        main { model.scrub(30) }
        assertTrue(waitFor(10.0) { model.scrubImage != null })
        val commits = renders {
            // The gesture was cancelled (onDragCancel), then a late end for the same drag arrives.
            assertTrue(model.endScrub(30))
            assertFalse("a second end for the same drag does nothing", model.endScrub(31))
        }
        assertEquals(listOf(30L to null), commits)
        assertEquals(30L, committedFrame())
        assertNull(main { model.scrubImage })
    }

    @Test fun unfinishedScrubIsClearedByPlay() {
        main { model.scrub(20) }
        assertTrue(waitFor(10.0) { model.scrubImage != null })
        // The drag never reported its end; Play is the safety net.
        main { model.togglePlay() }
        assertNull(main { model.scrubImage })
        assertTrue("phase ${main { model.playback.phase.value }}", waitFor(5.0) { model.playback.phase.value == VideoPlayback.Phase.Playing })
        assertFalse("the dropped scrub ends nothing", main { model.endScrub(20) })
    }

    @Test fun scrubWhilePlayingStopsPlayback() {
        playUntilPlaying()
        main { model.scrub(12) }
        assertFalse(main { model.isPlaying })
        assertEquals(12L, main { model.frame })
        main { model.endScrub(12) }
        assertTrue(waitFor(10.0) { !model.busy })
        assertEquals(12L, committedFrame())
    }

    @Test fun selectionWhilePlayingKeepsPlaying() {
        // From the start, so the whole 4 s matte is left: a loaded emulator must not reach the end
        // (which stops and commits) before the select lands.
        main { model.run("playhead.set", JSONObject().put("frame", 0)) }
        assertTrue(waitFor(10.0) { !model.busy && model.frame == 0L })
        playUntilPlaying()
        val clip = main { model.tracks.flatMap { it.optJSONArray("items").objects() }.first().getLong("clip") }
        val before = main { model.previewLog.size }
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(clip))) }
        assertTrue(waitFor(5.0) { !model.busy })
        assertTrue("phase ${main { model.playback.phase.value }}", main { model.isPlaying })
        assertEquals(clip, main { model.selected?.getLong("clip") })
        assertEquals("no still while playing", before, main { model.previewLog.size })
        // Nor scans the paused band while playing (it shows the live range; frames are cached).
        assertTrue("ranges ${main { model.readyRanges }} refreshed while playing", main { model.readyRanges.isEmpty() })
    }

    @Test fun readyRangesAfterPause() {
        playUntilPlaying()
        Thread.sleep(700)
        val stopped = main { model.togglePlay(); model.frame }
        assertTrue(waitFor(10.0) { !model.busy && model.sequence.optLong("playhead") / model.ticksPerFrame == stopped })
        val ranges = main { model.readyRanges }
        assertTrue("ready $ranges", ranges.isNotEmpty())
        assertTrue("ready $ranges covers the paused frame $stopped", ranges.any { stopped in it })
    }

    @Test fun dragCutOffWhileBusyCommitsWhenIdle() {
        main { model.scrub(20) }
        assertTrue(waitFor(10.0) { model.scrubImage != null })
        main {
            // An action starts (an agent edit, a commit): the ruler's gesture is cancelled and the
            // Timeline ends the drag through its finally block, while the model is busy.
            // (perform without run(), as syncFromEngine and commitPlayhead do: no abandonScrub)
            model.readScopes()
            assertTrue(model.busy)
            assertTrue(model.endScrub(20))
        }
        assertTrue(waitFor(10.0) { !model.busy && model.scrubImage == null })
        assertEquals("the cut-off drag's frame lands after the running action", 20L, committedFrame())
        assertFalse(main { model.endScrub(20) })
    }

    /**
     * A layout-mode change keeps the timeline's zoom and scroll (V4): zoomed to 8× and panned on the phone column, then the
     * wide rule lowered (wideMinWidthOverride 10 000 → 0, a mode change without a relaunch), the zoom is the same and the
     * frame at the viewport's leading edge, on the model and on screen, stays within one frame. iOS twin:
     * VideosUITests.testZoomAndScrollSurviveModeChange.
     */
    @Test fun modeChangeKeepsZoomAndScroll() {
        val dp = instrumentation.targetContext.resources.displayMetrics.density
        main { VideosLayout.wideMinWidthOverride = 10_000f }
        try {
            compose.setContent { SenkoTheme { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
            compose.waitForIdle()
            assertEquals(VideosLayoutMode.COMPACT, main { model.layoutMode })
            repeat(3) { compose.onNodeWithTag("videos.timeline.zoomIn", useUnmergedTree = true).performClick(); compose.waitForIdle() }
            assertEquals(8.0, main { model.timelineZoom }, 0.0)
            // The frame at the viewport's leading edge as drawn: how far the ruler (the content's full width) starts before
            // the viewport's left edge (its clipped bounds), less the 24 dp lead, at the ruler's dp a frame.
            fun shownLeadingFrame(): Long {
                val ruler = compose.onNodeWithTag("videos.timeline.ruler", useUnmergedTree = true).fetchSemanticsNode()
                val scale = (ruler.size.width / dp - 24f - 28f) / 96.0
                val offset = (ruler.boundsInRoot.left - ruler.positionInRoot.x) / dp
                return VideoTimelineMath.leadingFrame(offset, scale, 24f)
            }
            // A user pan on the tracks (below the ruler, which scrubs), right to left.
            val panel = compose.onNodeWithTag("videos.timeline.panel", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val rulerBounds = compose.onNodeWithTag("videos.timeline.ruler", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val y = rulerBounds.bottom + 30 * dp - panel.top
            compose.onNodeWithTag("videos.timeline.panel", useUnmergedTree = true).performTouchInput {
                swipe(Offset(width - 24 * dp, y), Offset(width - 24 * dp - 180 * dp, y), 400)
            }
            compose.waitForIdle()
            Thread.sleep(500)
            compose.waitForIdle()
            val leading = main { model.timelineLeadingFrame }
            assertTrue("the pan scrolled: leading $leading", leading > 0)
            assertTrue("compact shows ${shownLeadingFrame()}, the model $leading", kotlin.math.abs(shownLeadingFrame() - leading) <= 1)
            main { VideosLayout.wideMinWidthOverride = 0f }
            // The compose test clock drives recomposition: let it lay the new mode out.
            compose.waitForIdle()
            val area = compose.onNodeWithTag("videos.screen", useUnmergedTree = true).fetchSemanticsNode().size
            assertTrue("wide: ${main { model.layoutMode }} at ${area.width / dp} × ${area.height / dp} dp, rule ${main { VideosLayout.wideMinWidth }}",
                waitFor(5.0) { model.layoutMode == VideosLayoutMode.WIDE })
            compose.waitForIdle()
            Thread.sleep(500)
            compose.waitForIdle()
            assertEquals("the zoom", 8.0, main { model.timelineZoom }, 0.0)
            val after = main { model.timelineLeadingFrame }
            assertTrue("the model's leading frame $leading → $after", kotlin.math.abs(after - leading) <= 1)
            assertTrue("wide shows ${shownLeadingFrame()}, was $leading", kotlin.math.abs(shownLeadingFrame() - leading) <= 1)
        } finally { main { VideosLayout.wideMinWidthOverride = null } }
    }

    @Test fun mergeReadyRanges() {
        assertEquals(listOf(0L..10L, 20L..30L), mergeRanges(listOf(20L..25L, 5L..10L, 0L..4L, 24L..30L)))
        assertEquals(listOf(0L..9L), mergeRanges(listOf(0L..9L, 3L..4L)))
        assertEquals(emptyList<LongRange>(), mergeRanges(emptyList()))
    }

    private companion object { const val FPS = 24 }
}
