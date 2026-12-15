package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.SelectionController
import com.usesenko.app.ui.chat.SelectionController.Handle
import com.usesenko.app.ui.chat.TextPosition
import com.usesenko.app.ui.chat.TextSelection
import com.usesenko.app.ui.chat.TextShard
import com.usesenko.app.ui.chat.TextShardId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Selection rules, geometry on fixed grid layouts, popup placement and menus. */
class SelectionPureTypesTest {

    private fun id(m: String, s: String) = TextShardId(m, s)

    // ── rules ─────────────────────────────────────────────────────────────

    @Test
    fun `a long-press takes the clause, a cell takes itself`() {
        val text = "Hello world. Second one!"
        assertEquals("Hello world.", SelectionRules.clauseAt(text, 3).let { text.substring(it.first, it.second) })
        assertEquals("Second one!", SelectionRules.clauseAt(text, 15).let { text.substring(it.first, it.second) })
        assertEquals(0 to 1, SelectionRules.clauseAt(". ", 0))
        assertEquals(2 to 8, SelectionRules.wholeCell("  a, b c  "))
        assertNull(SelectionRules.wholeCell(" \n "))
    }

    @Test
    fun `order keys and reading order`() {
        assertEquals(3, SelectionRules.orderKey(id("m", "mdblock:m:3")))
        assertNull(SelectionRules.orderKey(id("m", "text:b#2")))
        val a = TextPosition(id("m", "mdblock:m:2"), 0)
        val b = TextPosition(id("m", "mdblock:m:1"), 9)
        assertEquals(b to a, SelectionRules.ordered(a, b) { null })
        val x = TextPosition(id("m", "x"), 0)
        val y = TextPosition(id("m", "y"), 0)
        assertNull(SelectionRules.ordered(x, y) { if (it.shardId == "x") 5f else null })
        assertEquals(y to x, SelectionRules.ordered(x, y) { if (it.shardId == "x") 5f else 1f })
        assertTrue(SelectionRules.isBetween(a.shard, b.shard, id("m", "mdblock:m:1")) { null })
        assertFalse(SelectionRules.isBetween(x.shard, y.shard, id("m", "z")) { null })
    }

    @Test
    fun `walk and splice`() {
        val p = TextPosition(id("m", "a"), 2)
        val q = TextPosition(id("m", "c"), 3)
        val onScreen = listOf(id("m", "a") to "first", id("m", "b") to "middle", id("m", "c") to "last one")
        assertEquals("rst\nmiddle\nlas", SelectionRules.walk(p, q, onScreen))
        val md = "first\n```\ncode\n```\nlast one"
        assertEquals("rst\n```\ncode\n```\nlas", SelectionRules.spliceAcrossBlocks(md, "first", "last one", p, q))
        assertNull(SelectionRules.spliceAcrossBlocks("first\n\nlast one", "first", "last one", p, q))
        assertNull(SelectionRules.spliceAcrossBlocks(null, "first", "last one", p, q))
        assertEquals("bc", SelectionRules.slice("abcd", 3, 1))
    }

    // ── geometry on a 10×20 grid ──────────────────────────────────────────

    @Test
    fun `handle points and boxes`() {
        val layout = GridLayout("abc\ndefg")
        val origin = Offset(100f, 200f)
        assertEquals(Offset(110f, 220f), SelectionGeometry.handlePoint(layout, origin, 1, start = true))
        assertEquals(Offset(120f, 220f), SelectionGeometry.handlePoint(layout, origin, 2, start = false))
        assertEquals(Offset(140f, 240f), SelectionGeometry.handlePoint(layout, origin, 99, start = false))
        assertNull(SelectionGeometry.handlePoint(layout, Offset.Zero, 1, start = true))
        assertNull(SelectionGeometry.handlePoint(GridLayout(""), origin, 0, start = true))
        assertEquals(Rect(130f, 220f, 140f, 240f), SelectionGeometry.handleBox(layout, origin, 8, start = false))
    }

