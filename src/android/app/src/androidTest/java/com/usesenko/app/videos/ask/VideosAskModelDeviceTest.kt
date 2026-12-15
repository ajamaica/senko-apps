package com.usesenko.app.videos.ask

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.videos.VideoProject
import com.usesenko.app.videos.VideoUpdates
import com.usesenko.app.videos.VideosModel
import com.usesenko.app.videos.VideosScreen
import com.usesenko.app.videos.videoFixture
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Ask Senko's editor half in Videos on the real engine and VideosModel (V5 Task 6, ported to the chat panel's host in phase 4
 * Task 9), with the "Transport fixture" (1280×720 at 24 fps, a 6 s matte on V1 under a 2 s title, playhead at 12). The panel's
 * host ([VideosEditorHost], made by VideosModel.openAsk) is driven as the chat engine drives it: beginMessage, one handle per
 * tool call, endMessage. One "Senko Edit" step and the panel's Undo, a step after a background push, a squash the engine
 * refuses (`historyLimitTest`), the transport while Ask holds the editor (Play and the ruler work, their playhead waits for
 * the release, the frame steps are refused, the monitor shows the waiting frame, Done waits for it, Senko's change stops
 * playback), History and every edit entry point locked, Done and backgrounding past the bound (R9), and the panel going with
 * the screen. The host's rules are the JVM VideosEditorHostTest's. iOS twin: SenkoTests/Videos/VideosAskPanelTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideosAskModelDeviceTest {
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

    private val past: List<String> get() = main { model.snapshot.optJSONObject("history")?.optJSONArray("past") }
        .let { a -> if (a == null) emptyList() else List(a.length()) { a.optString(it) } }
    private val matte: Long get() = main { model.sequence.optJSONArray("video")!!.optJSONObject(0).optJSONArray("items")!!.optJSONObject(0).optLong("clip") }
    private val revision: Long get() = main { model.snapshot.optLong("revision") }
    private val playhead: Long get() = main { model.sequence.optLong("playhead") / model.ticksPerFrame }
    private val dirty: Boolean get() = main { model.snapshot.optJSONObject("project")!!.optBoolean("dirty") }

    private fun launch() {
        root = videoFixture(app, "Transport fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
    }

    /** The panel's host on the open project, through VideosModel.openAsk on the whole sequence. */
    private fun host(): VideosEditorHost {
        main { model.openAsk(VideosAskScope.Sequence) }
        assertTrue("the panel opened", waitFor(10.0) { model.askPanel.host != null && model.askOpen })
        return main { model.askPanel.host!! }
    }

    // As the chat engine drives the host: one message, a call per tool call, the outcome.
    private fun VideosEditorHost.begin() = main { beginMessage() }
    private fun VideosEditorHost.call(args: JSONObject): EditorHostToolResult = runBlocking(Dispatchers.Main) { handle(VideosAsk.TOOL_NAME, args.toString()) }
    private fun VideosEditorHost.effect(clip: Long, effect: String) =
        call(JSONObject().put("action", "edit").put("commands", """[{"id":"effects.apply","params":{"clips":[$clip],"effect":"$effect"}}]"""))
    private fun VideosEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        runBlocking(Dispatchers.Main) { endMessage(outcome); settled() }
        assertTrue("the squash", waitFor(20.0) { !model.askHolding && !model.busy })
    }
    private fun VideosEditorHost.undoNow() {
        runBlocking(Dispatchers.Main) { undo(); settled() }
        assertTrue(waitFor(10.0) { !model.busy })
    }
    private val VideosEditorHost.undoOn get() = main { state.undo.value } == EditorPanelUndo.Available

    @After fun tearDown() {
        if (!::model.isInitialized) return
        main { model.dropAsk(); model.playback.stop() }
        waitFor(30.0) { !model.busy && !model.askHolding }
        main { model.close() }
        waitFor(30.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    // One step, Undo, a refused squash

    @Test fun askEditsAsOneStepAndUndoTakesItBack() {
        launch()
        val before = past
        val updates = VideoUpdates.changes.value
        val host = host()
        host.begin()
        val first = host.effect(matte, "tint")
        assertTrue(first.text, first.success)
        assertTrue(first.text, first.text.contains("\"ok\":true"))
        assertTrue(host.effect(matte, "gaussian_blur").success)
        host.end()
        assertEquals("both batches are one step", before + "Senko Edit", past)
        assertFalse("saved", dirty)
        assertTrue(host.undoOn)
        assertFalse("Ask's own edits show no Senko banner", main { model.senkoUpdate })
        assertEquals("nor post a change notice", updates, VideoUpdates.changes.value)
        host.undoNow()
        assertEquals("one Undo takes the whole message back", before, past)
    }

    /** Mask tracking pushes History from a background job: Ask's next steps still count as its own, so they fold into one
     *  step with Undo on (final fix I1: the adapter's serial counts the job's push). iOS twin: testAskAfterBackgroundPushSquashes. */
    @Test fun askAfterBackgroundPushSquashes() {
        launch()
        main { model.run("masks.add", JSONObject().put("clip", matte).put("shape", "rectangle").put("effect", "opacity")
            .put("center", JSONArray().put(640).put(360)).put("size", JSONArray().put(200).put(120))) }
        assertTrue(waitFor(10.0) { !model.busy })
        // A flat matte loses the track at once, but the job still pushes its "Track Mask" step.
        main { model.trackMask(JSONObject().put("clip", matte).put("effect", "opacity").put("mask", 0).put("frames", 3)) }
        assertTrue(waitFor(30.0) { !model.busy })
        assertEquals("Track Mask", past.last())
        val before = past
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        assertTrue(host.effect(matte, "gaussian_blur").success)
        host.end()
        assertEquals("Senko's steps fold into one", before + "Senko Edit", past)
        assertTrue("Undo is on", host.undoOn)
    }

    @Test fun squashRefusedKeepsSteps() {
        launch()
        runBlocking { model.setHistoryLimitForTesting(1) }
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        assertTrue(host.effect(matte, "gaussian_blur").success)
        host.end()
        assertEquals("the trimmed History keeps Senko's last step, unfolded", listOf("Senko Edit"), past)
        assertEquals("no single-step Undo", EditorPanelUndo.Unavailable("The video changed since, so Undo is off."), main { host.state.undo.value })
    }

    // Holding the editor

    /**
     * Every edit entry point is refused while Ask holds the editor, never queued to land after the release on top of
     * Senko's step (review I-1): a History jump, `run`, header Undo and Redo, a control's edit (`runEdit`, `runAllEdits`),
     * a title, the timeline's select and trim (the title queue), a preview gesture's commit (`runCommit`).
     */
    @Test fun historyAndEditsWaitWhileAskHolds() {
        launch()
        // Something to redo: one step taken back before Ask.
        main { model.run("effects.apply", JSONObject().put("clips", JSONArray().put(matte)).put("effect", "tint")) }
        assertTrue(waitFor(10.0) { !model.busy })
        main { model.run("edit.undo") }
        assertTrue(waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") })
        main { model.run("effects.apply", JSONObject().put("clips", JSONArray().put(matte)).put("effect", "gaussian_blur")) }
        assertTrue(waitFor(10.0) { !model.busy })
        val selection = main { model.sequence.optJSONArray("selection").toString() }
        val before = past
        val host = host()
        host.begin()
        // Reading takes no lock: the lock starts at Senko's first change.
        assertTrue(host.call(JSONObject().put("action", "outline")).success)
        assertFalse("a read doesn't hold the editor", main { model.askHolding })
        host.effect(matte, "tint").let { assertTrue(it.text, it.success) }
        assertTrue(waitFor(10.0) { model.askHolding })
        assertTrue(main { model.history.locked })
        val at = revision
        val clip = matte
        var committed: Boolean? = null
        main {
            model.history.jump(0)
            model.run("edit.undo")
            model.undo()
            model.redo()
            model.runEdit("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
            model.runAllEdits(listOf("effects.apply" to JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint")))
            model.titles.addTitle("Title")
            model.timeline.select(clip)
            model.timeline.trim(clip, com.usesenko.app.videos.VideoEdge.OUT, -model.ticksPerFrame * 6, ripple = false)
            model.previewTool.host.runCommit(listOf("timeline.select" to JSONObject().put("clips", JSONArray().put(clip))), null) { committed = it }
        }
        assertEquals("the preview's commit is refused at once", false, main { committed })
        assertFalse("nothing waits in the title queue", main { model.titles.queuePending })
        Thread.sleep(400)
        assertEquals("nothing reached the engine while Ask holds", at, revision)
        host.end(EditorMessageOutcome.STOPPED)
        Thread.sleep(800)
        assertTrue(waitFor(10.0) { !model.busy })
        assertEquals("nothing ran after the release either: only Senko's own step", before + "Senko Edit", past)
        assertEquals(selection, main { model.sequence.optJSONArray("selection").toString() })
        assertFalse(main { model.history.locked })
    }

    /** Transport stays usable: playback and the ruler are reads; the playhead they leave waits, then commits at the release. */
    @Test fun transportUsableWhileAskHolds() {
        launch()
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        assertTrue(waitFor(10.0) { model.askHolding })
        val at = revision
        assertTrue("the ruler scrubs while Ask holds", main { model.scrub(40) })
        assertTrue("the ruler renders", waitFor(10.0) { model.scrubImage != null })
        main { model.endScrub(40) }
        assertEquals("the commit waits for the release", 40L, main { model.pendingPlayhead })
        assertEquals(40L, main { model.frame })
        main { model.togglePlay() }
        assertTrue("Play starts while Ask holds", main { model.isPlaying })
        Thread.sleep(400)
        main { model.togglePlay() }
        assertTrue(waitFor(5.0) { !model.isPlaying })
        val parked = main { model.pendingPlayhead }
        assertNotNull(parked)
        main { model.stepFrame(1) }
        Thread.sleep(300)
        assertEquals("no playhead write reached the engine mid-run", at, revision)
        assertEquals("the frame step is refused, not deferred", parked, main { model.pendingPlayhead })
        // A ruler tap moves the playhead as a scrub does: shown now, committed at the release.
        main { model.seek(60) }
        assertEquals(60L, main { model.pendingPlayhead })
        assertEquals(60L, main { model.frame })
        assertEquals(at, revision)
        host.end(EditorMessageOutcome.STOPPED)
        assertTrue(waitFor(10.0) { !model.busy && model.pendingPlayhead == null })
        Thread.sleep(300)
        assertTrue(waitFor(10.0) { !model.busy })
        assertEquals("committed at the release, nothing queued after it", 60L, playhead)
        assertTrue("the playhead the release committed leaves Undo on", host.undoOn)
    }

    /** Scrubbing between two of Senko's edits doesn't make the second one stale: still one "Senko Edit". */
    @Test fun scrubBetweenEditsKeepsOneStep() {
        launch()
        val before = past
        val clip = matte
        val host = host()
        host.begin()
        assertTrue(host.effect(clip, "tint").success)
        main { model.scrub(30) }
        waitFor(5.0) { model.scrubImage != null }
        main { model.endScrub(30) }
        val second = host.effect(clip, "gaussian_blur")
        assertTrue(second.text, second.success)
        assertFalse(second.text, second.text.contains("stale_revision"))
        host.end()
        assertEquals(before + "Senko Edit", past)
        assertTrue(waitFor(10.0) { !model.busy && model.pendingPlayhead == null })
        assertEquals(30L, playhead)
    }

    /** A batch landing while a scrubbed playhead waits: the monitor's still is rendered at that frame, not the engine's. */
    @Test fun scrubbedFrameStaysOnTheMonitorAfterABatch() {
        launch()
        val clip = matte
        val host = host()
        host.begin()
        // The scrub first: Senko's first change takes the editor with the scrubbed frame waiting.
        main { model.scrub(100) }
        waitFor(5.0) { model.scrubImage != null }
        main { model.endScrub(100) }
        assertTrue(host.effect(clip, "tint").success)
        assertEquals(100L, main { model.frame })
        assertEquals("the still after the batch is the parked frame's", 100L to null, main { model.previewLog.lastOrNull { it.second == null } })
        host.end()
        assertTrue(waitFor(10.0) { !model.busy && model.pendingPlayhead == null })
        assertEquals(100L, playhead)
    }

    /** Playing while Ask holds the editor: Senko's next change stops playback (its picture is stale), and the frame waits
     *  for the release. (Before the first change Senko pauses playback and commits it there: the lock starts then.) */
    @Test fun askEditStopsPlayback() {
        launch()
        val clip = matte
        val host = host()
        host.begin()
        assertTrue(host.effect(clip, "tint").success)
        assertTrue(main { model.askHolding })
        main { model.togglePlay() }
        Thread.sleep(300)
        assertTrue("Play plays while Ask holds", main { model.isPlaying })
        assertTrue(host.effect(clip, "gaussian_blur").success)
        assertFalse("Senko's change stopped playback", main { model.isPlaying })
        val parked = main { model.pendingPlayhead }
        assertNotNull("its frame waits for the release", parked)
        host.end()
        assertTrue(waitFor(10.0) { !model.busy && model.pendingPlayhead == null })
        assertEquals(parked, playhead)
    }

    // The way out (R9)

    /**
     * Done mid-message with a reply that outlives Stop (no chat ends this message): past the bound the host is abandoned,
     * what landed squashed into one step and saved, and the close goes ahead, the playhead the person moved committed first.
     * A late end is a no-op, and the detached host never holds again. iOS twin: testDonePastTheBound.
     */
    @Test fun donePastTheBoundAbandonsSquashesAndCloses() {
        launch()
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        assertTrue(model.askHolding)
        main { model.scrub(30) }
        waitFor(5.0) { model.scrubImage != null }
        main { model.endScrub(30) }
        main { model.close() }
        assertTrue("no host may take the editor while it closes", main { model.askClosing })
        assertTrue("Done closed the project", waitFor(40.0) { !model.open && !model.busy && !model.askClosing })
        assertTrue(host.detached)
        assertNull("the panel's host and chat went with the project", main { model.askPanel.host })
        assertNull(main { model.askPanel.session })
        runBlocking(Dispatchers.Main) { host.endMessage(EditorMessageOutcome.STOPPED); host.settled() }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(waitFor(30.0) { model.open && !model.busy })
        assertEquals("the playhead moved during Ask was committed before the close", 30L, playhead)
        assertTrue("Senko's step reached the file", main { model.sequence.toString() }.contains("tint"))
        assertFalse("a detached host never holds again", host.effect(matte, "gaussian_blur").success)
        assertFalse(main { model.askHolding })
    }

    /** A second close while one runs joins it: both callers' callbacks run once the project has closed (Photos' fix round). */
    @Test fun aSecondCloseJoinsTheRunningOne() {
        launch()
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        var first = false; var second = false
        main { model.close { first = true }; model.close { second = true } }
        runBlocking(Dispatchers.Main) { host.endMessage(EditorMessageOutcome.STOPPED) }
        assertTrue("both callbacks ran", waitFor(30.0) { first && second && !model.open })
    }

    /** The app going to the background mid-message (R9): Ask stops, folds what it did into one saved step and lets go;
     *  the host stays, so the reopened panel shows the latest Undo. */
    @Test fun backgroundMidRunSquashesAndSaves() {
        launch()
        val before = past
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        main { model.enteredBackground() }
        assertFalse("the panel closed with its chat", main { model.askOpen })
        // The chat ends the stopped message.
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals("what landed is one step", before + "Senko Edit", past)
        assertFalse("and saved", dirty)
        assertSame("the host stays", host, main { model.askPanel.host })
        main { model.openAsk() }
        assertTrue(waitFor(10.0) { model.askOpen })
        assertSame(host, main { model.askPanel.host })
        assertTrue(host.undoOn)
    }

    /** Backgrounding with a reply that outlives Stop: past the bound the host is abandoned and dropped, its step saved; the
     *  panel opens again on a new host, whose message is its own step (iOS fix round twin). */
    @Test fun backgroundPastTheBoundSavesAndAskStillWorks() {
        launch()
        val before = past
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        main { model.enteredBackground() }
        assertTrue("abandoned past the bound", waitFor(40.0) { host.detached && !model.askHolding && !model.busy && model.askPanel.host == null })
        assertEquals(before + "Senko Edit", past)
        assertFalse(dirty)
        val fresh = host()
        assertTrue("a new host", fresh !== host)
        fresh.begin()
        assertTrue(fresh.effect(matte, "gaussian_blur").success)
        fresh.end()
        assertEquals(before + "Senko Edit" + "Senko Edit", past)
    }

    /** The screen leaving for good lets go of the panel; a running message stops and folds (review I-5). */
    @Test fun screenGoingAwayDropsAsk() {
        launch()
        var shown by mutableStateOf(true)
        compose.setContent { SenkoTheme { Box(Modifier.fillMaxSize()) { if (shown) VideosScreen(onClose = {}, model = model) } } }
        compose.waitForIdle()
        val before = past
        val host = host()
        host.begin()
        assertTrue(host.effect(matte, "tint").success)
        main { shown = false }
        compose.waitForIdle()
        assertNull("the panel went with the screen", main { model.askPanel.host })
        assertTrue(waitFor(40.0) { host.detached && !model.askHolding && !model.busy })
        assertEquals(before + "Senko Edit", past)
    }
}
