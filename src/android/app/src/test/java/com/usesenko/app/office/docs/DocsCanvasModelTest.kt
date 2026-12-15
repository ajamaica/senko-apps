package com.usesenko.app.office.docs

import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.editor.DocsAccessibility
import com.usesenko.app.office.docs.editor.DocsCaret
import com.usesenko.app.office.docs.editor.DocsComposition
import com.usesenko.app.office.docs.editor.DocsInsets
import com.usesenko.app.office.docs.editor.DocsViewport
import com.usesenko.app.office.docs.editor.DocsPageGeometry
import com.usesenko.app.office.docs.editor.DocsPagePoint
import com.usesenko.app.office.docs.editor.DocsParagraphState
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.office.docs.editor.DocsRect
import com.usesenko.app.office.docs.editor.DocsSelectionRects
import com.usesenko.app.office.docs.editor.DocsStory
import com.usesenko.app.office.docs.editor.DocsTileCache
import com.usesenko.app.office.docs.editor.DocsTileGrid
import com.usesenko.app.office.docs.editor.DocsTileInvalidation
import com.usesenko.app.office.docs.editor.DocsTwoFingerTaps
import com.usesenko.app.office.docs.editor.DocsZoom
import com.usesenko.app.office.docs.editor.DocsTextIndex
import com.usesenko.app.office.docs.editor.DocsTileKey
import com.usesenko.app.office.docs.editor.DocsWordCraftCommand
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The canvas prototype's non-visual parts (D2b): positions, page geometry and hit mapping, tile invalidation after
 * an edit, the IME composition, the ribbon's WordCraft ids and selection rects. iOS: DocsCanvasModelTests.swift.
 */
class DocsCanvasModelTest {
    private val letter = 612f to 792f

    @Test
    fun positionsReadAndWriteWordCraftJson() {
        val body = DocsPos.from(JSONObject("""{"story":"body","path":[2,0,1,0],"off":5}"""))!!
        assertEquals(DocsPos(listOf(2, 0, 1, 0), 5), body)
        assertEquals(body, DocsPos.from(body.json()))
        assertEquals("body", body.json().getString("story"))
        val part = DocsPos.from(JSONObject("""{"story":{"part":3},"path":[0],"off":0}"""))!!
        assertEquals(DocsStory.Part(3), part.story)
        assertEquals(3, part.json().getJSONObject("story").getInt("part"))
        assertNull(DocsPos.from(JSONObject("""{"path":"x"}""")))
        assertNull(DocsPos.from(null))
    }

    @Test
    fun positionsCompareInDocumentOrder() {
        assertTrue(DocsPos(listOf(0), 9) < DocsPos(listOf(1), 0))
        assertTrue(DocsPos(listOf(1), 2) < DocsPos(listOf(1), 3))
        assertTrue(DocsPos(listOf(1), 0) < DocsPos(listOf(1, 0, 0, 0), 0))
        assertTrue(DocsPos(listOf(1, 0, 0, 4), 4) < DocsPos(listOf(1, 0, 1, 0), 0))
        assertTrue(DocsPos(listOf(9), 0) < DocsPos(listOf(0), 0, DocsStory.Part(0)))
    }

    @Test
    fun pagesFitTheWindowWidthWithGaps() {
        val g = DocsPageGeometry(listOf(letter, letter), 402f)
        assertEquals((402f - 2 * DocsPageGeometry.MARGIN) / 612f, g.zoom, 1e-4f)
        val first = g.frame(0)
        val second = g.frame(1)
        assertEquals(DocsPageGeometry.MARGIN, first.x, 1e-3f)
        assertEquals(DocsPageGeometry.GAP, first.y, 1e-3f)
        assertEquals(second.y, first.bottom + DocsPageGeometry.GAP, 1e-3f)
        assertEquals(second.bottom + DocsPageGeometry.GAP, g.contentHeight, 1e-3f)
    }

    @Test
    fun wideWindowsCapTheZoomAndCenterThePage() {
        val g = DocsPageGeometry(listOf(letter), 1366f)
        assertEquals(DocsPageGeometry.MAX_ZOOM, g.zoom, 1e-4f)
        assertEquals(683f, g.frame(0).x + g.frame(0).w / 2, 1e-3f)
    }

