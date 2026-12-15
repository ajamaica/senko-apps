package com.usesenko.app.images

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.images.ui.ImagesHistoryState
import com.usesenko.app.images.ui.historyRows
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

/** P3 History on the real engine (iOS twin: ImagesTests.testHistoryJump* and testSenkoEditsShowAsOneStep). */
class ImagesHistoryTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-history-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() { model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively() }

    private fun flush() { model.submit {}.get(); assertNull(model.state.value.error) }
    private fun document() = checkNotNull(model.state.value.document)
    private fun steps() = document().getJSONArray("history").length()
    private fun redoSteps() = document().optJSONArray("redoHistory")?.length() ?: 0
    private fun revision() = checkNotNull(model.state.value.identity).revision
    private fun jump(index: Int) { model.jumpHistory(index); flush() }

    /**
     * A row's tap: what Undo drops (Move's pending transform, an armed eyedropper, Crop's unapplied frame) goes first, then
     * one `senko.history.jump` lands on the step in one revision; the current row runs nothing.
     */
    @Test fun historyJumpDropsPendingAndLandsOnTarget() {
        model.submit {}.get(); model.create("History", 64, 64); flush()
        model.run("layer.new.layer"); flush()
        model.run("select.rect", JSONObject().put("x", 4).put("y", 4).put("width", 16).put("height", 16)); flush()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); flush()
        model.run("select.deselect"); flush()
        assertEquals(5, steps())
        assertEquals(ImagesHistoryState.CURRENT, model.state.value.historyRows().last().state)
        // A pending Move scale and an armed eyedropper.
        model.inspector(ImagesTools.Inspector.MOVE)
        val target = checkNotNull(model.state.value.transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w * 2, target.rect.h * 2), 0.0, model.state.value.identity); flush()
        assertNotNull(model.state.value.pending)
        model.sampling = ImagesSampling("brush") {}
        val before = revision()
        jump(1)
        assertNull(model.state.value.pending)
        assertNull(model.sampling)
        assertEquals(2, steps())
        assertEquals(1, document().getInt("historyIndex"))
        assertEquals(3, redoSteps())
        assertEquals("One revision for the whole jump", before + 1, revision())
        assertEquals(listOf(ImagesHistoryState.PAST, ImagesHistoryState.CURRENT, ImagesHistoryState.REDO, ImagesHistoryState.REDO, ImagesHistoryState.REDO),
            model.state.value.historyRows().map { it.state })
        // The current row runs nothing (the engine would still bump the revision).
        jump(1)
        assertEquals(before + 1, revision())
        // Out of range runs nothing either.
        jump(9); jump(-1)
        assertEquals(before + 1, revision())
        // Forward: the redo steps are applied.
        jump(3)
        assertEquals(4, steps())
        assertEquals(1, redoSteps())
        assertEquals(before + 2, revision())
        // Crop's unapplied frame is dropped too, then the jump runs.
        model.inspector(ImagesTools.Inspector.CROP)
        model.setCropRect(ImagesRect(8.0, 8.0, 20.0, 20.0))
        assertTrue(model.state.value.cropDirty())
        jump(0)
        assertFalse(model.state.value.cropDirty())
        assertEquals(1, steps())
        assertEquals(4, redoSteps())
        assertTrue(model.state.value.redo > 0); assertEquals(0, model.state.value.undo)
    }

    /** A jump while the worker is busy is refused and drops nothing (Move's pending transform stays). */
    @Test fun historyJumpWhileBusyLosesNothing() {
        model.submit {}.get(); model.create("History busy", 32, 32); flush()
        model.run("edit.fill", JSONObject().put("color", "#00ff00")); flush()
        model.inspector(ImagesTools.Inspector.MOVE)
        val target = checkNotNull(model.state.value.transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w / 2, target.rect.h / 2), 0.0, model.state.value.identity); flush()
        assertNotNull(model.state.value.pending)
        val gate = java.util.concurrent.CountDownLatch(1)
        val slow = model.submit { gate.await() }
        // The worker is held; a queued model action marks the model busy.
        model.run("select.all")
        while (!model.state.value.busy) Thread.sleep(1)
        model.jumpHistory(0)
        assertNotNull("A refused jump keeps Move's pending transform", model.state.value.pending)
        gate.countDown(); slow.get(); flush()
        assertEquals("The refused jump ran nothing", 0, redoSteps())
    }

    /** A floating piece goes back first, as Undo puts it back: the jump lands on the row's step, not one shifted by a Move step. */
    @Test fun historyJumpPutsAFloatingPieceBack() {
        model.submit {}.get(); model.create("History float", 32, 32, "white"); flush()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); flush()
        val filled = checkNotNull(model.state.value.preview)
        model.run("select.rect", JSONObject().put("x", 4).put("y", 4).put("width", 8).put("height", 8)); flush()
        model.run("select.float", JSONObject().put("dx", 5).put("dy", 0)); flush()
        assertEquals(3, steps())
        val before = revision()
        jump(1)
        assertEquals(2, steps())
        assertEquals(listOf("Rectangular Marquee"), document().getJSONArray("redoHistory").let { a -> (0 until a.length()).map { a.getString(it) } })
        assertEquals(before + 1, revision())
        assertTrue(filled.sameAs(model.state.value.preview))
    }

    /** An agent's batch (any number of commands) is one History row, labelled as Senko's edit. */
    @Test fun senkoEditsShowAsOneStep() {
        model.submit {}.get(); model.create("Senko history", 32, 24); flush()
        val live = checkNotNull(model.state.value.identity)
        val before = model.state.value.historyRows().size
        model.submit {
            model.editForAgent(live.project, live.revision, """[{"id":"image.adjustments.invert","params":{}},{"id":"edit.fill","params":{"color":"#336699"}},{"id":"image.adjustments.desaturate","params":{}}]""",
                model.versionForAgent(live.project))
        }.get()
        val rows = model.state.value.historyRows()
        assertEquals(before + 1, rows.size)
        assertEquals("Senko Edit", rows.last().label)
        assertEquals("Senko edit", rows.last().title)
        assertTrue(rows.last().senko)
        assertEquals(ImagesHistoryState.CURRENT, rows.last().state)
        assertFalse(rows.dropLast(1).any { it.senko })
    }
}
