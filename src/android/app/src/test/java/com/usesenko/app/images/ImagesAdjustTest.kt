package com.usesenko.app.images

import com.usesenko.app.images.ImagesAdjustDial.BRIGHTNESS
import com.usesenko.app.images.ImagesAdjustDial.CONTRAST
import com.usesenko.app.images.ImagesAdjustDial.EXPOSURE
import com.usesenko.app.images.ImagesAdjustDial.SATURATION
import com.usesenko.app.images.ImagesAdjustDial.SHARPEN
import com.usesenko.app.images.ImagesAdjustDial.VIBRANCE
import com.usesenko.app.images.ui.ImagesAdjustPanelRules
import com.usesenko.app.images.ui.ImagesKeys
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/**
 * Adjust's pure rules (iOS twin: the pure half of ImagesAdjustTests, the same values): the steps a session commits, the
 * dial table, the session's Undo/Redo/take/restore rules, eligibility, the large-image render rule, the look tiles'
 * read rules, the value text and the tabletop looks rule. The model's rules run on the device (ImagesAdjustModelTest).
 */
class ImagesAdjustTest {
    /** A step's params as plain values (numbers as doubles), for comparing with the iOS test's dictionaries. */
    private fun params(step: JSONObject): Map<String, Any> {
        val o = step.getJSONObject("params")
        return o.keys().asSequence().associateWith { key -> o.get(key).let { if (it is Number) it.toDouble() else it } }
    }
    private fun ids(steps: List<JSONObject>) = steps.map { it.getString("id") }
    private fun values(vararg dials: Pair<ImagesAdjustDial, Double>, look: ImagesAdjustLook = ImagesAdjustLook.NONE) =
        dials.fold(ImagesAdjustValues(look = look)) { v, (dial, value) -> v.with(dial, value) }

    // MARK: Pure rules (Task 5)

    @Test fun stepsLookFirstThenDialsInTableOrderSkippingNeutral() {
        val v = values(SHARPEN to 40.0, SATURATION to -10.0, CONTRAST to 20.0, EXPOSURE to 0.5, look = ImagesAdjustLook.WARM)
        val steps = ImagesAdjustRules.steps(v)
        assertEquals(listOf("image.adjustments.photoFilter", "image.adjustments.exposure", "image.adjustments.brightnessContrast",
            "image.adjustments.hueSaturation", "filter.sharpen.unsharpMask"), ids(steps))
        assertEquals(mapOf("filter" to "warming85", "density" to 25.0), params(steps[0]))
        assertEquals(mapOf("exposure" to 0.5), params(steps[1]))
        assertEquals(mapOf("brightness" to 0.0, "contrast" to 20.0), params(steps[2]))
        assertEquals(mapOf("saturation" to -10.0), params(steps[3]))
        assertEquals(mapOf("amount" to 40.0), params(steps[4]))
        // The staged preview and action 26 take the same `[{id, params}]` array.
        assertEquals(5, org.json.JSONArray(ImagesAdjustRules.stepsJson(v)).length())
    }

    @Test fun neutralValuesProduceNoSteps() = assertTrue(ImagesAdjustRules.steps(ImagesAdjustValues()).isEmpty())

    @Test fun sharpenZeroIsSkippedAndVibranceIsItsOwnStep() {
        assertEquals(listOf("image.adjustments.vibrance"), ids(ImagesAdjustRules.steps(values(SHARPEN to 0.0, VIBRANCE to 30.0))))
    }

    @Test fun looks() {
        assertEquals(mapOf("filter" to "cooling80", "density" to 25.0), params(ImagesAdjustRules.lookSteps(ImagesAdjustLook.COOL).first()))
        assertEquals(listOf("image.adjustments.blackWhite"), ids(ImagesAdjustRules.lookSteps(ImagesAdjustLook.MONO)))
        assertTrue(params(ImagesAdjustRules.lookSteps(ImagesAdjustLook.MONO)[0]).isEmpty() && ImagesAdjustRules.lookSteps(ImagesAdjustLook.NONE).isEmpty())
    }