    /** Make Larger and Make Smaller: a user scale on top of the fit; past the view's width the page starts at the margin. */
    @Test
    fun makeLargerScalesThePagesPastTheView() {
        val fit = DocsPageGeometry(listOf(letter), 402f)
        val larger = DocsPageGeometry(listOf(letter), 402f, userScale = 2f)
        assertEquals(fit.zoom * 2, larger.zoom, 1e-4f)
        assertEquals(DocsPageGeometry.MARGIN, larger.frame(0).x, 1e-3f)
        assertEquals(612f * larger.zoom + 2 * DocsPageGeometry.MARGIN, larger.contentWidth, 1e-3f)
        assertEquals(402f, fit.contentWidth, 1e-3f)
        assertEquals(DocsPageGeometry.MAX_USER_SCALE, DocsPageGeometry.clampedScale(9f), 0f)
        assertEquals(DocsPageGeometry.MIN_USER_SCALE, DocsPageGeometry.clampedScale(0.1f), 0f)
        val hit = larger.pagePoint(larger.frame(0).x + 100f * larger.zoom, larger.frame(0).y + 50f * larger.zoom)!!
        assertEquals(100f, hit.x, 0.01f)
    }

    @Test
    fun paragraphStylesGiveHeadingLevels() {
        assertEquals(1, DocsAccessibility.headingLevel("Heading1"))
        assertEquals(3, DocsAccessibility.headingLevel("Heading 3"))
        assertEquals(1, DocsAccessibility.headingLevel("Title"))
        assertNull(DocsAccessibility.headingLevel("Normal"))
        assertNull(DocsAccessibility.headingLevel("Heading10"))
        assertNull(DocsAccessibility.headingLevel(null))
    }

    @Test
    fun aViewPointMapsToItsPageAndPagePoints() {
        val g = DocsPageGeometry(listOf(letter, letter), 402f)
        val second = g.frame(1)
        val hit = g.pagePoint(second.x + 61.2f * g.zoom, second.y + 100f * g.zoom)!!
        assertEquals(1, hit.page)
        assertEquals(61.2f, hit.x, 0.01f)
        assertEquals(100f, hit.y, 0.01f)
        val gap = g.pagePoint(1f, g.frame(0).bottom + 2f)!!
        assertEquals(0, gap.page)
        assertEquals(0f, gap.x, 1e-3f)
        assertEquals(792f, gap.y, 1e-3f)
        assertNull(DocsPageGeometry(emptyList(), 402f).pagePoint(0f, 0f))
    }

    @Test
    fun visibleTilesCoverTheViewportOnly() {
        val g = DocsPageGeometry(listOf(letter, letter, letter), 402f)
        val top = g.tiles(0f, 300f)
        assertTrue(top.isNotEmpty())
        assertTrue(top.all { it.page == 0 })
        assertEquals(DocsTileKey(0, 0), top.first())
        val rows = kotlin.math.ceil(792f / DocsPageGeometry.TILE_HEIGHT).toInt()
        assertEquals(3 * rows, g.tiles(0f, g.contentHeight).size)
        val last = g.tileArea(DocsTileKey(0, rows - 1))
        assertEquals(792f, last.bottom, 1e-3f)
        assertEquals(612f, last.w, 1e-3f)
    }

    @Test
    fun anEditRedrawsFromItsLineToTheEnd() {
        val rows = kotlin.math.ceil(792f / DocsPageGeometry.TILE_HEIGHT).toInt()
        val cached = (0 until 3).flatMap { p -> (0 until rows).map { DocsTileKey(p, it) } }.toSet()
        val dropped = DocsTileInvalidation.dropped(cached, editPage = 1, editTop = 300f, pageCount = 3)
        assertFalse(dropped.any { it.page == 0 })
        val editRow = (300f / DocsPageGeometry.TILE_HEIGHT).toInt()
        for (row in 0 until rows) assertEquals("row $row", row >= editRow, DocsTileKey(1, row) in dropped)
        assertTrue((0 until rows).all { DocsTileKey(2, it) in dropped })
    }

    @Test
    fun anEditNearAPagesTopAlsoRedrawsThePageBefore() {
        val cached = setOf(DocsTileKey(0, 0), DocsTileKey(0, 3), DocsTileKey(1, 0))
        assertEquals(cached, DocsTileInvalidation.dropped(cached, editPage = 1, editTop = 80f, pageCount = 2))
    }

