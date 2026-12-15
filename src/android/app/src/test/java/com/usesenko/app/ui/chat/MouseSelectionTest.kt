package com.usesenko.app.ui.chat

import androidx.compose.ui.geometry.Offset
import com.usesenko.app.ui.chat.text.SelectionGestures
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mouse selection in the chat: what a right-click is "inside", the context menu, and double-clicks. */
class MouseSelectionTest {

    private fun shard(message: String, index: Int) = TextShardId(message, "mdblock:$message:$index")

    private fun at(message: String, index: Int, offset: Int) = TextPosition(shard(message, index), offset)

    private fun controller(from: TextPosition, to: TextPosition) =
        SelectionController().apply { selection.value = TextSelection(from, to) }

    @Test
    fun `within one shard both ends are inside`() {
        val c = controller(at("m1", 0, 5), at("m1", 0, 20))
        for (offset in listOf(5, 12, 20)) assertTrue("offset $offset", c.selectionContains(at("m1", 0, offset)))
        for (offset in listOf(4, 21)) assertFalse("offset $offset", c.selectionContains(at("m1", 0, offset)))
    }

    @Test
    fun `another shard is outside a single-shard selection`() {
        val c = controller(at("m1", 0, 5), at("m1", 0, 20))
        assertFalse(c.selectionContains(at("m1", 1, 10)))
    }

    @Test
    fun `a backwards drag selects the same range`() {
        val c = controller(at("m1", 0, 20), at("m1", 0, 5))
        assertTrue(c.selectionContains(at("m1", 0, 12)))
        assertFalse(c.selectionContains(at("m1", 0, 25)))
    }

    @Test
    fun `across shards the first and last are partial and the middle is whole`() {
        val c = controller(at("m1", 0, 10), at("m1", 2, 4))
        assertTrue(c.selectionContains(at("m1", 0, 30)))
        assertFalse(c.selectionContains(at("m1", 0, 3)))
        assertTrue(c.selectionContains(at("m1", 2, 1)))
        assertFalse(c.selectionContains(at("m1", 2, 9)))
        assertTrue(c.selectionContains(at("m1", 1, 0)))
        assertTrue(c.selectionContains(at("m1", 1, 999)))
    }

    @Test
    fun `a shard after the selection is outside`() {
        val c = controller(at("m1", 1, 0), at("m1", 2, 4))
        assertFalse(c.selectionContains(at("m1", 5, 0)))
    }

    @Test
    fun `without a selection nothing is inside`() {
        assertFalse(SelectionController().selectionContains(at("m1", 0, 0)))
    }

    @Test
    fun `across messages with nothing on screen the order is unknown so nothing is inside`() {
        val c = controller(at("m1", 0, 0), at("m2", 0, 5))
        assertFalse(c.selectionContains(at("m1", 0, 2)))
    }

    @Test
    fun `a right-click remembers where the menu opens`() {
        val where = Offset(120f, 340f)
        val c = SelectionController().apply { requestContextMenu(where) }
        assertEquals(where, c.contextMenuRequest.value)
    }

    /** A five-character selection with its context menu open. */
    private fun selectionWithMenu() =
        controller(at("m1", 0, 0), at("m1", 0, 5)).apply { requestContextMenu(Offset(10f, 10f)) }

    @Test
    fun `clearing the selection also closes the menu`() {
        val c = selectionWithMenu()
        c.clearSelection()
        assertNull(c.contextMenuRequest.value)
        assertNull(c.selection.value)
    }

    @Test
    fun `closing the menu keeps the selection`() {
        val c = selectionWithMenu()
        c.dismissContextMenu()
        assertNull(c.contextMenuRequest.value)
        assertEquals(TextSelection(at("m1", 0, 0), at("m1", 0, 5)), c.selection.value)
    }

    @Test
    fun `a new controller is not in mouse mode`() {
        assertFalse(SelectionController().selectionFromMouse.value)
    }

    private fun doubleClick(lastMs: Long, last: Offset, downMs: Long, down: Offset) =
        SelectionGestures.isDoubleClick(lastMs, downMs, timeoutMs = 300, distancePx = (down - last).getDistance(), slopPx = 8f)

    @Test
    fun `a quick second click in place is a double-click`() {
        assertTrue(doubleClick(1000, Offset(50f, 50f), 1100, Offset(50f, 50f)))
    }

    @Test
    fun `a slow second click is not`() {
        assertFalse(doubleClick(1000, Offset(50f, 50f), 1400, Offset(50f, 50f)))
    }

    @Test
    fun `a second click far away is not`() {
        assertFalse(doubleClick(1000, Offset(50f, 50f), 1100, Offset(300f, 50f)))
    }

    @Test
    fun `a small drift between clicks still pairs`() {
        assertTrue(doubleClick(1000, Offset(50f, 50f), 1100, Offset(56f, 54f)))
    }

    @Test
    fun `the first click ever is never a double-click`() {
        assertFalse(doubleClick(0, Offset(0f, 0f), 100, Offset(50f, 50f)))
    }

    @Test
    fun `a quick click in place with no previous click is not a double-click`() {
        assertFalse(doubleClick(0, Offset(50f, 50f), 100, Offset(50f, 50f)))
    }
}