    @Test fun rangesClampAndRound() {
        val cases = listOf(Triple(EXPOSURE, 9.0, 3.0), Triple(EXPOSURE, -9.0, -3.0), Triple(EXPOSURE, 0.52, 0.5),
            Triple(BRIGHTNESS, 200.0, 150.0), Triple(BRIGHTNESS, -200.0, -150.0), Triple(CONTRAST, -80.0, -50.0), Triple(CONTRAST, 300.0, 100.0),
            Triple(SATURATION, -101.0, -100.0), Triple(VIBRANCE, 101.0, 100.0), Triple(SHARPEN, -5.0, 0.0), Triple(SHARPEN, 500.0, 200.0))
        var v = ImagesAdjustValues()
        for ((dial, input, expected) in cases) { v = v.with(dial, input); assertEquals("$dial", expected, v[dial], 1e-9) }
    }

    @Test fun dialTable() {
        assertEquals(listOf(EXPOSURE, BRIGHTNESS, CONTRAST, SATURATION, VIBRANCE, SHARPEN), ImagesAdjustDial.entries)
        assertEquals(-3.0..3.0, EXPOSURE.range); assertEquals(0.05, EXPOSURE.step, 0.0)
        assertEquals(-150.0..150.0, BRIGHTNESS.range); assertEquals(-50.0..100.0, CONTRAST.range)
        assertEquals(-100.0..100.0, SATURATION.range); assertEquals(-100.0..100.0, VIBRANCE.range)
        assertEquals(0.0..200.0, SHARPEN.range)
        assertEquals(listOf(SHARPEN), ImagesAdjustDial.entries.filter { !it.twoSided })
        assertEquals(listOf(EXPOSURE), ImagesAdjustDial.entries.filter { it.step != 1.0 })
        assertEquals(listOf("exposure", "brightness", "contrast", "saturation", "vibrance", "sharpen"), ImagesAdjustDial.entries.map { it.id })
        assertEquals(listOf(ImagesAdjustLook.NONE, ImagesAdjustLook.WARM, ImagesAdjustLook.COOL, ImagesAdjustLook.MONO), ImagesAdjustLook.entries)
        assertEquals(listOf("none", "warm", "cool", "mono"), ImagesAdjustLook.entries.map { it.id })
        assertEquals("Adjust", ImagesAdjustRules.HISTORY_LABEL)
        // A rounded value near zero is neutral (no -0 step); the half-way case rounds away from zero, as on iOS.
        assertTrue(ImagesAdjustValues().with(EXPOSURE, -0.01).isNeutral)
        assertEquals(-0.05, ImagesAdjustValues().with(EXPOSURE, -0.025)[EXPOSURE], 1e-9)
    }

    @Test fun undoResetsPendingAndRedoWaits() {
        val s = ImagesAdjustSession().set(EXPOSURE, 1.0)
        assertFalse(s.redoEnabled(canRedo = true))
        val undone = s.undo()
        assertNotNull(undone); assertFalse(undone!!.isPending)
        assertNull(undone.undo()); assertTrue(undone.redoEnabled(canRedo = true)); assertFalse(undone.redoEnabled(canRedo = false))
    }

    @Test fun takeEmptiesTheSessionOnce() {
        val s = ImagesAdjustSession().setLook(ImagesAdjustLook.MONO)
        val (steps, after) = s.take()!!
        assertEquals(1, steps.size); assertNull(after.take()); assertFalse(after.isPending)
    }

    @Test fun restoreOnlyIntoANeutralSession() {
        var s = ImagesAdjustSession().set(CONTRAST, 30.0).copy(active = CONTRAST)
        val taken = s.values
        s = s.take()!!.second
        s = s.restore(taken)
        assertEquals(taken, s.values); assertEquals(CONTRAST, s.active)
        // Values set since the take win over the restore.
        s = s.take()!!.second.set(VIBRANCE, 10.0)
        s = s.restore(taken)
        assertEquals(10.0, s.values[VIBRANCE], 0.0); assertEquals(0.0, s.values[CONTRAST], 0.0)
    }