    @Test
    fun pagesThatNoLongerExistAreDropped() {
        val cached = setOf(DocsTileKey(0, 0), DocsTileKey(4, 0))
        assertEquals(setOf(DocsTileKey(4, 0)), DocsTileInvalidation.dropped(cached, editPage = 0, editTop = 700f, pageCount = 2))
    }

    // Pinch to zoom

    @Test
    fun pagePointsRoundTripThroughTheViewAtOneAndTwoTimesTheFit() {
        for (scale in listOf(1f, 2f)) {
            val g = DocsPageGeometry(listOf(letter, letter), 1080f, 2.625f, scale)
            for ((page, x, y) in listOf(Triple(0, 72f, 72f), Triple(1, 540f, 700f), Triple(1, 306f, 396f))) {
                val (vx, vy) = g.viewPoint(x, y, page)
                val back = g.location(vx, vy)!!
                assertEquals("${scale}x", page, back.page)
                assertEquals("${scale}x", x, back.x, 1e-3f)
                assertEquals("${scale}x", y, back.y, 1e-3f)
            }
        }
        val fit = DocsPageGeometry(listOf(letter), 1080f, 2.625f)
        val double = DocsPageGeometry(listOf(letter), 1080f, 2.625f, 2f)
        assertEquals(2 * fit.zoom, double.zoom, 1e-4f)
        assertEquals(100f * double.zoom, double.viewPoint(200f, 100f, 0).first - double.viewPoint(100f, 100f, 0).first, 1e-3f)
    }

    @Test
    fun hitTestingFindsTheSameWordAtOneAndTwoTimesTheFit() {
        for (scale in listOf(1f, 2f)) {
            val g = DocsPageGeometry(listOf(letter, letter), 1080f, 2.625f, scale)
            val (vx, vy) = g.viewPoint(300f, 410f, 1)
            val hit = g.pagePoint(vx, vy)!!
            assertEquals(1, hit.page)
            assertEquals("${scale}x", 300f, hit.x, 1e-3f)
            assertEquals("${scale}x", 410f, hit.y, 1e-3f)
        }
        // At 2x the page is wider than the view: it starts at the margin and the content scrolls sideways.
        val double = DocsPageGeometry(listOf(letter), 1080f, 2.625f, 2f)
        assertEquals(DocsPageGeometry.MARGIN * 2.625f, double.frame(0).x, 1e-3f)
        assertTrue(double.contentWidth > 1080f)
        val hit = double.pagePoint(800f + 100f, 200f)!!
        assertEquals((900f - DocsPageGeometry.MARGIN * 2.625f) / double.zoom, hit.x, 1e-3f)
    }

    @Test
    fun aPinchKeepsThePointUnderTheFingers() {
        val pages = listOf(letter, letter, letter, letter)
        val fit = DocsPageGeometry(pages, 1080f, 2.625f)
        // The fingers' centre 500 across and 900 down the view, the content scrolled 1300 down.
        val anchor = fit.location(500f, 1300f + 900f)!!
        for (scale in listOf(1.5f, 2f, 3f)) {
            val zoomed = DocsPageGeometry(pages, 1080f, 2.625f, scale)
            val (sx, sy) = DocsZoom.scroll(anchor, 500f, 900f, zoomed, 1080f, 2000f)
            val under = zoomed.location(sx + 500f, sy + 900f)!!
            assertEquals(anchor.page, under.page)
            assertEquals("${scale}x", anchor.x, under.x, 0.01f)
            assertEquals("${scale}x", anchor.y, under.y, 0.01f)
        }
        assertEquals(0f, DocsZoom.scroll(anchor, 500f, 900f, fit, 1080f, 2000f).first, 1e-3f)
    }

    @Test
    fun aPinchNeverScrollsPastTheContentsEdges() {
        val zoomed = DocsPageGeometry(listOf(letter), 1080f, 2.625f, 3f)
        assertEquals(0f to 0f, DocsZoom.scroll(DocsPagePoint(0, 0f, 0f), 1000f, 1900f, zoomed, 1080f, 2000f))
        val (x, y) = DocsZoom.scroll(DocsPagePoint(0, 612f, 792f), 0f, 0f, zoomed, 1080f, 2000f)
        assertEquals(zoomed.contentWidth - 1080f, x, 1e-2f)
        assertEquals(zoomed.contentHeight - 2000f, y, 1e-2f)
    }

