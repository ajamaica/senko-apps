package com.usesenko.app.videos

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Circle as OutlinedCircle
import com.usesenko.app.decks.office.SlidesSharedCases
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Videos V3 timeline (Android): the pure scrolling / zoom / trim / snap math, the ruler label width cache, the transition
 * icon table, and the timeline's commands (one command per gesture, sent after a title typing session ends).
 * iOS twin: SenkoTests/Videos/VideoTimelineTests.swift.
 */
class VideoTimelineTest {
    /** 24 fps: one frame is 10 584 000 000 ticks. */
    private val frame = 10_584_000_000L

    @Test fun zoomKeepsPlayheadX() {
        // The playhead 100 dp into the viewport, scrolled 50 dp: its content x is 150. Doubling the zoom puts it at 300, so
        // the viewport scrolls to 200 and the playhead stays at 100.
        val doubled = VideoTimelineMath.zoom(1.0, 2.0, 100f, 50f)
        assertEquals(2.0, doubled.scale, 0.0)
        assertEquals(200f, doubled.offset, 0.001f)
        assertEquals("same screen x", 100f, 150 * 2 - doubled.offset, 0.001f)
        // Clamped to 16×: 8 × 4 zooms only 2×, and the offset follows the clamped factor.
        val clamped = VideoTimelineMath.zoom(8.0, 4.0, 40f, 360f)
        assertEquals(16.0, clamped.scale, 0.0)
        assertEquals(400f * 2 - 40, clamped.offset, 0.001f)
        // Zooming out never scrolls before the start; 0.25× is the floor.
        val out = VideoTimelineMath.zoom(0.5, 0.1, 200f, 10f)
        assertEquals(0.25, out.scale, 0.0)
        assertEquals(0f, out.offset, 0f)
    }

    @Test fun visibleRangeCulls() {
        // 2 dp a frame: 300 dp scrolled 400 dp in shows frames 200…350.
        assertEquals(200L..350L, VideoTimelineMath.visibleRange(400f, 300f, 2.0))
        // A partial frame at either end counts; nothing before 0.
        assertEquals(0L..4L, VideoTimelineMath.visibleRange(3f, 10f, 4.0))
        assertEquals(0L..0L, VideoTimelineMath.visibleRange(-20f, 10f, 1.0))
        assertEquals(360f, VideoTimelineMath.contentWidth(144, 2.5), 0f)
        // Clips outside the range are culled; one crossing either end stays.
        val range = VideoTimelineMath.visibleRange(400f, 300f, 2.0)
        assertFalse(VideoTimelineMath.overlaps(0, 200, range))
        assertTrue(VideoTimelineMath.overlaps(190, 210, range))
        assertTrue(VideoTimelineMath.overlaps(340, 900, range))
        assertFalse(VideoTimelineMath.overlaps(351, 400, range))
    }

    private fun clip(id: Long = 1, start: Long = 0, frames: Long, sourceIn: Long = 0, mediaStart: Long = 0, media: Long?, speed: Double = 1.0): JSONObject =
        JSONObject().put("clip", id).put("start", start * frame).put("duration", frames * frame).put("end", (start + frames) * frame)
            .put("startFrame", start).put("durationFrames", frames).put("sourceIn", sourceIn * frame)
            .put("sourceOut", sourceIn * frame + (frames * frame * speed).toLong()).put("speed", speed).put("reverse", false)
            .put("mediaStart", mediaStart * frame).put("mediaDuration", media?.let { it * frame } ?: JSONObject.NULL)

    @Test fun trimClampsToMediaAndOneFrame() {
        // 48 frames of a 100-frame file starting 10 frames in: 10 frames of head, 42 of tail.
        val c = clip(frames = 48, sourceIn = 10, media = 100)
        assertEquals("the head runs out", -10 * frame, VideoTimelineMath.trimDelta(VideoEdge.IN, -30 * frame, c, frame))
        assertEquals("the tail runs out", 42 * frame, VideoTimelineMath.trimDelta(VideoEdge.OUT, 60 * frame, c, frame))
        assertEquals("one frame stays", 47 * frame, VideoTimelineMath.trimDelta(VideoEdge.IN, 60 * frame, c, frame))
        assertEquals("one frame stays", -47 * frame, VideoTimelineMath.trimDelta(VideoEdge.OUT, -60 * frame, c, frame))
        assertEquals("inside: unchanged", -5 * frame, VideoTimelineMath.trimDelta(VideoEdge.OUT, -5 * frame, c, frame))
        // A subclip's media starts later: the head is what lies after its start.
        assertEquals(-6 * frame, VideoTimelineMath.trimDelta(VideoEdge.IN, -30 * frame, clip(frames = 48, sourceIn = 10, mediaStart = 4, media = 100), frame))
        // Unlimited media (a matte, a title): the tail never runs out; the head is still the source In.
        val matte = clip(frames = 48, media = null)
        assertEquals(900 * frame, VideoTimelineMath.trimDelta(VideoEdge.OUT, 900 * frame, matte, frame))
        assertEquals(0L, VideoTimelineMath.trimDelta(VideoEdge.IN, -3 * frame, matte, frame))
        // At 2× speed a timeline frame uses two media frames: 42 media frames of tail are 21 timeline frames.
        assertEquals(21 * frame, VideoTimelineMath.trimDelta(VideoEdge.OUT, 60 * frame, clip(frames = 24, sourceIn = 10, media = 100, speed = 2.0), frame))
        // Regular trims also stop at the neighbours; ripple trims push them.
        val placed = clip(start = 10, frames = 48, media = null)
        assertEquals(Long.MIN_VALUE..(12 * frame), VideoTimelineMath.trimRoom(VideoEdge.OUT, placed, 0, 70 * frame, ripple = false))
        assertEquals((-6 * frame)..Long.MAX_VALUE, VideoTimelineMath.trimRoom(VideoEdge.IN, placed, 4 * frame, null, ripple = false))
        assertEquals(Long.MIN_VALUE..Long.MAX_VALUE, VideoTimelineMath.trimRoom(VideoEdge.OUT, placed, 0, 70 * frame, ripple = true))
    }

    @Test fun snapToPlayhead() {
        val playhead = 100 * frame
        val within = 4 * frame
        assertEquals(playhead, VideoTimelineMath.snap(97 * frame, listOf(playhead, 300 * frame), within))
        assertEquals("the edge of the threshold snaps", playhead, VideoTimelineMath.snap(104 * frame, listOf(playhead), within))
        assertEquals("past it: unchanged", 105 * frame, VideoTimelineMath.snap(105 * frame, listOf(playhead), within))
        // The nearest candidate wins.
        assertEquals(103 * frame, VideoTimelineMath.snap(102 * frame, listOf(playhead, 103 * frame), within))
        assertEquals(7L, VideoTimelineMath.snap(7, emptyList(), within))
        // 8 dp at 2 dp a frame is 4 frames.
        assertEquals(within, VideoTimelineMath.snapTicks(8f, 2.0, frame))
    }

    @Test fun rulerLabelWidthCached() {
        val measured = mutableListOf<String>()
        val widths = VideoRulerLabelWidths { text -> measured += text; text.length * 7f }
        assertEquals(28f, widths.width("0:01", "en"), 0f)
        assertEquals("same step, same shape: cached", 28f, widths.width("0:02", "en"), 0f)
        assertEquals(28f, widths.width("9:59", "en"), 0f)
        assertEquals("$measured", 1, measured.size)
        widths.width("0:01.12", "en")
        widths.width("0:01", "de")
        assertEquals("a frame-suffixed step and another locale measure once each: $measured", 3, measured.size)
        widths.width("0:03.04", "en")
        assertEquals(3, measured.size)
        // The labels themselves: frames only under a one-second step, hours from an hour.
        assertEquals("0:01", VideoTimelineMath.rulerLabel(24, 24, 24))
        assertEquals("0:01.06", VideoTimelineMath.rulerLabel(30, 2, 24))
        assertEquals("1:00:05", VideoTimelineMath.rulerLabel(3605L * 24, 24, 24))
    }

    /** Timecodes and ruler labels are Western digits in every language: Arabic's default digits (٠١٢…) drew as dots in the
     *  monospaced timecode, and mixed with the Western minutes of a ruler label. */
    @Test fun timecodesUseWesternDigitsInEveryLocale() {
        val saved = java.util.Locale.getDefault()
        try {
            for (tag in listOf("ar-EG", "ar", "fa", "hi-IN-u-nu-deva")) {
                java.util.Locale.setDefault(java.util.Locale.forLanguageTag(tag))
                assertEquals(tag, "00:06:05", timecode(149, 24, 3600))
                assertEquals(tag, "01:00:05:00", timecode(3605L * 24, 24, 3605L * 24))
                assertEquals(tag, "0:01.06", VideoTimelineMath.rulerLabel(30, 2, 24))
                assertEquals(tag, "1:00:05", VideoTimelineMath.rulerLabel(3605L * 24, 24, 24))
                assertEquals(tag, "1:05", videoLibraryDuration(65.4))
            }
        } finally {
            java.util.Locale.setDefault(saved)
        }
    }

