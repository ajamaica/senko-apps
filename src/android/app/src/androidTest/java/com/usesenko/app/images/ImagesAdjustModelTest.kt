package com.usesenko.app.images

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ImagesAdjustDial.EXPOSURE
import com.usesenko.app.images.ImagesAdjustDial.SATURATION
import com.usesenko.app.images.ImagesAdjustDial.VIBRANCE
import com.usesenko.app.images.ui.ImagesAdjustDrag
import com.usesenko.app.images.ui.historyRows
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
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
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/**
 * Adjust's session on the real engine (iOS twin: the model tests in ImagesAdjustTests): one labelled "Adjust" step (action
 * 26) that one Undo removes, every commit site, the exactly-once rules, outside revisions, blocked layers and the look tiles
 * (action 25, a read).
 */
class ImagesAdjustModelTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-adjust-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)
    private val main = InstrumentationRegistry.getInstrumentation()

    @After fun tearDown() {
        main.runOnMainSync { model.dropAsk() }
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { model.submit {}.get(); main.waitForIdleSync(); model.submit {}.get() }
    private fun clean() { flush(); assertNull(model.state.value.error) }
    private fun state() = model.state.value
    private fun history(): List<String> = state().historyRows().filter { it.state != com.usesenko.app.images.ui.ImagesHistoryState.REDO }.map { it.label }
    private fun redo(): List<String> = state().historyRows().filter { it.state == com.usesenko.app.images.ui.ImagesHistoryState.REDO }.map { it.label }
    private fun active() = checkNotNull(state().document).getLong("activeLayer")
    private fun revision() = checkNotNull(state().identity).revision

    /** A 64×64 image with a red-filled pixel layer (active) over a white Background. */
    private fun image(title: String = "Adjust") {
        model.submit {}.get(); model.create(title, 64, 64, "white"); clean()
        model.run("layer.new.layer"); clean()
        model.run("select.all"); clean()
        model.run("edit.fill", JSONObject().put("color", "#cc3322")); clean()
        model.run("select.deselect"); clean()
        assertTrue("an unlocked pixel layer", state().adjustEligible)
    }
    private fun commit(): Boolean = runBlocking { model.commitAdjustAndWait() }.also { flush() }
    private fun pend() { model.setAdjust(EXPOSURE, 1.0, final = true); model.setAdjust(VIBRANCE, 20.0, final = true); assertTrue(state().adjust.isPending) }
    private fun onMain(block: () -> Unit) = main.runOnMainSync(block)
    private fun adjustSteps() = history().count { it == ImagesAdjustRules.HISTORY_LABEL }

    @Test fun doneCommitsOneAdjustStepAndOneUndoRestores() {
        image()
        val before = history()
        val pixels = checkNotNull(state().snapshot).bitmap.getPixel(32, 32)
        pend(); model.setAdjustLook(ImagesAdjustLook.WARM)
        assertTrue(commit())
        assertNull(state().error)
        assertEquals(before + "Adjust", history())
        assertFalse(state().adjust.isPending)
        val adjusted = checkNotNull(state().snapshot).bitmap.getPixel(32, 32)
        assertTrue("the pixels changed", adjusted != pixels)
        model.apply("""{"op":"undo"}"""); clean()
        assertEquals(before, history())
        assertEquals(listOf("Adjust"), redo())
        assertEquals(pixels, checkNotNull(state().snapshot).bitmap.getPixel(32, 32))
    }

    @Test fun nothingPendingIsASuccessAndCommitsNothing() {
        image()
        val before = history()
        assertTrue(commit())
        assertEquals(before, history())
    }

    @Test fun commitTwiceRunsOnce() {
        image(); pend()
        val a = CompletableFuture<Boolean>(); val b = CompletableFuture<Boolean>()
        onMain { model.commitAdjust { a.complete(it) }; model.commitAdjust { b.complete(it) } }
        assertTrue(a.get(10, TimeUnit.SECONDS)); assertTrue(b.get(10, TimeUnit.SECONDS)); clean()
        assertEquals(1, adjustSteps())
    }

    @Test fun doneRacingAToolSwitchCommitsOnce() {
        image(); model.inspector(ImagesTools.Inspector.ADJUST); pend()
        onMain { model.commitAdjust(); model.inspector(ImagesTools.Inspector.NONE) }
        clean()
        assertEquals(1, adjustSteps())
    }

    @Test fun anEditQueuedBehindTheCommitStillLands() {
        image(); pend()
        onMain { model.commitAdjust(); model.run("layer.new.layer") }
        clean()
        // The adjustment first, then the edit that queued behind it.
        assertEquals("Adjust", history()[history().size - 2])
        assertTrue(history().last() != "Adjust")
        assertEquals(1, adjustSteps())
    }

    @Test fun undoRightAfterDoneWaitsAndUndoesTheAdjustment() {
        image()
        val before = history()
        pend()
        onMain { model.commitAdjust(); model.apply("""{"op":"undo"}""") }
        clean()
        assertEquals(before, history())
        assertEquals(listOf("Adjust"), redo())
    }

    @Test fun undoWithValuesPendingResetsAndLeavesHistory() {
        image()
        val before = history(); val rev = revision()
        pend()
        assertTrue(state().canUndoNow)
        model.apply("""{"op":"undo"}"""); clean()
        assertFalse(state().adjust.isPending)
        assertEquals(before, history()); assertEquals(rev, revision())
    }

    @Test fun redoAndHistoryJumpsWaitWhileValuesArePending() {
        image()
        model.apply("""{"op":"undo"}"""); clean()
        val before = history(); val redoBefore = redo()
        pend()
        assertFalse(state().canRedoNow)
        model.apply("""{"op":"redo"}"""); clean()
        val jumped = CompletableFuture<ImageIdentity?>()
        model.jumpHistory(0) { jumped.complete(it) }
        assertNull(jumped.get(5, TimeUnit.SECONDS)); clean()
        assertEquals(before, history()); assertEquals(redoBefore, redo())
        assertTrue(state().adjust.isPending)
    }

    @Test fun busyPastTheWaitSaysStillWorkingAndKeepsTheValues() {
        image(); pend()
        model.idleWaitBoundMs = 200
        val owner = Any()
        var held = false
        onMain { held = model.askHold(checkNotNull(state().project).id, owner) }
        assertTrue(held)
        val ok = CompletableFuture<Boolean>()
        onMain { model.commitAdjust { ok.complete(it) } }
        assertFalse(ok.get(5, TimeUnit.SECONDS))
        assertEquals("Images is still working. Try again in a moment.", state().error)
        assertTrue(state().adjust.isPending)
        runBlocking { model.askRelease(checkNotNull(state().project).id, owner) }
        assertTrue(commit())
        assertEquals(1, adjustSteps())
    }

    @Test fun aFailedCommitKeepsTheValuesAndSaysWhy() {
        image(); pend()
        val values = state().adjust.values
        // The engine moves on behind the model (the same layer stays active): the commit is stale.
        model.runBehindForTest(JSONObject().put("id", "select.all").put("params", JSONObject()).toString())
        assertFalse(commit())
        assertNotNull(state().error)
        assertEquals(values, state().adjust.values)
        assertEquals(0, adjustSteps())
        // Shown again on the engine's revision, it lands.
        assertTrue(commit())
        assertEquals(1, adjustSteps())
    }

    @Test fun leavingAdjustCommits() {
        image()
        for (exit in listOf(ImagesTools.Inspector.MOVE, ImagesTools.Inspector.NONE, ImagesTools.Inspector.EFFECTS)) {
            model.inspector(ImagesTools.Inspector.ADJUST); pend()
            onMain { model.inspector(exit) }; clean()
            assertFalse("$exit", state().adjust.isPending)
        }
        assertEquals(3, adjustSteps())
    }

    /** Text opened leaving Adjust (values pending, or a Done still in flight) opens on the landed adjustment, not stale. */
    @Test fun textOpenedLeavingAdjustIsCurrentOnceTheCommitLands() {
        image()
        for (inFlight in listOf(false, true)) {
            model.inspector(ImagesTools.Inspector.ADJUST); pend()
            val revision = revision()
            // The worker waits until Text is open, so the commit lands after it.
            val gate = java.util.concurrent.CountDownLatch(1)
            model.submit { gate.await(10, TimeUnit.SECONDS) }
            if (inFlight) { onMain { model.commitAdjust() }; onMain { assertTrue(model.adjustUnsettled) } }
            onMain { model.inspector(ImagesTools.Inspector.TEXT) }
            gate.countDown(); clean()
            assertEquals("$inFlight", revision + 1, revision())
            val deadline = System.currentTimeMillis() + 5_000
            while (state().inspectorVersion != state().identity && System.currentTimeMillis() < deadline) { Thread.sleep(20); flush() }
            assertEquals("Text opens on the landed adjustment ($inFlight)", state().identity, state().inspectorVersion)
        }
        assertEquals(2, adjustSteps())
    }

    @Test fun selectingAnotherLayerCommitsOnTheOldOne() {
        image()
        val upper = active()
        val lower = checkNotNull(model.layerRows().firstOrNull { it.id != upper }).id
        pend()
        model.run("layer.select", JSONObject().put("layer", lower)); clean()
        assertEquals(lower, active())
        assertEquals(1, adjustSteps())
        assertFalse(state().adjust.isPending)
        // Nothing stale survives the switch: the staged frame of the old layer's values is gone.
        assertNull(model.staged.image.value)
    }

    /** Review C1: a second commit after the first landed but before its caller resumed on main never spins. */
    @Test fun aCommitAfterALandingNotYetResumedDoesNotSpin() {
        image(); pend()
        val first = CompletableFuture<Boolean>(); val second = CompletableFuture<Boolean>()
        onMain {
            model.commitAdjust { first.complete(it) }
            // Main is held here until the worker landed the commit and completed its deferred; the first caller's
            // continuation is posted behind this message, so the second call sees a completed commit still recorded.
            model.submit {}.get()
            model.setAdjust(SATURATION, 30.0, final = true)
            model.commitAdjust { second.complete(it) }
        }
        assertTrue(first.get(10, TimeUnit.SECONDS)); assertTrue(second.get(10, TimeUnit.SECONDS)); clean()
        assertEquals(2, adjustSteps())
        assertFalse(state().adjust.isPending)
    }

    /** Review I1: a layer selection queued just ahead of Done lands the values on their own (old) layer first. */
    @Test fun doneBehindAQueuedLayerSelectionCommitsOnTheOldLayer() {
        image()
        val upper = active()
        val lower = checkNotNull(model.layerRows().firstOrNull { it.id != upper }).id
        val n = history().size
        pend()
        val gate = java.util.concurrent.CountDownLatch(1)
        val ok = CompletableFuture<Boolean>()
        onMain {
            // The worker is held so both are queued before either runs: the selection first, then Done.
            model.submit { gate.await(10, TimeUnit.SECONDS) }
            model.run("layer.select", JSONObject().put("layer", lower))
            model.commitAdjust { ok.complete(it) }
        }
        gate.countDown()
        assertTrue(ok.get(10, TimeUnit.SECONDS)); clean()
        assertEquals(lower, active())
        assertEquals(1, adjustSteps())
        assertEquals("the Adjust step lands before the selection", "Adjust", history()[n])
        assertFalse(state().adjust.isPending)
    }

    /** Review M2: an edit queued behind a commit that fails doesn't run; the values are pending again. */
    @Test fun anEditBehindAFailedCommitDoesNotRun() {
        image(); pend()
        val values = state().adjust.values
        model.runBehindForTest(JSONObject().put("id", "select.all").put("params", JSONObject()).toString())
        val layers = model.layerRows().size
        val gate = java.util.concurrent.CountDownLatch(1)
        val ok = CompletableFuture<Boolean>()
        val edit = CompletableFuture<ImageIdentity?>()
        onMain {
            model.submit { gate.await(10, TimeUnit.SECONDS) }
            model.commitAdjust { ok.complete(it) }
            model.run("layer.new.layer") { edit.complete(it) }
        }
        gate.countDown()
        assertFalse(ok.get(10, TimeUnit.SECONDS))
        assertNull(edit.get(10, TimeUnit.SECONDS)); flush()
        assertEquals(layers, model.layerRows().size)
        assertEquals(values, state().adjust.values)
        assertEquals(0, adjustSteps())
        assertNotNull(state().error)
    }

    /** Review M1: busy stays on between a commit's end and the edit queued behind it (Ask can't take the image there). */
    @Test fun busyStaysOnBetweenACommitAndTheEditBehindIt() {
        image(); pend()
        val gate = java.util.concurrent.CountDownLatch(1)
        val between = CompletableFuture<Boolean>()
        onMain {
            model.submit { gate.await(10, TimeUnit.SECONDS) }
            model.commitAdjust()
            // Runs on the worker after the commit's block and before the queued edit's.
            model.submit { between.complete(state().busy) }
            model.run("layer.new.layer")
        }
        gate.countDown()
        assertTrue("busy between the commit and the queued edit", between.get(10, TimeUnit.SECONDS)); clean()
        assertFalse(state().busy)
    }

    /** Review M3: Undo while a commit is in flight still drops Move's open transform first (and steps back out of it only). */
    @Test fun undoDuringACommitStillDropsMovesTransform() {
        image()
        model.inspector(ImagesTools.Inspector.MOVE)
        val target = checkNotNull(state().transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w * 2, target.rect.h * 2), 0.0, state().identity); clean()
        assertNotNull(state().pending)
        pend()
        val n = history().size
        val gate = java.util.concurrent.CountDownLatch(1)
        onMain {
            model.submit { gate.await(10, TimeUnit.SECONDS) }
            model.commitAdjust()
            // In flight: Undo drops the open transform and stops there (it must not undo the landing Adjust step).
            model.apply("""{"op":"undo"}""")
        }
        gate.countDown(); clean()
        assertNull(state().pending)
        assertEquals(n + 1, history().size)
        assertEquals("Adjust", history().last())
    }

    @Test fun otherEditsCommitFirst() {
        image()
        /** [edit] with values pending: exactly one "Adjust" step, then the edit's own [steps] after it. */
        fun before(name: String, steps: Int = 1, edit: () -> Unit) {
            val n = history().size
            pend(); edit(); clean()
            val rows = history()
            assertEquals("$name: Adjust then $steps step(s)", n + 1 + steps, rows.size)
            assertEquals("$name: the Adjust step comes first", "Adjust", rows[n])
            if (steps > 0) assertTrue("$name: its own step follows", rows.drop(n + 1).none { it == "Adjust" })
            assertFalse(state().adjust.isPending)
        }
        before("fill") { model.run("edit.fill", JSONObject().put("color", "#00ff00")) }
        before("invert") { model.apply("""{"op":"invert"}""") }
        before("stroke") { model.stroke(listOf(4f to 4f, 30f to 30f), 4f, "#0000ff", erase = false) }
        // Share adds no step of its own.
        before("share", steps = 0) { model.export() }
        val file = File(app.cacheDir, "adjust-${UUID.randomUUID()}.png")
        Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888).apply { eraseColor(android.graphics.Color.BLUE) }
            .compress(Bitmap.CompressFormat.PNG, 100, file.outputStream())
        before("add image") { model.addImage(Uri.fromFile(file)) }
        file.delete()
        assertEquals(5, adjustSteps())
    }

    @Test fun closeCommits() {
        image()
        val pixel = checkNotNull(state().snapshot).bitmap.getPixel(32, 32)
        pend()
        val project = checkNotNull(state().project).id
        val closed = CompletableFuture<Unit>()
        model.library { closed.complete(Unit) }; closed.get(10, TimeUnit.SECONDS); clean()
        model.open(checkNotNull(state().projects.firstOrNull { it.id == project })); clean()
        // The saved file holds the adjustment (History starts again on open).
        assertTrue(checkNotNull(state().snapshot).bitmap.getPixel(32, 32) != pixel)
    }

    @Test fun askSenkoStartCommits() {
        image(); pend()
        runBlocking { model.prepareForAsk() }; clean()
        assertFalse(state().adjust.isPending)
        assertEquals(1, adjustSteps())
    }

    @Test fun saveAndBackgroundCommitNothing() {
        image(); pend()
        val before = history()
        model.save(); clean()
        onMain { model.activityStopped(); model.enteredBackground() }; clean()
        assertTrue(state().adjust.isPending)
        assertEquals(before, history())
    }

    @Test fun anOutsideRevisionWhileIdleCommitsOnTop() {
        image(); pend()
        model.runBehindForTest(JSONObject().put("id", "select.all").put("params", JSONObject()).toString(), show = true)
        clean()
        assertFalse(state().adjust.isPending)
        assertEquals("Adjust", history().last())
    }

    @Test fun anOutsideRevisionDropsValuesWhoseLayerIsGone() {
        image(); pend()
        model.runBehindForTest(JSONObject().put("id", "layer.delete").put("params", JSONObject().put("layer", active())).toString(), show = true)
        clean()
        assertFalse(state().adjust.isPending)
        assertEquals(0, adjustSteps())
    }

    @Test fun previewFollowsTheValuesAndNeutralCancels() {
        image()
        model.setAdjust(SATURATION, -100.0, final = true)
        val deadline = System.currentTimeMillis() + 5_000
        while (model.staged.image.value == null && System.currentTimeMillis() < deadline) Thread.sleep(30)
        assertNotNull("a staged frame", model.staged.image.value)
        model.setAdjust(SATURATION, 0.0, final = true)
        main.waitForIdleSync()
        assertNull(model.staged.image.value)
    }

    @Test fun aBlockedLayerIgnoresEverySetter() {
        image()
        model.run("type.create", JSONObject().put("text", "Hi").put("size", 12.0).put("x", 8).put("y", 20)); clean()
        assertEquals(ImagesAdjustBlock.NOT_PIXELS, state().adjustBlocked)
        model.setAdjust(EXPOSURE, 1.0, final = true)
        model.setAdjustLook(ImagesAdjustLook.MONO)
        model.setActiveAdjust(VIBRANCE)
        assertFalse(state().adjust.isPending)
        assertEquals(EXPOSURE, state().adjust.active)
    }

    @Test fun aDialDragEndsWhenTheValuesChangeFromOutside() {
        image()
        val drag = ImagesAdjustDrag(EXPOSURE, state().adjust.values)
        assertTrue(drag.move(0.5, model))
        // An exit commits them meanwhile.
        assertTrue(commit())
        assertFalse(drag.move(1.0, model))
        assertFalse(drag.release(model))
        assertFalse(state().adjust.isPending)
        assertEquals(1, adjustSteps())
    }

    @Test fun lookTilesAreAReadAtTheCommittedRevision() {
        image()
        val rev = revision(); val before = history()
        onMain { model.requestAdjustTiles() }
        val deadline = System.currentTimeMillis() + 10_000
        while (model.adjustTiles.shown.value.second.size < 3 && System.currentTimeMillis() < deadline) Thread.sleep(30)
        val (layer, tiles) = model.adjustTiles.shown.value
        assertEquals(active(), layer)
        assertEquals(setOf(ImagesAdjustLook.WARM, ImagesAdjustLook.COOL, ImagesAdjustLook.MONO), tiles.keys)
        tiles.values.forEach { assertTrue(it.width <= ImagesAdjustTiles.PIXEL_SIZE && it.height <= ImagesAdjustTiles.PIXEL_SIZE) }
        assertEquals(rev, revision()); assertEquals(before, history())
        // Pending dial values never ask for new tiles.
        pend(); onMain { model.requestAdjustTiles() }
        assertTrue(model.adjustTiles.isIdle)
    }

    @Test fun noTileReadDuringADialDrag() {
        image()
        model.adjustDragBegan()
        onMain { model.requestAdjustTiles() }
        Thread.sleep(300)
        assertTrue(model.adjustTiles.shown.value.second.isEmpty())
        model.adjustDragEnded()
        onMain { model.requestAdjustTiles() }
        val deadline = System.currentTimeMillis() + 10_000
        while (model.adjustTiles.shown.value.second.size < 3 && System.currentTimeMillis() < deadline) Thread.sleep(30)
        assertEquals(3, model.adjustTiles.shown.value.second.size)
    }

    @Test fun valuesBelongToTheirLayer() {
        image()
        pend()
        assertEquals(active(), state().adjust.layer)
        assertTrue(JSONArray(ImagesAdjustRules.stepsJson(state().adjust.values)).length() == 2)
    }
}