    @Test
    fun `highlight extends non-final lines to the line edge`() {
        val layout = GridLayout("abcd\nef\nghij")
        val rects = SelectionGeometry.highlightRects(layout, 2, 9, endsHere = true)
        assertEquals(listOf(Rect(20f, 0f, 40f, 20f), Rect(0f, 20f, 20f, 40f), Rect(0f, 40f, 10f, 60f)), rects)
        val open = SelectionGeometry.highlightRects(layout, 9, 2, endsHere = false)
        assertEquals(Rect(0f, 40f, 40f, 60f), open.last())
        assertTrue(SelectionGeometry.highlightRects(layout, 3, 3, endsHere = true).isEmpty())
    }

    @Test
    fun `nearest shard picks the containing one, else the closest centre`() {
        val shards = listOf(Offset(0f, 0f) to IntSize(100, 40), Offset(0f, 100f) to IntSize(100, 40))
        assertEquals(1 to Offset(5f, 10f), SelectionGeometry.nearest(shards, Offset(5f, 110f)))
        assertEquals(1 to Offset(100f, 40f), SelectionGeometry.nearest(shards, Offset(300f, 300f)))
        assertEquals(0 to Offset(0f, 40f), SelectionGeometry.nearest(shards, Offset(-5f, 70f)))
        assertNull(SelectionGeometry.nearest(emptyList(), Offset.Zero))
    }

    @Test
    fun `grabbing a handle`() {
        assertEquals(true, SelectionGeometry.grabbedStart(10f, 10f, 48f))
        assertEquals(false, SelectionGeometry.grabbedStart(30f, 10f, 48f))
        assertNull(SelectionGeometry.grabbedStart(80f, Float.MAX_VALUE, 48f))
        assertEquals(0f, SelectionGeometry.grabDistance(Offset(10f, 10f), Offset(10f, 34f), 48f))
    }

    @Test
    fun `controller geometry on grid layouts`() {
        val c = SelectionController()
        val a = id("m", "mdblock:m:0")
        val b = id("m", "mdblock:m:1")
        c.register(TextShard(a, "hello world", GridLayout("hello world"), { Offset(10f, 10f) }, { IntSize(110, 20) }))
        c.register(TextShard(b, "next\nline", GridLayout("next\nline"), { Offset(10f, 50f) }, { IntSize(40, 40) }))
        assertEquals(TextPosition(a, 3), c.hitTestStrict(Offset(42f, 15f)))
        assertNull(c.hitTestStrict(Offset(42f, 35f)))
        assertEquals(TextPosition(b, 9), c.hitTest(Offset(500f, 500f)))
        c.selection.value = TextSelection(TextPosition(b, 2), TextPosition(a, 6))
        assertEquals(Offset(70f, 30f), c.handleAnchor(Handle.Start))
        assertEquals(Offset(30f, 70f), c.handleAnchor(Handle.End))
        assertEquals(50f, c.handlesCenterX())
        assertEquals(Rect(20f, 50f, 30f, 70f), c.visibleSelectionEndLineRect())
        assertEquals(Rect(10f, 10f, 120f, 70f), c.visibleSelectionWindowRect())
        assertEquals(Handle.End, c.grabHandleAt(Offset(30f, 90f), 48f))
        assertEquals("world\nne", c.selectedPlainText())
    }

    // ── popups, gestures, menus ──────────────────────────────────────────

    @Test
    fun `selection toolbar placement`() {
        val window = IntSize(1000, 2000)
        val popup = IntSize(400, 100)
        assertEquals(IntOffset(300, 352), SelectionPopups.selectionToolbar(IntRect(400, 500, 600, 540), null, null, false, window, popup))
        assertEquals(IntOffset(300, 588), SelectionPopups.selectionToolbar(IntRect(400, 100, 600, 540), null, null, false, window, popup))
        assertEquals(IntOffset(300, 548), SelectionPopups.selectionToolbar(IntRect(400, 500, 600, 540), null, null, true, window, popup))
        assertEquals(IntOffset(300, 12), SelectionPopups.selectionToolbar(SelectionPopups.OFF_SCREEN, null, null, false, window, popup))
        assertEquals(IntOffset(0, 8), SelectionPopups.selectionToolbar(SelectionPopups.OFF_SCREEN, null, null, true, window, popup))
        assertEquals(IntOffset(600, 1842), SelectionPopups.selectionToolbar(IntRect(900, 1990, 990, 2000), null, 990f, false, window, popup))
    }

