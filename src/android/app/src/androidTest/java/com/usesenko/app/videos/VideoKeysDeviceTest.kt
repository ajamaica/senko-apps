package com.usesenko.app.videos

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.KeyInjectionScope
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.withKeyDown
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * V4 Task 12 on a device: hardware keys (`performKeyInput`) through the real VideosScreen on the "Transport fixture"
 * (1280×720 at 24 fps, a 6 s matte on V1 under a 2 s "Senko" title on V2, playhead at 12). The keys reach the editor's
 * focus target `videos.editor.keys` (VideoKeys.kt): a key the editor gets only while that target (or a field in it) has the
 * focus, so each key that lands also shows the target holds it (a plain focus target has no Focused semantics). Screenshots go to /data/local/tmp/videos-v4-keys-*.png.
 * iOS twin: testSpacePlaysAndPauses, testSSplitsAtPlayhead, testIAndOMarkRange, testKeysGoToInlineTitle (VideosUITests).
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class VideoKeysDeviceTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File

    private fun <T> main(block: () -> T): T {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) return block()
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(20)
        }
        return true
    }

    private fun poll(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (true) {
            compose.waitForIdle()
            if (runCatching(done).getOrDefault(false)) return true
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(50)
        }
    }

    private fun launch() {
        root = videoFixture(app, "Transport fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        compose.setContent { SenkoTheme { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
        compose.waitForIdle()
        assertTrue("idle", waitFor(20.0) { !model.busy })
        Thread.sleep(300)
        assertEquals(1, exists("videos.editor.keys"))
    }

    @After fun tearDown() {
        main { VideosLayout.wideMinWidthOverride = null }
        if (!::model.isInitialized) return
        main { model.playback.stop() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    private fun exists(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
    private fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true)
    private fun focused(tag: String) = node(tag).fetchSemanticsNode().config.getOrNull(SemanticsProperties.Focused) == true
    private fun label(tag: String) = node(tag).fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString().orEmpty()
    private fun editable(tag: String) = node(tag).fetchSemanticsNode().config.getOrNull(SemanticsProperties.EditableText)?.text.orEmpty()
    private fun clips(): List<JSONObject> = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items").objects() }
    private val tpf get() = main { model.ticksPerFrame }
    private fun mark(name: String): Long? = main { model.snapshot.opt(name) as? Number }?.toLong()

    /** Keys into the editor's key target (the keys go to whatever has the focus, as a hardware keyboard's do). */
    private fun keys(tag: String = "videos.editor.keys", block: KeyInjectionScope.() -> Unit) {
        node(tag).performKeyInput(block)
        compose.waitForIdle()
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-v4-keys-$name.png").close()
        Thread.sleep(1200)
    }

    @Test fun spacePlaysAndPauses() {
        launch()
        assertFalse(main { model.isPlaying })
        keys { pressKey(Key.Spacebar) }
        assertTrue("Space plays", waitFor(10.0) { model.isPlaying })
        keys { pressKey(Key.Spacebar) }
        assertTrue("Space pauses", waitFor(10.0) { !model.isPlaying && !model.busy })
        // → and ← step one frame from where playback stopped.
        val stopped = main { model.frame }
        keys { pressKey(Key.DirectionRight) }
        assertTrue("→ steps one frame: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame == stopped + 1 })
        keys { pressKey(Key.DirectionLeft) }
        assertTrue("← steps back", waitFor(10.0) { !model.busy && model.frame == stopped })
        assertNull(main { model.error })
    }

    @Test fun sSplitsAtPlayhead() {
        launch()
        val matte = clips().single().getLong("clip")
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(matte))) }
        assertTrue(waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == matte })
        keys { pressKey(Key.S) }
        assertTrue("S splits the matte at the playhead: ${clips().size}", waitFor(15.0) { !model.busy && clips().size == 2 })
        assertEquals("the cut is at the playhead", 12L * tpf, clips().minByOrNull { it.getLong("start") }!!.getLong("end"))
        keys { withKeyDown(Key.CtrlLeft) { pressKey(Key.Z) } }
        assertTrue("Ctrl+Z undoes the split", waitFor(15.0) { !model.busy && clips().size == 1 })
        assertNull(main { model.error })
    }

    @Test fun iAndOMarkRange() {
        launch()
        keys { pressKey(Key.I) }
        assertTrue("I marks the in point at 12: ${mark("inPoint")}", waitFor(10.0) { !model.busy && (model.snapshot.opt("inPoint") as? Number)?.toLong() == 12L * model.ticksPerFrame })
        assertTrue("the ruler shows the in flag", poll(5.0) { exists("videos.timeline.in") == 1 })
        assertEquals(app.getString(R.string.videos_choice_in_point), label("videos.timeline.in"))
        // ⇧→: one second, 24 frames at this sequence's 24 fps.
        keys { withKeyDown(Key.ShiftLeft) { pressKey(Key.DirectionRight) } }
        assertTrue("⇧→ steps 24 frames: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame == 36L })
        keys { pressKey(Key.O) }
        assertTrue("O marks the out point at 36", waitFor(10.0) { !model.busy && (model.snapshot.opt("outPoint") as? Number)?.toLong() == 36L * model.ticksPerFrame })
        assertTrue("the ruler shows both flags and the band", poll(5.0) { exists("videos.timeline.out") == 1 && exists("videos.timeline.inOut") == 1 })
        assertEquals(app.getString(R.string.videos_choice_out_point), label("videos.timeline.out"))
        shot("marks")
        keys { withKeyDown(Key.AltLeft) { pressKey(Key.X) } }
        assertTrue("Alt+X clears both", waitFor(10.0) { !model.busy && model.snapshot.opt("inPoint") !is Number && model.snapshot.opt("outPoint") !is Number })
        assertTrue("the flags go", poll(5.0) { exists("videos.timeline.in") == 0 && exists("videos.timeline.out") == 0 })
        assertNull(main { model.error })
    }

    /** A title being typed on the preview has every key: S, Space and Ctrl+B type or stay the field's, nothing splits or
     *  plays, and the session never ends under them. Its end hands the keys back to the editor. */
    @Test fun keysGoToInlineTitle() {
        launch()
        val title = main {
            model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.firstNotNullOf { VideoTitleModel.firstTitle(it) }
        }
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(title.clip))) }
        assertTrue(waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == title.clip })
        main { model.titles.begin(title, "Senko", inline = true) }
        assertTrue("the field is up and focused", poll(10.0) { exists("videos.preview.titleField") == 1 && focused("videos.preview.titleField") })
        val before = main { model.tracks.sumOf { it.optJSONArray("items").objects().size } }
        keys("videos.preview.titleField") { pressKey(Key.S) }
        keys("videos.preview.titleField") { pressKey(Key.Spacebar) }
        keys("videos.preview.titleField") { withKeyDown(Key.CtrlLeft) { pressKey(Key.B) } }
        keys("videos.preview.titleField") { pressKey(Key.I) }
        assertTrue("the field took the keys: ${editable("videos.preview.titleField")}", poll(5.0) { editable("videos.preview.titleField") == "Senkos i" })
        assertTrue("the session is still open", main { model.titles.editing != null })
        assertTrue("the field keeps the focus", focused("videos.preview.titleField"))
        assertFalse("nothing played", main { model.isPlaying })
        Thread.sleep(500)
        assertEquals("nothing split", before, main { model.tracks.sumOf { it.optJSONArray("items").objects().size } })
        assertTrue("no in point", main { model.snapshot.opt("inPoint") !is Number })
        node("videos.preview.titleDone").performClick()
        assertTrue("the typing lands", waitFor(10.0) { model.titles.editing == null && !model.busy && !model.titles.queuePending })
        // The editor has the keys again (the target took the focus back): Space plays.
        Thread.sleep(500)
        keys { pressKey(Key.Spacebar) }
        assertTrue("Space plays again", waitFor(10.0) { model.isPlaying })
        assertNull(main { model.error })
    }

    /** The key target is above every arrangement: wide, then back to compact, it keeps (or takes back) the focus. */
    @Test fun keysSurviveLayoutChanges() {
        launch()
        main { VideosLayout.wideMinWidthOverride = 300f }
        assertTrue("wide", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.WIDE })
        keys { pressKey(Key.DirectionRight) }
        assertTrue("→ in wide", waitFor(10.0) { !model.busy && model.frame == 13L })
        main { VideosLayout.wideMinWidthOverride = 100_000f }
        assertTrue("compact", poll(10.0) { main { model.layoutMode } != VideosLayoutMode.WIDE })
        keys { pressKey(Key.DirectionLeft) }
        assertTrue("← after the change", waitFor(10.0) { !model.busy && model.frame == 12L })
        assertNull(main { model.error })
    }
}
