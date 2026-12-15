package com.usesenko.app.images

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * P3 Layers panel, the pure parts (iOS twin: ImagesLayersTests): the row tree (indent, summary, collapse), the drop and
 * Move Up/Down rules, the drag's target, the rename rule and the throttled thumbnail loader.
 */
class ImagesLayerTreeTest {
    private val tree = JSONObject("""
    {"name":"Tree","width":10,"height":10,"activeLayer":3,"revision":4,
     "layers":[
      {"id":5,"name":"Group 1","kind":"Group","visible":true,"opacity":1,"blend":"Pass Through","hasMask":false,
       "selected":false,"expanded":true,"bounds":null,
       "locks":{"all":false,"position":false,"pixels":false,"transparency":false},
       "children":[
        {"id":3,"name":"Sky","kind":"Pixel","visible":true,"opacity":0.6,"blend":"Multiply","hasMask":true,"selected":true,
         "bounds":[0,0,10,4],"locks":{"all":false,"position":false,"pixels":false,"transparency":false}},
        {"id":4,"name":"Tone","kind":"Adjustment","visible":false,"opacity":1,"blend":"Normal","hasMask":false,
         "selected":false,"locks":{"all":false,"position":true,"pixels":false,"transparency":false}}]},
      {"id":2,"name":"Logo","kind":"Type","visible":true,"opacity":1,"blend":"Screen","hasMask":false,"selected":false},
      {"id":1,"name":"Background","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
       "bounds":[0,0,10,10],"locks":{"all":false,"position":true,"pixels":false,"transparency":true}}]}
    """)
    private val english = mapOf("Pixel" to "Pixel", "Group" to "Group", "Adjustment" to "Adjustment", "Type" to "Text")
    private fun summary(row: ImagesLayerRow) =
        ImagesLayerTree.summary(row, kind = { english[it] ?: it }, blend = { it }, percent = { "$it%" }, join = { a, b -> "$a · $b" })

    @Test fun rowsIndentGroupsAndSummariseBlendOpacity() {
        val rows = ImagesLayerTree.rows(tree, emptySet())
        assertEquals(listOf(5L, 3L, 4L, 2L, 1L), rows.map { it.id })
        assertEquals(listOf(0, 1, 1, 0, 0), rows.map { it.depth })
        assertEquals(listOf(true, false, false, false, false), rows.map { it.isGroup })
        assertTrue(rows[0].expanded)
        assertEquals("A group's Pass Through is its default, not shown", "Group", summary(rows[0]))
        assertEquals("Pixel · Multiply · 60%", summary(rows[1]))
        assertEquals("Adjustment", summary(rows[2]))
        assertEquals("Text · Screen", summary(rows[3]))
        assertEquals("Pixel", summary(rows[4]))
        assertEquals(listOf(false, true, false, false, false), rows.map { it.selected })
        assertEquals(listOf(true, true, false, true, true), rows.map { it.visible })
        assertEquals(listOf(false, false, false, false, true), rows.map { it.isBackground })
        assertEquals(listOf(false, false, true, false, true), rows.map { it.locked })
        assertEquals("Sky", rows[1].name)
        assertEquals(5L, rows[1].parent)
        assertNull(rows[3].parent)
        assertEquals(listOf(5L), rows[2].ancestors)
        assertEquals(listOf(0, 0, 1, 1, 2), rows.map { it.index })

        val collapsed = ImagesLayerTree.rows(tree, setOf(5L))
        assertEquals("A collapsed group hides its children", listOf(5L, 2L, 1L), collapsed.map { it.id })
        assertFalse(collapsed[0].expanded)
        assertTrue(ImagesLayerTree.rows(null, emptySet()).isEmpty())
    }

    /** Rows of [tree] (Group 1 ⊃ Sky, Tone; Logo; Background), 56 tall each, stacked from 0. */
    private fun frames(rows: List<ImagesLayerRow>) = rows.mapIndexed { i, row -> row.id to ImagesSpan(i * 56f, i * 56f + 56f) }.toMap()