    @Test fun eligibility() {
        fun locks(all: Boolean = false, pixels: Boolean = false) = JSONObject().put("all", all).put("position", false).put("pixels", pixels).put("transparency", false)
        assertTrue(ImagesAdjustRules.eligible("Pixel", locks()) && ImagesAdjustRules.eligible("Pixel", null))
        for (kind in listOf("Type", "Shape", "Group", "Adjustment", "Smart Object", "Fill")) assertFalse(kind, ImagesAdjustRules.eligible(kind, locks()))
        assertFalse(ImagesAdjustRules.eligible(null, null))
        assertFalse(ImagesAdjustRules.eligible("Pixel", locks(pixels = true)) || ImagesAdjustRules.eligible("Pixel", locks(all = true)))
        // The reason the panel shows.
        assertNull(ImagesAdjustRules.blocked("Pixel", locks()))
        assertEquals(ImagesAdjustBlock.NO_LAYER, ImagesAdjustRules.blocked(null, null))
        assertEquals(ImagesAdjustBlock.NOT_PIXELS, ImagesAdjustRules.blocked("Type", locks()))
        assertEquals(ImagesAdjustBlock.LOCKED, ImagesAdjustRules.blocked("Pixel", locks(all = true)))
        assertEquals(ImagesAdjustBlock.LOCKED, ImagesAdjustRules.blocked("Pixel", locks(pixels = true)))
        // The state's view: the active layer of the inspected document.
        val document = JSONObject().put("activeLayer", 7).put("layers", org.json.JSONArray().put(JSONObject().put("id", 7).put("kind", "Type").put("locks", locks())))
        assertEquals(ImagesAdjustBlock.NOT_PIXELS, ImagesState(document = document).adjustBlocked)
        assertEquals(ImagesAdjustBlock.NO_LAYER, ImagesState().adjustBlocked)
    }

    /** Undo is enabled for pending values (it resets them); Redo waits while any are pending (buttons, menu and keys). */
    @Test fun undoRedoButtonsFollowThePendingValues() {
        val pending = ImagesAdjustSession().set(VIBRANCE, 20.0)
        assertTrue(ImagesState(undo = 0, adjust = pending).canUndoNow)
        assertFalse(ImagesState(redo = 1, adjust = pending).canRedoNow)
        assertTrue(ImagesState(redo = 1).canRedoNow)
        assertFalse(ImagesState(undo = 0).canUndoNow)
        assertEquals(ImagesKeys.Outcome.Pass, ImagesKeys.outcome(ImagesKeys.Action.REDO, ImagesState(redo = 1, adjust = pending), typing = false))
        assertEquals(ImagesKeys.Outcome.Run(ImagesKeys.Action.UNDO), ImagesKeys.outcome(ImagesKeys.Action.UNDO, ImagesState(undo = 0, adjust = pending), typing = false))
    }

    @Test fun largeImageDialDragRendersOnlyOnRelease() = runTest {
        var renders = 0
        val preview = ImagesStagedPreview<String>(this, { _, _ -> renders++; "frame" })
        val steps = ImagesAdjustRules.stepsJson(values(EXPOSURE to 1.0))
        preview.request(steps, 1, pixels = 12_000_001, final = false); advanceUntilIdle()
        assertEquals(0, renders)
        preview.request(steps, 1, pixels = 12_000_001, final = true); advanceUntilIdle()
        assertEquals(1, renders)
        preview.request(steps, 1, pixels = 12_000_000, final = false); advanceUntilIdle()
        assertEquals(2, renders)
    }

    // MARK: Look tiles (Task 6)

    /** Counts reads (layer, look, revision); each tile is its layer id as text. */
    private class TileReads { val reads = mutableListOf<Triple<Long, ImagesAdjustLook, Long>>() }
    private fun TestScope.countingTiles(): Pair<ImagesAdjustTiles<String>, TileReads> {
        val reads = TileReads()
        val tiles = ImagesAdjustTiles<String>(this) { layer, look, revision -> reads.reads += Triple(layer, look, revision); "$layer" }
        return tiles to reads
    }

