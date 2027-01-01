package com.usesenko.app.videos

import com.usesenko.app.R
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.ui.editor.EditorHeaderRules
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Videos V2 chrome (Android): the layout rule and the header rules against the shared tables, rename validation, Share,
 * the title row's detail and save state, and the tool tones. iOS twin: SenkoTests/Videos/VideosChromeTests.swift.
 */
class VideosChromeTest {
    /** A shared case table under `src/` (src/shared/videos/ui), found by walking up from the working directory. */
    private fun shared(path: String): List<JSONObject> {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, "src/$path")
            if (candidate.isFile) return JSONArray(candidate.readText()).let { array -> (0 until array.length()).map { array.getJSONObject(it) } }
            dir = dir.parentFile
        }
        throw AssertionError("src/$path not found above ${File("").absolutePath}")
    }

    @Test fun layoutCases() {
        val cases = shared("shared/videos/ui/layout-cases.json")
        assertTrue(cases.size >= 17)
        var rows = 0
        var splits = 0
        var flats = 0
        for (c in cases) {
            // An accessibility text size is Android's large font scale (1.5 and up).
            val scale = if (c.getBoolean("accessibility")) 2f else 1f
            // `crease` (absent: the device lies flat) and `keyboard` (absent: 0) are optional; the height input is the
            // visible height plus the keyboard's.
            val crease = c.optDouble("crease").takeUnless { it.isNaN() }?.toFloat()
            val height = (c.getDouble("height") + c.optDouble("keyboard", 0.0)).toFloat()
            val expected = when (c.getString("expect")) {
                "wide" -> VideosLayoutMode.WIDE; "landscape" -> VideosLayoutMode.LANDSCAPE; "tabletop" -> VideosLayoutMode.TABLETOP
                else -> VideosLayoutMode.COMPACT
            }
            assertEquals(c.getString("name"), expected, VideosLayout.mode(c.getDouble("width").toFloat(), height, scale, crease))
            // The wide top row (optional): monitor and transport beside the inspector, max(monitor + 72, height / 2).
            c.optDouble("wideTopRow").takeUnless { it.isNaN() }?.let { row ->
                rows += 1
                assertEquals("${c.getString("name")}: wideTopRow", row.toFloat(), VideosLayout.wideTopRow(c.getDouble("width").toFloat(), height), 0.5f)
            }
            // Tabletop's split (optional): [upper, flatTop] from the area's top, `height` being the visible height.
            c.optJSONArray("tabletopSplit")?.let { split ->
                splits += 1
                val got = VideosLayout.tabletopSplit(checkNotNull(crease) { "a tabletop split needs a crease" }, c.getDouble("height").toFloat(),
                    c.optDouble("keyboard", 0.0).toFloat())
                assertEquals("${c.getString("name")}: tabletopSplit", VideosTabletopSplit(split.getDouble(0).toFloat(), split.getDouble(1).toFloat()), got)
            }
            // Whether tabletop's flat half scrolls (optional): decided at rest, the keyboard counted in.
            if (c.has("tabletopFlatScrolls")) {
                flats += 1
                assertEquals("${c.getString("name")}: tabletopFlatScrolls", c.getBoolean("tabletopFlatScrolls"),
                    VideosLayout.tabletopFlatScrolls(height, checkNotNull(crease), scale))
            }
        }
        assertTrue("the table pins the wide top row", rows >= 2)
        assertTrue("the table pins tabletop's split (plain, keyboard with room, squeezed, floor)", splits >= 6)
        assertTrue("the table pins when the flat half scrolls (a short one and large text among them)", flats >= 8)
        // The large-font edge: 1.49 still gets the wide arrangement, 1.5 does not.
        assertEquals(VideosLayoutMode.WIDE, VideosLayout.mode(852f, 883f, 1.49f, null))
        assertEquals(VideosLayoutMode.COMPACT, VideosLayout.mode(852f, 883f, 1.5f, null))
    }

    /** Tabletop comes before wide, needs 160 above the crease and 140 below it, and ignores accessibility text. */
    @Test fun tabletopThresholds() {
        assertEquals(VideosLayoutMode.TABLETOP, VideosLayout.mode(1000f, 700f, 1f, 160f))
        assertEquals(VideosLayoutMode.WIDE, VideosLayout.mode(1000f, 700f, 1f, 159f))
        assertEquals(VideosLayoutMode.TABLETOP, VideosLayout.mode(1000f, 700f, 1f, 560f))
        assertEquals(VideosLayoutMode.WIDE, VideosLayout.mode(1000f, 700f, 1f, 561f))
        assertEquals(VideosLayoutMode.TABLETOP, VideosLayout.mode(600f, 900f, 2f, 450f))
        // The wide threshold is a parameter (the wideMinWidthOverride seam); the default stays 700.
        assertEquals(VideosLayoutMode.WIDE, VideosLayout.mode(411f, 800f, 1f, null, wideMinWidth = 0f))
        assertEquals(VideosLayoutMode.COMPACT, VideosLayout.mode(411f, 800f, 1f, null))
        assertEquals(700f, VideosLayout.WIDE_MIN_WIDTH)
    }

    /** Tabletop: the upright half ends 8 above the crease, the flat half starts 8 below it. With the keyboard up the flat
     *  half keeps 220 above it (Photos' TABLETOP_TYPING_ROOM), the upright half giving way down to the 160 tabletop needs
     *  above the crease. iOS twin testTabletopSplit. */
    @Test fun tabletopSplit() {
        assertEquals(220f, VideosLayout.TABLETOP_TYPING_ROOM)
        assertEquals(com.usesenko.app.images.ImagesEditorLayout.TABLETOP_TYPING_ROOM, VideosLayout.TABLETOP_TYPING_ROOM)
        val split = VideosLayout.tabletopSplit(creaseDp = 400f, visibleDp = 900f, keyboardDp = 0f)
        assertEquals(VideosTabletopSplit(392f, 408f), split)
        // A keyboard that leaves the flat half its room changes nothing.
        assertEquals(split, VideosLayout.tabletopSplit(400f, 800f, 300f))
        // Squeezed: 500 visible, 220 of them for the flat half.
        val squeezed = VideosLayout.tabletopSplit(450f, 500f, 400f)
        assertEquals(VideosTabletopSplit(264f, 280f), squeezed)
        assertEquals(VideosLayout.TABLETOP_TYPING_ROOM, 500f - squeezed.flatTop)
        // Never below the 160 above the crease, so the preview being typed on stays in view.
        assertEquals(VideosTabletopSplit(152f, 168f), VideosLayout.tabletopSplit(229f, 234f, 300f))
    }

    /** Tabletop's flat half scrolls (the context bar and tool strip pinned) at large text or when, at rest, it is under
     *  236: the viewer bar 48, spacing 12, context bar 48, tool strip 64, the timeline's header row 64. iOS twin
     *  testTabletopFlatHalfScrolls. */
    @Test fun tabletopFlatHalfScrolls() {
        assertEquals(VideosLayout.VIEWER_BAR_HEIGHT + 12 + 48 + 64 + 64, VideosLayout.TABLETOP_FLAT_MIN)
        assertEquals(236f, VideosLayout.TABLETOP_FLAT_MIN)
        assertFalse("the Duo's 297", VideosLayout.tabletopFlatScrolls(534f, 229f, 1f))
        assertTrue(VideosLayout.tabletopFlatScrolls(534f, 229f, VideosLayout.LARGE_FONT_SCALE))
        assertTrue("a crease near the 140 minimum", VideosLayout.tabletopFlatScrolls(700f, 560f, 1f))
        assertFalse("exactly 236", VideosLayout.tabletopFlatScrolls(700f, 456f, 1f))
        assertTrue("one under 236", VideosLayout.tabletopFlatScrolls(700f, 457f, 1f))
    }

    /** The crease is the Photos editor's (ImagesEditorLayout.crease): a half-open, horizontal fold across the area gives its
     *  midline in dp from the area's top; a flat fold none; the debug seam the area's middle. */
    @Test fun creaseFromFolds() {
        val density = 2.625f
        val area = ImagesLayout.Rect(0, 160, 2208, 1840)
        fun fold(half: Boolean) = ImagesFold(ImagesLayout.Rect(0, 1000, 2208, 1000), halfOpened = half, horizontal = true)
        assertEquals((1000f - 160f) / density, checkNotNull(VideosLayout.crease(listOf(fold(true)), area, area.height, density, false)), 0.01f)
        assertNull(VideosLayout.crease(listOf(fold(false)), area, area.height, density, false))
        assertNull(VideosLayout.crease(emptyList(), area, area.height, density, false))
        assertEquals(area.height / 2f / density, checkNotNull(VideosLayout.crease(emptyList(), area, area.height, density, anyWindow = true)), 0.01f)
    }

    /** The debug seams (device tests flip them) are honoured in debug builds, the unit tests' too; release ignores them. */
    @Test fun debugSeams() {
        try {
            assertEquals(700f, VideosLayout.wideMinWidth)
            VideosLayout.wideMinWidthOverride = 0f
            assertEquals(if (com.usesenko.app.BuildConfig.DEBUG) 0f else 700f, VideosLayout.wideMinWidth)
            assertFalse(VideosLayout.tabletopAnyWindow)
            VideosLayout.debugTabletopAnyWindow = true
            assertEquals(com.usesenko.app.BuildConfig.DEBUG, VideosLayout.tabletopAnyWindow)
        } finally { VideosLayout.wideMinWidthOverride = null; VideosLayout.debugTabletopAnyWindow = false }
    }

    /** Wide: tool column (60) | monitor column | inspector (320), edge to edge. Same constants as iOS. */
    @Test fun wideMonitorColumn() {
        assertEquals(60f, VideosLayout.WIDE_TOOL_COLUMN)
        assertEquals(320f, VideosLayout.WIDE_INSPECTOR_WIDTH)
        assertEquals(800f, VideosLayout.wideMonitorColumn(1180f))
        assertEquals(0f, VideosLayout.wideMonitorColumn(300f))
    }

    @Test fun wideMonitorFillsLessThanHalf() {
        // Fold open (852 × ~780 dp of editor): 16:9 of the column caps it, the timeline takes the rest.
        val column = VideosLayout.wideMonitorColumn(852f)
        assertEquals(852f - 60 - 320, column, 0.01f)
        assertEquals(column * 9 / 16, VideosLayout.wideMonitorHeight(column, 780f), 0.01f)
        assertEquals(120f, VideosLayout.wideMonitorHeight(100f, 200f), 0.01f)
        assertEquals(1000f * 0.55f - 48f, VideosLayout.wideMonitorHeight(2000f, 1000f), 0.01f)
    }

    /** Tour item 12: the engine's "Mask (n)" reads in the app's language; other names stay as they are. */
    @Test fun defaultNames() {
        assertEquals(3, VideoDefaultNames.maskNumber("Mask (3)"))
        assertNull(VideoDefaultNames.maskNumber("Mask 3"))
        assertNull(VideoDefaultNames.maskNumber("My Mask (3)"))
        assertEquals("Maske (3)", VideoDefaultNames.mask("Mask (3)") { "Maske ($it)" })
        assertEquals("Face", VideoDefaultNames.mask("Face") { "Maske ($it)" })
    }

    /** Tour item 13: under a minute reads "just now"; from a minute DateUtils takes over. */
    @Test fun justNow() {
        val now = 1_700_000_000_000L
        assertTrue(VideosChrome.isJustNow(now, now))
        assertTrue(VideosChrome.isJustNow(now - 59_999, now))
        assertFalse(VideosChrome.isJustNow(now - 60_000, now))
        assertTrue("a clock set back still reads just now", VideosChrome.isJustNow(now + 5_000, now))
    }

    @Test fun renameValidation() {
        assertNull(VideosChrome.validTitle(""))
        assertNull(VideosChrome.validTitle("   \n "))
        assertEquals("Trip", VideosChrome.validTitle("  Trip  "))
        assertEquals("a".repeat(80), VideosChrome.validTitle("a".repeat(200)))
        val family = "👨‍👩‍👧‍👦" // 7 code points
        // 70 letters + the family (77 code points) + "bbb" = 80 code points: kept whole.
        assertEquals("a".repeat(70) + family + "bbb", VideosChrome.validTitle("a".repeat(70) + family + "b".repeat(20)))
        // 79 letters + the family is 80 graphemes but 86 code points: the family goes whole (the adapter cuts by code point).
        assertEquals("a".repeat(79), VideosChrome.validTitle("a".repeat(79) + family))
        for (n in 60..90) {
            val title = VideosChrome.validTitle("a".repeat(n) + family + "x")!!
            assertTrue("$n", title.codePointCount(0, title.length) <= 80)
            assertTrue("$n: the family is whole or gone", !title.contains("‍") || title.contains(family))
        }
    }

    @Test fun shareMenuStates() {
        assertEquals(listOf("h264", "prores", "mjpeg", "dnxhr", "gif", "wav", "project"), VideoShareFormat.entries.map { it.id })
        assertEquals(listOf("videos.share.h264", "videos.share.prores", "videos.share.mjpeg", "videos.share.dnxhr", "videos.share.gif", "videos.share.wav",
            "videos.share.project"), VideoShareFormat.entries.map { it.tag })
        for (format in VideoShareFormat.entries) {
            // Busy (an edit, an export, a transfer, recording): nothing.
            assertFalse(format.id, VideosChrome.isShareAvailable(format, canShare = false, durationFrames = 120))
            assertTrue(format.id, VideosChrome.isShareAvailable(format, canShare = true, durationFrames = 120))
            // An empty sequence offers only the project bundle.
            assertEquals(format.id, format == VideoShareFormat.PROJECT, VideosChrome.isShareAvailable(format, canShare = true, durationFrames = 0))
        }
        assertEquals("video/mp4", VideoShareFormat.H264.mime)
        assertEquals("application/zip", VideoShareFormat.PROJECT.mime)
        assertEquals("Trip_ 2.mp4", VideosChrome.saveName("Trip/ 2", "mp4"))
        assertEquals("Video.gif", VideosChrome.saveName("  ", "gif"))
    }

    /** The project summary's Frame rate row and the menu's Info. */
    @Test fun frameRateText() {
        assertEquals("24 fps", VideosChrome.frameRateText(24, 1))
        assertEquals("29.97 fps", VideosChrome.frameRateText(30_000, 1_001))
        assertEquals("23.976 fps", VideosChrome.frameRateText(24_000, 1_001))
    }

    /** Phone column (I1): the monitor never takes the timeline's header, ruler and two tracks. */
    @Test fun compactMonitorLeavesTheTimelineRoom() {
        // 360 × 800 phone, workspace ≈ 520 dp: 16:9 of the width.
        assertEquals(360f * 9 / 16, VideosLayout.compactMonitorHeight(360f, 520f), 0.01f)
        // Short: the timeline's minimum wins over 16:9 (and 40 %).
        assertEquals(440f - 48 - 218, VideosLayout.compactMonitorHeight(500f, 440f), 0.01f)
        // Very short: never under 120.
        assertEquals(120f, VideosLayout.compactMonitorHeight(360f, 300f), 0.01f)
        // Tall and narrow: 40 % of the height is not the cap; 16:9 of the column is.
        assertEquals(400f * 9 / 16, VideosLayout.compactMonitorHeight(400f, 2000f), 0.01f)
        for (h in 300..1400 step 50) {
            val m = VideosLayout.compactMonitorHeight(360f, h.toFloat())
            assertTrue("$h", m >= 120f && (m == 120f || h - m - VideosLayout.VIEWER_BAR_HEIGHT >= VideosLayout.COMPACT_TIMELINE_MIN - 0.01f))
        }
    }

    /** The timeline's floor grows with the font scale (re-review N3); the scrolling timeline has no "Showing x–y" line. */
    @Test fun compactTimelineMinFollowsFontScale() {
        assertEquals(VideosLayout.COMPACT_TIMELINE_MIN, VideosLayout.compactTimelineMin(1f), 0.01f)
        // 1.3: the zoom control wraps (+52.8 over 48), the ruler +3.6, the rows (32 + 26 = 58 > 52) +6 each, the head 6: 284.4.
        assertEquals(36f * 1.3f + 4 + 48 + 6 + 20 + 12 * 1.3f + 2 * (32 + 20 * 1.3f + 6) + 16, VideosLayout.compactTimelineMin(1.3f), 0.01f)
        var last = 0f
        for (f in listOf(1f, 1.1f, 1.2f, 1.3f, 1.4f, 1.49f)) { val m = VideosLayout.compactTimelineMin(f); assertTrue("$f", m >= last); last = m }
        // 360 × 800 at 1.3: the monitor shrinks so two tracks stay in the panel.
        val monitor = VideosLayout.compactMonitorHeight(360f, 520f, 1.3f)
        assertTrue("$monitor", 520f - monitor - VideosLayout.VIEWER_BAR_HEIGHT >= VideosLayout.compactTimelineMin(1.3f) - 0.01f)
    }

    /** "Editing…" only for work that changes the project (M2): never for the playhead or the selection. */
    @Test fun editingOnlyForProjectChanges() {
        for (id in listOf("playhead.set", "playhead.step", "timeline.select", "project.select")) assertFalse(id, VideosChrome.commandEdits(id))
        for (id in listOf("edit.undo", "edit.redo", "sequence.addEdit", "file.newColorMatte", "effects.apply", "edit.clear")) assertTrue(id, VideosChrome.commandEdits(id))
    }

    @Test fun saveStateText() {
        assertEquals(R.string.editor_saved, EditorHeaderRules.saveState(busy = false, saved = true, failed = false))
        assertEquals(R.string.editor_editing, EditorHeaderRules.saveState(busy = true, saved = true, failed = false))
        assertEquals(R.string.editor_editing, EditorHeaderRules.saveState(busy = false, saved = false, failed = false))
        assertEquals(R.string.editor_not_saved, EditorHeaderRules.saveState(busy = true, saved = false, failed = true))
    }

    /** The viewer panel's bar (VideoViewerBar) is 48 dp, and every formula that kept 72 for the old transport row keeps
     *  it instead: the same inputs give the monitor 24 more where the formula is linear in it. iOS twin
     *  testViewerBarHeightUsedByWideAndCompactMonitorHeights. */
    @Test fun viewerBarHeightUsedByTheLayouts() {
        assertEquals(48f, VideosLayout.VIEWER_BAR_HEIGHT)
        // Wide: 0.55 h - bar (the 16:9 cap far away), 24 more than with 72.
        assertEquals(1000f * 0.55f - 72f + 24f, VideosLayout.wideMonitorHeight(2000f, 1000f), 0.01f)
        // The wide top row holds the monitor and the bar.
        assertEquals(346f + 48f, VideosLayout.wideTopRowHeight(monitor = 346f, height = 760f), 0.01f)
        // Compact: h - bar - the timeline's floor (the 16:9 and 40 % caps far away), 24 more than with 72.
        assertEquals(440f - 72 - 218 + 24, VideosLayout.compactMonitorHeight(500f, 440f), 0.01f)
        assertEquals(VideosLayout.VIEWER_BAR_HEIGHT + 12 + 48 + 64 + 64, VideosLayout.TABLETOP_FLAT_MIN)
    }

    /** The bar drops the sequence's length first when its column is too narrow for both timecodes beside the three 48 dp
     *  buttons (centred, 4 apart; 8 between the groups; 12 side paddings); the playhead's timecode and the buttons always
     *  stay. iOS twin: VideoViewerBar's ViewThatFits. */
    @Test fun viewerBarDropsTheLengthFirst() {
        assertEquals(3 * 48f + 2 * 4f, VideoViewerBarRules.TRANSPORT_WIDTH)
        // Room for each side: (width - 24 - 152 - 16) / 2.
        assertTrue("a 360 dp phone's 336 column", VideoViewerBarRules.showsLength(336f, 62f))
        assertTrue("exactly enough", VideoViewerBarRules.showsLength(192f + 2 * 62f, 62f))
        assertFalse("one short", VideoViewerBarRules.showsLength(192f + 2 * 62f - 1f, 62f))
        assertFalse("a landscape column of 190", VideoViewerBarRules.showsLength(190f, 62f))
        assertFalse("no width yet", VideoViewerBarRules.showsLength(0f, 62f))
        // Large text stacks the timecodes above the buttons (the bar may grow only where its column scrolls).
        assertFalse(VideoViewerBarRules.stacked(1.49f, scrolls = true))
        assertTrue(VideoViewerBarRules.stacked(VideosLayout.LARGE_FONT_SCALE, scrolls = true))
        assertFalse("a column that cannot grow keeps the bar's 48", VideoViewerBarRules.stacked(2f, scrolls = false))
    }

    /** The frame steps: an empty sequence has nothing to step through; work running or a recording holds them too. Play's
     *  rules are unchanged. iOS twin VideoTransport.stepsEnabled. */
    @Test fun frameStepsNeedFrames() {
        assertTrue(VideoViewerBarRules.stepsEnabled(durationFrames = 144, locked = false))
        assertFalse(VideoViewerBarRules.stepsEnabled(durationFrames = 0, locked = false))
        assertFalse(VideoViewerBarRules.stepsEnabled(durationFrames = 144, locked = true))
        assertFalse(VideoViewerBarRules.stepsEnabled(durationFrames = 0, locked = true))
    }

    /** The picture's empty state is keyed on the sequence having no frames (media imported but nothing placed is still
     *  empty; a placed clip is not). */
    @Test fun emptyPictureKeyedOnFrames() {
        assertTrue(VideoViewerBarRules.emptyPicture(JSONObject()))
        assertTrue(VideoViewerBarRules.emptyPicture(JSONObject().put("durationFrames", 0)))
        assertFalse(VideoViewerBarRules.emptyPicture(JSONObject().put("durationFrames", 1)))
        // The monitor: the glyph only for no frames (even with a stale picture); a sequence with frames whose first picture
        // is still loading is the plain black picture area, with no text (not "Preview is empty", not "Add media to begin").
        val none = JSONObject().put("durationFrames", 0)
        val some = JSONObject().put("durationFrames", 144)
        assertEquals(MonitorPictureState.EMPTY, VideoViewerBarRules.picture(none, hasImage = false))
        assertEquals(MonitorPictureState.EMPTY, VideoViewerBarRules.picture(none, hasImage = true))
        assertEquals(MonitorPictureState.LOADING, VideoViewerBarRules.picture(some, hasImage = false))
        assertEquals(MonitorPictureState.IMAGE, VideoViewerBarRules.picture(some, hasImage = true))
        assertNull("loading: nothing drawn or said", VideoViewerBarRules.pictureLabel(MonitorPictureState.LOADING))
        assertEquals(com.usesenko.app.R.string.videos_monitor_preview_empty, VideoViewerBarRules.pictureLabel(MonitorPictureState.EMPTY))
        assertEquals(com.usesenko.app.R.string.videos_monitor_preview, VideoViewerBarRules.pictureLabel(MonitorPictureState.IMAGE))
    }

    /**
     * The narrow bar: the transport stays centred while the playhead fits at its 9 sp floor, and moves toward the trailing
     * edge only as far as the playhead needs below that. The narrowest bar a real full-screen arrangement makes is the
     * landscape column on a 360 x 640 dp phone with three-button navigation at its side: 640 - 48 = 592 dp of editor,
     * 0.42 x 592 = 248.64 dp of column and bar. The playhead "00:00:12" (8 monospaced characters, 0.6 em each) is
     * 8 x 9 x 0.6 = 43.2 dp at 9 sp. Centred it would get (248.64 - 24 - 152 - 16) / 2 = 28.32, too little; so it gets
     * 43.2 and the trailing side the rest of 56.64, 13.44.
     */
    @Test fun viewerBarPlayheadRoomAtTheNarrowestArrangement() {
        val narrowest = 0.42f * (640f - 48f)
        assertEquals(248.64f, narrowest, 0.01f)
        val least = 8 * 9f * 0.6f
        assertEquals(28.32f, VideoViewerBarRules.centredSide(narrowest), 0.01f)
        val (playhead, trailing) = VideoViewerBarRules.sides(narrowest, least)
        assertEquals("the playhead gets its 9 sp width", least, playhead, 0.01f)
        assertEquals(13.44f, trailing, 0.01f)
        assertEquals("the row fills the bar", narrowest - 24f, playhead + 8f + VideoViewerBarRules.TRANSPORT_WIDTH + 8f + trailing, 0.01f)
        // Wide enough for the 9 sp playhead: centred, the length hidden or not.
        val centred = 192f + 2 * least
        VideoViewerBarRules.sides(centred, least).let { assertEquals(least, it.first, 0.01f); assertEquals(least, it.second, 0.01f) }
        assertEquals("a 324 dp phone column's 300 bar", 54f to 54f, VideoViewerBarRules.sides(300f, least))
        assertFalse("its length is hidden (13 sp: 62.4)", VideoViewerBarRules.showsLength(300f, 8 * 13f * 0.6f))
        assertEquals("a 360 dp phone's 336", 72f to 72f, VideoViewerBarRules.sides(336f, least))
        // No room past the transport at all (split screen): no trailing side, the playhead takes what the row leaves.
        assertEquals("a 200 bar: 200 - 24 - 152 - 8", 16f to 0f, VideoViewerBarRules.sides(200f, least))
        assertEquals(0f to 0f, VideoViewerBarRules.sides(100f, least))
    }

    /** The bar's timecodes keep today's format: minutes, seconds and frames, hours only for an hour or longer. */
    @Test fun viewerBarTimecodeFormat() {
        assertEquals("00:00:12", timecode(12, 24, 144))
        assertEquals("00:06:00", timecode(144, 24, 144))
        assertEquals("01:00:00:00", timecode(3600L * 24, 24, 3600L * 24))
    }
}
