package com.usesenko.app.videos

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Tonality
import com.usesenko.app.R
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.ui.editor.EditorHeaderItem
import com.usesenko.app.ui.editor.EditorHeaderRules
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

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
            val height = VideosLayout.layoutHeight(c.getDouble("height").toFloat(), c.optDouble("keyboard", 0.0).toFloat(), 0f)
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

    /** The height input adds back what the soft keyboard covers beyond the navigation bar, so typing never flips wide (B6). */
    @Test fun imeDoesNotFlipWide() {
        assertEquals(820f, VideosLayout.layoutHeight(paneHeightDp = 420f, imeDp = 400f, navigationDp = 0f))
        assertEquals(820f, VideosLayout.layoutHeight(paneHeightDp = 420f, imeDp = 448f, navigationDp = 48f))
        // No keyboard: the navigation bar alone adds nothing.
        assertEquals(800f, VideosLayout.layoutHeight(paneHeightDp = 800f, imeDp = 0f, navigationDp = 48f))
        assertEquals(VideosLayoutMode.WIDE, VideosLayout.mode(1180f, VideosLayout.layoutHeight(420f, 448f, 48f), 1f, null))
        assertEquals("without the keyboard term it would flip", VideosLayoutMode.LANDSCAPE, VideosLayout.mode(1180f, 420f, 1f, null))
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
        // The bottom form panel: at most the flat half at rest (the area's height, keyboard counted in, less flatTop), so
        // its top lands on flatTop; never under 120 (tabletop leaves at least 140 - 8 below flatTop).
        assertEquals(492f, VideosLayout.tabletopPanelMax(areaDp = 900f, flatTopDp = 408f))
        assertEquals(120f, VideosLayout.tabletopPanelMax(areaDp = 534f, flatTopDp = 530f))
        // Typing in the panel lifts it over the keyboard: then it is at most what the keyboard leaves under the squeezed
        // flatTop (the panel's foot rides imeDp above the area's), never over the resting cap, never under 120.
        assertEquals(492f, VideosLayout.tabletopTypingPanelMax(restMaxDp = 492f, areaDp = 900f, imeDp = 0f, flatTopDp = 408f))
        assertEquals(220f, VideosLayout.tabletopTypingPanelMax(restMaxDp = 492f, areaDp = 900f, imeDp = 400f, flatTopDp = 280f))
        assertEquals(120f, VideosLayout.tabletopTypingPanelMax(restMaxDp = 492f, areaDp = 534f, imeDp = 300f, flatTopDp = 168f))
    }

    /** The bar holds the title only where it has room: wide, landscape and a tabletop window from 560 dp; compact and a
     *  narrower tabletop window (a phone with the debug seam) keep the title row under the bar. */
    @Test fun titleInline() {
        assertFalse(VideosLayout.titleInline(VideosLayoutMode.COMPACT, 900f))
        assertTrue(VideosLayout.titleInline(VideosLayoutMode.WIDE, 700f))
        assertTrue(VideosLayout.titleInline(VideosLayoutMode.LANDSCAPE, 400f))
        assertTrue(VideosLayout.titleInline(VideosLayoutMode.TABLETOP, 560f))
        assertFalse(VideosLayout.titleInline(VideosLayoutMode.TABLETOP, 559f))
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
            assertEquals(0f, VideosLayout.wideMinWidth)
            assertFalse(VideosLayout.tabletopAnyWindow)
            VideosLayout.debugTabletopAnyWindow = true
            assertTrue(VideosLayout.tabletopAnyWindow)
        } finally { VideosLayout.wideMinWidthOverride = null; VideosLayout.debugTabletopAnyWindow = false }
    }

    /** Wide: tool column (60, 52 dp tiles; landscape's trailing rail stays 80) | monitor column | inspector (320), with 12
     *  around and between them. Same constants as iOS. */
    @Test fun wideMonitorColumn() {
        assertEquals(60f, VideosLayout.WIDE_TOOL_COLUMN)
        assertEquals(52f, VideosLayout.WIDE_TOOL_TILE)
        assertEquals(80f, VideosLayout.LANDSCAPE_TOOL_RAIL)
        assertEquals(320f, VideosLayout.WIDE_INSPECTOR_WIDTH)
        assertEquals(752f, VideosLayout.wideMonitorColumn(1180f))
        assertEquals(0f, VideosLayout.wideMonitorColumn(300f))
    }

    @Test fun wideMonitorFillsLessThanHalf() {
        // Fold open (852 × ~780 dp of editor): 16:9 of the column caps it, the timeline takes the rest.
        val column = VideosLayout.wideMonitorColumn(852f)
        assertEquals(852f - 60 - 320 - 4 * 12, column, 0.01f)
        assertEquals(column * 9 / 16, VideosLayout.wideMonitorHeight(column, 780f), 0.01f)
        assertEquals(120f, VideosLayout.wideMonitorHeight(100f, 200f), 0.01f)
        assertEquals(1000f * 0.55f - 48f, VideosLayout.wideMonitorHeight(2000f, 1000f), 0.01f)
    }

    /**
     * Every Android case of header-cases.json through EditorHeaderRules with the table's label width. The device test
     * (VideosTransportTest.headerShowsDoneShareAndMore) measures each label and checks it agrees.
     */
    @Test fun headerCases() {
        val cases = shared("shared/videos/ui/header-cases.json").filter { it.getString("platform") == "android" }
        assertTrue(cases.size >= 10)
        fun items(array: JSONArray) = (0 until array.length()).map { EditorHeaderItem.valueOf(array.getString(it).uppercase()) }
        for (c in cases) {
            val name = c.getString("name")
            val all = items(c.getJSONArray("items"))
            assertEquals(name, VideosChrome.headerItems, all)
            val width = c.getInt("width")
            assertEquals(name, items(c.getJSONArray("expectItems")), EditorHeaderRules.items(all, width))
            assertEquals(name, c.getBoolean("expectDoneLabel"), EditorHeaderRules.doneShowsLabel(width, c.getDouble("labelWidth").toFloat(), all.size))
            assertTrue(name, EditorHeaderItem.SHARE in EditorHeaderRules.items(all, width))
        }
    }

    /** Ask Senko in the header (V5): between Redo and Share; Redo folds first, Share stays; the wide pill shows only where
     *  the bar has room. iOS twin: testAskHeaderRules. */
    @Test fun askHeaderRules() {
        val all = listOf(EditorHeaderItem.UNDO, EditorHeaderItem.REDO, EditorHeaderItem.ASK, EditorHeaderItem.SHARE, EditorHeaderItem.MORE)
        assertEquals(all, VideosChrome.headerItems)
        assertEquals(328, EditorHeaderRules.redoMinWidthDp(all.size))
        assertEquals(all - EditorHeaderItem.REDO, EditorHeaderRules.items(all, 327))
        assertEquals(all, EditorHeaderRules.items(all, 328))
        assertTrue(VideosChrome.showsAskPill(wide = true, barWidthDp = 1024f))
        assertTrue(VideosChrome.showsAskPill(wide = true, barWidthDp = 600f))
        assertFalse(VideosChrome.showsAskPill(wide = true, barWidthDp = 599f))
        assertFalse(VideosChrome.showsAskPill(wide = false, barWidthDp = 1024f))
    }

    /**
     * Landscape with Ask Senko's sheet (phase 4 plan, "Videos landscape"; R10): at every workspace height a landscape phone
     * gives (down to a 360 dp phone's ≈ 250 dp) and every collapsed sheet up to the old two-row one, the viewer bar (the
     * column's 12 dp top, the 48 dp bar and 8 dp above the sheet) stays above the collapsed sheet; the monitor takes what is left,
     * never more than without the sheet, at least 48 wherever that fits; closed, it is as before, at least 80. iOS twin:
     * testLandscapeMonitorLeavesTheCollapsedSheet.
     */
    @Test fun landscapeMonitorLeavesTheCollapsedSheet() {
        val transport = 12f + VideosLayout.VIEWER_BAR_HEIGHT + 8f
        for (height in (240..420 step 4).map { it.toFloat() }) {
            for (reserve in (90..150 step 6).map { it.toFloat() }) {
                if (height - reserve < transport) continue // no phone is this short: the transport alone doesn't fit
                val closed = VideosLayout.landscapeMonitorHeight(height, 840f * 0.42f, 0f)
                val monitor = VideosLayout.landscapeMonitorHeight(height, column = 840f * 0.42f, askReserve = reserve)
                assertTrue("never more than without the sheet", monitor <= closed)
                assertTrue("the transport above the sheet at $height, reserve $reserve", monitor + transport + reserve <= height + 0.01f)
                if (height - reserve - transport >= VideosLayout.LANDSCAPE_ASK_MONITOR_MIN)
                    assertTrue("48 where it fits: $monitor at $height, $reserve", monitor >= minOf(VideosLayout.LANDSCAPE_ASK_MONITOR_MIN, closed))
            }
        }
        assertEquals(VideosLayout.VIEWER_BAR_HEIGHT + 64f, VideosLayout.LANDSCAPE_TRANSPORT_ROOM)
        assertEquals(12f + VideosLayout.VIEWER_BAR_HEIGHT + 8f, VideosLayout.LANDSCAPE_ASK_TRANSPORT_ROOM)
        assertEquals(minOf(390f - 112f, 354f * 9f / 16f), VideosLayout.landscapeMonitorHeight(390f, 354f, 0f))
        // 24 more than with the old 72 dp transport row (188 against 164).
        assertEquals(188f, VideosLayout.landscapeMonitorHeight(300f, 354f, 0f))
        assertEquals("closed: at least 80", 80f, VideosLayout.landscapeMonitorHeight(180f, 354f, 0f))
        assertEquals(390f - 68f - 150f, VideosLayout.landscapeMonitorHeight(390f, 354f, 150f))
        assertEquals("never more than without the sheet", 354f * 9f / 16f, VideosLayout.landscapeMonitorHeight(390f, 354f, 120f))
        assertEquals("a 360 dp phone, the one-row sheet", 250f - 68f - 110f, VideosLayout.landscapeMonitorHeight(250f, 354f, 110f))
        // The 48 boundary: with exactly 48 left above the bar the monitor gets 48; one less and it gets 47, not 48, so the
        // bar stays above the sheet (iOS would floor at 48 here).
        assertEquals("48 fits", 48f, VideosLayout.landscapeMonitorHeight(68f + 110f + 48f, 354f, 110f))
        assertEquals("48 does not fit", 47f, VideosLayout.landscapeMonitorHeight(68f + 110f + 47f, 354f, 110f))
        assertEquals("nothing left", 0f, VideosLayout.landscapeMonitorHeight(68f + 110f - 10f, 354f, 110f))
    }

    /** The notice floats 8dp below the monitor's top edge (the monitor sits 8dp down when compact, 12dp otherwise; on a
     *  half-open fold, 12dp down in the upper half). */
    @Test fun noticeFloatsBelowTheMonitorTop() {
        assertEquals(16f, VideosLayout.noticeTop(VideosLayoutMode.COMPACT))
        assertEquals(20f, VideosLayout.noticeTop(VideosLayoutMode.LANDSCAPE))
        assertEquals(20f, VideosLayout.noticeTop(VideosLayoutMode.WIDE))
        assertEquals(20f, VideosLayout.noticeTop(VideosLayoutMode.TABLETOP))
    }

    /** Tour item 7: the notice card covers the monitor's column only; in wide windows it starts past the tool column and
     *  ends where the monitor does, before the inspector (its 12dp paddings included). iOS twin
     *  testNoticeFrameCoversTheMonitorColumn. */
    @Test fun noticeFrameCoversTheMonitorColumn() {
        assertEquals(0f to 360f, VideosLayout.noticeFrame(VideosLayoutMode.COMPACT, 360f))
        assertEquals(0f to 800f * 0.42f + 24f, VideosLayout.noticeFrame(VideosLayoutMode.LANDSCAPE, 800f))
        val (start, width) = VideosLayout.noticeFrame(VideosLayoutMode.WIDE, 1194f)
        assertEquals("it starts where the monitor does", 12f + 60f + 12f, start + 12f)
        assertEquals(VideosLayout.wideMonitorColumn(1194f), width - 24f)
        assertEquals("it ends where the monitor does", 84f + VideosLayout.wideMonitorColumn(1194f), start + width - 12f, 0.01f)
        assertEquals("never over the inspector", 1194f - 12f - 320f, start + width, 0.01f)
        assertEquals(0f to 951f, VideosLayout.noticeFrame(VideosLayoutMode.TABLETOP, 951f))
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

    @Test fun titleDetail() {
        assertEquals("0:06 · 1280 × 720 · 24 fps", VideosChrome.titleDetail(144, 24, 1, 1280, 720))
        assertEquals("0:12 · 1920 × 1080 · 29.97 fps", VideosChrome.titleDetail(360, 30_000, 1_001, 1920, 1080))
        // The project summary's Frame rate row writes the rate the same way.
        assertEquals("24 fps", VideosChrome.frameRateText(24, 1))
        assertEquals("29.97 fps", VideosChrome.frameRateText(30_000, 1_001))
        assertEquals("1:02:05 · 1080 × 1920 · 30 fps", VideosChrome.titleDetail((3_600L + 125) * 30, 30, 1, 1080, 1920))
        assertEquals("0:00 · 1080 × 1080 · 60 fps", VideosChrome.titleDetail(0, 60, 1, 1080, 1080))
        assertEquals("0:01 · 640 × 480 · 23.976 fps", VideosChrome.titleDetail(24, 24_000, 1_001, 640, 480))
        // The localized unit wraps the rate.
        assertEquals("0:06 · 1280 × 720 · 24 BpS", VideosChrome.titleDetail(144, 24, 1, 1280, 720) { "$it BpS" })
        // Zero or missing rates never divide by zero.
        assertEquals("0:10 · 0 × 0 · 1 fps", VideosChrome.titleDetail(10, 0, 0, 0, 0))
    }

    /** Phone column (I1): the monitor never takes the timeline's header, ruler and two tracks. */
    @Test fun compactMonitorLeavesTheTimelineRoom() {
        // 360 × 800 phone, workspace ≈ 520 dp: 16:9 of the 336 dp column.
        assertEquals(336f * 9 / 16, VideosLayout.compactMonitorHeight(360f, 520f), 0.01f)
        // Short: the timeline's minimum wins over 16:9 (and 40 %).
        assertEquals(450f - 48 - 24 - 218, VideosLayout.compactMonitorHeight(500f, 450f), 0.01f)
        // Very short: never under 120.
        assertEquals(120f, VideosLayout.compactMonitorHeight(360f, 300f), 0.01f)
        // Tall and narrow: 40 % of the height is not the cap; 16:9 of the column is.
        assertEquals(40 * 9f / 16 * 10, VideosLayout.compactMonitorHeight(424f, 2000f), 0.01f)
        for (h in 300..1400 step 50) {
            val m = VideosLayout.compactMonitorHeight(360f, h.toFloat())
            assertTrue("$h", m >= 120f && (m == 120f || h - m - VideosLayout.VIEWER_BAR_HEIGHT - 24 >= VideosLayout.COMPACT_TIMELINE_MIN - 0.01f))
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
        assertTrue("$monitor", 520f - monitor - VideosLayout.VIEWER_BAR_HEIGHT - 24f >= VideosLayout.compactTimelineMin(1.3f) - 0.01f)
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

    @Test fun effectsToolGlyph() {
        // The Effects tool's glyph (ruling M1): Tonality, never a sparkle or Media's look-alike Filter.
        assertEquals("Outlined.Tonality", Icons.Outlined.Tonality.name)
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
        // Compact: h - bar - 24 - the timeline's floor (the 16:9 and 40 % caps far away), 24 more than with 72.
        assertEquals(450f - 72 - 24 - 218 + 24, VideosLayout.compactMonitorHeight(500f, 450f), 0.01f)
        // Landscape: the column keeps the bar and its 64 of gaps (136 with the old row).
        assertEquals(390f - 136f + 24f, VideosLayout.landscapeMonitorHeight(390f, 1000f, 0f), 0.01f)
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