    /** The model keeps the frame at the viewport's leading edge; the view turns it into a scroll offset and back. A width
     *  change (rotation, the Fold unfolding, a layout-mode change) restores the same frame at the new scale. iOS twin:
     *  testLeadingFrameOffsetRoundTrip. */
    @Test fun leadingFrameOffsetRoundTrip() {
        // 24 dp of lead, 2 dp a frame: 424 dp scrolled shows frame 200 first; at 3 dp a frame that is 624 dp.
        assertEquals(200L, VideoTimelineMath.leadingFrame(424f, 2.0, 24f))
        assertEquals(424f, VideoTimelineMath.offset(200, 2.0, 24f, 2000f, 300f), 0.001f)
        assertEquals(624f, VideoTimelineMath.offset(200, 3.0, 24f, 3000f, 300f), 0.001f)
        for (frame in listOf(1L, 7L, 200L, 849L)) for (scale in listOf(0.37, 2.0, 3.0, 41.5)) {
            val offset = VideoTimelineMath.offset(frame, scale, 24f, 100_000f, 300f)
            assertEquals("$frame at $scale", frame, VideoTimelineMath.leadingFrame(offset, scale, 24f))
        }
        // The lead before frame 0: frame 0, and frame 0 is no scroll at all.
        assertEquals(0L, VideoTimelineMath.leadingFrame(0f, 2.0, 24f))
        assertEquals(0L, VideoTimelineMath.leadingFrame(24f, 2.0, 24f))
        assertEquals("an overscroll", 0L, VideoTimelineMath.leadingFrame(-30f, 2.0, 24f))
        assertEquals(0f, VideoTimelineMath.offset(0, 2.0, 24f, 2000f, 300f), 0f)
        // Clamped to the last viewport, and to 0 when the content is narrower than the viewport.
        assertEquals(1700f, VideoTimelineMath.offset(900, 2.0, 24f, 2000f, 300f), 0f)
        assertEquals(0f, VideoTimelineMath.offset(50, 2.0, 24f, 200f, 300f), 0f)
    }

    /**
     * Zoom and scroll live on the model's editor view state (VideosModel delegates layoutMode, timelineZoom,
     * timelineLeadingFrame and setTimelineZoom to it; the model itself needs an Application, so the JVM test drives the
     * state it delegates to, and VideoPlaybackTest.modeChangeKeepsZoomAndScroll the model on a device). A mode change
     * between zooms changes neither; zooms around one anchor on both sides of mode changes keep that anchor's place, and
     * zooming out past the start clamps the leading frame at 0 without losing the zoom. iOS twin:
     * testZoomAndLeadingFrameSurviveModeChange.
     */
    @Test fun zoomAndLeadingFrameSurviveModeChange() {
        val view = VideoEditorViewState()
        assertEquals("fit", 1.0, view.timelineZoom, 0.0)
        assertEquals(VideoInspectorTab.PROPERTIES, view.inspectorTab)
        assertEquals(listOf("MEDIA", "PROPERTIES", "HISTORY"), VideoInspectorTab.entries.map { it.name })
        // Compact: zoom to 8× around frame 100 with frame 80 at the leading edge (100 is 20 frames × 1 in): 100 − 20 / 8 = 97.5.
        view.timelineLeadingFrame = 80
        view.layoutMode = VideosLayoutMode.COMPACT
        view.setTimelineZoom(8.0, keepingFrameAt = 100)
        assertEquals(8.0, view.timelineZoom, 0.0)
        assertEquals(98L, view.timelineLeadingFrame)
        view.inspectorTab = VideoInspectorTab.HISTORY
        // Unfold to wide, half-open to tabletop: the zoom, the frame and the tab stay.
        for (mode in listOf(VideosLayoutMode.WIDE, VideosLayoutMode.TABLETOP)) {
            view.layoutMode = mode
            assertEquals(mode, view.layoutMode)
            assertEquals("$mode zoom", 8.0, view.timelineZoom, 0.0)
            assertEquals("$mode leading", 98L, view.timelineLeadingFrame)
            assertEquals(VideoInspectorTab.HISTORY, view.inspectorTab)
        }
        // Zoomed out in tabletop around frame 110 (12 frames in at 8×): 110 − 12 × 8 / 0.5 = −82, before the start.
        view.setTimelineZoom(0.5, keepingFrameAt = 110)
        assertEquals(0.5, view.timelineZoom, 0.0)
        assertEquals("never before the start", 0L, view.timelineLeadingFrame)
        // Back to compact and in to 8× around it again: from 0, frame 100 is 100 frames × 0.5 in, so 100 − 100 / 16.
        view.layoutMode = VideosLayoutMode.COMPACT
        view.setTimelineZoom(8.0, keepingFrameAt = 100)
        assertEquals(94L, view.timelineLeadingFrame)
        // A newly opened project fits from its start; the mode and tab are the window's and stay.
        view.resetTimeline()
        assertEquals(1.0, view.timelineZoom, 0.0)
        assertEquals(0L, view.timelineLeadingFrame)
        assertEquals(VideosLayoutMode.COMPACT, view.layoutMode)
        assertEquals(VideoInspectorTab.HISTORY, view.inspectorTab)
    }

    /**
     * The timeline writes the model's leading frame back only for the user's own scrolling: a drag and its fling write each
     * position, and the position they end at once (also a slow drag ending with no fling: the flags' change still emits).
     * A restore or any programmatic scroll never writes, nor does the scroll state clamping its value when the content
     * narrows (no drag, no fling).
     */
    @Test fun scrollWriteBackOnlyForTheUser() {
        val w = VideoScrollWriteBack()
        assertFalse("a clamp after a width change", w.notes(dragged = false, flinging = false, programmatic = false))
        assertFalse("a restore", w.notes(dragged = false, flinging = false, programmatic = true))
        assertFalse("the restore ending", w.notes(dragged = false, flinging = false, programmatic = false))
        // A drag, then its fling, then the fling settling: written, written, written once.
        assertTrue("drag", w.notes(dragged = true, flinging = false, programmatic = false))
        assertTrue("drag", w.notes(dragged = true, flinging = false, programmatic = false))
        assertTrue("fling", w.notes(dragged = false, flinging = true, programmatic = false))
        assertTrue("settled", w.notes(dragged = false, flinging = false, programmatic = false))
        assertFalse("only once", w.notes(dragged = false, flinging = false, programmatic = false))
        // A slow drag that ends with no fling: the drag's end writes its last position.
        assertTrue(w.notes(dragged = true, flinging = false, programmatic = false))
        assertTrue("slow drag's end", w.notes(dragged = false, flinging = false, programmatic = false))
        assertFalse(w.notes(dragged = false, flinging = false, programmatic = false))
        // A programmatic scroll during a drag (a zoom tap): not written by the flow (the zoom wrote the model).
        assertTrue(w.notes(dragged = true, flinging = false, programmatic = false))
        assertFalse("zoom during a drag", w.notes(dragged = true, flinging = false, programmatic = true))
        assertFalse("no settle for it", w.notes(dragged = false, flinging = false, programmatic = false))
    }

    /** One path for the buttons and the pinch: the zoom is clamped to 0.25…16, and the anchor frame keeps its distance
     *  from the leading edge in dp (so in frames it scales by old / new). iOS twin: testSetTimelineZoomKeepsTheAnchorFrame. */
    @Test fun setTimelineZoomKeepsTheAnchorFrame() {
        val view = VideoEditorViewState()
        view.timelineLeadingFrame = 100
        view.setTimelineZoom(2.0, keepingFrameAt = 200)
        assertEquals(2.0, view.timelineZoom, 0.0)
        assertEquals("200 stays 100 frames × 1 in from the edge: 50 frames × 2", 150L, view.timelineLeadingFrame)
        view.setTimelineZoom(64.0, keepingFrameAt = 150)
        assertEquals("clamped", 16.0, view.timelineZoom, 0.0)
        assertEquals(150L, view.timelineLeadingFrame)
        view.setTimelineZoom(0.01, keepingFrameAt = 1000)
        assertEquals(0.25, view.timelineZoom, 0.0)
        assertEquals("never before the start", 0L, view.timelineLeadingFrame)
        // The same zoom keeps the leading frame.
        view.timelineLeadingFrame = 37
        view.setTimelineZoom(0.25, keepingFrameAt = 37)
        assertEquals(37L, view.timelineLeadingFrame)
    }

