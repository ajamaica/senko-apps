package com.usesenko.app.videos

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.compose.ui.test.swipe
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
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
 * V3 timeline (Task 11) through the real VideosScreen on the "Transport fixture" (1280×720 at 24 fps, a 6 s matte on V1
 * under a 2 s "Senko" title on V2, playhead at 12), with the matte cut at 3 s for the two-clip cases. Each edit is checked
 * in the engine's snapshot, and one Undo puts it back. Screenshots go to /data/local/tmp/videos-v3-*.png.
 * iOS twin: the V3 timeline tests in src/ios/SenkoUITests/VideosUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideoTimelineDeviceTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private val dp get() = instrumentation.targetContext.resources.displayMetrics.density

    private fun <T> main(block: () -> T): T {
        // Already on the main thread (inside waitFor): read directly.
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

    /** Polls [done] on the test thread (it may read the semantics tree; model reads go through [main]). */
    private fun poll(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (true) {
            compose.waitForIdle()
            if (runCatching(done).getOrDefault(false)) return true
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(50)
        }
    }

    private fun launch(placed: Boolean = true, videoTracks: Int = 2, audioTracks: Int = 1) {
        root = videoFixture(app, "Transport fixture", 12, width = 1280, height = 720, matteSeconds = 6, placed = placed, videoTracks = videoTracks, audioTracks = audioTracks)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        compose.setContent { SenkoTheme { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
        compose.waitForIdle()
        if (placed) assertTrue("overlays", waitFor(20.0) { !model.busy && model.previewTool.overlays.any { it.isLayer } })
        Thread.sleep(300)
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
    private fun bounds(tag: String): Rect = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
    private fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true)

    private fun run(id: String, params: JSONObject) {
        main { model.run(id, params) }
        assertTrue(model.error ?: "$id timed out", waitFor(40.0) { !model.busy })
        compose.waitForIdle()
    }

    private fun v1(): JSONObject = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!! }
    private fun clips(): List<JSONObject> = v1().optJSONArray("items").objects()
    private fun transitions(): List<JSONObject> = v1().optJSONArray("transitions").objects()

    /** Cuts the matte at 3 s (frame 72): A 0–72 then B 72–144 on V1; A selected. Returns (A, B). */
    private fun split(): Pair<Long, Long> {
        val matte = clips().single().getLong("clip")
        run("timeline.razor", JSONObject().put("time", 72 * main { model.ticksPerFrame }).put("clip", matte))
        val (a, b) = clips().sortedBy { it.getLong("start") }.map { it.getLong("clip") }
        run("timeline.select", JSONObject().put("clips", JSONArray().put(a)))
        assertEquals(listOf(72L, 72L), clips().map { it.getLong("durationFrames") })
        assertTrue(poll(5.0) { exists("videos.timeline.trim.out") == 1 })
        return a to b
    }
    private fun clip(id: Long) = clips().first { it.getLong("clip") == id }

    private fun undo() {
        node("videos.undo").performClick()
        assertTrue("undo", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") })
        compose.waitForIdle()
    }

    /** Drags [tag] by [dx] dp from (its centre x, [y] of its height), in steps; [before] runs while the finger is still down. */
    private fun drag(tag: String, dx: Float, y: Float = 0.5f, before: () -> Unit = {}) {
        val n = node(tag)
        n.performTouchInput { down(Offset(width / 2f, height * y)) }
        repeat(8) { n.performTouchInput { moveBy(Offset(dx * dp / 8, 0f)) } }
        compose.waitForIdle()
        before()
        n.performTouchInput { up() }
        compose.waitForIdle()
    }

    /** Zoomed to 16× the whole sequence still scrolls (the bounded window and its "Showing" line are gone): the later
     *  clip, culled at first, comes into view after pans that start on the earlier clip (a pan on a clip scrolls). */
    @Test fun timelineScrollsWholeSequence() {
        launch()
        val (a, b) = split()
        repeat(4) { node("videos.timeline.zoomIn").performClick(); compose.waitForIdle() }
        assertTrue("16×: zoom in is spent", poll(5.0) { node("videos.timeline.zoomIn").fetchSemanticsNode().config.contains(androidx.compose.ui.semantics.SemanticsProperties.Disabled) })
        assertEquals("B is culled while far out of view", 0, exists("videos.timeline.clip.$b"))
        val revision = main { model.snapshot.opt("revision")?.toString() }
        val canUndo = main { model.snapshot.optBoolean("canUndo") }
        val panel = bounds("videos.timeline.panel")
        var pans = 0
        while (pans < 30) {
            val from = runCatching { bounds("videos.timeline.clip.$a") }.getOrNull()
            val y = (from ?: bounds("videos.timeline.ruler")).center.y + if (from == null) 60 * dp else 0f
            node("videos.timeline.panel").performTouchInput { swipe(Offset(width - 24 * dp, y - panel.top), Offset(24 * dp, y - panel.top), 250) }
            compose.waitForIdle(); pans++
            if (exists("videos.timeline.clip.$b") == 1 && bounds("videos.timeline.clip.$b").right <= panel.right + 1 && bounds("videos.timeline.clip.$b").right > panel.left) break
        }
        assertEquals("B came into view after $pans pans", 1, exists("videos.timeline.clip.$b"))
        val shown = bounds("videos.timeline.clip.$b")
        assertTrue("B $shown ends inside the panel $panel", shown.right <= panel.right + 1 && shown.right > panel.left)
        assertEquals("no Showing line", 0, compose.onAllNodes(hasText("Showing", substring = true), useUnmergedTree = true).fetchSemanticsNodes().size)
        // Panning scrolled; it changed nothing in the project (no move of A or B, no new undo step).
        assertEquals("the revision", revision, main { model.snapshot.opt("revision")?.toString() })
        assertEquals("canUndo", canUndo, main { model.snapshot.optBoolean("canUndo") })
        assertEquals("A's start", 0L, clip(a).getLong("startFrame"))
        assertEquals("B's start", 72L, clip(b).getLong("startFrame"))
        shot("v3-timeline-zoomed-scroll")
    }

    /** Dragging A's Out grip 40 dp left shortens A (one `timeline.trim`); one Undo restores its 72 frames. */
    @Test fun trimOutEdgeShortensClip() {
        launch()
        val (a, _) = split()
        drag("videos.timeline.trim.out", -40f) { shot("v3-timeline-trim") }
        assertTrue("A is shorter: ${clip(a)}", waitFor(10.0) { !model.busy && clips().first { it.getLong("clip") == a }.getLong("durationFrames") < 72 })
        undo()
        assertEquals(72L, clip(a).getLong("durationFrames"))
    }

    /** The grip owns its 48 dp column: the "+" chip sits beside it (no overlap), and a drag from the grip's vertical centre
     *  trims rather than adding a transition. */
    @Test fun trimGripCentreBesideAddChip() {
        launch()
        val (a, _) = split()
        val grip = bounds("videos.timeline.trim.out")
        val plus = bounds("videos.timeline.addTransition.out")
        assertEquals("the grip's column is 48 dp", 48f, grip.width / dp, 1f)
        assertFalse("grip $grip and + $plus do not overlap", grip.overlaps(plus))
        assertTrue("the + sits just past the column, at the row's foot", plus.left >= grip.right - 0.5f && plus.center.y > grip.center.y)
        drag("videos.timeline.trim.out", -30f, y = 0.5f)
        assertTrue("A is shorter", waitFor(10.0) { !model.busy && clips().first { it.getLong("clip") == a }.getLong("durationFrames") < 72 })
        assertTrue("no transition was added", transitions().isEmpty())
        assertFalse("no panel", main { model.transitionPanelOpen })
    }

    /** Ripple on (the capsule's toggle): trimming A's end pulls B earlier with it, B's length unchanged; one Undo. */
    @Test fun rippleTrimMovesLaterClip() {
        launch()
        val (_, b) = split()
        node("videos.timeline.ripple").performClick(); compose.waitForIdle()
        assertTrue(main { model.timeline.ripple })
        drag("videos.timeline.trim.out", -40f)
        assertTrue("B starts earlier: ${clip(b)}", waitFor(10.0) { !model.busy && clips().first { it.getLong("clip") == b }.getLong("startFrame") < 72 })
        assertEquals("B keeps its length", 72L, clip(b).getLong("durationFrames"))
        shot("v3-timeline-ripple")
        undo()
        assertEquals(72L, clip(b).getLong("startFrame"))
    }

    /** "+" at A's cut adds a transition and opens its panel; the chip opens it again; typing 12 frames writes one
     *  `sequence.setTransition` (one Undo restores the length); a type tap re-applies the cut (one step: Undo restores the
     *  type, the panel stays on its cut); Remove takes it away and closes the panel. */
    @Test fun addTransitionAndChangeDuration() {
        launch()
        split()
        node("videos.timeline.addTransition.out").performClick()
        assertTrue("a transition", waitFor(10.0) { !model.busy && transitions().size == 1 })
        assertTrue("its panel opened", poll(10.0) { exists("videos.panel.transition") == 1 })
        val first = transitions().single()
        val tpf = main { model.ticksPerFrame }
        val initial = first.getLong("duration") / tpf
        // The chip: close the panel, then tap it.
        node("videos.panel.close").performClick()
        assertTrue(poll(5.0) { exists("videos.panel.transition") == 0 && exists("videos.timeline.transition.${first.getLong("id")}") == 1 })
        shot("v3-transition-chip")
        node("videos.timeline.transition.${first.getLong("id")}").performClick()
        assertTrue("the chip opens the panel", poll(10.0) { exists("videos.panel.transition") == 1 })
        assertTrue(poll(5.0) { exists("videos.panel.transition.type.dip_to_black") == 1 })
        shot("v3-transition-panel")
        val field = node("videos.panel.transition.duration.value").performScrollTo()
        field.performClick()
        field.performTextReplacement("12")
        field.performImeAction()
        assertTrue("12 frames: ${transitions()}", waitFor(10.0) { !model.busy && transitions().singleOrNull()?.getLong("duration") == 12 * tpf })
        undo()
        assertEquals("one Undo restores $initial frames", initial * tpf, transitions().single().getLong("duration"))
        // A type: one step, and the panel follows its cut to the replacement.
        node("videos.panel.transition.type.dip_to_black").performScrollTo()
        shot("v3-transition-panel-dissolve")
        node("videos.panel.transition.type.dip_to_black").performClick()
        assertTrue("dip to black", waitFor(10.0) { !model.busy && transitions().singleOrNull()?.getString("effect") == "dip_to_black" })
        assertTrue("the panel stays", poll(5.0) { exists("videos.panel.transition") == 1 })
        undo()
        assertEquals("cross_dissolve", transitions().single().getString("effect"))
        assertTrue(poll(5.0) { exists("videos.panel.transition") == 1 })
        // Remove: gone, and the panel closes.
        node("videos.panel.transition.remove").performScrollTo().performClick()
        assertTrue("removed", waitFor(10.0) { !model.busy && transitions().isEmpty() })
        assertTrue("the panel closed", poll(5.0) { exists("videos.panel.transition") == 0 })
    }

    /** Held 0.35 s, B follows the finger and lands with one `timeline.move`; one Undo puts it back. A plain tap selects. */
    @Test fun holdDragMovesClip() {
        launch()
        val (_, b) = split()
        // The upper half: A's "+" chip covers the foot of B's first 24–72 dp while A is selected.
        node("videos.timeline.clip.$b").performTouchInput { click(Offset(width / 2f, height * 0.25f)) }
        assertTrue("a tap selects B", waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == b })
        val n = node("videos.timeline.clip.$b")
        val before = bounds("videos.timeline.clip.$b")
        n.performTouchInput { down(Offset(width / 2f, height * 0.25f)) }
        // The hold: 400 ms on the test's clock, past the timeline's 0.35 s and short of the system's 500 ms default, so
        // only the timeline's own hold time starts the move.
        compose.mainClock.advanceTimeBy(400)
        n.performTouchInput { advanceEventTime(400) }
        repeat(8) { n.performTouchInput { moveBy(Offset(5 * dp, 0f)) }; compose.mainClock.advanceTimeBy(16) }
        compose.waitForIdle()
        // Before the release, B follows the finger (drawn locally; nothing is sent yet).
        val live = bounds("videos.timeline.clip.$b")
        assertTrue("B follows the finger: $before → $live", live.left > before.left + 20 * dp)
        assertEquals("nothing sent while dragging", 72L, clip(b).getLong("startFrame"))
        n.performTouchInput { up() }
        assertTrue("B moved: ${clip(b)}", waitFor(10.0) { !model.busy && clips().first { it.getLong("clip") == b }.getLong("startFrame") > 72 })
        undo()
        assertEquals(72L, clip(b).getLong("startFrame"))
    }

    /** The title's box hides while the ruler scrubs and comes back once the overlays are read at the new playhead. */
    @Test fun boxReturnsAfterRulerScrub() {
        launch()
        val monitor = node("videos.monitor")
        val size = monitor.fetchSemanticsNode().size
        val s = minOf(size.width / 1280f, size.height / 720f)
        monitor.performTouchInput { click(Offset((size.width - 1280 * s) / 2 + 746 * s, (size.height - 720 * s) / 2 + 334 * s)) }
        assertTrue("the title is selected", waitFor(5.0) { model.previewToolActive })
        assertTrue(poll(5.0) { exists("videos.preview.handle.rotate") == 1 })
        Thread.sleep(600)
        // A few frames along the ruler (still inside the 2 s title).
        val ruler = bounds("videos.timeline.ruler")
        val from = bounds("videos.timeline.playhead").center.x - ruler.left
        node("videos.timeline.ruler").performTouchInput { swipe(Offset(from, height / 2f), Offset(from + 16 * dp, height / 2f), 400) }
        assertTrue("the playhead moved", waitFor(10.0) { !model.busy && model.frame != 12L })
        assertTrue("the box came back at frame ${main { model.frame }}", poll(10.0) { exists("videos.preview.handle.rotate") == 1 })
    }

    /** Whether the forced-wide seam can reach wide here: a landscape-sized window (a phone turned sideways) is under
     *  [VideosLayout.WIDE_MIN_HEIGHT] whatever the width rule says, so wide steps can't run in it. */
    private fun wideReachable(): Boolean {
        val metrics = instrumentation.targetContext.resources.displayMetrics
        return metrics.heightPixels / metrics.density >= VideosLayout.WIDE_MIN_HEIGHT
    }

    /** The playhead's head scrubs like the ruler and commits once on release. */
    @Test fun playheadHeadScrubs() {
        launch()
        drag("videos.timeline.playhead", 30f)
        assertTrue("the playhead moved: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame > 12L })
    }

    /** A wide window (the unfolded Fold, a tablet) with the Title panel open beside the preview: the ruler and the playhead
     *  head still scrub; clip selection, the trim grips and the "+" chips wait until it closes (iOS's iPad ruling). Skipped
     *  on a phone, whose bottom panel covers the timeline. */
    @Test fun wideFormKeepsScrubbing() {
        val metrics = instrumentation.targetContext.resources.displayMetrics
        org.junit.Assume.assumeTrue("a wide window", metrics.widthPixels / metrics.density >= 700 && metrics.heightPixels / metrics.density >= 600)
        launch()
        val (a, b) = split()
        val title = main { VideoTitleModel.firstTitle(model.sequence.optJSONArray("video")!!.optJSONObject(1)!!.optJSONArray("items")!!.optJSONObject(0)) }!!
        main { model.titles.openPanel(title) }
        assertTrue("the Title panel", poll(10.0) { exists("videos.panel.title") == 1 })
        assertEquals("no grips under a form", 0, exists("videos.timeline.trim.out"))
        assertEquals("no + under a form", 0, exists("videos.timeline.addTransition.out"))
        // A clip tap does nothing.
        node("videos.timeline.clip.$b").performTouchInput { click(Offset(width / 2f, height * 0.25f)) }
        Thread.sleep(600)
        assertEquals("the selection stays", a, main { model.selected?.optLong("clip") })
        // The ruler scrubs.
        val ruler = bounds("videos.timeline.ruler")
        val from = bounds("videos.timeline.playhead").center.x - ruler.left
        node("videos.timeline.ruler").performTouchInput { swipe(Offset(from, height / 2f), Offset(from + 60 * dp, height / 2f), 400) }
        assertTrue("the ruler scrubbed: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame > 12L })
        val after = main { model.frame }
        // So does the head.
        drag("videos.timeline.playhead", 40f)
        assertTrue("the head scrubbed: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame > after })
        assertEquals("still open", 1, exists("videos.panel.title"))
        shot("fold-form-scrub")
    }

    // The toolbar and Add media (polish task 8)

    /** Media is open: the phone's sheet, or the inspector's Media tab in wide. */
    private fun mediaOpen() = exists("videos.media.photos") + exists("videos.mediaColumn.photos") > 0
    /** Where [tag] is laid out in the root, scrolled out of view or not (bounds are clipped to the viewport). */
    private fun position(tag: String) = node(tag).fetchSemanticsNode().positionInRoot

    /** An empty project: "+ Media" leads the toolbar, the ruler and the lanes are drawn, and V1 holds the dashed "Add media"
     *  slot at frame 0 (no full-width button, no hint line, no "+" tile). The slot opens Media. */
    @Test fun emptyTimelineShowsTheAddSlot() {
        launch(placed = false)
        assertTrue("the slot", poll(10.0) { exists("videos.timeline.addSlot") == 1 })
        assertEquals(1, exists("videos.timeline.addMedia"))
        assertEquals("no + tile without clips", 0, exists("videos.timeline.addEnd"))
        assertEquals("the ruler is drawn", 1, exists("videos.timeline.ruler"))
        assertEquals("no hint line", 0, compose.onAllNodes(hasText("Tap a clip", substring = true), useUnmergedTree = true).fetchSemanticsNodes().size)
        val slot = bounds("videos.timeline.addSlot")
        val ruler = bounds("videos.timeline.ruler")
        assertEquals("the slot starts at frame 0 ($slot, ruler $ruler)", ruler.left + VideoTimelineMath.LEAD * dp, slot.left, 1.5f)
        assertTrue("in a lane under the ruler", slot.top >= ruler.bottom - 1)
        assertTrue("its whole lane is the target: ${slot.height / dp}", slot.height / dp >= 48f - 0.5f)
        assertTrue("the pill is a 48 dp target", bounds("videos.timeline.addMedia").height / dp >= 48f - 0.5f)
        shot("t8-empty-slot")
        node("videos.timeline.addSlot").performClick()
        assertTrue("Media opens", poll(10.0) { mediaOpen() })
    }

    /** With clips "+ Media" stays; the dashed "+" after V1's last clip moves the playhead to the sequence's end (one past
     *  its last frame) and opens Media, and a pick from there lands after the matte, which keeps all its frames. */
    @Test fun addEndTilePlacesAfterTheLastClip() {
        launch()
        assertEquals("+ Media stays after the first clip", 1, exists("videos.timeline.addMedia"))
        assertEquals(0, exists("videos.timeline.addSlot"))
        assertTrue("the + tile", poll(5.0) { exists("videos.timeline.addEnd") == 1 })
        val matte = clips().single()
        val tile = bounds("videos.timeline.addEnd")
        val clip = bounds("videos.timeline.clip.${matte.getLong("clip")}")
        assertTrue("after the matte: $tile $clip", tile.left >= clip.right - 1)
        assertEquals("a 48 dp target", 48f, tile.width / dp, 0.5f)
        shot("t8-add-end")
        node("videos.timeline.addEnd").performClick()
        assertTrue("the playhead at the end: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame == 144L })
        assertTrue("Media opens", poll(10.0) { mediaOpen() })
        val name = main { model.media.first { it.optLong("item") == matte.optLong("item") }.mediaName() }
        compose.onAllNodes(androidx.compose.ui.test.hasContentDescription(app.getString(com.usesenko.app.R.string.videos_media_add_to_timeline, name)))[0]
            .performScrollTo().performClick()
        assertTrue("two clips on V1: ${clips()}", waitFor(10.0) { !model.busy && clips().size == 2 })
        assertEquals("the pick lands after the matte, which keeps its 144 frames", listOf(0L to 144L, 144L to 144L),
            clips().map { it.getLong("startFrame") to it.getLong("durationFrames") }.sortedBy { it.first })
    }

    /** The last V1 clip selected: its Out grip (48 dp, centred on the edge) and the "+" tile sit side by side, the tile's
     *  whole 48 dp clear of the grip. The grip still trims the Out edge; the tile still opens Media at the sequence's end. */
    @Test fun addEndTileClearsTheSelectedOutGrip() {
        launch()
        val matte = clips().single().getLong("clip")
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        assertTrue("the Out grip", poll(5.0) { exists("videos.timeline.trim.out") == 1 && exists("videos.timeline.addEnd") == 1 })
        val grip = bounds("videos.timeline.trim.out")
        val tile = bounds("videos.timeline.addEnd")
        assertEquals("the grip's 48 dp", 48f, grip.width / dp, 0.5f)
        assertEquals("the tile's 48 dp", 48f, tile.width / dp, 0.5f)
        assertTrue("no overlap: tile $tile, grip $grip", tile.left >= grip.right - 0.5f)
        shot("t8-add-end-selected")
        // The grip trims the Out edge as before: 1 s off, then undone.
        node("videos.timeline.trim.out").performTouchInput {
            down(center); repeat(10) { moveBy(Offset(-grip.width / 48f * 6f, 0f)) }; up()
        }
        assertTrue("trimmed: ${clips()}", waitFor(10.0) { !model.busy && clips().single().getLong("durationFrames") < 144L })
        undo()
        assertEquals(144L, clips().single().getLong("durationFrames"))
        // The tile keeps its target: a tap on its left edge (inside its 48 dp, by the grip) opens Media at the end.
        compose.waitForIdle()
        node("videos.timeline.addEnd").performTouchInput { click(Offset(4 * dp, height / 2f)) }
        assertTrue("the playhead at the end: ${main { model.frame }}", waitFor(10.0) { !model.busy && model.frame == 144L })
        assertTrue("Media opens", poll(10.0) { mediaOpen() })
    }

    /** A many-track project (6 video and 4 audio lanes): swiping the tracks up scrolls them under the toolbar, which stays
     *  put ("+ Media" never scrolls away); the same in wide. */
    @Test fun toolbarStaysPutWhileTracksScroll() {
        launch(videoTracks = 6, audioTracks = 4)
        val matte = clips().single().getLong("clip")
        for (wide in listOf(false, true)) {
            // A landscape-sized window can't be wide: only its compact pass runs.
            if (wide && !wideReachable()) continue
            if (wide) {
                main { VideosLayout.wideMinWidthOverride = 300f }
                assertTrue("wide", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.WIDE && exists("videos.timeline.zoomSlider") == 1 })
            }
            val pill = position("videos.timeline.addMedia")
            val before = position("videos.timeline.clip.$matte")
            val panel = bounds("videos.timeline.panel")
            val toolbar = bounds("videos.timeline.toolbar")
            // On the track names (no gesture of their own), from the panel's foot up towards the toolbar.
            val x = 12 * dp
            node("videos.timeline.panel").performTouchInput {
                swipe(Offset(x, height - 12 * dp), Offset(x, toolbar.bottom - panel.top + 60 * dp), 400)
            }
            compose.waitForIdle()
            val after = position("videos.timeline.clip.$matte")
            assertTrue("the tracks scrolled (wide $wide): ${before.y} → ${after.y}", after.y < before.y - 20 * dp)
            assertEquals("+ Media stays put (wide $wide)", pill.y, position("videos.timeline.addMedia").y, 0.5f)
            shot(if (wide) "t8-many-tracks-wide" else "t8-many-tracks")
        }
    }

    /** Wide: no context bar; the toolbar has Split, Duplicate and Delete (dimmed with nothing selected) and the zoom slider
     *  (the buttons' range and path); the clip's Properties keep Speed and a clip-scoped Ask Senko. */
    @Test fun wideToolbarHasTheClipActions() {
        org.junit.Assume.assumeTrue("a window tall enough for wide", wideReachable())
        launch()
        main { VideosLayout.wideMinWidthOverride = 300f }
        assertTrue("wide", poll(10.0) { main { model.layoutMode } == VideosLayoutMode.WIDE && exists("videos.timeline.zoomSlider") == 1 })
        run("timeline.select", JSONObject().put("clips", JSONArray()))
        for (key in listOf("split", "duplicate", "delete")) assertTrue("$key dimmed with nothing selected", poll(5.0) { disabled("videos.timeline.$key") })
        val matte = clips().single().getLong("clip")
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        assertEquals("no context bar in wide", 0, exists("videos.context"))
        for (key in listOf("split", "duplicate", "delete")) assertTrue("$key live", poll(5.0) { !disabled("videos.timeline.$key") })
        // The slider: log2 of the zoom, through the buttons' path.
        node("videos.timeline.zoomSlider").performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(1f) }
        assertTrue("2×: ${main { model.timelineZoom }}", poll(5.0) { kotlin.math.abs(main { model.timelineZoom } - 2.0) < 0.01 })
        node("videos.timeline.fit").performScrollTo().performClick()
        assertTrue(poll(5.0) { main { model.timelineZoom } == 1.0 })
        // Properties: the Speed slider, and Speed options opens its form; Ask Senko is there for the clip.
        node("videos.inspector.tab.properties").performClick(); compose.waitForIdle()
        assertTrue(poll(5.0) { exists("videos.clip.speed") == 1 && exists("videos.clip.speedOptions") == 1 && exists("videos.clip.askSenko") == 1 })
        assertFalse("Ask Senko is live", disabled("videos.clip.askSenko"))
        shot("t8-wide-toolbar")
        node("videos.clip.speedOptions").performScrollTo().performClick()
        assertTrue("the Speed form", poll(10.0) { main { model.selectedCommand?.optString("id") } == "clip.speedDuration" })
        main { model.closeCommand() }
        compose.waitForIdle()
        // Duplicate from the toolbar (the narrow toolbar scrolled to fit, so bring it back): one step.
        node("videos.timeline.duplicate").performScrollTo().performClick()
        assertTrue("two clips on V1: ${clips()}", waitFor(10.0) { !model.busy && clips().size == 2 })
        undo()
        assertEquals(listOf(matte), clips().map { it.getLong("clip") })
    }

    // Context bar and long-press menus (V3 task 12)

    private fun disabled(tag: String) = node(tag).fetchSemanticsNode().config.contains(androidx.compose.ui.semantics.SemanticsProperties.Disabled)

    /** Held [millis] on the test's clock (past the timeline's 0.35 s, short of the system's 500 ms), then lifted in place. */
    private fun hold(tag: String, millis: Long = 400) {
        val n = node(tag)
        n.performTouchInput { down(Offset(width / 2f, height * 0.25f)) }
        compose.mainClock.advanceTimeBy(millis)
        n.performTouchInput { advanceEventTime(millis) }
        compose.waitForIdle()
        n.performTouchInput { up() }
        compose.waitForIdle()
    }

    /** The matte selected: the bar sits right above the tool strip, clear of the timeline panel; Duplicate puts a copy at
     *  the matte's end (two clips on V1 in the engine); one Undo takes it away. */
    @Test fun contextBarDuplicateAddsClip() {
        launch()
        val matte = clips().single().getLong("clip")
        node("videos.timeline.clip.$matte").performTouchInput { click(Offset(width / 2f, height * 0.25f)) }
        assertTrue("the matte is selected", waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == matte })
        val mode = main { model.layoutMode }
        // Wide and landscape put the clip actions on the toolbar (VideoTimelineToolbarRules.clipActions).
        val wide = mode == VideosLayoutMode.WIDE || mode == VideosLayoutMode.LANDSCAPE
        if (!wide) {
            assertTrue(poll(5.0) { exists("videos.context") == 1 })
            for (key in listOf("split", "trim", "speed", "volume", "effects", "duplicate", "delete", "askSenko")) assertEquals(key, 1, exists("videos.context.$key"))
            val bar = bounds("videos.context")
            val panel = bounds("videos.timeline.panel")
            assertEquals("a 48 dp row", 48f, bar.height / dp, 1f)
            // A phone: right above the tool strip, under the timeline panel; the clip's name leads.
            val strip = bounds("videos.tools")
            assertTrue("bar $bar above the strip $strip", bar.bottom <= strip.top + 1)
            assertTrue("bar $bar under the timeline panel $panel", bar.top >= panel.bottom - 1)
            assertTrue("the name leads", compose.onAllNodes(hasText(main { model.selected!!.mediaName() }) and androidx.compose.ui.test.hasAnyAncestor(hasTestTag("videos.context")),
                useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty())
            shot("v3-context-bar")
            node("videos.context.duplicate").performScrollTo().performClick()
        } else {
            // Wide and landscape: no context bar; Split, Duplicate and Delete are on the timeline's toolbar.
            assertEquals("no context bar in $mode", 0, exists("videos.context"))
            for (key in listOf("split", "duplicate", "delete")) assertEquals(key, 1, exists("videos.timeline.$key"))
            shot(if (mode == VideosLayoutMode.LANDSCAPE) "v3-context-bar-landscape" else "v3-context-bar-wide")
            node("videos.timeline.duplicate").performScrollTo().performClick()
        }
        assertTrue("two clips on V1: ${clips()}", waitFor(10.0) { !model.busy && clips().size == 2 })
        assertEquals("the copy starts at the matte's end", listOf(0L, 144L), clips().map { it.getLong("startFrame") }.sorted())
        undo()
        assertEquals(listOf(matte), clips().map { it.getLong("clip") })
    }

    /** Landscape (`wm size 2400x1080`; skipped otherwise): no context bar; Split, Duplicate and Delete on the timeline's
     *  toolbar, and the rail's Clip opens the Clip list with its header and the Speed slider (the context bar's Speed).
     *  iOS twin: testLandscapeClipActionsOnToolbar. */
    @Test fun landscapeClipActionsOnToolbar() {
        org.junit.Assume.assumeTrue("a landscape window (wm size 2400x1080)",
            instrumentation.targetContext.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE)
        launch()
        assertTrue("landscape", waitFor(10.0) { model.layoutMode == VideosLayoutMode.LANDSCAPE })
        val matte = clips().single().getLong("clip")
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        assertEquals("no context bar in landscape", 0, exists("videos.context"))
        for (key in listOf("split", "duplicate", "delete")) assertTrue(key, poll(5.0) { exists("videos.timeline.$key") == 1 && !disabled("videos.timeline.$key") })
        shot("t9-landscape-toolbar")
        node("videos.tool.clip").performClick(); compose.waitForIdle()
        assertTrue("the Clip sheet", poll(10.0) { exists("videos.clip.header") == 1 })
        assertEquals("Speed in the Clip list", 1, exists("videos.clip.speed"))
        assertEquals(1, exists("videos.clip.askSenko"))
        shot("t9-landscape-clip-sheet")
    }

    /** Held 0.35 s and lifted in place, the matte opens its menu (Paste waits for a Cut or Copy); Delete removes it from the
     *  engine's sequence and one Undo brings it back. */
    @Test fun longPressMenuDeleteRemovesClip() {
        launch()
        val matte = clips().single().getLong("clip")
        hold("videos.timeline.clip.$matte")
        assertTrue("the menu opened", poll(5.0) { exists("videos.menu.delete") == 1 })
        assertEquals(VideoClipMenuTarget(matte, preview = false), main { model.timeline.menu })
        for (key in listOf("cut", "copy", "paste", "duplicate", "split", "delete")) assertEquals(key, 1, exists("videos.menu.$key"))
        assertTrue("nothing cut or copied yet", disabled("videos.menu.paste"))
        assertEquals("nothing moved", 0L, clip(matte).getLong("startFrame"))
        shot("v3-menu-timeline")
        node("videos.menu.delete").performClick()
        assertTrue("the matte is gone", waitFor(10.0) { !model.busy && clips().isEmpty() })
        assertTrue("the menu closed", poll(5.0) { exists("videos.menu.delete") == 0 })
        undo()
        assertEquals(listOf(matte), clips().map { it.getLong("clip") })
    }

    /** N4: held in place, the clip's menu opens at the finger: its top within 24 dp of the press (it used to open below
     *  the tile's name and waveform). Low on the screen the dropdown opens upward from the same point: then its bottom. */
    @Test fun clipMenuOpensAtPress() {
        launch()
        val matte = clips().single().getLong("clip")
        val tile = node("videos.timeline.clip.$matte").fetchSemanticsNode()
        val pressY = tile.positionOnScreen.y + tile.size.height * 0.25f
        hold("videos.timeline.clip.$matte")
        assertTrue("the menu opened", poll(5.0) { exists("videos.menu.delete") == 1 })
        val menu = compose.onAllNodes(hasTestTag("videos.menu"), useUnmergedTree = true).fetchSemanticsNodes().single()
        val top = menu.positionOnScreen.y
        val bottom = top + menu.size.height
        // The branch is the screen's, not the test's choice: downward when the menu fits below the press, else upward.
        val screen = instrumentation.targetContext.resources.displayMetrics.heightPixels
        val downward = pressY + menu.size.height <= screen
        val edge = if (downward) top else bottom
        assertTrue("the menu (${top / dp}–${bottom / dp} dp, ${if (downward) "down" else "up"}) opens within 24 dp of the press ${pressY / dp} dp",
            kotlin.math.abs(edge - pressY) <= 24 * dp)
        shot("v4-menu-at-press")
    }

    /** I3: the own-revision rule's production wiring. The model's own command goes through the real engine (`run` →
     *  `executeKeepingPreview`, which notes the revision it makes): a value computed before it still stands, and a commit at
     *  it goes through `VideosModel.runCommit` and lands. After a close and a reopen (revisions start at 1 again) the first
     *  drag on the picture is kept and written. */
    @Test fun ownCommandsKeepTheGestureThroughRunCommit() {
        launch()
        val matte = clips().single().getLong("clip")
        val before = main { model.previewTool.revision }
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        assertTrue("the select moved the revision", main { model.previewTool.revision } != before)
        assertTrue("the model's own select keeps a value computed before it", main { model.previewTool.commitStands(before) })
        var landed: Boolean? = null
        main { model.previewTool.host.runCommit(listOf("timeline.select" to JSONObject().put("clips", JSONArray())), before) { landed = it } }
        assertTrue("runCommit answered", waitFor(20.0) { landed != null && !model.busy })
        assertEquals("a commit at that revision is written", true, landed)
        // Close and open again: revisions restart at 1; the first drag on the picture is kept and written.
        main { model.close() }
        assertTrue("closed", waitFor(30.0) { !model.open && !model.busy })
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "reopened", waitFor(30.0) { model.open && !model.busy })
        assertEquals("1", main { model.previewTool.revision })
        assertTrue("overlays", waitFor(20.0) { !model.busy && model.previewTool.overlays.any { it.isLayer } })
        compose.waitForIdle()
        val monitor = node("videos.monitor")
        val size = monitor.fetchSemanticsNode().size
        val s = minOf(size.width / 1280f, size.height / 720f)
        val title = Offset((size.width - 1280 * s) / 2 + 746 * s, (size.height - 720 * s) / 2 + 334 * s)
        monitor.performTouchInput { down(title) }
        repeat(8) { monitor.performTouchInput { moveBy(Offset(6 * dp, 0f)) } }
        monitor.performTouchInput { up() }
        assertTrue("the first drag after the reopen was written", waitFor(20.0) { !model.busy && model.previewTool.revision != "1" })
        assertTrue(main { model.snapshot.optBoolean("canUndo") })
    }

    /** B8: only the playhead's leaf composables read `model.frame`; the track rows (built without a frame) recompose 0
     *  times while the playhead ticks 30 frames. */
    @Test fun timelineRowsDoNotReadFrame() {
        launch()
        compose.waitForIdle()
        val built = main { VideoTimelineProbe.rowBuilds }
        val toolbar = main { VideoTimelineProbe.toolbarBuilds }
        assertTrue("the rows were built", built > 0)
        assertTrue("the toolbar was built", toolbar > 0)
        for (frame in 1L..30L) {
            main { model.showFrameForTest(frame) }
            compose.waitForIdle()
        }
        assertEquals("the playhead ticked", 30L, main { model.frame })
        assertEquals("the rows recompose on no frame tick", 0, main { VideoTimelineProbe.rowBuilds } - built)
        assertEquals("the toolbar recomposes on no frame tick", 0, main { VideoTimelineProbe.toolbarBuilds } - toolbar)
        // Wide, a clip selected: the toolbar's clip actions and zoom group (the slider) are on screen; no tick recomposes them.
        // A landscape-sized window can't be wide: the compact checks above stand, the wide ones are skipped.
        org.junit.Assume.assumeTrue("a window tall enough for wide", wideReachable())
        main { VideosLayout.wideMinWidthOverride = 300f }
        val matte = clips().single().getLong("clip")
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        assertTrue("wide", poll(10.0) { exists("videos.timeline.zoomSlider") == 1 && exists("videos.timeline.split") == 1 })
        compose.waitForIdle()
        val actions = main { VideoTimelineProbe.clipActionBuilds }
        val zoom = main { VideoTimelineProbe.zoomGroupBuilds }
        assertTrue("the clip actions were built", actions > 0)
        assertTrue("the zoom group was built", zoom > 0)
        for (frame in 31L..60L) {
            main { model.showFrameForTest(frame) }
            compose.waitForIdle()
        }
        assertEquals("the playhead ticked", 60L, main { model.frame })
        assertEquals("the clip actions recompose on no frame tick", 0, main { VideoTimelineProbe.clipActionBuilds } - actions)
        assertEquals("the zoom group recomposes on no frame tick", 0, main { VideoTimelineProbe.zoomGroupBuilds } - zoom)
    }

    /** Hold, then move: a move as before (one `timeline.move`), and no menu. */
    @Test fun holdThenMoveOpensNoMenu() {
        launch()
        val (_, b) = split()
        val n = node("videos.timeline.clip.$b")
        n.performTouchInput { down(Offset(width / 2f, height * 0.25f)) }
        compose.mainClock.advanceTimeBy(400)
        n.performTouchInput { advanceEventTime(400) }
        repeat(8) { n.performTouchInput { moveBy(Offset(5 * dp, 0f)) }; compose.mainClock.advanceTimeBy(16) }
        n.performTouchInput { up() }
        assertTrue("B moved: ${clip(b)}", waitFor(10.0) { !model.busy && clips().first { it.getLong("clip") == b }.getLong("startFrame") > 72 })
        compose.waitForIdle()
        assertEquals("no menu", 0, exists("videos.menu.delete"))
        assertNull(main { model.timeline.menu })
    }

    /** Held in place on the selected title on the preview: its clip's menu, on the box. Copy fills the clipboard, so the next
     *  menu offers Paste. */
    @Test fun previewLongPressMenu() {
        launch()
        val monitor = node("videos.monitor")
        val size = monitor.fetchSemanticsNode().size
        val s = minOf(size.width / 1280f, size.height / 720f)
        val title = Offset((size.width - 1280 * s) / 2 + 746 * s, (size.height - 720 * s) / 2 + 334 * s)
        monitor.performTouchInput { click(title) }
        assertTrue("the title is selected", waitFor(5.0) { model.previewToolActive })
        Thread.sleep(600)
        val titleClip = main { model.previewTool.item!!.clip }
        // The preview's hold is timed on the wall clock.
        monitor.performTouchInput { down(title) }
        Thread.sleep(500)
        monitor.performTouchInput { up() }
        assertTrue("the menu opened on the preview", poll(5.0) { exists("videos.menu.copy") == 1 })
        assertEquals(VideoClipMenuTarget(titleClip, preview = true), main { model.timeline.menu })
        assertTrue(disabled("videos.menu.paste"))
        shot("v3-menu-preview")
        node("videos.menu.copy").performClick()
        assertTrue("copied", waitFor(10.0) { !model.busy && model.timeline.clipboardFilled })
        assertTrue(poll(5.0) { exists("videos.menu.copy") == 0 })
        assertTrue("the box is back", poll(10.0) { exists("videos.preview.box") == 1 })
        monitor.performTouchInput { down(title) }
        Thread.sleep(500)
        monitor.performTouchInput { up() }
        assertTrue(poll(5.0) { exists("videos.menu.paste") == 1 })
        assertFalse("Paste after a Copy", disabled("videos.menu.paste"))
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-$name.png").close()
        Thread.sleep(1200)
    }
}