    // Edge to edge: the bars over the canvas are content insets.

    /** A phone's view (1080 x 2000 px at 2.625) with 300 px of chrome above the page and 500 px below it. */
    private val bars = DocsInsets(top = 300f, bottom = 500f)

    @Test
    fun theScrollLimitsLeaveRoomForTheBars() {
        val g = DocsPageGeometry(listOf(letter, letter), 1080f, 2.625f)
        val v = DocsViewport(1080f, 2000f, bars)
        // At rest the first page starts below the top chrome, where it was when the view started under it.
        assertEquals(-300f, v.minScrollY, 0f)
        assertEquals(300f + DocsPageGeometry.GAP * 2.625f, g.frame(0).y - v.minScrollY, 1e-3f)
        // At the end the last page's bottom is above the bottom chrome.
        val end = v.maxScrollY(g)
        assertEquals(g.contentHeight - 2000f + 500f, end, 1e-3f)
        assertEquals(2000f - 500f - DocsPageGeometry.GAP * 2.625f, g.frame(1).bottom - end, 1e-3f)
        assertEquals(-300f, v.clamp(0f, -1000f, g).second, 0f)
        assertEquals(end, v.clamp(0f, 1e6f, g).second, 0f)
        // At the fit nothing scrolls sideways; a short document stays at rest.
        v.clamp(50f, -300f, g).let { (x, y) -> assertEquals(0f, x, 1e-2f); assertEquals(-300f, y, 0f) }
        val short = DocsViewport(1080f, 20_000f, bars)
        assertEquals(-300f, short.maxScrollY(g), 0f)
    }

    @Test
    fun zoomedInOneFingerScrollsBothWaysUnderTheBars() {
        val g = DocsPageGeometry(listOf(letter), 1080f, 2.625f, 2f)
        val v = DocsViewport(1080f, 2000f, bars)
        val (x, y) = v.clamp(400f, 600f, g)
        assertEquals("sideways", 400f, x, 0f)
        assertEquals("down", 600f, y, 0f)
        assertEquals(g.contentWidth - 1080f, v.maxScrollX(g), 1e-3f)
        // The pinch's anchor stays under the fingers with the bars there too, up to the top inset.
        val anchor = g.location(540f, 0f)!!
        assertEquals(-300f, DocsZoom.scroll(anchor, 540f, 900f, g, v).second, 1e-3f)
    }

    @Test
    fun theCaretIsKeptClearOfTheBars() {
        val g = DocsPageGeometry(listOf(letter, letter, letter), 1080f, 2.625f)
        val v = DocsViewport(1080f, 2000f, bars)
        val margin = 63f
        // A caret 100 px into the content, at rest, shows below the top chrome: no scroll.
        val top = DocsRect(200f, 100f, 0f, 50f)
        v.reveal(top, 0f, -300f, margin, g).let { (x, y) -> assertEquals(0f, x, 1e-2f); assertEquals(-300f, y, 0f) }
        // Scrolled down 1000, that caret is under the top chrome: it is brought to just below it.
        val (_, up) = v.reveal(top, 0f, 1000f, margin, g)
        assertEquals(100f - margin - 300f, up, 1e-3f)
        assertTrue(v.shows(top, 0f, up))
        // A caret at 1600..1650 at rest is under the bottom chrome (it starts at 1500 - 300 = 1200 of content): it scrolls
        // up just above it.
        val low = DocsRect(200f, 1600f, 0f, 50f)
        assertFalse(v.shows(low, 0f, -300f))
        val (_, down) = v.reveal(low, 0f, -300f, margin, g)
        assertEquals(1650f + margin - (2000f - 500f), down, 1e-3f)
        assertTrue(v.shows(low, 0f, down))
        // The keyboard comes up (the bottom inset grows): the same caret needs more.
        val keyboard = DocsViewport(1080f, 2000f, bars.copy(bottom = 1200f))
        assertEquals(1650f + margin - (2000f - 1200f), keyboard.reveal(low, 0f, -300f, margin, g).second, 1e-3f)
    }

