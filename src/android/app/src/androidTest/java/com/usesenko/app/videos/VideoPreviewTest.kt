package com.usesenko.app.videos

import android.app.Application
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.assertIsFocused
import com.usesenko.app.R
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertNull
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * V3 on-preview handles through the real VideosScreen on the "Transport fixture" (1280×720 at 24 fps, a 6 s matte under
 * a 2 s "Senko" title, playhead at 12). Screenshots go to /data/local/tmp/videos-v3-*.png.
 * iOS twin: the V3 tests in src/ios/SenkoUITests/VideosUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class VideoPreviewTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private val animatedMarker get() = File(app.filesDir, "videos-ui-animated-title")

    private fun <T> main(block: () -> T): T {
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

    private fun launch(animated: Boolean = false) {
        if (animated) animatedMarker.writeText("1")
        root = videoFixture(app, "Transport fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Transport fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        compose.setContent { SenkoTheme { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
        compose.waitForIdle()
        // Paused, with the overlays read.
        assertTrue("overlays", waitFor(20.0) { !model.busy && model.previewTool.overlays.any { it.isLayer } })
        Thread.sleep(300)
    }

    @Before fun setUp() { animatedMarker.delete() }

    @After fun tearDown() {
        animatedMarker.delete()
        if (!::model.isInitialized) return
        main { model.senkoBannerMillis = VideosChrome.SENKO_BANNER_MILLIS }
        main { model.playback.stop() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    private val monitor get() = compose.onNodeWithTag("videos.monitor", useUnmergedTree = true)
    private fun exists(tag: String) = compose.onAllNodes(androidx.compose.ui.test.hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
    private fun bounds(tag: String): Rect = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
    private fun text(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text)?.joinToString { it.text }.orEmpty()
    private fun label(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString().orEmpty()
    private fun state(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription).orEmpty()
    private fun selected(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.Selected) == true
    private fun boxLabel(): String? = runCatching { if (exists("videos.preview.box") > 0) label("videos.preview.box") else null }.getOrNull()

    /** A point on the monitor's picture, in the fixture's 1280 × 720 sequence pixels, as monitor-local px. */
    private fun picturePoint(x: Float, y: Float): Offset {
        val size = monitor.fetchSemanticsNode().size
        val s = minOf(size.width / 1280f, size.height / 720f)
        return Offset((size.width - 1280 * s) / 2 + x * s, (size.height - 720 * s) / 2 + y * s)
    }
    /** A root point as monitor-local px. */
    private fun local(p: Offset): Offset = p - monitor.fetchSemanticsNode().boundsInRoot.topLeft

    private fun tapAt(p: Offset) { monitor.performTouchInput { click(p) }; compose.waitForIdle() }

    /** The "Senko" title's box is about x 640–852, baseline 360 (point text from its baseline-left origin). */
    private fun tapTitle() {
        tapAt(picturePoint(746f, 334f))
        assertTrue("tapping the title selects it", waitFor(5.0) { model.previewToolActive })
        compose.waitForIdle()
        assertEquals("Senko", label("videos.preview.box"))
        // Past the double-tap window, so the next tap is a new one.
        Thread.sleep(600)
    }

    private fun dragBox(dx: Float) {
        val from = local(bounds("videos.preview.box").center)
        monitor.performTouchInput { swipe(from, from + Offset(dx, 0f), 500) }
        compose.waitForIdle()
    }

    @Test fun tapTitleShowsHandles() {
        launch()
        tapTitle()
        for (handle in listOf("topLeft", "topRight", "bottomRight", "bottomLeft", "rotate")) assertEquals(handle, 1, exists("videos.preview.handle.$handle"))
        assertEquals(1, exists("videos.preview.chip"))
        assertEquals(1, exists("videos.preview.keyframe"))
        assertTrue("chip ${state("videos.preview.box")}", state("videos.preview.box").endsWith(" px"))
        val clip = main { model.previewTool.item!!.clip }
        assertTrue("the title clip is selected on the timeline", waitFor(5.0) { !model.busy && model.selected?.optLong("clip") == clip })
        shot("v3-title-selected")
    }

    /** The engine moved the title (not just the held outline): after the commit, taps read fresh overlays — the old spot no
     *  longer hits the title, the new one does. One Undo moves it back (and Redo becomes available). */
    @Test fun dragTitleMovesIt() {
        launch()
        tapTitle()
        val before = bounds("videos.preview.box")
        val dx = 80 * instrumentation.targetContext.resources.displayMetrics.density
        dragBox(dx)
        assertTrue("committed", waitFor(10.0) { model.previewTool.held == null && !model.busy })
        assertTrue("moved", poll(5.0) { bounds("videos.preview.box").center.x > before.center.x + dx / 2 })
        val after = bounds("videos.preview.box")
        shot("v3-title-moved")
        fun selects(p: Offset, title: Boolean): Boolean {
            val deadline = SystemClock.uptimeMillis() + 10_000
            while (SystemClock.uptimeMillis() < deadline) {
                tapAt(local(p)); Thread.sleep(600)
                if ((boxLabel() == "Senko") == title) return true
            }
            return false
        }
        assertTrue("the old spot is no longer the title: ${boxLabel()}", selects(before.center, title = false))
        assertTrue("the title is where it was dropped", selects(after.center, title = true))
        assertEquals("the engine's box matches the dropped outline", after.center.x, bounds("videos.preview.box").center.x, 2 * instrumentation.targetContext.resources.displayMetrics.density)
        assertFalse(main { model.snapshot.optBoolean("canRedo") })
        undo()
        assertTrue("the move is an undo step", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") })
        assertTrue("one Undo moves the title back", poll(10.0) { boxLabel() == "Senko" && abs(bounds("videos.preview.box").center.x - before.center.x) < 2 })
    }

    /** A1 (iOS testSplitRightAfterTypingKeepsText): typing on the preview (no form open, so the tool strip stays live),
     *  then the Split tool at once: the typed text is written before the cut, so both halves of the title hold it. */
    @Test fun splitRightAfterTypingKeepsText() {
        launch()
        tapTitle()
        // A tap on the selected title types it once the double-tap window passes.
        tapAt(picturePoint(746f, 334f))
        assertTrue("the title is typed on the preview", poll(10.0) { exists("videos.preview.titleField") == 1 })
        compose.onNodeWithTag("videos.preview.titleField", useUnmergedTree = true).performTextInput("!")
        compose.onNodeWithTag("videos.tool.split").performClick()
        fun texts() = model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }
            .mapNotNull { clip -> VideoTitleModel.firstTitle(clip)?.let { model.titles.param(it, "text")?.toString() } }
        assertTrue("both halves hold the typed text: ${main { texts() }}",
            waitFor(15.0) { !model.busy && !model.titles.queuePending && texts().size == 2 && texts().all { it.endsWith("!") } })
        assertNull("no engine error", main { model.error })
    }

    /** A2 (spec §4.3; iOS testTimelineSelectShowsPreviewHandles): a clip picked on the timeline shows its handles on the
     *  paused preview, and the preview follows the timeline to the next clip. */
    @Test fun timelineSelectShowsPreviewHandles() {
        launch()
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray())) }
        assertTrue(waitFor(10.0) { !model.busy })
        fun clipId(title: Boolean): Long = main {
            model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }
                .first { (VideoTitleModel.firstTitle(it) != null) == title }.optLong("clip")
        }
        assertTrue("nothing selected yet", poll(5.0) { exists("videos.preview.box") == 0 })
        compose.onNodeWithTag("videos.timeline.clip.${clipId(false)}", useUnmergedTree = true).performClick()
        val clipLabel = app.getString(R.string.videos_label_clip)
        assertTrue("the matte's box: ${boxLabel()}", poll(10.0) { boxLabel() == clipLabel })
        assertEquals(1, exists("videos.preview.handle.rotate"))
        assertEquals(1, exists("videos.preview.keyframe"))
        shot("v3-timeline-select-handles")
        compose.onNodeWithTag("videos.timeline.clip.${clipId(true)}", useUnmergedTree = true).performClick()
        assertTrue("the preview follows the timeline: ${boxLabel()}", poll(10.0) { boxLabel() == "Senko" })
    }

    /** N1 (iOS testTapOnSelectedTileShowsHandles): a selected clip whose handles were put away (as a tap on empty picture
     *  does; on iOS, the clip a project opens with) shows them again when its already highlighted tile is tapped. */
    @Test fun tapOnSelectedTileShowsHandles() {
        launch()
        val clip = main { model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.first().optLong("clip") }
        main { model.run("timeline.select", JSONObject().put("clips", JSONArray().put(clip))) }
        assertTrue("selected", waitFor(10.0) { !model.busy && model.selected?.optLong("clip") == clip && model.previewTool.target != null })
        main { model.previewTool.target = null }
        assertTrue("the handles are put away", poll(5.0) { exists("videos.preview.box") == 0 })
        compose.onNodeWithTag("videos.timeline.clip.$clip", useUnmergedTree = true).performClick()
        assertTrue("a tap on the selected tile shows its handles", poll(10.0) { exists("videos.preview.box") == 1 })
        assertEquals(clip, main { model.previewTool.item?.clip })
    }

    /** A3 (iOS testCornerDragScalesSmallTitle): on a phone the title's box is small. The keyframe diamond sits clear of the
     *  corners' 22 dp circles, so a drag from the bottom-right corner scales the title and adds no keyframe. */
    @Test fun cornerDragScalesSmallTitle() {
        launch()
        tapTitle()
        val density = instrumentation.targetContext.resources.displayMetrics.density
        val corner = bounds("videos.preview.handle.bottomRight").center
        val diamond = bounds("videos.preview.keyframe")
        val gap = hypot(maxOf(diamond.left - corner.x, 0f, corner.x - diamond.right), maxOf(diamond.top - corner.y, 0f, corner.y - diamond.bottom))
        assertTrue("diamond $diamond corner $corner", gap >= 21.5f * density)
        shot("v3-diamond-clear-of-corner")
        val from = local(corner)
        monitor.performTouchInput { swipe(from, from + Offset(50 * density, 14 * density), 500) }
        compose.waitForIdle()
        assertTrue("scaled: ${main { model.previewTool.item?.scale }}", waitFor(10.0) { !model.busy && (model.previewTool.item?.scale ?: 0.0) > 110.0 })
        assertFalse("no keyframe was added", main { model.previewTool.hasKeyframe })
        shot("v3-corner-scaled")
    }

    private fun undo() {
        if (exists("videos.undo") > 0) compose.onNodeWithTag("videos.undo", useUnmergedTree = true).performClick() else main { model.run("edit.undo") }
        compose.waitForIdle()
    }

    @Test fun dragOnAnimatedWritesKeyframe() {
        launch(animated = true)
        tapTitle()
        assertTrue("two position keyframes: ${exists("videos.preview.path.dot")}", poll(5.0) { exists("videos.preview.path.dot") == 2 })
        shot("v3-motion-path")
        dragBox(80 * instrumentation.targetContext.resources.displayMetrics.density)
        assertTrue("a keyframe at the playhead: ${exists("videos.preview.path.dot")}", poll(10.0) { !main { model.busy } && exists("videos.preview.path.dot") == 3 })
        assertTrue("the diamond is filled", poll(5.0) { selected("videos.preview.keyframe") })
        shot("v3-motion-path-keyed")
        assertTrue(waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canUndo") })
        undo()
        assertTrue("one Undo restores: ${exists("videos.preview.path.dot")}", poll(10.0) { !main { model.busy } && exists("videos.preview.path.dot") == 2 })
    }

    @Test fun doubleTapPlaysAndPauses() {
        launch()
        monitor.performTouchInput { doubleClick(picturePoint(300f, 600f)) }
        assertTrue("plays", waitFor(10.0) { model.isPlaying })
        compose.waitForIdle()
        assertEquals("no handles while playing", 0, exists("videos.preview.box"))
        Thread.sleep(500)
        monitor.performTouchInput { doubleClick(picturePoint(300f, 600f)) }
        assertTrue("pauses", waitFor(10.0) { !model.isPlaying })
    }

    /** The floating "Updated by Senko" notice, held up and captured (the card reads as one surface). */
    @Test fun senkoNoticeShot() {
        launch()
        main { model.senkoBannerMillis = 600_000; model.showSenkoUpdate() }
        compose.waitForIdle()
        assertEquals(1, exists("videos.editor.senkoBanner"))
        shot("toast-senko")
    }

    @Test fun bannerHiddenWhileHandlesShow() {
        launch()
        main { model.senkoBannerMillis = 600_000; model.showSenkoUpdate() }
        compose.waitForIdle()
        assertEquals(1, exists("videos.editor.senkoBanner"))
        tapTitle()
        compose.waitForIdle()
        assertEquals("the notice card would cover the handles", 0, exists("videos.editor.senkoBanner"))
        shot("v3-banner-hidden")
        // Playing hides the handles: the notice comes back.
        monitor.performTouchInput { doubleClick(picturePoint(300f, 600f)) }
        assertTrue("the banner returns once the tool is put away", waitFor(10.0) { model.isPlaying } && poll(5.0) { exists("videos.editor.senkoBanner") == 1 })
    }

    /** The title held mid-rotation by a real touch (45°: the chip reads it), released to commit one rotation. */
    @Test fun rotateChipShot() {
        launch()
        tapTitle()
        val knob = local(bounds("videos.preview.handle.rotate").center)
        val pivotSeq = main { model.previewTool.item!!.pivot }
        val pivot = picturePoint(pivotSeq.x, pivotSeq.y)
        val radius = hypot((knob.x - pivot.x).toDouble(), (knob.y - pivot.y).toDouble())
        val start = atan2((knob.y - pivot.y).toDouble(), (knob.x - pivot.x).toDouble())
        monitor.performTouchInput {
            down(knob)
            for (step in 1..9) {
                val a = start + step * 5 * Math.PI / 180
                moveTo(Offset((pivot.x + radius * cos(a)).toFloat(), (pivot.y + radius * sin(a)).toFloat()))
            }
        }
        compose.waitForIdle()
        assertEquals("45°", text("videos.preview.chip"))
        shot("v3-rotate-chip")
        monitor.performTouchInput { up() }
        assertTrue("one rotation commits", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canUndo") && model.previewTool.held == null })
    }

    // V3 masks and effect points (iOS: testMaskVerticesOnPreview, testExactValuesCollapsed, testDoneClosesMaskControls)

    private val dp get() = instrumentation.targetContext.resources.displayMetrics.density
    private val matte get() = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!.getLong("clip") }

    private fun run(id: String, params: JSONObject) {
        main { model.run(id, params) }
        assertTrue(model.error ?: "$id timed out", waitFor(40.0) { !model.busy })
        compose.waitForIdle()
    }

    /** Clip › [row] on the matte: the Clip panel, then one of its rows (by its string resource, so it runs in any language). */
    private fun clipRow(row: Int) {
        run("timeline.select", JSONObject().put("clips", JSONArray().put(matte)))
        compose.onNodeWithTag("videos.tool.clip").performClick(); compose.waitForIdle()
        compose.onNode(hasText(app.getString(row)), useUnmergedTree = true).performScrollTo().performClick()
        assertTrue(waitFor(10.0) { !model.busy }); compose.waitForIdle()
        assertEquals("${app.getString(row)} opened", 1, exists("videos.panel"))
    }

    /** Drags the mark [tag]'s centre by [delta] (px) on the monitor. */
    private fun dragMark(tag: String, delta: Offset) {
        val from = local(bounds(tag).center)
        monitor.performTouchInput { swipe(from, from + delta, 500) }
        compose.waitForIdle()
    }

    /** Create mask (its centre and size wait in a collapsed "Exact values") makes an ellipse and opens Mask controls with
     *  the mask on the preview: four vertices; dragging vertex 0 moves it (and shows its tangents); one Undo puts it back. */
    @Test fun maskVerticesOnPreview() {
        launch()
        // A mask already there (a small rectangle at the top left): Mask controls must open on the new one, not this.
        run("masks.add", JSONObject().put("clip", matte).put("shape", "rectangle").put("center", JSONArray(listOf(200, 150))).put("size", JSONArray(listOf(200, 120))))
        val first = main { model.snapshot.optJSONObject("masks")!!.optJSONArray("masks").objects().single() }
        clipRow(R.string.videos_label_create_mask)
        assertEquals("Create mask has Exact values", 1, exists("videos.form.exactValues"))
        assertEquals("collapsed", 0, exists("videos.form.masks.add.center.x"))
        compose.onNodeWithTag("videos.panel.apply").performClick()
        assertTrue("Mask controls opens with the new mask on the preview", poll(20.0) { exists("videos.preview.mask.vertex.0") == 1 })
        assertTrue("an ellipse has four vertices", (0 until 4).all { exists("videos.preview.mask.vertex.$it") == 1 })
        assertEquals(1, exists("videos.preview.mask.path"))
        assertEquals("no tangents until a vertex is chosen", 0, exists("videos.preview.mask.out.0"))
        // The engine selects the new mask; Mask controls shows it (the ellipse's top vertex at source 640, 180), not the
        // rectangle that was there first.
        val shown = main { model.previewTool.target as VideoPreviewTarget.Mask }
        assertTrue("the new mask, not the first: $shown vs $first", shown.mask != first.optInt("mask") || shown.effect != first.optInt("effect"))
        val top = picturePoint(640f, 180f) + monitor.fetchSemanticsNode().boundsInRoot.topLeft
        val vertex = bounds("videos.preview.mask.vertex.0").center
        assertTrue("vertex 0 is the ellipse's top ($vertex vs $top)", abs(vertex.x - top.x) < 4 * dp && abs(vertex.y - top.y) < 4 * dp)
        Thread.sleep(500)
        val before = bounds("videos.preview.mask.vertex.0").center
        dragMark("videos.preview.mask.vertex.0", Offset(0f, 24 * dp))
        assertTrue("committed", waitFor(10.0) { !model.busy && model.previewTool.shapeHeld == null && model.snapshot.optBoolean("canUndo") })
        assertTrue("moved", poll(10.0) { abs(bounds("videos.preview.mask.vertex.0").center.y - (before.y + 24 * dp)) < 4 * dp })
        // Past the commit's refresh: the engine holds the move (not only the drawing).
        Thread.sleep(1500)
        assertEquals("the engine's vertex is where it was dropped", before.y + 24 * dp, bounds("videos.preview.mask.vertex.0").center.y, 4 * dp)
        assertTrue("the dragged vertex shows its tangents", exists("videos.preview.mask.out.0") == 1 && exists("videos.preview.mask.in.0") == 1)
        appShot("v3-mask-tangents")
        assertFalse(main { model.snapshot.optBoolean("canRedo") })
        undo()
        assertTrue("the move is an undo step", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") })
        assertTrue("one Undo moves the vertex back (the mask stays)",
            poll(10.0) { exists("videos.preview.mask.vertex.0") == 1 && abs(bounds("videos.preview.mask.vertex.0").center.y - before.y) < 2 * dp })
    }

    /** Effect controls of an effect with a point (Spherize's centre): a crosshair on the preview, the X/Y sliders in a
     *  collapsed "Exact values"; a crosshair drag writes the point (source px), and the sliders read it. */
    @Test fun exactValuesCollapsed() {
        launch()
        run("effects.apply", JSONObject().put("clips", JSONArray().put(matte)).put("effect", "spherize"))
        clipRow(R.string.videos_form_effect_controls)
        assertEquals(1, exists("videos.form.exactValues"))
        assertEquals("Exact values starts collapsed", 0, exists("videos.form.effects.setParam.center.x"))
        assertTrue("the centre is a crosshair on the preview", poll(10.0) { exists("videos.preview.point.center") == 1 })
        assertTrue(selected("videos.preview.point.center"))
        Thread.sleep(500)
        appShot("v3-crosshair")
        val before = bounds("videos.preview.point.center").center
        dragMark("videos.preview.point.center", Offset(40 * dp, 0f))
        assertTrue("committed", waitFor(10.0) { !model.busy && model.previewTool.shapeHeld == null && model.snapshot.optBoolean("canUndo") })
        assertTrue("moved", poll(10.0) { abs(bounds("videos.preview.point.center").center.x - (before.x + 40 * dp)) < 4 * dp })
        Thread.sleep(1500)
        assertEquals("the engine holds the new centre", before.x + 40 * dp, bounds("videos.preview.point.center").center.x, 4 * dp)
        val stored = main {
            val effects = model.selected!!.optJSONArray("effects")!!
            (0 until effects.length()).map { effects.getJSONObject(it) }.last { it.optString("effect") == "spherize" }
                .getJSONObject("params").getJSONObject("center").getJSONArray("value").getDouble(0)
        }
        compose.onNodeWithTag("videos.form.exactValues").performScrollTo().performClick(); compose.waitForIdle()
        assertTrue("Exact values opens to the X/Y sliders", poll(5.0) { exists("videos.form.effects.setParam.center.x") == 1 })
        compose.onNodeWithTag("videos.form.effects.setParam.center.y").performScrollTo()
        // The slider's reading ("772 px") in this locale's number format, within 1 px of the stored source-px centre.
        val reading = state("videos.form.effects.setParam.center.x")
        val shownX = java.text.NumberFormat.getInstance(instrumentation.targetContext.resources.configuration.locales[0])
            .parse(reading.trim(), java.text.ParsePosition(0))?.toDouble()
        assertTrue("the X slider reads the dragged centre in source px: $reading vs $stored", shownX != null && abs(shownX - stored) <= 1.0)
        appShot("v3-exact-values")
    }

    /** Mask controls leaves the header reachable (the mask is edited on the preview above the form): Share and More wait
     *  for the form, the title row and the timeline take no presses, and Done closes the form with the project. */
    @Test fun doneClosesMaskControls() {
        launch()
        run("masks.add", JSONObject().put("clip", matte).put("shape", "ellipse"))
        clipRow(R.string.videos_label_mask_controls)
        assertTrue("the mask shows on the preview", poll(10.0) { exists("videos.preview.mask.vertex.0") == 1 })
        compose.onNodeWithTag("videos.share").assertIsNotEnabled()
        compose.onNodeWithTag("videos.more").assertIsNotEnabled()
        if (exists("videos.editor.title") == 1) {
            compose.onNodeWithTag("videos.editor.title", useUnmergedTree = true).performClick(); compose.waitForIdle()
            assertEquals("the title row takes no press under the form", 0, exists("videos.rename.field"))
        }
        assertEquals(1, exists("videos.panel"))
        compose.onNodeWithTag("videos.editor.done").performClick()
        // The form and its mask go at once; the project closes after its thumbnail renders.
        assertTrue("Done closes the form", poll(5.0) { exists("videos.panel") == 0 })
        assertNull("the mask is put away", main { model.previewTool.target })
        assertTrue("Done closes the project", waitFor(30.0) { !model.open && !model.busy })
        compose.waitForIdle()
        assertEquals(0, exists("videos.panel"))
        assertNull("no error", main { model.error })
    }

    // V3 titles (iOS: testAddTitleStartsInlineEditing, testTitlePanelChangesColor, VideoTitleEngineTests)

    private fun editable(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsProperties.EditableText)?.text.orEmpty()
    private fun titleTarget(): VideoTitleTarget = main {
        model.sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.firstNotNullOf { VideoTitleModel.firstTitle(it) }
    }

    /** Media ▸ Title adds a title at the playhead, opens the Title panel and types on the preview with "Title" selected:
     *  typing replaces it, Done writes it (the engine holds Hello, the box reads it), and one Undo takes the typing back. */
    @Test fun addTitleStartsInlineEditing() {
        launch()
        compose.onNodeWithTag("videos.tool.media").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.media.title").performScrollTo().performClick()
        assertTrue("the new title is typed on the preview", poll(20.0) { exists("videos.preview.titleField") == 1 })
        assertTrue("the Title panel opens", poll(10.0) { exists("videos.panel.title") == 1 })
        val target = main { model.titles.editing!!.target }
        fun engineText() = model.titles.param(target, "text")?.toString()
        assertEquals("Title", main { engineText() })
        assertEquals("Title", editable("videos.preview.titleField"))
        compose.onNodeWithTag("videos.preview.titleField", useUnmergedTree = true).assertIsFocused()
        assertEquals("no handles while typing", 0, exists("videos.preview.handle.rotate"))
        assertEquals("the panel's Text reads the same title", "Title", editable("videos.panel.title.text"))
        Thread.sleep(800)
        shot("v3-title-inline")
        compose.onNodeWithTag("videos.preview.titleField", useUnmergedTree = true).performTextInput("Hello")
        assertTrue("typing replaces the placeholder: ${editable("videos.preview.titleField")}", poll(5.0) { editable("videos.preview.titleField") == "Hello" })
        compose.onNodeWithTag("videos.preview.titleDone", useUnmergedTree = true).performClick()
        assertTrue("the engine reads Hello", waitFor(10.0) { model.titles.editing == null && !model.busy && !model.titles.queuePending && engineText() == "Hello" })
        assertTrue("the box reads Hello: ${boxLabel()}", poll(10.0) { exists("videos.preview.titleField") == 0 && boxLabel() == "Hello" })
        assertFalse(main { model.snapshot.optBoolean("canRedo") })
        undo()
        assertTrue("one Undo restores Title: ${main { engineText() }}", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") && engineText() == "Title" })
    }

    /** The Title panel (Clip ▸ Title): every control is there, and a swatch writes the layer's fill once (the engine's
     *  fill turns black; one Undo restores white). */
    @Test fun titlePanelChangesColor() {
        launch()
        tapTitle()
        val target = titleTarget()
        assertTrue("the title clip is selected", waitFor(5.0) { !model.busy && model.selected?.optLong("clip") == target.clip })
        compose.onNodeWithTag("videos.tool.clip").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.clip.title", useUnmergedTree = true).performScrollTo().performClick()
        assertTrue("the Title panel opens on the fixture's title", poll(10.0) { exists("videos.panel.title.color") == 1 })
        for (id in listOf("text", "font", "style", "size", "align", "background", "duration")) assertEquals(id, 1, exists("videos.panel.title.$id"))
        assertEquals("Senko", editable("videos.panel.title.text"))
        fun fill(): List<Double> = (model.titles.param(target, "fill_color") as? JSONArray)?.let { a -> (0 until a.length()).map { a.getDouble(it) } }.orEmpty()
        val white = "videos.panel.title.color.color.white"
        val black = "videos.panel.title.color.color.black"
        assertTrue("the title starts white: ${main { fill() }}", selected(white) && main { fill() }.take(3).all { it > 0.99 })
        Thread.sleep(500)
        shot("v3-title-panel")
        assertFalse(main { model.snapshot.optBoolean("canRedo") })
        compose.onNodeWithTag(black, useUnmergedTree = true).performScrollTo().performClick()
        assertTrue("the engine's fill is black: ${main { fill() }}", waitFor(10.0) { !model.busy && model.titles.pendingWrite == null && fill().take(3).all { it < 0.01 } })
        assertTrue(poll(5.0) { selected(black) && !selected(white) })
        undo()
        assertTrue("one Undo restores white: ${main { fill() }}", waitFor(10.0) { !model.busy && model.snapshot.optBoolean("canRedo") && fill().take(3).all { it > 0.99 } })
    }

    /** The merge rule against FilmCraft: session A sends twice, session B once; one Undo takes back B, the next all of A. */
    @Test fun typingSessionsAreUndoSteps() {
        launch()
        val target = titleTarget()
        val titles = main { model.titles }
        fun text() = titles.param(target, "text")?.toString()
        fun settled() = waitFor(15.0) { !model.busy && !titles.queuePending && titles.editing == null }
        assertEquals("Senko", main { text() })
        main { titles.begin(target, titles.text(target), inline = false); titles.type("A1") }
        assertTrue("A1 lands (debounced)", waitFor(10.0) { text() == "A1" && !model.busy })
        main { titles.type("A2"); titles.end() }
        assertTrue(waitFor(10.0) { text() == "A2" }); assertTrue(settled())
        main { titles.begin(target, titles.text(target), inline = false); titles.type("B1"); titles.end() }
        assertTrue(waitFor(10.0) { text() == "B1" }); assertTrue(settled())
        main { model.undo() }
        assertTrue("one Undo takes back session B: ${main { text() }}", waitFor(10.0) { text() == "A2" && !model.busy })
        main { model.undo() }
        assertTrue("the next takes back all of session A: ${main { text() }}", waitFor(10.0) { text() == "Senko" && !model.busy })
        assertNull(main { model.error })
    }

    /** I1: a ruler tap moves the playhead only after the typing ends: the pending text is written once (one Undo takes it
     *  back) and the field closes. */
    @Test fun rulerTapEndsTyping() {
        launch()
        val target = titleTarget()
        fun text() = model.titles.param(target, "text")?.toString()
        main { model.titles.begin(target, "Senko", inline = true) }
        assertTrue("the field is up", poll(10.0) { exists("videos.preview.titleField") == 1 })
        compose.onNodeWithTag("videos.preview.titleField", useUnmergedTree = true).performTextInput("!")
        assertTrue(poll(5.0) { editable("videos.preview.titleField") == "Senko!" })
        // Within the debounce: the text is still pending when the ruler is tapped (far right, past the 2 s title).
        compose.onNodeWithTag("videos.timeline.ruler", useUnmergedTree = true).performTouchInput { click(Offset(width * 0.9f, height / 2f)) }
        assertTrue("the typing ended and the text landed: ${main { text() }}",
            waitFor(10.0) { model.titles.editing == null && !model.busy && !model.titles.queuePending && text() == "Senko!" })
        assertTrue("then the playhead moved", waitFor(10.0) { !model.busy && model.frame != 12L })
        assertTrue("the field closed", poll(5.0) { exists("videos.preview.titleField") == 0 })
        undo()
        assertTrue("one Undo takes the typing back (it was one step): ${main { text() }}", waitFor(10.0) { !model.busy && text() == "Senko" })
    }

    /** m3: dragging the Title panel's Size slider writes one `graphics.set` on release: the engine's size changes, and one
     *  Undo puts back 72 (a write per drag frame would leave an in-between size). */
    @Test fun titleSizeSliderWritesOnce() {
        launch()
        tapTitle()
        val target = titleTarget()
        assertTrue(waitFor(5.0) { !model.busy && model.selected?.optLong("clip") == target.clip })
        compose.onNodeWithTag("videos.tool.clip").performClick(); compose.waitForIdle()
        compose.onNodeWithTag("videos.clip.title", useUnmergedTree = true).performScrollTo().performClick()
        assertTrue(poll(10.0) { exists("videos.panel.title.size") == 1 })
        fun size() = (model.titles.param(target, "size") as? Number)?.toDouble()
        assertEquals(72.0, main { size() }!!, 0.0)
        val slider = compose.onNodeWithTag("videos.panel.title.size", useUnmergedTree = true).performScrollTo()
        slider.performTouchInput { swipe(Offset(width * 0.17f, height / 2f), Offset(width * 0.6f, height / 2f), 600) }
        assertTrue("the release wrote a new size: ${main { size() }}", waitFor(10.0) { !model.busy && (size() ?: 72.0) > 150 })
        val written = main { size() }!!
        Thread.sleep(800)
        assertEquals("nothing more after the release", written, main { size() }!!, 0.0)
        undo()
        assertTrue("one Undo restores 72: ${main { size() }}", waitFor(10.0) { !model.busy && size() == 72.0 && model.snapshot.optBoolean("canRedo") })
    }

    /** m3: the slider control itself: a drag changes the value as it moves and commits once, on release. */
    @Test fun sliderCommitsOnceOnRelease() {
        var value = 72.0
        var changes = 0
        val commits = mutableListOf<Double>()
        compose.setContent {
            SenkoTheme {
                val shown = androidx.compose.runtime.remember { androidx.compose.runtime.mutableDoubleStateOf(72.0) }
                VideoSliderControl("Size", shown.doubleValue, 8.0..400.0, 1.0, "px", "slider", onCommit = { commits += it }) { shown.doubleValue = it; value = it; changes += 1 } // l10n-ok: a test label
            }
        }
        compose.onNodeWithTag("slider").performTouchInput { swipe(Offset(width * 0.17f, height / 2f), Offset(width * 0.6f, height / 2f), 600) }
        compose.waitForIdle()
        assertTrue("the value follows the thumb: $changes", changes > 1)
        assertEquals("one commit, on release: $commits", 1, commits.size)
        assertEquals(value, commits.single(), 0.0)
    }

    /** The app's window only (no system dialog over it, which a loaded emulator raises now and then), to
     *  /data/local/tmp/videos-<name>.png. */
    private fun appShot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        val bitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        val file = File(app.getExternalFilesDir(null), "videos-$name.png")
        file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("cp ${file.path} /data/local/tmp/videos-$name.png")).use { it.readBytes() }
    }

    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        instrumentation.uiAutomation.executeShellCommand("screencap -p /data/local/tmp/videos-$name.png").close()
        Thread.sleep(1200)
    }
}