    /** Review Focus 2: a tile is only ever the layer it was asked for; a read in flight for the old layer never lands as the new one's. */
    @Test fun tilesNeverShowAnotherLayer() = runTest {
        val (tiles, _) = countingTiles()
        tiles.request(layer = 1, revision = 1, blocked = false); advanceUntilIdle()
        assertEquals("1", tiles.tile(ImagesAdjustLook.WARM, 1))
        assertNull(tiles.tile(ImagesAdjustLook.WARM, 2))
        assertNull("None shows the plain thumbnail, not a tile", tiles.tile(ImagesAdjustLook.NONE, 1))
        // Another layer while layer 1's reads run: nothing of layer 1 is shown as layer 2.
        tiles.request(layer = 3, revision = 2, blocked = false)
        tiles.request(layer = 2, revision = 2, blocked = false)
        assertNull(tiles.tile(ImagesAdjustLook.WARM, 2)); assertNull(tiles.tile(ImagesAdjustLook.WARM, 1))
        advanceUntilIdle()
        for (look in ImagesAdjustTiles.LOOKS) assertEquals("$look", "2", tiles.tile(look, 2))
        assertNull(tiles.tile(ImagesAdjustLook.WARM, 1)); assertNull(tiles.tile(ImagesAdjustLook.WARM, 3))
        tiles.reset()
        assertNull("Another canvas: nothing cached applies", tiles.tile(ImagesAdjustLook.WARM, 2))
    }

    /** A read that lands after the layer changed is dropped, even mid-render. */
    @Test fun aReadInFlightForTheOldLayerIsDropped() = runTest {
        val gate = CompletableDeferred<Unit>()
        val tiles = ImagesAdjustTiles<String>(this) { layer, _, _ -> if (layer == 1L) gate.await(); "$layer" }
        tiles.request(layer = 1, revision = 1, blocked = false); advanceUntilIdle()
        tiles.request(layer = 2, revision = 1, blocked = false)
        gate.complete(Unit); advanceUntilIdle()
        assertNull(tiles.tile(ImagesAdjustLook.WARM, 1))
        assertEquals("2", tiles.tile(ImagesAdjustLook.WARM, 2)); assertEquals("2", tiles.tile(ImagesAdjustLook.MONO, 2))
    }

    /** Review Focus 3: no read while a canvas gesture or a dial drag is on; the remembered request catches up after it. */
    @Test fun noTileReadWhileBlockedThenCatchUp() = runTest {
        val (tiles, reads) = countingTiles()
        tiles.request(layer = 1, revision = 1, blocked = true); advanceUntilIdle()
        assertEquals(0, reads.reads.size)
        assertTrue(ImagesAdjustTiles.blocked(gesture = true, dragging = false))
        assertTrue(ImagesAdjustTiles.blocked(gesture = false, dragging = true))
        assertFalse(ImagesAdjustTiles.blocked(gesture = false, dragging = false))
        tiles.request(layer = 1, revision = 1, blocked = false); advanceUntilIdle()
        assertEquals("The three looks, in order", listOf(ImagesAdjustLook.WARM, ImagesAdjustLook.COOL, ImagesAdjustLook.MONO), reads.reads.map { it.second })
        // A gesture starting mid-run: the read in flight finishes, no other starts until it ends.
        tiles.request(layer = 1, revision = 2, blocked = false)
        tiles.request(layer = 1, revision = 2, blocked = true); advanceUntilIdle()
        assertTrue(reads.reads.size <= 4)
        tiles.request(layer = 1, revision = 2, blocked = false); advanceUntilIdle()
        assertEquals(3, reads.reads.count { it.third == 2L })
        assertTrue(tiles.isIdle)
    }

    /** Tiles show the look on the committed layer: the same (layer, revision) is not read again; a new revision is. */
    @Test fun tilesRefreshOnNewRevisionOnly() = runTest {
        val (tiles, reads) = countingTiles()
        tiles.request(layer = 1, revision = 4, blocked = false); advanceUntilIdle()
        tiles.request(layer = 1, revision = 4, blocked = false); advanceUntilIdle()
        assertEquals("The same key reads once", 3, reads.reads.size)
        tiles.request(layer = 1, revision = 5, blocked = false)
        assertEquals("The last tile stays up while the new revision reads", "1", tiles.tile(ImagesAdjustLook.COOL, 1))
        advanceUntilIdle()
        assertEquals("A new revision reads the three looks again", 6, reads.reads.size)
        assertEquals(listOf(5L, 5L, 5L), reads.reads.takeLast(3).map { it.third })
    }