    /**
     * Every catalog transition (src/shared/videos/ui/transition-icons.json, which the adapter's ui_tables test checks
     * against FilmCraft) has its own Material icon in [VideoTransitionStyle], as the table names it; the names are real
     * material-icons-extended icons (the table holds the library's vectors, so a wrong name would not compile); no two in
     * a folder share one; Cross Dissolve isn't the folder's icon.
     */
    @Test fun transitionIconsOneEachPerFolder() {
        val table = SlidesSharedCases.read("shared/videos/ui/transition-icons.json")
        val transitions = table.getJSONArray("transitions").objects()
        assertEquals(84, transitions.size)
        // A plain name is the outlined style (or its auto-mirrored twin); `Filled.X` names another style.
        fun named(icon: androidx.compose.ui.graphics.vector.ImageVector, android: String) =
            icon.name == "Outlined.$android" || icon.name == "AutoMirrored.Outlined.$android" || (android.startsWith("Filled.") && icon.name == android)
        val seen = mutableMapOf<String, String>()
        for (entry in transitions) {
            val id = entry.getString("id"); val folder = entry.getString("folder"); val android = entry.getString("android")
            val icon = VideoTransitionStyle.byId[id] ?: run { fail("$id has no icon"); return }
            assertTrue("$id: ${icon.name} is the table's $android", named(icon, android))
            assertEquals(id, icon, VideoTransitionStyle.icon(id, folder))
            seen.put("$folder|${icon.name}", id)?.let { other -> fail("$id and $other share ${icon.name} in $folder") }
        }
        assertEquals("no ids beyond the catalog", transitions.size, VideoTransitionStyle.byId.size)
        // What they look like, not only their names: drawn on a 48 × 48 grid, no two glyphs in a folder overlap by 80 % or
        // more (Material's outlined Circle and RadioButtonUnchecked are the same ring: 100 %).
        for ((folder, entries) in transitions.groupBy { it.getString("folder") }) {
            val glyphs = entries.map { it.getString("id") to VectorGlyph.raster(VideoTransitionStyle.byId.getValue(it.getString("id"))) }
            for (i in glyphs.indices) for (j in i + 1 until glyphs.size) {
                val similarity = VectorGlyph.similarity(glyphs[i].second, glyphs[j].second)
                assertTrue("${glyphs[i].first} and ${glyphs[j].first} look alike in $folder (${"%.2f".format(similarity)})", similarity < 0.8)
            }
        }
        // The rasterizer itself tells the look-alikes apart from the rest.
        val ring = VectorGlyph.raster(Icons.Outlined.OutlinedCircle)
        assertTrue(VectorGlyph.similarity(ring, VectorGlyph.raster(Icons.Outlined.RadioButtonUnchecked)) > 0.95)
        assertTrue(VectorGlyph.similarity(ring, VectorGlyph.raster(Icons.Filled.Circle)) < 0.6)
        assertNotEquals(VideoTransitionStyle.byId["cross_dissolve"], VideoTransitionStyle.byFolder["Dissolve"])
        for (folder in table.getJSONArray("folders").objects()) {
            val icon = VideoTransitionStyle.byFolder[folder.getString("folder")] ?: run { fail("${folder.getString("folder")} has no icon"); return }
            assertTrue(icon.name, named(icon, folder.getString("android")))
        }
        assertTrue(named(VideoTransitionStyle.fallback, table.getJSONObject("fallback").getString("android")))
        assertEquals("a new id falls back to its folder", VideoTransitionStyle.byFolder["Wipe"], VideoTransitionStyle.icon("new_wipe", "Wipe"))
        assertEquals(VideoTransitionStyle.fallback, VideoTransitionStyle.icon("legacy", "Legacy"))
    }

    // Model commands