    @Test
    fun `toolbar anchor priority`() {
        val line = Rect(1f, 2f, 3f, 4f)
        assertEquals(Rect(5f, 6f, 5f, 6f), SelectionPopups.toolbarAnchor(Offset(5f, 6f), Handle.Start, { line }, { null }, { null }))
        assertEquals(line, SelectionPopups.toolbarAnchor(null, Handle.End, { line }, { null }, { null }))
        assertEquals(line, SelectionPopups.toolbarAnchor(null, Handle.End, { null }, { line }, { null }))
        assertTrue(SelectionPopups.hidesToolbar(null, Rect(1f, 1f, 1f, 1f)))
        assertFalse(SelectionPopups.hidesToolbar(Offset(1f, 1f), Rect(1f, 1f, 1f, 1f)))
        assertEquals(SelectionPopups.OFF_SCREEN, SelectionPopups.toIntAnchor(null))
        assertEquals(7f, SelectionPopups.toolbarCenterX(null, null, { null }) { 7f })
        assertEquals(15f, SelectionPopups.midpoint(Offset(10f, 0f), Offset(20f, 0f)))
        assertEquals(20f, SelectionPopups.midpoint(null, Offset(20f, 0f)))
    }

    @Test
    fun `handles freeze while dragging`() {
        val live = Offset(1f, 1f) to Offset(2f, 2f)
        val frozen = SelectionPopups.freeze(true, null to null, live)
        assertEquals(live, frozen)
        assertEquals(live, SelectionPopups.freeze(true, frozen, Offset(9f, 9f) to null))
        assertEquals(null to null, SelectionPopups.freeze(false, frozen, live))
        assertEquals("a".repeat(37) + "…", SelectionPopups.preview("a".repeat(41)))
        assertEquals("a".repeat(40), SelectionPopups.preview("a".repeat(40)))
    }

    @Test
    fun `edge auto-scroll and gesture decisions`() {
        assertEquals(-14f, EdgeAutoScroll.delta(0f, 1000, false))
        assertEquals(7f, EdgeAutoScroll.delta(960f, 1000, false))
        assertEquals(-7f, EdgeAutoScroll.delta(960f, 1000, true))
        assertEquals(0f, EdgeAutoScroll.delta(500f, 1000, false))
        assertEquals(SelectionGestures.Wait.Tap, SelectionGestures.whileWaiting(false, 100f, 8f))
        assertEquals(SelectionGestures.Wait.Scroll, SelectionGestures.whileWaiting(true, 8f, 8f))
        assertEquals(SelectionGestures.Wait.Continue, SelectionGestures.whileWaiting(true, 7f, 8f))
        assertTrue(SelectionGestures.isDoubleClick(1000, 1300, 300, 16f, 8f))
        assertFalse(SelectionGestures.isDoubleClick(0, 100, 300, 0f, 8f))
        assertFalse(SelectionGestures.isDoubleClick(1000, 1301, 300, 0f, 8f))
        assertFalse(SelectionGestures.isDoubleClick(1000, 1100, 300, 17f, 8f))
        assertTrue(SelectionGestures.dragBegins(true, 0f, 8f))
        assertFalse(SelectionGestures.tapClears(true, false))
    }

    @Test
    fun `menu plans`() {
        val full = SelectionMenus.selectionBar(true, true, true, true).map { it.action }
        assertEquals(
            listOf(SelectionMenus.Action.Copy, SelectionMenus.Action.CopyFullText, SelectionMenus.Action.ReadAloudGroup, SelectionMenus.Action.AddToInput, SelectionMenus.Action.CopyTable, SelectionMenus.Action.CopyTableImage),
            full,
        )
        val single = SelectionMenus.selectionBar(false, true, false, false)
        assertEquals(SelectionMenus.Action.ReadFromStart, single[2].action)
        assertEquals(2, SelectionMenus.selectionBar(false, false, false, false).size)
        assertEquals(
            listOf(SelectionMenus.Action.Copy, SelectionMenus.Action.ReadSelection, SelectionMenus.Action.CopyFullMarkdown, SelectionMenus.Action.CopyFullRichText, SelectionMenus.Action.CopyFullPlainText),
            SelectionMenus.textToolbarRow(canAddToInput = false, canReadAloud = true, canReadFromStart = false, knowsMessage = true, hasTable = false),
        )
    }
}