    @Test fun illegalReorderIsRefusedWithoutChange() {
        val rows = ImagesLayerTree.rows(tree, emptySet())
        fun at(id: Long) = rows.indexOfFirst { it.id == id }
        // Onto itself, into or beside its own descendant.
        assertNull(ImagesLayerTree.drop(5, at(5), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(5, at(3), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(5, at(4), ImagesLayerDropEdge.BELOW, rows))
        // The Background never moves, nothing goes below it.
        assertNull(ImagesLayerTree.drop(1, at(2), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(2, at(1), ImagesLayerDropEdge.BELOW, rows))
        assertNull(ImagesLayerTree.drop(2, at(1), ImagesLayerDropEdge.INTO, rows))
        // Into a layer that is not a group; out of range; an unknown layer.
        assertNull(ImagesLayerTree.drop(2, at(3), ImagesLayerDropEdge.INTO, rows))
        assertNull(ImagesLayerTree.drop(2, rows.size, ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(99, at(2), ImagesLayerDropEdge.ABOVE, rows))
        // No-ops: already right there.
        assertNull(ImagesLayerTree.drop(2, at(1), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(3, at(5), ImagesLayerDropEdge.INTO, rows))
        assertNull(ImagesLayerTree.drop(3, at(4), ImagesLayerDropEdge.ABOVE, rows))
        assertNull(ImagesLayerTree.drop(4, at(3), ImagesLayerDropEdge.BELOW, rows))
        // Legal ones; a position-locked layer may restack (the engine decides).
        assertEquals(ImagesLayerDrop(5, "above"), ImagesLayerTree.drop(2, at(5), ImagesLayerDropEdge.ABOVE, rows))
        assertEquals(ImagesLayerDrop(5, "into"), ImagesLayerTree.drop(2, at(5), ImagesLayerDropEdge.INTO, rows))
        assertEquals(ImagesLayerDrop(1, "above"), ImagesLayerTree.drop(5, at(1), ImagesLayerDropEdge.ABOVE, rows))
        assertEquals(ImagesLayerDrop(3, "above"), ImagesLayerTree.drop(4, at(3), ImagesLayerDropEdge.ABOVE, rows))
    }

    @Test fun dropTargetSkipsTheDraggedRowAndEntersExpandedGroups() {
        var rows = ImagesLayerTree.rows(tree, emptySet())
        var spans = frames(rows).toMutableMap()
        // Dragging Group 1 (row 0) down: its own frame follows the finger and is never the target.
        spans[5] = ImagesSpan(3 * 56f + 30, 3 * 56f + 86)
        val down = checkNotNull(ImagesLayerTree.dropTarget(3 * 56f + 40, spans, rows, moving = 5))
        assertEquals(3 to ImagesLayerDropEdge.BELOW, down)
        assertEquals(ImagesLayerDrop(2, "below"), ImagesLayerTree.drop(5, down.first, down.second, rows))
        spans = frames(rows).toMutableMap()
        // Onto the Background's upper half: above it (legal); its lower half is refused by drop.
        assertEquals(4 to ImagesLayerDropEdge.ABOVE, ImagesLayerTree.dropTarget(4 * 56f + 10, spans, rows, 5))
        val under = checkNotNull(ImagesLayerTree.dropTarget(4 * 56f + 50, spans, rows, 5))
        assertNull(ImagesLayerTree.drop(5, under.first, under.second, rows))
        // Just below an expanded group's header is its top (into), and so is its middle.
        assertEquals(0 to ImagesLayerDropEdge.INTO, ImagesLayerTree.dropTarget(50f, spans, rows, 2))
        assertEquals(0 to ImagesLayerDropEdge.INTO, ImagesLayerTree.dropTarget(28f, spans, rows, 2))
        assertEquals(0 to ImagesLayerDropEdge.ABOVE, ImagesLayerTree.dropTarget(5f, spans, rows, 2))
        // A collapsed group's lower half is below the whole group.
        rows = ImagesLayerTree.rows(tree, setOf(5L))
        spans = frames(rows).toMutableMap()
        assertEquals(0 to ImagesLayerDropEdge.BELOW, ImagesLayerTree.dropTarget(50f, spans, rows, 2))
        // Past the ends: the nearest row; nothing laid out: none.
        assertEquals(0, ImagesLayerTree.dropTarget(-40f, spans, rows, 2)?.first)
        assertNull(ImagesLayerTree.dropTarget(10f, emptyMap(), rows, 2))
    }

    /**
     * A drop is carried as the target layer's id (never a row index) and the image identity the drag began on: rows that
     * change under the drag (collapse, a new layer) resolve against the new rows; a changed image refuses it.
     */
    @Test fun releaseResolvesAgainstCurrentRowsAndRefusesAStaleImage() {
        val project = java.util.UUID.randomUUID()
        val began = ImageIdentity(project, 1, 4)
        val before = ImagesLayerTree.rows(tree, emptySet())
        // Logo was aimed above Group 1, which was row 0.
        assertEquals(ImagesLayerDrop(5, "above"), ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, before, began, began))
        // A layer added on top shifts every row: the release still lands above Group 1 (an index would now mean the new layer).
        val added = JSONObject(tree.toString()).apply {
            getJSONArray("layers").let { layers ->
                val copy = org.json.JSONArray().put(JSONObject("""{"id":9,"name":"New","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal"}"""))
                for (i in 0 until layers.length()) copy.put(layers.get(i))
                put("layers", copy)
            }
        }
        val shifted = ImagesLayerTree.rows(added, emptySet())
        assertEquals(9L, shifted[0].id)
        assertEquals(ImagesLayerDrop(5, "above"), ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, shifted, began, began))
        // Collapsing (panel state, same image) hides the target: refused, nothing runs.
        val collapsed = ImagesLayerTree.rows(tree, setOf(5L))
        assertNull(ImagesLayerTree.release(2, 3, ImagesLayerDropEdge.ABOVE, collapsed, began, began))
        // The image changed under the drag (Senko, undo): refused.
        assertNull(ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, before, began, began.copy(revision = 5)))
        assertNull(ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, before, null, began))
        // A drop the rules refuse stays refused.
        assertNull(ImagesLayerTree.release(1, 2, ImagesLayerDropEdge.ABOVE, before, began, began))
    }

    /**
     * A drag that starts while a rename is open commits that rename first (on the worker, a new revision): the drag adopts
     * the identity the rename produced, so its own edit never refuses the drop; anything else (Senko, undo) still does.
     */
    @Test fun ownRenameIdentityIsAdoptedAndAForeignOneStillRefuses() {
        val project = java.util.UUID.randomUUID()
        val before = ImageIdentity(project, 1, 4)
        val renamed = before.copy(revision = 5)
        val rows = ImagesLayerTree.rows(tree, emptySet())
        // Only a rename that succeeded is an own edit (ImagesOwnEdit exists only then): adopted, the drop resolves.
        val began = ImagesLayerTree.adopt(before, ImagesOwnEdit(ranFrom = before, produced = renamed))
        assertEquals(renamed, began)
        assertEquals(ImagesLayerDrop(5, "above"), ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, rows, began, renamed))
        // A foreign edit after the rename: refused.
        assertNull(ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, rows, began, renamed.copy(revision = 6)))
        // The rename failed or was refused (stale because Senko edited first, empty name): no own edit, nothing adopted,
        // and the foreign identity now current refuses the drop.
        val foreign = before.copy(revision = 7)
        assertEquals(before, ImagesLayerTree.adopt(before, null))
        assertNull(ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, rows, ImagesLayerTree.adopt(before, null), foreign))
        // A rename that ran from another identity than the drag's is not this drag's own commit: not adopted, refused.
        val other = ImagesLayerTree.adopt(before, ImagesOwnEdit(ranFrom = before.copy(revision = 3), produced = renamed))
        assertEquals(before, other)
        assertNull(ImagesLayerTree.release(2, 5, ImagesLayerDropEdge.ABOVE, rows, other, renamed))
        // A drag with no identity adopts nothing.
        assertNull(ImagesLayerTree.adopt(null, ImagesOwnEdit(before, renamed)))
    }

    @Test fun moveUpDownStepOverSiblingsAndHideWhenRefused() {
        val rows = ImagesLayerTree.rows(tree, emptySet())
        fun at(id: Long) = rows.indexOfFirst { it.id == id }
        // Group 1 steps down over Logo (below it), not into its own first child; it is already the top.
        assertEquals(at(2) to ImagesLayerDropEdge.BELOW, ImagesLayerTree.moveDown(5, rows))
        assertNull(ImagesLayerTree.moveUp(5, rows))
        // Logo steps up over the whole group; down is the Background (refused).
        assertEquals(at(5) to ImagesLayerDropEdge.ABOVE, ImagesLayerTree.moveUp(2, rows))
        assertNull(ImagesLayerTree.moveDown(2, rows))
        // Inside the group: Sky and Tone only swap; neither leaves the group.
        assertEquals(at(4) to ImagesLayerDropEdge.BELOW, ImagesLayerTree.moveDown(3, rows))
        assertNull(ImagesLayerTree.moveUp(3, rows))
        assertEquals("A position-locked layer may restack", at(3) to ImagesLayerDropEdge.ABOVE, ImagesLayerTree.moveUp(4, rows))
        assertNull(ImagesLayerTree.moveDown(4, rows))
        assertNull("The Background never moves", ImagesLayerTree.moveUp(1, rows))
    }

    @Test fun renameTrimsAndRefusesEmpty() {
        assertEquals("Sky photo", ImagesLayerTree.renamed("  Sky photo \n", "Layer 1"))
        assertEquals("Sea", ImagesLayerTree.renamed("  Sea ", "Sky"))
        for (text in listOf("", "   ", "\n", " \t", "Sky", " Sky ")) assertNull(text, ImagesLayerTree.renamed(text, "Sky"))
    }

    /** A fake renderer whose calls can be held open, to see what runs, in which order, and how many at once. */
    private class Renders(private val hold: Boolean = false) {
        val calls = mutableListOf<Pair<Long, Long>>()
        var inFlight = 0; var maxInFlight = 0
        private val gates = ArrayDeque<CompletableDeferred<Unit>>()
        suspend fun render(id: Long, revision: Long): String {
            calls += id to revision
            inFlight++; maxInFlight = maxOf(maxInFlight, inFlight)
            try { if (hold) CompletableDeferred<Unit>().also { gates.addLast(it) }.await() } finally { inFlight-- }
            return "$id@$revision"
        }
        fun releaseOne() { gates.removeFirstOrNull()?.complete(Unit) }
    }

    @Test fun thumbnailLoaderCachesAndThrottles() = runTest {
        val renders = Renders()
        val loader = ImagesThumbnails<String>(this) { id, revision -> renders.render(id, revision) }
        val all = (1L..120L).toList(); val visible = all.subList(10, 18)
        loader.request(visible, revision = 1)
        advanceUntilIdle()
        assertTrue(loader.isIdle)
        assertEquals("Only the visible rows render, in order", visible, renders.calls.map { it.first })
        assertEquals("One render at a time", 1, renders.maxInFlight)
        assertEquals("12@1", loader.thumbnail(12))
        assertNull(loader.thumbnail(50))
        // Same revision: cached.
        loader.request(visible, revision = 1)
        advanceUntilIdle()
        assertEquals(8, renders.calls.size)
        // A new revision renders again; the old image shows meanwhile.
        loader.request(visible, revision = 2)
        assertEquals("12@1", loader.thumbnail(12))
        advanceUntilIdle()
        assertEquals(16, renders.calls.size)
        assertTrue(renders.calls.takeLast(8).all { it.second == 2L })
        assertEquals("12@2", loader.thumbnail(12))
        // Layers no longer in the document drop out of the cache; the rest stay.
        loader.retain(visible.drop(4).toSet())
        assertNull(loader.thumbnail(12)); assertEquals("16@2", loader.thumbnail(16))
        loader.request(visible, revision = 2)
        advanceUntilIdle()
        assertEquals("pruned layers render again when they come back", 20, renders.calls.size)
        // A failed render (a stale revision) leaves nothing cached and the loader idle.
        val failing = ImagesThumbnails<String>(this) { _, _ -> throw IllegalStateException("stale") }
        failing.request(listOf(1, 2), revision = 3)
        advanceUntilIdle()
        assertTrue(failing.isIdle); assertNull(failing.thumbnail(1))
    }

    @Test fun thumbnailLoaderNewestRequestReplacesTheQueueAndResetForgets() = runTest {
        val renders = Renders(hold = true)
        val loader = ImagesThumbnails<String>(this) { id, revision -> renders.render(id, revision) }
        val all = (1L..120L).toList()
        loader.request(all.subList(0, 8), revision = 3)
        advanceUntilIdle()
        assertEquals(listOf(1L to 3L), renders.calls)
        // A scroll replaces the queue: only the render already running finishes.
        loader.request(all.subList(100, 108), revision = 3)
        repeat(9) { renders.releaseOne(); advanceUntilIdle() }
        assertTrue(loader.isIdle)
        assertEquals(listOf(1L) + all.subList(100, 108), renders.calls.map { it.first })
        assertEquals(1, renders.maxInFlight)
        assertNotNull(loader.thumbnail(1)); assertNotNull(loader.thumbnail(101))
        // Reset (another canvas): nothing cached applies, and a render in flight then never lands.
        loader.request(listOf(110), revision = 4)
        advanceUntilIdle()
        loader.reset()
        renders.releaseOne(); advanceUntilIdle()
        assertNull(loader.thumbnail(101)); assertNull(loader.thumbnail(110))
        assertTrue(loader.isIdle)
    }

    /**
     * The canvas bar's chip includes the selected layer's thumbnail without replacing the rows' queue, whichever asks first;
     * a newer revision starts a fresh queue and reset forgets what was included.
     */
    @Test fun thumbnailIncludeKeepsTheRowsQueue() = runTest {
        val renders = Renders(hold = true)
        val loader = ImagesThumbnails<String>(this) { id, revision -> renders.render(id, revision) }
        loader.request(listOf(1, 2, 3), revision = 5)
        loader.include(40, revision = 5)
        repeat(5) { renders.releaseOne(); advanceUntilIdle() }
        assertTrue(loader.isIdle)
        assertEquals(setOf(1L, 2L, 3L, 40L), renders.calls.map { it.first }.toSet())
        assertEquals("40@5", loader.thumbnail(40))
        // Included first, then the rows ask: both still render.
        loader.include(41, revision = 6)
        loader.request(listOf(1, 2), revision = 6)
        repeat(5) { renders.releaseOne(); advanceUntilIdle() }
        assertEquals("41@6", loader.thumbnail(41)); assertEquals("2@6", loader.thumbnail(2))
        // Cached at the revision: nothing renders again.
        val before = renders.calls.size
        loader.include(41, revision = 6); advanceUntilIdle()
        assertEquals(before, renders.calls.size)
        assertTrue(loader.isIdle)
    }
}
