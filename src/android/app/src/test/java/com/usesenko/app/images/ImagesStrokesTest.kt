package com.usesenko.app.images

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

class ImagesStrokesTest {
    private val project = UUID.randomUUID()
    private fun at(revision: Long) = ImageIdentity(project, 1, revision)

    @Test fun beginCapturesIdentityAndContextAndCommitsWithItAsDraft() {
        val strokes = ImagesStrokes<String>()
        val stroke = strokes.begin(at(4), "path at 4", rebasable = false)
        assertEquals(at(4), stroke.identity)
        assertEquals("path at 4", stroke.context)
        assertEquals(ImagesStrokes.End.Run(stroke, at(4)), strokes.end(stroke, at(4), busy = false))
        // A non-rebasable stroke never marks a commit in flight.
        assertNull(strokes.running)
    }

    @Test fun aChangeUnderTheStrokeCancelsIt() {
        val strokes = ImagesStrokes<Unit>()
        val path = strokes.begin(at(4), Unit, rebasable = false)
        // Senko (or undo) moved the image on: the drag stops and the end never commits old geometry.
        assertFalse(strokes.valid(path, at(5)))
        assertEquals(ImagesStrokes.End.Cancelled(path), strokes.end(path, at(5), busy = false))
        val paint = strokes.begin(at(4), Unit, rebasable = true)
        assertFalse(strokes.valid(paint, at(5)))
        assertEquals(ImagesStrokes.End.Cancelled(paint), strokes.end(paint, at(5), busy = false))
    }

    @Test fun aQuickSecondStrokeQueuesAndRunsAfterTheFirstWithItsOwnDraft() {
        val strokes = ImagesStrokes<Unit>()
        val first = strokes.begin(at(4), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Run(first, at(4)), strokes.end(first, at(4), busy = false))
        assertEquals(at(4), strokes.running)
        // The second stroke begins while the first is still committing (the model still reads 4, or already 5).
        val second = strokes.begin(at(4), Unit, rebasable = true)
        assertTrue(strokes.valid(second, at(4)))
        assertTrue(strokes.valid(second, at(5)))
        assertEquals(ImagesStrokes.End.Queued(second), strokes.end(second, at(5), busy = true))
        // Only one waits: a third is dropped rather than reordered.
        val third = strokes.begin(at(4), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Cancelled(third), strokes.end(third, at(5), busy = true))
        assertNull(strokes.next(at(5), busy = true))
        // The first commit finished at 5: the queued stroke follows it, with 5 as its draft.
        strokes.committed(at(4), at(5))
        assertNull(strokes.running)
        assertEquals(ImagesStrokes.End.Run(second, at(5)), strokes.next(at(5), busy = false))
        assertNull(strokes.queued)
        assertNull(strokes.next(at(5), busy = false))
    }

    @Test fun aQueuedStrokeIsDroppedWhenSomethingElseChangedTheImage() {
        val strokes = ImagesStrokes<Unit>()
        val first = strokes.begin(at(4), Unit, rebasable = true)
        strokes.end(first, at(4), busy = false)
        val second = strokes.begin(at(4), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Queued(second), strokes.end(second, at(4), busy = true))
        strokes.committed(at(4), at(5))
        // Senko edited after the first commit (6): the queued stroke is stale, not written over it.
        assertEquals(ImagesStrokes.End.Cancelled(second), strokes.next(at(6), busy = false))
        // A failed first commit (unchanged revision) records nothing to follow.
        val a = strokes.begin(at(6), Unit, rebasable = true)
        strokes.end(a, at(6), busy = false)
        strokes.committed(at(6), at(6))
        val b = strokes.begin(at(6), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Run(b, at(6)), strokes.end(b, at(6), busy = false))
    }

    @Test fun pathsAndMoveNeverQueueOrRebase() {
        val strokes = ImagesStrokes<Unit>()
        val paint = strokes.begin(at(4), Unit, rebasable = true)
        strokes.end(paint, at(4), busy = false)
        val path = strokes.begin(at(4), Unit, rebasable = false)
        assertFalse(strokes.valid(path, at(5)))
        assertEquals(ImagesStrokes.End.Cancelled(path), strokes.end(path, at(4), busy = true))
        strokes.committed(at(4), at(5))
        assertNull(strokes.draft(path, at(5)))
    }

    @Test fun firstCommitRejectedStaleWhileTheIdentityMovedCancelsTheQueuedStroke() {
        val strokes = ImagesStrokes<Unit>()
        val first = strokes.begin(at(4), Unit, rebasable = true)
        strokes.end(first, at(4), busy = false)
        val second = strokes.begin(at(4), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Queued(second), strokes.end(second, at(4), busy = true))
        // An agent edit ran first on the worker (4 → 5) and the canvas commit failed stale: nothing to follow.
        strokes.committed(at(4), null)
        assertNull(strokes.running)
        assertEquals(ImagesStrokes.End.Cancelled(second), strokes.next(at(5), busy = false))
        assertNull(strokes.draft(second, at(5)))
    }

    @Test fun aCommitDroppedWhileBusyRecordsNoRebase() {
        val strokes = ImagesStrokes<Unit>()
        val first = strokes.begin(at(4), Unit, rebasable = true)
        strokes.end(first, at(4), busy = false)
        // Dropped (the model was busy with other work): done reports no identity.
        strokes.committed(at(4), null)
        assertNull(strokes.running)
        // The image later moved to 5 by someone else: a stroke drawn on 4 is stale, not rebased onto it.
        val second = strokes.begin(at(4), Unit, rebasable = true)
        assertFalse(strokes.valid(second, at(5)))
        assertEquals(ImagesStrokes.End.Cancelled(second), strokes.end(second, at(5), busy = false))
        // Still on 4, it commits as itself.
        val third = strokes.begin(at(4), Unit, rebasable = true)
        assertEquals(ImagesStrokes.End.Run(third, at(4)), strokes.end(third, at(4), busy = false))
    }
}