    @Test
    fun theBarsChangingKeepTheContentInPlace() {
        val g = DocsPageGeometry(listOf(letter, letter, letter), 1080f, 2.625f)
        val v = DocsViewport(1080f, 2000f, bars)
        // The title row hides (the top chrome 120 shorter): at rest stays at rest.
        val shorter = DocsViewport(1080f, 2000f, bars.copy(top = 180f))
        shorter.follow(v, 0f, -300f, g).let { (x, y) -> assertEquals(0f, x, 1e-2f); assertEquals(-180f, y, 0f) }
        // Scrolled, the content moves up with the chrome's edge, as it did when the view grew.
        shorter.follow(v, 0f, 500f, g).let { (x, y) -> assertEquals(0f, x, 1e-2f); assertEquals(620f, y, 0f) }
    }

    @Test
    fun onAWideWindowThePagesFitTheColumnAndUseTheWindowZoomedIn() {
        val side = (2208f - 1500f) / 2
        val v = DocsViewport(2208f, 1840f, bars.copy(left = side, right = side))
        assertEquals(1500f, v.fitWidth, 0f)
        val fit = DocsPageGeometry(listOf(letter), v.fitWidth, 2.625f)
        // At rest the page sits in the column, the gutter beside it.
        assertEquals(-side, v.minScrollX, 0f)
        assertEquals(-side, v.maxScrollX(fit), 1e-3f)
        // Zoomed in the page scrolls over the gutter, to the window's edges.
        val zoomed = DocsPageGeometry(listOf(letter), v.fitWidth, 2.625f, 2f)
        assertEquals(zoomed.contentWidth - 2208f + side, v.maxScrollX(zoomed), 1e-3f)
    }

    @Test
    fun thePinchRangeIsFitWidthToThreeTimesIt() {
        assertEquals(1f, DocsZoom.pinched(0.4f, 1f), 0f)
        assertEquals(2.2f, DocsZoom.pinched(2.2f, 1f), 0f)
        assertEquals(DocsZoom.MAX_SCALE, DocsZoom.pinched(9f, 2f), 0f)
        assertEquals(3f, DocsZoom.MAX_SCALE, 0f)
        assertEquals(0.6f, DocsZoom.pinched(0.6f, 0.5f), 0f)
        assertEquals(0.5f, DocsZoom.pinched(0.4f, 0.5f), 0f)
    }

    @Test
    fun tilesStayWithinTheRasterLimitAtEveryZoom() {
        // A phone (1080 px, 2.625 px per dp) and a tablet (1600 px, 2 px per dp), from the fit to 3x.
        for ((width, unit) in listOf(1080f to 2.625f, 1600f to 2f)) {
            for (scale in listOf(1f, 2f, 3f)) {
                val g = DocsPageGeometry(listOf(letter), width, unit, scale)
                val grid = DocsTileGrid(g.zoom)
                val keys = g.tiles(0f, g.contentHeight, grid)
                var covered = 0f
                for (key in keys) {
                    val area = g.tileArea(key, grid)
                    assertTrue(kotlin.math.ceil(area.w * grid.pixelScale) <= DocsTileGrid.MAX_WIDTH_PIXELS + 1)
                    assertTrue(kotlin.math.ceil(area.h * grid.pixelScale) <= DocsTileGrid.MAX_HEIGHT_PIXELS + 1)
                    covered += area.w * area.h
                }
                assertEquals("$width at ${scale}x", 612f * 792f, covered, 2f)
                assertEquals(keys.size, keys.toSet().size)
            }
        }
        val phone = DocsTileGrid(DocsPageGeometry(listOf(letter), 1080f, 2.625f).zoom)
        assertEquals(DocsPageGeometry.TILE_HEIGHT, phone.tileHeight, 0f)
        assertEquals(1, phone.columns(612f))
    }

    @Test
    fun onlyTheVisibleColumnsAreDrawnWhenZoomedIn() {
        val g = DocsPageGeometry(listOf(letter), 1080f, 2.625f, 3f)
        val grid = DocsTileGrid(g.zoom)
        val columns = grid.columns(612f)
        assertTrue(columns > 1)
        val left = g.tiles(0f, 2000f, grid, 0f, 1080f)
        assertTrue(left.isNotEmpty())
        assertTrue(left.all { it.col < columns - 1 })
    }

