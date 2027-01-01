package com.usesenko.app.videos

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Videos History (V4) through the real VideosScreen on the "Transport fixture" (1280×720 at 24 fps, a 6 s matte on V1
 * under a 2 s "Senko" title on V2, playhead at 12). The fixture is built in its own engine session and opened from the
 * library, so History starts at "Opened". The Project menu's History (`videos.menu.history`) opens the sheet: rows
 * `videos.history.row.<n>`, Done `videos.history.done`. Screenshots go to /data/local/tmp/videos-v4-history-*.png.
 * iOS twin: testHistoryEmptyAfterOpen and testHistorySheetJumpsBack in src/ios/SenkoUITests/VideosUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideoHistoryDeviceTest {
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

    /** Polls [done] on the test thread (it may read the semantics tree). */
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
    }

    @After fun tearDown() {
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
    private fun config(tag: String) = node(tag).fetchSemanticsNode().config
    private fun enabled(tag: String) = !config(tag).contains(SemanticsProperties.Disabled)
    /** A row's text (its label, merged into the row). */
    private fun label(index: Int) = compose.onNodeWithTag("videos.history.row.$index").fetchSemanticsNode().config
        .getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty()
    private fun selected(index: Int) = compose.onNodeWithTag("videos.history.row.$index").fetchSemanticsNode().config.getOrNull(SemanticsProperties.Selected) == true
    private fun state(index: Int) = compose.onNodeWithTag("videos.history.row.$index").fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription).orEmpty()

    private fun clips(): List<JSONObject> = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items").objects() }

    private fun openHistory() {
        assertTrue("idle", poll(15.0) { !main { model.busy } })
        node("videos.editor.title").performClick()
        assertTrue("History in the menu", poll(5.0) { exists("videos.menu.history") == 1 })
        node("videos.menu.history").performClick()
        assertTrue("the sheet's base row", poll(5.0) { exists("videos.history.row.0") == 1 })
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-$name.png").close()
        Thread.sleep(1200)
    }

    /** A freshly opened project: the sheet lists only the base row, and it is the current one. */
    @Test fun historyEmptyAfterOpen() {
        launch()
        openHistory()
        assertEquals("Opened", label(0))
        assertTrue("the base row is the current step", selected(0))
        assertEquals("no steps yet", 0, exists("videos.history.row.1"))
        shot("v4-history-empty")
        node("videos.history.done").performClick()
        assertTrue("the sheet closed", poll(5.0) { exists("videos.history.row.0") == 0 })
    }

    /** Two splits, then History › the first split: the second is undone in one jump (greyed, still listed), the timeline
     *  loses the clip it made, and Redo can bring it back. */
    @Test fun historySheetJumpsBack() {
        launch()
        val matte = clips().single().getLong("clip")
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(matte))) }
        assertTrue(waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == matte })
        val start = clips().size
        assertTrue("Split enabled", poll(10.0) { enabled("videos.tool.split") })
        node("videos.tool.split").performClick()
        assertTrue("first split", waitFor(15.0) { !model.busy && clips().size > start })
        val afterOne = clips().size
        repeat(6) {
            assertTrue(poll(10.0) { enabled("videos.transport.next") })
            node("videos.transport.next").performClick()
        }
        assertTrue("Split enabled", poll(10.0) { !main { model.busy } && enabled("videos.tool.split") })
        node("videos.tool.split").performClick()
        assertTrue("second split", waitFor(15.0) { !model.busy && clips().size > afterOne })
        val revision = main { model.snapshot.optLong("revision") }

        openHistory()
        assertEquals(listOf("Opened", "Split", "Split"), (0..2).map { label(it) })
        assertEquals("only the two splits", 0, exists("videos.history.row.3"))
        assertTrue("the last split is the current step", selected(2))
        shot("v4-history-sheet")
        node("videos.history.row.1").performClick()
        assertTrue("the first split is current", poll(15.0) { !main { model.busy } && selected(1) })
        assertFalse(selected(2))
        assertEquals("the undone step stays listed", 1, exists("videos.history.row.2"))
        assertEquals("Undone", state(2))
        assertEquals("one jump, one revision", revision + 1, main { model.snapshot.optLong("revision") })
        shot("v4-history-jumped")
        node("videos.history.done").performClick()
        assertTrue("the sheet closed", poll(5.0) { exists("videos.history.row.0") == 0 })
        assertEquals("one clip fewer", afterOne, clips().size)
        assertTrue("Redo can bring the second split back", main { model.snapshot.optBoolean("canRedo") })
        if (exists("videos.redo") == 1) assertTrue("the header's Redo is on", poll(10.0) { enabled("videos.redo") })
    }
}