    /** The editor as the timeline and the title tools see it: commands are recorded and land at once (the revision moves). */
    private inner class Engine : VideoPreviewHost, VideoTitleHost, VideoTimelineHost {
        val steps = mutableListOf<Pair<String, JSONObject>>()
        lateinit var titles: VideoTitleModel
        override var snapshot: JSONObject = snapshot(1)
        override val isPlaying = false
        override val sampling = false
        override val busy = false
        override val open = true
        override val ticksPerFrame = frame
        override val nominalFps = 24L
        override val frameSize = 1280.0 to 720.0
        override suspend fun overlays(time: Long): String = JSONObject().put("revision", snapshot.opt("revision")).put("time", time).put("items", JSONArray()).toString()
        override fun runSteps(steps: List<Pair<String, JSONObject>>) { this.steps += steps }
        override fun togglePlay() {}
        override fun timelinePicked() { steps += "picked" to JSONObject() }
        override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) {
            steps += id to params
            snapshot = snapshot(snapshot.getLong("revision") + 1)
            onSuccess?.invoke()
        }
        override fun runAll(steps: List<Pair<String, JSONObject>>) { steps.forEach { run(it.first, it.second, null) } }
        override fun afterSettling(action: () -> Unit) = titles.afterSettling(action)
        val ids get() = steps.map { it.first }
    }

    /** 24 fps, 144 frames: clip 1 (0–72, a title with a text layer) then clip 2 (72–144) on V1 (id 5), a 24-frame Cross
     *  Dissolve (id 9) on their cut, clip 1 selected. */
    private fun snapshot(revision: Long): JSONObject {
        val title = clip(frames = 72, media = null).put("effects", JSONArray().put(JSONObject().put("effect", "motion"))
            .put(JSONObject().put("effect", "graphic_text").put("params", JSONObject().put("text", JSONObject().put("value", "Senko")))))
        val transition = JSONObject().put("id", 9).put("effect", "cross_dissolve").put("start", 60 * frame).put("duration", 24 * frame).put("from", 1).put("to", 2).put("reverse", false)
        return JSONObject().put("revision", revision).put("sequence", JSONObject().put("playhead", 0).put("durationFrames", 144).put("selection", JSONArray(listOf(1)))
            .put("settings", JSONObject().put("width", 1280).put("height", 720).put("frame_rate", JSONObject().put("num", 24).put("den", 1)))
            .put("video", JSONArray().put(JSONObject().put("id", 5).put("items", JSONArray().put(title).put(clip(id = 2, start = 72, frames = 72, media = null)))
                .put("transitions", JSONArray().put(transition))))
            .put("audio", JSONArray()))
    }

    private fun TestScope.make(): Pair<Engine, VideoTimelineModel> {
        val engine = Engine()
        val preview = VideoPreviewModel(engine, backgroundScope) { 0L }
        engine.titles = VideoTitleModel(engine, preview, backgroundScope).also { preview.titles = it }
        return engine to VideoTimelineModel(engine)
    }

    @Test fun trimMoveAndTransitionsAreOneCommandEach() = runTest {
        val (engine, timeline) = make()
        timeline.trim(1, VideoEdge.OUT, -20 * frame, ripple = true)
        timeline.move(2, 5, 80 * frame)
        timeline.applyTransition(1, VideoEdge.OUT)
        timeline.setTransitionFrames(9, 12)
        timeline.removeTransition(9)
        assertEquals(listOf("timeline.trim", "timeline.move", "sequence.applyVideoTransition", "sequence.setTransition", "sequence.removeTransition"), engine.ids)
        assertEquals(JSONObject().put("clip", 1).put("edge", "out").put("mode", "ripple").put("delta", -20 * frame).toString(), engine.steps[0].second.toString())
        assertEquals(JSONArray().put(JSONObject().put("clip", 2).put("track", 5).put("time", 80 * frame)).toString(), engine.steps[1].second.getJSONArray("moves").toString())
        assertEquals(JSONObject().put("clip", 1).put("edge", "out").toString(), engine.steps[2].second.toString())
        assertEquals(JSONObject().put("transition", 9).put("frames", 12).toString(), engine.steps[3].second.toString())
        assertEquals("[9]", engine.steps[4].second.getJSONArray("transitions").toString())
        // "+" opened the panel on the transition it added (the fixture's, at the same cut); Remove closed it.
        assertFalse(timeline.panelOpen)
        // A zero trim or a move to where the clip is sends nothing.
        engine.steps.clear()
        timeline.trim(1, VideoEdge.IN, 0, ripple = false)
        timeline.move(1, 5, 0)
        assertTrue("${engine.ids}", engine.steps.isEmpty())
    }

    /** "+" opens the panel on its cut once the transition landed. */
    @Test fun addTransitionOpensItsPanel() = runTest {
        val (_, timeline) = make()
        timeline.applyTransition(1, VideoEdge.OUT)
        assertTrue(timeline.panelOpen)
        assertEquals(VideoTransitionTarget(5, 1, 2), timeline.panelTarget)
    }

    /** A type tap re-applies the edge with the new type and the transition's current length (setTransition can't change
     *  the type): one command, one step. The panel tracks its cut, so it finds the replacement. */
    @Test fun transitionTypeReappliesWithItsLength() = runTest {
        val (engine, timeline) = make()
        val target = VideoTransitionTarget(5, 1, 2)
        assertEquals(9L, timeline.transition(target)?.optLong("id"))
        assertEquals("min(60, shorter neighbour 72)", 60L, timeline.maxFrames(target))
        timeline.setTransitionType(target, "dip_to_black")
        assertEquals(listOf("sequence.applyVideoTransition"), engine.ids)
        assertEquals(JSONObject().put("clip", 2).put("edge", "in").put("effect", "dip_to_black").put("frames", 24).put("reverse", false).toString(),
            engine.steps[0].second.toString())
        // The same type: nothing.
        engine.steps.clear()
        timeline.setTransitionType(target, "cross_dissolve")
        assertTrue(engine.steps.isEmpty())
        assertEquals(9L, timeline.transitionAt(1, VideoEdge.OUT)?.optLong("id"))
        assertEquals(9L, timeline.transitionAt(2, VideoEdge.IN)?.optLong("id"))
        assertNull(timeline.transitionAt(2, VideoEdge.OUT))
        assertEquals(target, timeline.targetAt(2, VideoEdge.IN))
        // A short neighbour caps the slider.
        assertEquals(10L, VideoTimelineModel(object : VideoTimelineHost by engine {
            override val snapshot = snapshot(1).also { it.getJSONObject("sequence").getJSONArray("video").getJSONObject(0).getJSONArray("items").getJSONObject(1).put("durationFrames", 10) }
        }).maxFrames(target))
    }

    /** A typing session ends before a timeline command goes out (its text is sent first). */
    @Test fun timelineCommandEndsTitleTyping() = runTest {
        val (engine, timeline) = make()
        engine.titles.begin(VideoTitleTarget(1, 0), "Senko", inline = true)
        engine.titles.type("Senko!")
        timeline.trim(1, VideoEdge.OUT, -frame, ripple = false)
        assertNull("the session ended", engine.titles.editing)
        assertEquals(listOf("graphics.setText", "timeline.trim"), engine.ids)
        // A clip tap and the transition panel go through the same path.
        engine.steps.clear()
        engine.titles.begin(VideoTitleTarget(1, 0), "Senko!", inline = true)
        engine.titles.type("Senko!!")
        timeline.select(2)
        // N1: a tile tap is a pick, so the preview follows it even when the clip already was selected.
        assertEquals(listOf("graphics.setText", "picked", "timeline.select"), engine.ids)
    }

    /** A project opens without ripple and without the last one's panel. */
    @Test fun resetClearsRippleAndPanel() = runTest {
        val (_, timeline) = make()
        timeline.ripple = true
        timeline.openPanel(VideoTransitionTarget(5, 1, 2))
        timeline.reset()
        assertFalse(timeline.ripple)
        assertFalse(timeline.panelOpen)
        assertNull(timeline.panelTarget)
    }

    // Add media (the toolbar's "+ Media", the empty slot, the "+" tile)

    /** The "+" tile moves the playhead to the sequence's end (`durationFrames`, one past the last frame: placing overwrites,
     *  so the last frame would lose its picture), then Media opens. A title being typed is written first; nothing goes out
     *  while work runs or a voice-over records. iOS twin: testAddMediaAtEndMovesPlayheadToLastFrame. */
    @Test fun addMediaAtEndMovesPlayheadToTheEnd() = runTest {
        val (engine, timeline) = make()
        timeline.addMediaAtEnd()
        assertEquals(listOf("playhead.set"), engine.ids)
        assertEquals(JSONObject().put("frame", 144).toString(), engine.steps[0].second.toString())
        // Media opens only once the playhead stands at the end: the move's success runs it, not the call.
        var held: (() -> Unit)? = null
        val order = mutableListOf<String>()
        val deferred = VideoTimelineModel(object : VideoTimelineHost by engine {
            override fun run(id: String, params: JSONObject, onSuccess: (() -> Unit)?) { order += id; held = onSuccess }
        })
        deferred.addMediaAtEnd { order += "media" }
        assertEquals("Media waits for the move", listOf("playhead.set"), order)
        held!!.invoke()
        assertEquals(listOf("playhead.set", "media"), order)
        // A title being typed ends first (its text is its own step).
        engine.steps.clear()
        engine.titles.begin(VideoTitleTarget(1, 0), "Senko", inline = true)
        engine.titles.type("Senko!")
        timeline.addMediaAtEnd()
        assertNull("the session ended", engine.titles.editing)
        assertEquals(listOf("graphics.setText", "playhead.set"), engine.ids)
        // Busy or recording (the host isn't idle): nothing.
        engine.steps.clear()
        var opened = false
        VideoTimelineModel(object : VideoTimelineHost by engine { override val idle = false }).addMediaAtEnd { opened = true }
        assertTrue("${engine.ids}", engine.steps.isEmpty())
        assertFalse("Media doesn't open", opened)
        // An empty sequence: frame 0.
        VideoTimelineModel(object : VideoTimelineHost by engine {
            override val snapshot = snapshot(1).also { it.getJSONObject("sequence").put("durationFrames", 0) }
        }).addMediaAtEnd()
        assertEquals(JSONObject().put("frame", 0).toString(), engine.steps.single().second.toString())
    }

    @Test fun eachLaneAppendsAfterItsOwnEndAndRefusesLockedTracks() = runTest {
        val (engine, _) = make()
        val state = snapshot(1)
        val video = state.getJSONObject("sequence").getJSONArray("video")
        video.put(JSONObject().put("id", 6).put("items", JSONArray().put(JSONObject().put("end", 20 * frame + 1))))
        video.put(JSONObject().put("id", 7).put("locked", true))
        state.getJSONObject("sequence").put("audio", JSONArray().put(JSONObject().put("id", 8).put("items", JSONArray())))
        val timeline = VideoTimelineModel(object : VideoTimelineHost by engine { override val snapshot = state })
        timeline.addMediaAtEnd(6)
        assertEquals(21L, engine.steps.last().second.getLong("frame"))
        timeline.addMediaAtEnd(8)
        assertEquals(0L, engine.steps.last().second.getLong("frame"))
        val count = engine.steps.size
        timeline.addMediaAtEnd(7)
        timeline.addMediaAtEnd(99)
        assertEquals(count, engine.steps.size)
    }

    @Test fun mediaPlacementRoutesAudioAndHonorsSecondTracks() {
        val state = snapshot(1)
        state.getJSONObject("sequence").getJSONArray("video").put(JSONObject().put("id", 6))
        state.getJSONObject("sequence").put("audio", JSONArray().put(JSONObject().put("id", 7)).put(JSONObject().put("id", 8)))
        state.put("project", JSONObject().put("root", JSONObject().put("children", JSONArray()
            .put(JSONObject().put("item", 10).put("type", "Audio")).put(JSONObject().put("item", 11).put("type", "Movie")))))
        assertEquals(6L, videoMediaPlacement(state, 11, 21, 6).getLong("track"))
        assertEquals(7L, videoMediaPlacement(state, 10, 21, 6).getLong("track"))
        val audio = videoMediaPlacement(state, 10, 21, 8)
        assertEquals(8L, audio.getLong("track"))
        assertEquals(21L, audio.getLong("frame"))
        assertFalse(audio.getBoolean("video"))
        assertTrue(audio.getBoolean("audio"))
        assertFalse(videoMediaPlacement(state, 11, 0, 8).getBoolean("video"))
        state.getJSONObject("sequence").put("audio", JSONArray())
        val newAudio = videoMediaPlacement(state, 10, 0, null)
        assertEquals("new", newAudio.getString("audioTrack"))
        assertFalse(newAudio.getBoolean("video"))
    }

    /** A placement overwrites what it lands on: with no lane named, sound takes an audio lane that is free for its whole
     *  length, so music dropped beside a clip leaves that clip's own sound alone. */
    @Test fun soundLandsOnAFreeAudioLane() {
        fun lane(id: Long, vararg spans: Pair<Long, Long>) = JSONObject().put("id", id)
            .put("items", JSONArray(spans.map { JSONObject().put("start", it.first * frame).put("end", it.second * frame) }))
        fun load(vararg audio: JSONObject) = snapshot(1).apply {
            getJSONObject("sequence").put("audio", JSONArray(audio.toList()))
            put("project", JSONObject().put("root", JSONObject().put("children", JSONArray()
                .put(JSONObject().put("item", 10).put("type", "Audio").put("duration", 48 * frame))
                .put(JSONObject().put("item", 11).put("type", "Movie").put("duration", 48 * frame)))))
        }
        var state = load(lane(7, 0L to 144L), lane(8))
        val music = videoMediaPlacement(state, 10, 10, null)
        assertEquals(8L, music.getLong("track"))
        assertFalse(music.getBoolean("video"))
        val movie = videoMediaPlacement(state, 11, 10, null)
        assertFalse("the picture's lane stays the engine's choice", movie.has("track"))
        assertEquals(8L, movie.getLong("audioTrack"))
        assertEquals("free after the last clip", 7L, videoMediaPlacement(state, 10, 144, null).getLong("track"))
        assertEquals("a named lane is used as asked", 7L, videoMediaPlacement(state, 10, 10, 7).getLong("track"))
        // The sound must fit whole: a lane with a clip starting inside its length is not free.
        state = load(lane(7, 0L to 144L), lane(8, 40L to 60L), lane(9).put("locked", true))
        val crowded = videoMediaPlacement(state, 10, 10, null)
        assertFalse(crowded.has("track"))
        assertEquals("new", crowded.getString("audioTrack"))
        assertFalse("a movie leaves it to the engine", videoMediaPlacement(state, 11, 10, null).has("audioTrack"))
        assertEquals(8L, videoMediaPlacement(state, 10, 60, null).getLong("track"))
        // An unknown length needs the lane free from there on.
        assertNull(videoFreeAudioLane(listOf(lane(8, 40L to 60L)), 10 * frame, 0))
        assertEquals(8L, videoFreeAudioLane(listOf(lane(8, 40L to 60L)), 60 * frame, 0)?.getLong("id"))
    }

    /** Move sends only the rows that changed, so a linked partner left alone follows its clip instead of being pinned. */
    @Test fun moveSendsOnlyChangedRows() {
        val picture = JSONObject().put("clip", 14).put("startFrame", 120)
        val sound = JSONObject().put("clip", 15).put("startFrame", 120)
        assertTrue(VideoClipQuick.moved(listOf(picture, sound), mapOf(14L to 120L, 15L to 120L)).isEmpty())
        assertEquals(listOf(picture), VideoClipQuick.moved(listOf(picture, sound), mapOf(14L to 96L, 15L to 120L)))
        assertEquals(listOf(picture, sound), VideoClipQuick.moved(listOf(picture, sound), mapOf(14L to 96L, 15L to 100L)))
        assertTrue(VideoClipQuick.moved(listOf(picture), emptyMap()).isEmpty())
        val sequence = JSONObject().put("video", JSONArray().put(JSONObject().put("items", JSONArray().put(picture))))
            .put("audio", JSONArray().put(JSONObject().put("items", JSONArray())).put(JSONObject().put("items", JSONArray().put(sound))))
        assertEquals("V1", VideoClipQuick.trackCode(picture, sequence))
        assertEquals("A2", VideoClipQuick.trackCode(sound, sequence))
        assertNull(VideoClipQuick.trackCode(JSONObject().put("clip", 99), sequence))
    }

    /** A tap on the half of a trim grip's column that lies outside the selected clip is on the clip beside it. */
    @Test fun gripTapOutsideTheClipFindsItsNeighbour() {
        fun item(id: Long, start: Long, end: Long) = JSONObject().put("clip", id).put("start", start * frame).put("end", end * frame)
        val a = item(1, 0, 48); val b = item(2, 48, 60); val c = item(3, 80, 100)
        val track = JSONObject().put("items", JSONArray().put(a).put(b).put(c))
        assertSame(b, VideoTimelineMath.clipBeside(a, VideoEdge.OUT, 50 * frame, track))
        assertSame("the cut belongs to the next clip", b, VideoTimelineMath.clipBeside(a, VideoEdge.OUT, 48 * frame, track))
        assertNull("inside the clip: its own grip", VideoTimelineMath.clipBeside(a, VideoEdge.OUT, 47 * frame, track))
        assertSame(a, VideoTimelineMath.clipBeside(b, VideoEdge.IN, 40 * frame, track))
        assertNull(VideoTimelineMath.clipBeside(b, VideoEdge.IN, 48 * frame, track))
        assertNull("a gap selects nothing", VideoTimelineMath.clipBeside(b, VideoEdge.OUT, 70 * frame, track))
        assertNull(VideoTimelineMath.clipBeside(c, VideoEdge.IN, 70 * frame, track))
    }

    /** The fit scale leaves the 76 dp tail after the end: the content is exactly the viewport at zoom 1, and the "+" tile's
     *  48 dp hit region (26 dp past the first video track's last clip, past its Out grip's 24) fits inside it when that clip
     *  ends the sequence. Zoom scales it. iOS twin: testFitScaleLeavesTheTailForTheAddTile. */
    @Test fun fitScaleLeavesTheTailForTheAddTile() {
        val lead = VideoTimelineMath.LEAD; val tail = VideoTimelineMath.TAIL
        assertEquals(24f, lead)
        assertEquals(76f, tail)
        for ((viewport, duration) in listOf(300f to 144L, 600f to 1L, 1024f to 86_400L)) {
            val scale = VideoTimelineMath.scale(viewport, lead, tail, duration, 1.0)
            val content = lead + VideoTimelineMath.contentWidth(duration, scale) + tail
            assertEquals("$viewport $duration", viewport, content, 1e-3f)
            val end = lead + VideoTimelineMath.contentWidth(duration, scale)
            assertTrue("the + tile fits after the end", end + VideoTimelineMath.ADD_END_OFFSET + VideoTimelineMath.ADD_END_HIT <= content + 1e-3f)
            assertEquals(scale * 2, VideoTimelineMath.scale(viewport, lead, tail, duration, 2.0), 1e-9)
        }
        assertEquals("a 48 dp target", 48f, VideoTimelineMath.ADD_END_HIT)
        assertTrue(VideoTimelineMath.ADD_END_OFFSET >= 0f)
        assertTrue("the tile's region", tail >= VideoTimelineMath.ADD_END_OFFSET + VideoTimelineMath.ADD_END_HIT)
        assertTrue("the last Out grip's 24 dp", tail >= VideoTimelineMath.GRIP_REACH)
    }

    /** A selected last clip's Out grip (a 48 dp hit region centred on the edge, drawn above the tile) and the "+" tile's
     *  48 dp hit region sit side by side: no overlap, so neither loses any of its target, and the whole 30 dp drawn tile
     *  is past the grip. iOS twin: testAddEndTileClearsTheOutGrip. */
    @Test fun addEndTileClearsTheOutGrip() {
        val grip = VideoTimelineMath.outGripHit()
        val tile = VideoTimelineMath.addEndHit()
        assertEquals(-24f, grip.start); assertEquals(24f, grip.endInclusive)
        assertEquals("the grip's 48 dp", 48f, grip.endInclusive - grip.start)
        assertEquals("the tile's 48 dp", 48f, tile.endInclusive - tile.start)
        assertTrue("no overlap: tile from ${tile.start}, grip to ${grip.endInclusive}", tile.start >= grip.endInclusive)
        val drawn = tile.start + (VideoTimelineMath.ADD_END_HIT - 30f) / 2
        assertTrue("the drawn tile clear of the grip", drawn >= grip.endInclusive)
        assertTrue("the tile inside the tail", tile.endInclusive <= VideoTimelineMath.TAIL)
    }

    /** The wide toolbar's zoom slider: log2 over the zoom range (−2…4), clamped at both ends; a move asks for the factor
     *  that takes the zoom there, through the buttons' path (the same anchor). iOS twin: testZoomSliderIsLogScaleOverTheZoomRange. */
    @Test fun zoomSliderIsLogScaleOverTheZoomRange() {
        val rules = VideoTimelineToolbarRules
        assertEquals(-2f, rules.SLIDER_RANGE.start)
        assertEquals(4f, rules.SLIDER_RANGE.endInclusive)
        assertEquals(0f, rules.sliderValue(1.0), 1e-6f)
        assertEquals(1f, rules.sliderValue(2.0), 1e-6f)
        assertEquals("the range's low end", -2f, rules.sliderValue(VideoTimelineMath.ZOOM_RANGE.start), 1e-6f)
        assertEquals("the range's high end", 4f, rules.sliderValue(VideoTimelineMath.ZOOM_RANGE.endInclusive), 1e-6f)
        assertEquals("clamped below", -2f, rules.sliderValue(0.01), 1e-6f)
        assertEquals("clamped above", 4f, rules.sliderValue(100.0), 1e-6f)
        assertEquals("nothing at zero", -2f, rules.sliderValue(0.0), 1e-6f)
        assertEquals(2.0, rules.zoomFactor(1f, from = 1.0), 1e-9)
        assertEquals(0.25, rules.zoomFactor(-1f, from = 2.0), 1e-9)
        assertEquals("to the top", 16.0, rules.zoomFactor(4f, from = 1.0), 1e-9)
        assertEquals("past the top: the top", 16.0 / 4, rules.zoomFactor(9f, from = 4.0), 1e-9)
        assertEquals("past the bottom: the bottom", 0.25 / 0.5, rules.zoomFactor(-9f, from = 0.5), 1e-9)
        // The factor lands the zoom on the slider's value, within the range the buttons clamp to.
        for (value in listOf(-2f, -0.5f, 0f, 1.3f, 4f)) {
            val zoom = 3.0
            val next = VideoTimelineMath.zoom(zoom, rules.zoomFactor(value, zoom), 0f, 0f).scale
            assertEquals(value, rules.sliderValue(next), 1e-5f)
        }
    }

    /** "+ Media": filled ember on an empty timeline, quiet (raised, ember text) once it has a clip. It, the empty slot and the
     *  "+" tile wait while the clips are locked (a form, Ask Senko holding the editor) and while work runs or records. */
    @Test fun mediaPillByEmptinessAndTheLockedRule() {
        val rules = VideoTimelineToolbarRules
        fun track(vararg clips: Long) = JSONObject().put("items", JSONArray().apply { clips.forEach { put(JSONObject().put("clip", it)) } })
        assertTrue(rules.empty(emptyList()))
        assertTrue(rules.empty(listOf(track(), track())))
        assertFalse(rules.empty(listOf(track(), track(3))))
        assertEquals(VideoTimelineToolbarRules.PillStyle.FILLED, rules.pillStyle(empty = true))
        assertEquals(VideoTimelineToolbarRules.PillStyle.QUIET, rules.pillStyle(empty = false))
        assertTrue("a form open", rules.clipsLocked(editsLocked = true, askHolding = false))
        assertTrue("Ask Senko holds the editor", rules.clipsLocked(editsLocked = false, askHolding = true))
        assertFalse(rules.clipsLocked(editsLocked = false, askHolding = false))
        assertTrue(rules.addEnabled(idle = true, locked = false))
        assertFalse("locked", rules.addEnabled(idle = true, locked = true))
        assertFalse("busy or recording", rules.addEnabled(idle = false, locked = false))
    }

    // Per-frame work (B8)

    /** A clip's peaks are read once per (clip, version, zoom bucket), whole, then sliced for the culling window: five
     *  half-viewport cull steps (the tile leaving and coming back included) read them once. */
    @Test fun waveformNotRefetchedOnScroll() = runTest {
        val requests = mutableListOf<VideoWaveformRequest>()
        val cache = VideoWaveformCache { request -> requests += request; List(request.bins) { it.toFloat() / request.bins } }
        val clip = clip(frames = 144, media = 144)
        val fullWidth = 600f
        suspend fun read(width: Float, version: String, from: Long, to: Long): List<Float> =
            VideoTimelineMath.waveformBars(VideoTimelineMath.waveformRequests(clip, width, version, from, to).map { it to cache.peaks(it) }, from, to).map { it.peak }
        val slices = mutableListOf<List<Float>>()
        for (step in 0 until 5) {
            // Each cull step moves the window half a viewport (30 frames) along.
            val lower = step * 30 * frame; val upper = lower + 90 * frame
            slices += read(fullWidth, "v1", maxOf(clip.optLong("start"), lower), minOf(clip.optLong("end"), upper))
        }
        assertEquals("$requests", 1, cache.fetches)
        assertEquals("a short clip is one segment", 0L, requests.first().start)
        assertEquals(144 * frame, requests.first().duration)
        assertNotEquals("each window shows its own slice", slices[0].first(), slices[4].first())
        // Another version (an edit) or another zoom bucket reads again; the same bucket a little wider doesn't.
        read(fullWidth, "v2", 0, 90 * frame)
        assertEquals(2, cache.fetches)
        read(fullWidth * 1.2f, "v2", 0, 90 * frame)
        assertEquals("same bucket", 2, cache.fetches)
        read(fullWidth * 4, "v2", 0, 90 * frame)
        assertEquals("a zoom step past the bucket", 3, cache.fetches)
    }

    /** I2: a clip longer than the engine's 10-minute read gets a waveform: it is read in segments of at most 5 minutes of
     *  source (fewer timeline minutes when sped up), each once, and zoomed in it keeps about one peak per 3 dp. */
    @Test fun longClipGetsAWaveform() = runTest {
        val tenMinutes = 600L * 254_016_000_000L
        val requests = mutableListOf<VideoWaveformRequest>()
        // The engine: more than ten minutes of source is refused.
        val cache = VideoWaveformCache { request ->
            requests += request
            check(request.duration * 2.0 <= tenMinutes) { "Zoom in to show waveforms for a range shorter than ten minutes." }
            List(request.bins) { 0.5f }
        }
        val long = clip(frames = 24L * 60 * 30, media = null, speed = 2.0)   // 30 minutes at 2×: an hour of source
        val start = long.optLong("start"); val end = long.optLong("end")
        var loaded = VideoTimelineMath.waveformRequests(long, 600f, "v1", start, end).map { it to cache.peaks(it) }
        assertTrue(requests.isNotEmpty())
        assertTrue("each read is 5 minutes of source at most: $requests", requests.all { it.duration * 2.0 <= tenMinutes / 2.0 })
        assertTrue("the whole clip has peaks", VideoTimelineMath.waveformBars(loaded, start, end).isNotEmpty())
        assertTrue(loaded.all { it.second.isNotEmpty() })
        // Zoomed in 16× (9600 dp for the clip): a 300 dp viewport 20 minutes in shows about 100 peaks.
        val width = 9_600f; val viewport = 300f
        val from = start + (end - start) * 2 / 3; val to = from + ((end - start) * (viewport / width).toDouble()).toLong()
        loaded = VideoTimelineMath.waveformRequests(long, width, "v1", from, to).map { it to cache.peaks(it) }
        val peaks = VideoTimelineMath.waveformBars(loaded, from, to)
        assertTrue("about one peak per 3 dp: ${peaks.size}", peaks.size >= (viewport / 4).toInt())
        val before = cache.fetches
        VideoTimelineMath.waveformRequests(long, width, "v1", from + 1, to + 1).forEach { cache.peaks(it) }
        assertEquals("a scroll inside the same segments reads nothing", before, cache.fetches)
    }

    /** Segments are drawn by time, not by peak count: 301 seconds at a 512 dp bucket read 300 seconds
     *  as 170 peaks and the last second as 16 (the floor), and that second's bars take 1/301 of the tile, not 16/186. */
    @Test fun shortTailSegmentDrawnAtItsWidth() {
        val clip = clip(frames = 24L * 301, media = null)
        val start = clip.optLong("start"); val end = clip.optLong("end")
        val requests = VideoTimelineMath.waveformRequests(clip, 600f, "v1", start, end)
        assertEquals(listOf(170, 16), requests.map { it.bins })
        val loaded = requests.map { it to List(it.bins) { 0.5f } }
        val bars = VideoTimelineMath.waveformBars(loaded, start, end)
        assertEquals(186, bars.size)
        val tail = bars.takeLast(16)
        assertEquals("the tail starts where its second does", 300.0 / 301, tail.first().start, 1e-9)
        assertEquals(1.0, tail.last().end, 1e-9)
        assertEquals("the last second's own width", 1.0 / 301, tail.sumOf { it.end - it.start }, 1e-9)
        assertEquals(300.0 / 301, bars[169].end, 1e-9)
        // A culled window from half a second before the tail: the tail takes its last two thirds.
        val from = start + (end - start) * 599 / 602
        val window = VideoTimelineMath.waveformBars(loaded, from, end)
        assertEquals(0.0, window.first().start, 1e-9)
        assertEquals("the segment boundary at its time", 1.0 / 3, window.takeLast(16).first().start, 1e-6)
        assertEquals(1.0, window.last().end, 1e-9)
    }

    // Filmstrips (iOS twin: the testFilmstrip… cases of VideoTimelineTests.swift)

    @Test fun filmstripRequestBoundsCount() {
        val viewport = 1_000f
        // A 2-hour clip, the whole sequence, zoomed out to 0.25×: the clip is a quarter of the viewport.
        val long = clip(frames = 24L * 7_200, media = null)
        val zoomedOut = VideoTimelineMath.filmstripRequest(long, viewport * 0.25f, 52f, 16.0 / 9, long.optLong("start"), long.optLong("end"))!!
        assertTrue(zoomedOut.count in 1..24)
        assertEquals(1L, zoomedOut.clip)
        // The same clip at 16×, a culling window three viewports wide in the middle: still at most 24.
        val fullWidth = viewport * 16
        val from = long.optLong("end") / 2; val to = from + (long.optLong("end") * (viewport * 3 / fullWidth).toDouble()).toLong()
        val zoomedIn = VideoTimelineMath.filmstripRequest(long, fullWidth, 52f, 16.0 / 9, from, to)!!
        assertTrue(zoomedIn.count <= 24)
        assertTrue("the tiles cover the window", zoomedIn.start <= from && zoomedIn.start + zoomedIn.duration >= to)
        // A 1-second clip at 16× of a 1-second sequence: one or more tiles.
        val short = clip(frames = 24, media = 24)
        val one = VideoTimelineMath.filmstripRequest(short, viewport * 16, 52f, 16.0 / 9, short.optLong("start"), short.optLong("end"))!!
        assertTrue(one.count in 1..24)
        // Roughly one tile per 52 × 16/9 ≈ 92 dp.
        val fits = VideoTimelineMath.filmstripRequest(short, 920f, 52f, 16.0 / 9, short.optLong("start"), short.optLong("end"))!!
        assertEquals(10, fits.count)
        assertEquals(0L, fits.start)
        assertEquals(24 * frame, fits.duration)
    }

    /** A scroll keeps each tile where it was: tiles are cut from the clip's start, so two windows that both show a tile ask
     *  for it at the same time. */
    @Test fun filmstripTilesStayOnTheClipsGrid() {
        val c = clip(start = 10, frames = 240, media = 240)
        val a = VideoTimelineMath.filmstripRequest(c, 2_400f, 50f, 2.0, 40 * frame, 100 * frame)!!
        val b = VideoTimelineMath.filmstripRequest(c, 2_400f, 50f, 2.0, 45 * frame, 110 * frame)!!
        // 100 dp tiles over 2400 dp: 24 tiles of 10 frames from frame 10.
        assertEquals(40 * frame, a.start)
        assertEquals(60 * frame, a.duration)
        assertEquals(6, a.count)
        assertEquals(40 * frame, b.start)
        assertEquals(110 * frame, b.start + b.duration)
    }

    @Test fun filmstripRequestNilForTinyOrPicturelessClip() {
        val c = clip(frames = 48, media = 48)
        val from = c.optLong("start"); val to = c.optLong("end")
        assertNull("under 8 dp", VideoTimelineMath.filmstripRequest(c, 7f, 52f, 16.0 / 9, from, to))
        assertTrue(VideoTimelineMath.filmstripRequest(c, 8f, 52f, 16.0 / 9, from, to) != null)
        assertNull("no picture: no aspect", VideoTimelineMath.filmstripRequest(c, 600f, 52f, 0.0, from, to))
        assertNull(VideoTimelineMath.filmstripRequest(c, 600f, 52f, Double.NaN, from, to))
        assertNull("outside the window", VideoTimelineMath.filmstripRequest(c, 600f, 52f, 16.0 / 9, to, to + frame))
        // A title (a clip with a text layer) is drawn flat.
        val title = JSONObject(c.toString()).put("effects", JSONArray().put(JSONObject().put("effect", "graphic_text")))
        assertNull(VideoTimelineMath.filmstripRequest(title, 600f, 52f, 16.0 / 9, from, to))
        // The engine's item types: Color Matte "Synthetic", title "Graphic", photo "Still Image", video "Movie".
        assertEquals(VideoClipContent.TITLE, VideoClipContent.of(title, audioTrack = false, itemType = "Synthetic"))
        assertEquals(VideoClipContent.TITLE, VideoClipContent.of(c, audioTrack = false, itemType = "Graphic"))
        assertEquals(VideoClipContent.VIDEO, VideoClipContent.of(c, audioTrack = false, itemType = "Movie"))
        assertEquals(VideoClipContent.VIDEO, VideoClipContent.of(c, audioTrack = false, itemType = "Still Image"))
        assertEquals(VideoClipContent.VIDEO, VideoClipContent.of(c, audioTrack = false, itemType = "Synthetic"))
        assertEquals(VideoClipContent.VIDEO, VideoClipContent.of(c, audioTrack = false, itemType = null))
        assertEquals(VideoClipContent.AUDIO, VideoClipContent.of(c, audioTrack = true, itemType = "Movie"))
        assertEquals(VideoClipContent.AUDIO, VideoClipContent.of(c, audioTrack = false, itemType = "Audio"))
    }

    @Test fun filmstripHeightBuckets() {
        assertEquals(48, VideoTimelineMath.filmstripHeight(40f, 1f))
        assertEquals(64, VideoTimelineMath.filmstripHeight(52f, 1f))
        assertEquals(96, VideoTimelineMath.filmstripHeight(96f, 1f))
        assertEquals(96, VideoTimelineMath.filmstripHeight(40f, 2f))
        assertEquals(128, VideoTimelineMath.filmstripHeight(52f, 2f))
        assertEquals("the adapter's ceiling", 160, VideoTimelineMath.filmstripHeight(96f, 3f))
        assertEquals("a Pixel's 2.625", 126, VideoTimelineMath.filmstripHeight(40f, 2.625f))
        val c = clip(frames = 48, media = 48)
        assertEquals(128, VideoTimelineMath.filmstripRequest(c, 600f, 52f, 1.0, 0, c.optLong("end"), density = 2f)?.height)
    }

    /** One read asks for at most 2 tiles, so Play or an edit never waits behind more than two tile decodes on the engine's
     *  worker: a longer strip is cut into consecutive reads that cover it exactly. */
    @Test fun filmstripRequestSplitsIntoBatchesOfTwo() {
        val size = VideoFilmstrip.BATCH_TILES
        assertEquals("two tiles a read bound the wait behind a Play press", 2, size)
        val request = VideoFilmstripRequest(3, 100 * frame, 200 * frame, 20, 64)
        val batches = VideoTimelineMath.filmstripBatches(request)
        assertEquals(List(20 / size) { size }, batches.map { it.count })
        assertEquals(request.start, batches.first().start)
        assertEquals(request.start + request.duration, batches.last().let { it.start + it.duration })
        batches.zipWithNext().forEach { (a, b) -> assertEquals("consecutive", a.start + a.duration, b.start) }
        assertEquals("tile $size starts $size/20 of the way in", 100 * frame + size * 10 * frame, batches[1].start)
        assertTrue(batches.all { it.clip == 3L && it.height == 64 })
        assertEquals(1, VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(3, 0, frame, size, 48)).size)
        assertEquals(List(24 / size) { size }, VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(3, 0, frame, 24, 48)).map { it.count })
        assertEquals("full reads, then the rest", listOf(size, size, 1),
            VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(3, 0, 50 * frame, 2 * size + 1, 48)).map { it.count })
        // Each tile is drawn over its own slot of the window, whatever batch it came from.
        val c = clip(id = 3, start = 100, frames = 200, media = 200)
        val clock = VideoFilmstripClock(c)
        val spans = batches.map { VideoFilmstripSpan(it, clock, 7) }
        val tiles = VideoTimelineMath.filmstripTiles(spans.map { it to it.count }, clock, request.start, request.start + request.duration)
        assertEquals(20, tiles.size)
        assertEquals(6.0 / 20, tiles[6].start, 1e-9)
        assertEquals(1.0, tiles[19].end, 1e-9)
    }

    @Test fun filmstripGateBlocksWhilePlayingOrPreparing() {
        assertTrue(VideoFilmstripGate.allowed(playing = false, preparing = false))
        assertFalse(VideoFilmstripGate.allowed(playing = true, preparing = false))
        assertFalse(VideoFilmstripGate.allowed(playing = false, preparing = true))
        assertFalse(VideoFilmstripGate.allowed(playing = true, preparing = true))
    }

    private fun strip(c: JSONObject): Pair<VideoFilmstripClock, List<VideoFilmstripSpan>> {
        val clock = VideoFilmstripClock(c)
        val request = VideoTimelineMath.filmstripRequest(c, c.optLong("durationFrames") * 10f, 50f, 2.0, c.optLong("start"), c.optLong("end"))
        return clock to (request?.let { VideoTimelineMath.filmstripBatches(it) }.orEmpty().map { VideoFilmstripSpan(it, clock, 7) })
    }
    private fun images(n: Int): List<Any> = List(n) { Any() }

    /** Tiles are kept and placed by where they are in the media: a moved clip asks for the same spans (nothing is read
     *  again) and draws them at its new place; after a trim of the In point the earlier tiles stay under the same pictures
     *  until the new ones land. */
    @Test fun filmstripMergeKeepsTilesThroughEdits() {
        // 240 frames from frame 10, 100 dp tiles at 10 dp a frame: 24 tiles of 10 frames, 24 / size batches.
        val size = VideoFilmstrip.BATCH_TILES
        val (_, a) = strip(clip(start = 10, frames = 240, media = 400))
        assertEquals(24 / size, a.size)
        val loaded = VideoTimelineMath.filmstripMerge(emptyList(), a, a.associateWith { images(it.count) })
        assertEquals(24 / size, loaded.size)
        // Moved 100 frames later: the same spans, drawn from the clip's new start.
        val moved = clip(start = 110, frames = 240, media = 400)
        val (movedClock, b) = strip(moved)
        assertEquals("a move reads nothing again", a, b)
        val shown = VideoTimelineMath.filmstripTiles(loaded.map { it.span to it.images.size }, movedClock, moved.optLong("start"), moved.optLong("end"))
        assertEquals(24, shown.size)
        assertEquals(0.0, shown[0].start, 1e-9)
        assertEquals(1.0, shown[23].end, 1e-9)
        // The In point trimmed 20 frames (start 30, source In 20): the tile of source 20-30 now starts the clip.
        val trimmed = clip(start = 30, frames = 220, sourceIn = 20, media = 400)
        val (trimClock, c) = strip(trimmed)
        assertNotEquals(a, c)
        val kept = VideoTimelineMath.filmstripMerge(loaded, c, emptyMap())
        assertEquals("nothing read yet: every earlier tile still in the clip stays", a.filter { it.to > 20 * frame }, kept.map { it.span })
        val placed = VideoTimelineMath.filmstripTiles(kept.map { it.span to it.images.size }, trimClock, trimmed.optLong("start"), trimmed.optLong("end"))
        // A placed tile's place in the original strip (tile 2 is source frames 20-30).
        fun tile(t: VideoFilmstripTile): Int = a.indexOf(kept[t.batch].span) * size + t.index
        val third = placed.first { tile(it) == 2 }
        assertEquals("source frames 20-30 at the clip's new start", 0.0, third.start, 1e-9)
        assertEquals(10.0 / 220, third.end, 1e-9)
        assertFalse("the trimmed-off tiles are outside the clip", placed.any { tile(it) < 2 })
        // Another media's tiles never show.
        val other = loaded.map { VideoFilmstripBatch(it.span.copy(item = 8), it.images) }
        assertTrue(VideoTimelineMath.filmstripMerge(other, a, emptyMap()).isEmpty())
    }

    /** A failed batch keeps the previous tiles there, an empty answer draws the flat colour, and a cancelled pass followed by
     *  another never doubles tiles. */
    @Test fun filmstripMergeFailureEmptyAndCancelledPasses() {
        val (clock, a) = strip(clip(start = 0, frames = 240, media = 400))
        val old = VideoTimelineMath.filmstripMerge(emptyList(), a, a.associateWith { images(it.count) })
        val fresh = images(VideoFilmstrip.BATCH_TILES)
        // Only batches 0 and 2 read: every other batch's previous tiles stay.
        assertTrue(a.size > 3)
        val partial = VideoTimelineMath.filmstripMerge(old, a, mapOf(a[0] to fresh, a[2] to fresh))
        assertEquals(a.size, partial.size)
        assertTrue(partial.any { it.span == a[3] && it.images[0] === old[3].images[0] })
        assertTrue("the failed batch keeps its previous tiles", partial.any { it.span == a[1] && it.images[0] === old[1].images[0] })
        assertTrue(partial.any { it.span == a[0] && it.images[0] === fresh[0] })
        // The same pass again (a cancelled pass, then the next): no doubles.
        assertEquals(a.size, VideoTimelineMath.filmstripMerge(partial, a, mapOf(a[0] to fresh, a[2] to fresh)).size)
        val all = a.associateWith { fresh }
        val done = VideoTimelineMath.filmstripMerge(partial, a, all)
        assertEquals(a, done.map { it.span })
        assertEquals(a, VideoTimelineMath.filmstripMerge(done, a, all).map { it.span })
        // An empty answer (no picture): no tiles, the previous ones gone.
        val empty = VideoTimelineMath.filmstripMerge(old, a, a.associateWith { emptyList<Any>() })
        assertTrue(VideoTimelineMath.filmstripTiles(empty.map { it.span to it.images.size }, clock, 0, 240 * frame).isEmpty())
        assertTrue("no strip: the flat colour", VideoTimelineMath.filmstripMerge(old, emptyList(), emptyMap()).isEmpty())
    }

    /** The store reads a span once (a move asks for the same spans), keeps no failed read, and remembers each clip's last
     *  spans so a tile that scrolls back in shows them at once. */
    @Test fun filmstripStoreReadsOnceAndKeepsLastTiles() = runTest {
        val reads = mutableListOf<VideoFilmstripRequest>()
        var fail = true
        val store = VideoFilmstripStore<Any>(cost = { 1L }, scope = this) { request ->
            reads += request
            if (fail) error("busy")
            List(request.count) { Any() }
        }
        val request = VideoFilmstripRequest(1, 0, 48 * frame, 4, 64)
        val span = VideoFilmstripSpan(7, 0, 48 * frame, 4, 64)
        assertNull("a failure is not an empty answer", store.frames(request, span))
        assertNull("and is not kept", store.cached(span))
        fail = false
        assertEquals(4, store.frames(request, span)?.size)
        assertEquals(4, store.frames(VideoFilmstripRequest(1, 96 * frame, 48 * frame, 4, 64), span)?.size)
        assertEquals("the moved clip's request is the same span", 2, reads.size)
        assertEquals(2, store.fetches)
        store.remember(1, listOf(span))
        assertEquals(4, store.last(1).first().images.size)
        assertTrue(store.last(2).isEmpty())
    }

    /** Decoded bitmaps are bounded by bytes, least recently used out first, and memory pressure empties the store. */
    @Suppress("DEPRECATION") @Test fun filmstripStoreEvictsLeastRecentlyUsedByBytes() = runTest {
        val store = VideoFilmstripStore<Any>(budget = 1_200, cost = { 400L }, scope = this) { listOf(Any()) }
        fun span(k: Long) = VideoFilmstripSpan(1, k * 100, k * 100 + 100, 1, 48)
        fun request(k: Long) = VideoFilmstripRequest(1, k * 100, 100, 1, 48)
        for (k in 0L until 3) store.frames(request(k), span(k))
        assertEquals(1_200L, store.bytes)
        assertTrue("0 used again: 1 is now the oldest", store.cached(span(0)) != null)
        store.frames(request(3), span(3))
        assertEquals(1_200L, store.bytes)
        assertNull("least recently used out", store.cached(span(1)))
        assertTrue(store.cached(span(0)) != null && store.cached(span(2)) != null && store.cached(span(3)) != null)
        store.remember(1, listOf(span(0), span(1)))
        assertEquals("only what is still kept", listOf(span(0)), store.last(1).map { it.span })
        // A strip larger than the whole budget is never kept (nor does it evict the others).
        val huge = VideoFilmstripStore<Any>(budget = 1_200, cost = { 2_000L }, scope = this) { listOf(Any()) }
        assertEquals(1, huge.frames(request(0), span(0))?.size)
        assertEquals(0L, huge.bytes)
        // Running low, or the UI hidden, empties it; moderate pressure on the running app keeps it.
        store.trimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_MODERATE)
        assertEquals("moderate pressure keeps the tiles", 1_200L, store.bytes)
        store.trimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN)
        assertEquals(0L, store.bytes)
        assertNull(store.cached(span(0)))
        assertTrue(store.last(1).isEmpty())
    }

    /** An empty project lays out ten seconds, so its ruler reads 0:00 … 0:10 (the mockup); a project with frames lays out
     *  exactly its duration. iOS twin: `testEmptyTimelineRulerShowsTenSeconds`. */
    @Test fun emptyTimelineRulerShowsTenSeconds() {
        assertEquals(300L, VideoTimelineMath.layoutSpan(0, 30))
        assertEquals(240L, VideoTimelineMath.layoutSpan(0, 24))
        assertEquals("a non-empty project is unchanged", 96L, VideoTimelineMath.layoutSpan(96, 24))
        // Monospaced caption digits: about 7 dp a character.
        fun labels(durationFrames: Long, fps: Long, viewport: Float): List<String> {
            val span = VideoTimelineMath.layoutSpan(durationFrames, fps)
            val scale = VideoTimelineMath.scale(viewport, VideoTimelineMath.LEAD, VideoTimelineMath.TAIL, span, 1.0)
            val step = VideoTimelineMath.rulerStep(span, fps, scale) { it.length * 7f }
            return VideoTimelineMath.rulerMarks(0..span, span, step).map { VideoTimelineMath.rulerLabel(it, step, fps) }
        }
        for (viewport in listOf(300f, 358f, 700f)) {
            val empty = labels(0, 30, viewport)
            assertEquals("$viewport: $empty", "0:00", empty.first())
            assertTrue("$viewport: $empty", "0:10" in empty)
            assertTrue("whole seconds, no frames: $empty", empty.none { '.' in it })
        }
        val four = labels(96, 24, 358f)
        assertEquals("0:00", four.first())
        assertEquals("$four", "0:04", four.last())
    }

    /** One tile read in flight store-wide; the gate is asked as each read is sent, so after Play only the read already sent
     *  runs; a strip that left the screen never sends its queued read; the queue goes on when the gate reopens. */
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    @Test fun filmstripStoreSendsOneReadAtATimeBehindTheGate() = runTest {
        var open = true
        var inFlight = 0
        var most = 0
        val sent = mutableListOf<Long>()
        val release = ArrayDeque<CompletableDeferred<Unit>>()
        val store = VideoFilmstripStore<Any>(cost = { 1L }, scope = this, gate = { open }) { request ->
            inFlight++; most = maxOf(most, inFlight); sent += request.clip
            val gate = CompletableDeferred<Unit>(); release += gate; gate.await()
            inFlight--
            listOf(Any())
        }
        fun request(clip: Long) = VideoFilmstripRequest(clip, 0, 100, 1, 48)
        fun span(clip: Long) = VideoFilmstripSpan(clip, 0, 100, 1, 48)
        // Four strips on screen ask at once.
        val strips = (1L..4L).map { clip -> async { store.frames(request(clip), span(clip)) } }
        runCurrent()
        assertEquals("one read sent", listOf(1L), sent)
        assertEquals("the others wait in the store", 3, store.queued)
        // Strip 3 scrolls away: its queued read goes.
        strips[2].cancel()
        runCurrent()
        assertEquals(2, store.queued)
        // Play is pressed while strip 1's read runs.
        open = false
        release.removeFirst().complete(Unit)
        assertEquals("the read already sent finishes", 1, strips[0].await()?.size)
        runCurrent()
        assertEquals("nothing sent once the gate is closed", listOf(1L), sent)
        assertEquals(2, store.queued)
        // Playback stops: the queue goes on, still one at a time.
        open = true
        store.resume()
        runCurrent()
        assertEquals(listOf(1L, 2L), sent)
        release.removeFirst().complete(Unit)
        runCurrent()
        assertEquals(listOf(1L, 2L, 4L), sent)
        release.removeFirst().complete(Unit)
        assertEquals(1, strips[1].await()?.size)
        assertEquals(1, strips[3].await()?.size)
        assertTrue("the strip that left was cancelled", strips[2].isCancelled)
        assertEquals("the dropped strip's read was never sent", listOf(1L, 2L, 4L), sent)
        assertEquals("never more than one read in flight", 1, most)
        assertEquals(3, store.fetches)
    }

    /** A strip's newer request replaces its queued one (the latest wins). */
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    @Test fun filmstripStoreKeepsTheLatestRequestPerStrip() = runTest {
        val sent = mutableListOf<Long>()
        val release = ArrayDeque<CompletableDeferred<Unit>>()
        val store = VideoFilmstripStore<Any>(cost = { 1L }, scope = this) { request ->
            sent += request.start
            val gate = CompletableDeferred<Unit>(); release += gate; gate.await()
            listOf(Any())
        }
        fun ask(clip: Long, start: Long) = async { store.frames(VideoFilmstripRequest(clip, start, 100, 1, 48), VideoFilmstripSpan(clip, start, start + 100, 1, 48)) }
        val busy = ask(1, 0)
        runCurrent()
        val older = ask(2, 0)
        runCurrent()
        val newer = ask(2, 500)
        runCurrent()
        assertEquals(1, store.queued)
        assertNull("replaced by the strip's newer request", older.await())
        release.removeFirst().complete(Unit)
        busy.await()
        runCurrent()
        release.removeFirst().complete(Unit)
        assertEquals(1, newer.await()?.size)
        assertEquals(listOf(0L, 500L), sent)
    }

    /** A clear forgets every tile and remembered clip and moves the generation on (the strips' read key). */
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    @Test fun filmstripStoreClearMovesTheGeneration() = runTest {
        val store = VideoFilmstripStore<Any>(cost = { 1L }, scope = this) { request -> List(request.count) { Any() } }
        val span = VideoFilmstripSpan(1, 0, 100, 2, 48)
        store.frames(VideoFilmstripRequest(1, 0, 100, 2, 48), span)
        store.remember(1, listOf(span))
        assertEquals(1, store.last(1).size)
        val before = store.generation
        store.removeAll()
        assertEquals(before + 1, store.generation)
        assertTrue("no earlier picture for clip 1", store.last(1).isEmpty())
        assertNull(store.cached(span))
        // A read sent before the clear is neither kept nor shown.
        val release = CompletableDeferred<Unit>()
        val slow = VideoFilmstripStore<Any>(cost = { 1L }, scope = this) { release.await(); listOf(Any()) }
        val pending = async { slow.frames(VideoFilmstripRequest(1, 0, 100, 1, 48), span) }
        runCurrent()
        slow.removeAll()
        release.complete(Unit)
        assertNull(pending.await())
        assertNull(slow.cached(span))
    }

    /** Clip content colours: the iOS values, a light and a dark tone each. */
    @Test fun clipColoursMatchIOS() {
        fun hex(c: androidx.compose.ui.graphics.Color) = "%06X".format(c.value.toLong().ushr(32).toInt() and 0xFFFFFF)
        assertEquals(listOf("B9CDD0", "3F5E63"), VideoClipColors.VIDEO.let { listOf(hex(it.light), hex(it.dark)) })
        assertEquals(listOf("D9CCE2", "6B5876"), VideoClipColors.TITLE.let { listOf(hex(it.light), hex(it.dark)) })
        assertEquals(listOf("CDD8B6", "4C5A3A"), VideoClipColors.AUDIO.let { listOf(hex(it.light), hex(it.dark)) })
        assertEquals(listOf("4E5E36", "C9D6A8"), VideoClipColors.WAVEFORM.let { listOf(hex(it.light), hex(it.dark)) })
        assertEquals(VideoClipColors.TITLE.dark, VideoClipColors.TITLE.of(dark = true))
        assertEquals(VideoClipColors.TITLE.light, VideoClipColors.TITLE.of(dark = false))
    }

    /** The ripple preview looks up the edited clip's end once per row, not once per clip. */
    @Test fun rippleEndLookupOncePerRow() {
        val items = (0 until 40).map { clip(id = it + 1L, start = it * 10L, frames = 10, media = null) }
        val edit = TimelineEdit(5, 1, TimelineEdit.Kind.TRIM_OUT, 3 * frame, "1")
        val before = VideoTimelineProbe.rippleLookups
        val shown = VideoTimelineMath.shownSpans(items, edit, ripple = true)
        assertEquals("one debug probe increment per row; none in release", if (com.usesenko.app.BuildConfig.DEBUG) 1 else 0, VideoTimelineProbe.rippleLookups - before)
        assertEquals("the trimmed clip", 53 * frame, shown[4].second)
        assertEquals("a later clip follows its end", 53 * frame, shown[5].first)
        assertEquals(403 * frame, shown[39].second)
        assertEquals("an earlier clip stays", 30 * frame, shown[3].first)
        // No ripple: only the edited clip moves.
        assertEquals(50 * frame, VideoTimelineMath.shownSpans(items, edit, ripple = false)[5].first)
    }
}