    @Test
    fun anEditRedrawsFromItsLineWithTheZoomedGridsRows() {
        val grid = DocsTileGrid(9f)
        val rows = kotlin.math.ceil(792f / grid.tileHeight).toInt()
        val cached = (0 until rows).flatMap { row -> (0 until 2).map { DocsTileKey(0, row, it) } }.toSet()
        val dropped = DocsTileInvalidation.dropped(cached, editPage = 0, editTop = 300f, pageCount = 1, tileHeight = grid.tileHeight)
        val editRow = (300f / grid.tileHeight).toInt()
        for (key in cached) assertEquals("$key", key.row >= editRow, key in dropped)
    }

    @Test
    fun theTileCacheDropsTheFarthestTilesOverItsBudget() {
        val visible = DocsRect(0f, 1050f, 400f, 700f)
        val tiles = (0 until 10).map { row -> DocsTileCache.Entry(DocsTileKey(0, row), DocsRect(0f, row * 300f, 400f, 300f), 1000L) }
        assertTrue(DocsTileCache.evicted(tiles, visible, 10_000L).isEmpty())
        assertEquals(setOf(DocsTileKey(0, 9), DocsTileKey(0, 0), DocsTileKey(0, 8), DocsTileKey(0, 1)),
            DocsTileCache.evicted(tiles, visible, 6000L))
        val tight = DocsTileCache.evicted(tiles, visible, 0L)
        assertFalse(DocsTileKey(0, 4) in tight)
        assertEquals(7, tight.size)
    }

    @Test
    fun twoQuickTwoFingerTapsAreADoubleTap() {
        val taps = DocsTwoFingerTaps()
        assertFalse(taps.tap(downAt = 0L, upAt = 100L, moved = false))
        assertTrue("the second within the double-tap time", taps.tap(downAt = 250L, upAt = 330L, moved = false))
        assertFalse("a third starts again", taps.tap(downAt = 400L, upAt = 450L, moved = false))
        assertFalse("too slow", taps.tap(downAt = 1200L, upAt = 1250L, moved = false))
        assertFalse("a pinch is no tap", taps.tap(downAt = 1300L, upAt = 1350L, moved = true))
        assertFalse(taps.tap(downAt = 1400L, upAt = 1450L, moved = false))
        assertFalse("held too long", taps.tap(downAt = 1500L, upAt = 2200L, moved = false))
    }

    @Test
    fun compositionStaysOnTheHostUntilCommitted() {
        val c = DocsComposition()
        assertFalse(c.isActive)
        c.set("に")
        c.set("にほ")
        assertTrue(c.isActive)
        assertEquals("にほ", c.text)
        assertEquals("にほ", c.finish())
        assertFalse(c.isActive)
        assertNull(c.finish())
    }

    @Test
    fun committingWhileComposingReplacesTheComposingText() {
        val c = DocsComposition()
        c.set("にほんご")
        assertEquals("日本語", c.commit("日本語"))
        assertFalse(c.isActive)
        assertEquals("a", c.commit("a"))
    }

    @Test
    fun backspaceEditsTheComposingTextFirst() {
        val c = DocsComposition()
        assertFalse(c.deleteBackward())
        c.set("にほ")
        assertTrue(c.deleteBackward())
        assertEquals("に", c.text)
        assertTrue(c.deleteBackward())
        assertFalse(c.isActive)
        c.set("x")
        c.set("")
        assertFalse(c.isActive)
        assertNull(c.finish())
    }