    /** A failed read (stale, a closed image) is not retried at the same key; a new key reads again. */
    @Test fun failedReadsWaitForANewKey() = runTest {
        var reads = 0
        val tiles = ImagesAdjustTiles<String>(this) { _, _, revision -> reads++; if (revision == 1L) throw IllegalStateException("stale"); "ok" }
        tiles.request(layer = 1, revision = 1, blocked = false); advanceUntilIdle()
        tiles.request(layer = 1, revision = 1, blocked = false); advanceUntilIdle()
        assertEquals(3, reads)
        tiles.request(layer = 1, revision = 2, blocked = false); advanceUntilIdle()
        assertEquals(6, reads); assertEquals("ok", tiles.tile(ImagesAdjustLook.MONO, 1))
    }

    // MARK: Panel rules (Task 6)

    /** Ruling 10: a sign except at zero (U+2212 for minus); Exposure one decimal; the others whole; Sharpen (one-sided) unsigned. */
    @Test fun valueText() {
        val en = Locale.US
        val cases = listOf(Triple(EXPOSURE, 0.5, "+0.5"), Triple(EXPOSURE, 0.4, "+0.4"), Triple(EXPOSURE, -1.25, "−1.3"),
            Triple(EXPOSURE, 0.0, "0"), Triple(CONTRAST, 20.0, "+20"), Triple(SATURATION, -10.0, "−10"),
            Triple(SHARPEN, 40.0, "40"), Triple(VIBRANCE, 0.0, "0"), Triple(BRIGHTNESS, 150.0, "+150"))
        for ((dial, value, text) in cases) assertEquals("$dial $value", text, ImagesAdjustPanelRules.valueText(dial, value, en))
        // Never grouped (a thousands separator would be noise), locale digits otherwise.
        assertEquals("+0,5", ImagesAdjustPanelRules.valueText(EXPOSURE, 0.5, Locale.GERMANY))
    }

    /** One arrow key or TalkBack step: the dial's step, but 0.1 for Exposure (its 0.05 step would read "+0.1" twice). */
    @Test fun nudgeAndRingShare() {
        assertEquals(0.1, ImagesAdjustPanelRules.nudge(EXPOSURE), 0.0)
        assertEquals(1.0, ImagesAdjustPanelRules.nudge(CONTRAST), 0.0)
        assertEquals(0.5, ImagesAdjustPanelRules.share(CONTRAST, 50.0), 1e-9)
        assertEquals(1.0, ImagesAdjustPanelRules.share(CONTRAST, -50.0), 1e-9)
        assertEquals(0.0, ImagesAdjustPanelRules.share(SHARPEN, 0.0), 1e-9)
    }

    /** Fix round 1: a phone never stacks the looks row on the dials (it has a Looks page); a tabletop shows it above them while both fit. */
    @Test fun phoneLooksCollapseRule() {
        val regular = 13.4f; val largest = 41f
        assertFalse("A phone shows Dials or Looks, never both", ImagesAdjustPanelRules.phoneLooksInline(tabletop = false, available = Float.POSITIVE_INFINITY, labelLine = regular))
        assertTrue(ImagesAdjustPanelRules.phoneLooksInline(tabletop = true, available = 246f, labelLine = regular))
        assertFalse(ImagesAdjustPanelRules.phoneLooksInline(tabletop = true, available = 246f, labelLine = largest))
        assertFalse("A short flat half", ImagesAdjustPanelRules.phoneLooksInline(tabletop = true, available = 120f, labelLine = regular))
    }

    /** The slider's position ↔ value mapping, the knob's travel inset at each end. */
    @Test fun sliderMapsPositionsToTheRange() {
        assertEquals(-3.0, ImagesAdjustPanelRules.valueAt(0f, 216f, EXPOSURE), 1e-9)
        assertEquals(3.0, ImagesAdjustPanelRules.valueAt(216f, 216f, EXPOSURE), 1e-9)
        assertEquals(0.0, ImagesAdjustPanelRules.valueAt(108f, 216f, EXPOSURE), 1e-9)
        assertEquals(108f, ImagesAdjustPanelRules.position(0.0, 216f, EXPOSURE), 1e-3f)
        assertEquals(8f, ImagesAdjustPanelRules.position(0.0, 216f, SHARPEN), 1e-3f)
    }
}