    @Test
    fun everyEditorCommandRunsAWordCraftCommand() {
        val ids = mapOf(
            OfficeCommand.BOLD to "format.bold", OfficeCommand.ITALIC to "format.italic", OfficeCommand.UNDERLINE to "format.underline",
            OfficeCommand.STRIKETHROUGH to "format.strikethrough", OfficeCommand.SUBSCRIPT to "format.subscript",
            OfficeCommand.SUPERSCRIPT to "format.superscript", OfficeCommand.UNDO to "edit.undo", OfficeCommand.REDO to "edit.redo",
            OfficeCommand.SELECT_ALL to "select.all", OfficeCommand.ALIGN_LEFT to "para.alignLeft", OfficeCommand.ALIGN_CENTER to "para.alignCenter",
            OfficeCommand.ALIGN_RIGHT to "para.alignRight", OfficeCommand.JUSTIFY to "para.justify", OfficeCommand.BULLETS to "para.bullets",
            OfficeCommand.NUMBERING to "para.numbering", OfficeCommand.INDENT to "para.indent", OfficeCommand.OUTDENT to "para.outdent",
            OfficeCommand.HEADING1 to "para.style", OfficeCommand.HEADING2 to "para.style", OfficeCommand.HEADING3 to "para.style",
            OfficeCommand.NORMAL to "para.style", OfficeCommand.NEXT_CELL to "text.tab", OfficeCommand.PREVIOUS_CELL to "text.backTab",
        )
        for ((command, id) in ids) assertEquals(command.name, id, DocsWordCraftCommand.of(command)?.id)
        assertEquals("Heading 1", DocsWordCraftCommand.of(OfficeCommand.HEADING1)?.params?.getString("style"))
        assertEquals("Heading 3", DocsWordCraftCommand.of(OfficeCommand.HEADING3)?.params?.getString("style"))
        assertEquals("Normal", DocsWordCraftCommand.of(OfficeCommand.NORMAL)?.params?.getString("style"))
        assertEquals(
            setOf(OfficeCommand.FIND),
            OfficeCommand.entries.filter { DocsWordCraftCommand.of(it) == null }.toSet(),
        )
        assertTrue(DocsWordCraftCommand.of(OfficeCommand.BOLD)!!.edits)
        assertFalse(DocsWordCraftCommand.of(OfficeCommand.SELECT_ALL)!!.edits)
        DocsWordCraftCommand.of(OfficeCommand.UNDO)!!.json().let { assertEquals("edit.undo", it.getString("id")); assertEquals(0, it.getJSONObject("params").length()) }
    }

    @Test
    fun tableCommandsRunWordCraftsTableCommands() {
        assertEquals(
            listOf("table.insertRowAbove", "table.insertRowBelow", "table.insertColumnLeft", "table.insertColumnRight", "table.deleteRow",
                "table.deleteColumn", "table.deleteTable"),
            com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.entries.map { DocsWordCraftCommand.table(it).id },
        )
    }

    @Test
    fun formatValuesBecomeWordCraftParameters() {
        assertEquals("Georgia", DocsWordCraftCommand.font("Georgia")?.params?.getString("name"))
        assertNull(DocsWordCraftCommand.font(null))
        assertEquals(11.5, DocsWordCraftCommand.size(23)!!.params.getDouble("size"), 0.0)
        assertEquals("C00000", DocsWordCraftCommand.color("C00000").params.getString("color"))
        assertEquals("auto", DocsWordCraftCommand.color(null).params.getString("color"))
        for ((ooxml, wordcraft) in listOf("yellow" to "yellow", "green" to "brightGreen", "cyan" to "turquoise", "magenta" to "pink",
            "red" to "red", "blue" to "blue", "lightGray" to "gray25")) {
            assertEquals(ooxml, wordcraft, DocsWordCraftCommand.highlight(ooxml).params.getString("color"))
        }
        assertEquals("none", DocsWordCraftCommand.highlight(null).params.getString("color"))
        assertEquals(2, DocsWordCraftCommand.table(3, 2).params.getInt("cols"))
        val picture = DocsWordCraftCommand.picture(byteArrayOf(1, 2, 3), 144.0)
        assertEquals("insert.picture", picture.id)
        assertEquals("AQID", picture.params.getString("data"))
        assertEquals(144.0, picture.params.getDouble("width"), 0.0)
        assertFalse("Senko never sends WordCraft a path", picture.params.has("path"))
    }

    @Test
    fun wordCraftsSelectionRectsAreRead() {
        val json = JSONObject("""{"rects":[{"page":0,"x":72,"y":90,"width":100.5,"height":14},{"page":1,"x":72,"y":72,"width":40,"height":14},{"page":"x"}]}""")
        val rects = DocsSelectionRects.parse(json)
        assertEquals(listOf(0, 1), rects.map { it.first })
        assertEquals(DocsRect(72f, 90f, 100.5f, 14f), rects[0].second)
        assertTrue(DocsSelectionRects.parse(null).isEmpty())
    }

    @Test
    fun aSelectionOnOneLineIsOneRect() {
        val rects = DocsSelectionRects.rects(DocsCaret(0, 100f, 72f, 14f), DocsCaret(0, 160f, 72f, 14f), column = 72f to 540f, margins = 72f to 720f)
        assertEquals(listOf(0 to DocsRect(100f, 72f, 60f, 14f)), rects)
    }

    @Test
    fun aSelectionOverLinesAndPagesFillsTheColumns() {
        val rects = DocsSelectionRects.rects(DocsCaret(0, 300f, 700f, 14f), DocsCaret(1, 120f, 100f, 14f), column = 72f to 540f, margins = 72f to 720f)
        assertEquals(
            listOf(0 to DocsRect(300f, 700f, 240f, 14f), 0 to DocsRect(72f, 714f, 468f, 6f), 1 to DocsRect(72f, 72f, 468f, 28f),
                1 to DocsRect(72f, 100f, 48f, 14f)),
            rects,
        )
    }

    @Test
    fun caretsReadWordCraftJson() {
        assertEquals(DocsCaret(1, 72.5f, 90f, 14f), DocsCaret.from(JSONObject("""{"page":1,"x":72.5,"top":90,"height":14,"width":0}""")))
        assertNull(DocsCaret.from(null))
    }

    @Test
    fun wordCraftsParagraphStateReadsAsTheDocsModels() {
        assertEquals("both", DocsParagraphState.align("justify"))
        assertEquals("center", DocsParagraphState.align("center"))
        assertNull(DocsParagraphState.align(null))
        assertEquals(com.usesenko.app.office.docs.editor.DocsListKind.BULLET, DocsParagraphState.listKind("bullet"))
        assertEquals(com.usesenko.app.office.docs.editor.DocsListKind.NUMBER, DocsParagraphState.listKind("decimal"))
        assertNull(DocsParagraphState.listKind(null))
        assertEquals("superscript", DocsParagraphState.vertAlign(superscript = true, subscript = false))
        assertEquals("subscript", DocsParagraphState.vertAlign(superscript = false, subscript = true))
        assertNull(DocsParagraphState.vertAlign(superscript = false, subscript = false))
        assertEquals(22, DocsParagraphState.halfPoints(11.0))
        assertEquals(21, DocsParagraphState.halfPoints(10.5))
    }

    @Test
    fun theTextIndexMapsWordCraftsPositionsToUtf16Offsets() {
        val blocks = org.json.JSONArray("""[
            {"index":0,"type":"paragraph","text":"Café au lait"},
            {"index":1,"type":"table"},
            {"index":2,"type":"paragraph","text":"Done"}]""")
        val index = DocsTextIndex(blocks)
        assertEquals("Café au lait\n\uFFFC\nDone", index.text)
        // "Café" is 5 UTF-8 bytes and 4 UTF-16 units.
        assertEquals(4, index.offset(DocsPos(listOf(0), 5)))
        assertEquals(DocsPos(listOf(0), 5), index.position(4))
        assertEquals("one", index.text(index.offset(DocsPos(listOf(2), 1)), index.offset(DocsPos(listOf(2), 4))))
        assertEquals("the table maps to its one character", 13, index.offset(DocsPos(listOf(1, 0, 0, 0), 2)))
        assertEquals(DocsPos(listOf(2), 0), index.position(15))
        assertEquals(listOf("Café au lait", "Done"), index.paragraphTexts)
    }

    /** Task 7: the blocks Senko's edit changed, so the page can show them above the collapsed panel. */
    @Test
    fun theTextIndexFindsTheBlocksAnEditChanged() {
        fun index(vararg texts: String?) = DocsTextIndex(org.json.JSONArray().apply {
            texts.forEachIndexed { i, t -> put(org.json.JSONObject().put("index", i).put("type", if (t == null) "table" else "paragraph").apply { t?.let { put("text", it) } }) }
        })
        val before = index("Title", "One", null, "Two")
        assertEquals("appended at the end", 4..6, index("Title", "One", null, "Two", "Next", "A", "B").changedBlocks(before))
        assertEquals("one block replaced", 1..1, index("Title", "Uno", null, "Two").changedBlocks(before))
        assertEquals("inserted in the middle", 1..1, index("Title", "New", "One", null, "Two").changedBlocks(before))
        assertEquals("a deleted block: where it was", 1..1, index("Title", null, "Two").changedBlocks(before))
        assertEquals("deleted at the end: the last block", 2..2, index("Title", "One", null).changedBlocks(before))
        assertNull("nothing changed", index("Title", "One", null, "Two").changedBlocks(before))
    }
}
