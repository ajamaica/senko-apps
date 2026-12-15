package com.usesenko.app.images.ask

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesRect
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.cropDirty
import com.usesenko.app.images.transformTarget
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.util.UUID

/**
 * Ask Senko in Photos on the real engine (phase 4 Task 7, ported from the card's ImagesAskNativeTest): the halves of
 * ImagesEditorHostTest the JVM fake can't show, through ImagesModel.openAsk and the panel's host, driven as the chat engine
 * drives it (beginMessage, one handle per tool call, endMessage). The real History folds Senko's steps into one "Senko
 * Edit" step and the panel's Undo takes it back; a selection fill's mask hides the picture outside the feathered selection
 * (pixels); a failed fill leaves no layer and no Redo; the temporary selection channel never stays; no mark is left; the
 * chat's banner stays down for Ask's own revisions; a fill inside Smart Object contents works on the contents' canvas;
 * Done and the background with a reply that outlives Stop (R7) abandon the host past the bound, squash and save. iOS
 * twin: SenkoTests/Images/ImagesAskPanelTests.swift and ImagesEditorHostTests.swift.
 */
class ImagesAskNativeTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-ask-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() {
        main { model.dropAsk() }
        waitFor(what = "Ask to let go") { !model.state.value.busy && !model.askHolding }
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun <T> main(block: () -> T): T {
        var out: Result<T>? = null
        instrumentation.runOnMainSync { out = runCatching(block) }
        return out!!.getOrThrow()
    }

    private fun waitFor(timeoutMs: Long = 60_000, what: String = "", condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (!main(condition)) {
            if (System.currentTimeMillis() > deadline) fail("timed out waiting $what")
            Thread.sleep(20)
        }
    }

    private fun flush() { model.submit {}.get(); assertNull(model.state.value.error) }
    private fun create(width: Int = 64, height: Int = 64) { model.submit {}.get(); model.create("Ask", width, height, "white"); flush() }
    private fun document() = checkNotNull(model.state.value.document)
    private fun history(): List<String> = document().getJSONArray("history").let { a -> List(a.length()) { a.getString(it) } }
    private fun layers(): List<JSONObject> {
        val out = mutableListOf<JSONObject>()
        fun walk(a: JSONArray?) { if (a != null) for (i in 0 until a.length()) a.getJSONObject(i).let { out += it; walk(it.optJSONArray("children")) } }
        walk(document().optJSONArray("layers"))
        return out
    }
    private fun layer(name: String) = layers().firstOrNull { it.optString("name") == name }
    private fun alphaChannels() = document().optJSONObject("channels")?.optJSONArray("alpha")?.length() ?: 0
    private fun selectionBox() = document().optJSONArray("selectionBounds")?.let { a -> List(a.length()) { a.getInt(it) } }
    private fun revision() = checkNotNull(model.state.value.identity).revision
    private fun pixel(x: Int, y: Int) = checkNotNull(model.state.value.preview).getPixel(x, y)
    private fun pixels(): IntArray = checkNotNull(model.state.value.preview).let { b -> IntArray(b.width * b.height).also { b.getPixels(it, 0, b.width, 0, 0, b.width, b.height) } }
    private fun select(x: Int, y: Int, width: Int, height: Int) {
        model.run("select.rect", JSONObject().put("x", x).put("y", y).put("width", width).put("height", height)); flush()
    }

    /** Another writer (the chat agent's senko-images edit from another chat) adds a layer. */
    private fun outside() {
        val project = checkNotNull(model.state.value.project).id
        model.submit { model.editForAgent(project, checkNotNull(model.state.value.identity).revision, """[{"id":"layer.new.layer","params":{}}]""") }.get()
    }

    /** The panel's host on the open image, fresh, through ImagesModel.openAsk with [pictures] for senko_picture. */
    private fun host(chip: Boolean = false, pictures: ImagesPictureGenerator = ScriptedImagesPictureGenerator()): ImagesEditorHost {
        model.askPicturesOverride = pictures
        main { model.dropAsk(); model.openAsk(withSelection = chip) }
        waitFor(what = "the panel") { model.askPanel.host != null && model.askOpen && !model.state.value.busy }
        val host = checkNotNull(main { model.askPanel.host })
        assertEquals("openAsk puts the selection on the chip only when there is one", chip && document().optBoolean("hasSelection"),
            host.state.chip.value != null)
        return host
    }

    // As the chat engine drives the host: one message, a call per tool call, the outcome.
    private fun ImagesEditorHost.begin() = main { beginMessage() }
    private fun ImagesEditorHost.call(name: String, args: JSONObject): EditorHostToolResult =
        runBlocking(Dispatchers.Main) { handle(name, args.toString()) }
    private fun ImagesEditorHost.edit(commands: String) = call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "edit").put("commands", commands))
    private fun ImagesEditorHost.addLayer() = edit(NEW_LAYER)
    private fun ImagesEditorHost.outline() = call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "outline"))
    private fun ImagesEditorHost.picture(prompt: String, mode: String) =
        call(ImagesAsk.PICTURE_TOOL_NAME, JSONObject().put("prompt", prompt).put("mode", mode))
    private fun ImagesEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        runBlocking(Dispatchers.Main) { endMessage(outcome); settled() }
        waitFor(what = "the squash") { !model.state.value.busy && !model.askHolding }
        flush()
    }
    private fun ImagesEditorHost.undoNow(): Boolean {
        val before = revision()
        runBlocking(Dispatchers.Main) { undo(); settled() }
        waitFor(what = "the undo") { !model.state.value.busy }
        flush()
        return revision() != before
    }
    private val ImagesEditorHost.undoOff get() = main { state.undo.value } is EditorPanelUndo.Unavailable

    /** A squash now fails: no mark is left holding state. */
    private fun assertNoMark() {
        val project = checkNotNull(model.state.value.project).id
        val owner = Any()
        assertTrue(main { model.askHold(project, owner) })
        try {
            runBlocking { model.askStep(project, owner) { run(ImagesEditorHost.SQUASH, JSONObject(), checkNotNull(model.state.value.identity).revision) } }
            fail("a mark was left")
        } catch (_: Exception) {
        } finally { runBlocking { model.askRelease(project, owner) } }
    }

    /**
     * The owner token (Task 6 review, owed): only the owner's release frees the hold, and it frees the token even when the
     * state's askHolding was already cleared, so the next owner can take the image.
     */
    @Test fun askReleaseFreesTheOwnersTokenEvenWithoutAskHolding() {
        create()
        val project = checkNotNull(model.state.value.project).id
        val first = Any()
        val second = Any()
        assertTrue(main { model.askHold(project, first) })
        runBlocking { model.askRelease(project, second) }
        assertTrue("another owner's release changes nothing", model.askHolding)
        // The state lets go of the hold without the owner's release (a state reset).
        @Suppress("UNCHECKED_CAST")
        val state = ImagesModel::class.java.getDeclaredField("mutable").apply { isAccessible = true }.get(model)
            as kotlinx.coroutines.flow.MutableStateFlow<com.usesenko.app.images.ImagesState>
        state.value = state.value.copy(askHolding = false, busy = false)
        assertFalse("the token still blocks a new hold", main { model.askHold(project, second) })
        runBlocking { model.askRelease(project, first) }
        assertTrue("the owner's release freed the token", main { model.askHold(project, second) })
        runBlocking { model.askRelease(project, second) }
        assertFalse(model.askHolding)
    }

    // One step, Undo

    @Test fun editTurnIsOneUndoStep() {
        create()
        val count = layers().size
        val steps = history().size
        val host = host()
        assertTrue(runBlocking(Dispatchers.Main) { host.contextNote() }.startsWith("Image: Ask, 64x64 px\n"))
        host.begin()
        assertTrue(host.addLayer().success)
        assertTrue(host.addLayer().success)
        assertTrue("Ask's steps are only shown; nothing is saved while it holds the image",
            model.askHolding && model.state.value.identity != model.state.value.saved?.identity)
        host.end()
        assertEquals(count + 2, layers().size)
        assertEquals("both batches are one step", steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(main { host.canUndo })
        assertEquals(EditorPanelUndo.Available, main { host.state.undo.value })
        assertFalse("Ask's own revisions don't raise the chat's banner", model.state.value.updatedBySenko)
        assertFalse(model.askHolding)
        assertEquals("saved after the squash", model.state.value.identity, model.state.value.saved?.identity)
    }

    @Test fun undoRestoresBeforeAsk() {
        create()
        val before = pixels()
        val ids = layers().map { it.getLong("id") }
        val steps = history().size
        val host = host()
        host.begin()
        assertTrue(host.edit(FILL_LAYER).success)
        assertTrue(host.picture("A mountain", "new").success)
        host.end()
        assertFalse(before.contentEquals(pixels()))
        assertTrue(main { host.canUndo })
        assertTrue(host.undoNow())
        assertEquals("one Undo takes the whole message back", ids, layers().map { it.getLong("id") })
        assertTrue(before.contentEquals(pixels()))
        assertEquals(steps, history().size)
    }

    // Pictures

    @Test fun pictureNewAddsNamedLayer() {
        create(96, 64)
        val pictures = ScriptedImagesPictureGenerator()
        val steps = history().size
        val host = host(pictures = pictures)
        host.begin()
        val result = host.picture("A mountain at dawn", "new")
        host.end()
        assertEquals("1536x1024", pictures.requests.single().size)
        assertNotNull("the picture goes back to the model", result.imagePng)
        val layer = checkNotNull(layer("Senko picture")) { result.text }
        assertEquals("Smart Object", layer.getString("kind"))
        assertEquals(layer.getLong("id"), document().getLong("activeLayer"))
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(result.text, result.text.contains("\"layer\":${layer.getLong("id")}"))
    }

    @Test fun fillMasksToSelectionAndKeepsSelection() {
        create(200, 150)
        select(80, 60, 40, 30)
        val box = selectionBox()
        val channels = alphaChannels()
        val steps = history().size
        val plan = ImagesAsk.fillPlan(200, 150, listOf(80, 60, 120, 90))
        val outsideX = plan.rect[0] + 2
        val outsideY = plan.rect[1] + 2
        val outsideBefore = pixel(outsideX, outsideY)
        val insideBefore = pixel(100, 75)
        val pictures = ScriptedImagesPictureGenerator()
        val host = host(chip = true, pictures = pictures)
        host.begin()
        val result = host.picture("A red flower", "selection")
        host.end()
        assertEquals("the mask hides the picture outside the selection", outsideBefore, pixel(outsideX, outsideY))
        assertNotEquals("the picture shows inside it", insideBefore, pixel(100, 75))
        val reference = checkNotNull(pictures.requests.single().reference)
        assertEquals("the reference is the plan's size", ImagesAskRaster.dimensions(plan.size), ImagesAskRaster.pngSize(reference))
        val layer = checkNotNull(layer("Senko fill")) { result.text }
        assertTrue("masked to the selection", layer.getBoolean("hasMask"))
        val bounds = transformBounds(layer.getLong("id"))
        assertEquals(plan.rect[0].toDouble(), bounds[0], 1.5)
        assertEquals(plan.rect[1].toDouble(), bounds[1], 1.5)
        assertEquals((plan.rect[0] + plan.rect[2]).toDouble(), bounds[2], 1.5)
        assertEquals((plan.rect[1] + plan.rect[3]).toDouble(), bounds[3], 1.5)
        assertEquals("the user's selection is as it was", box, selectionBox())
        assertEquals("no temporary channel is left", channels, alphaChannels())
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(main { host.canUndo })
    }

    private fun transformBounds(layer: Long): List<Double> {
        val targets = document().getJSONArray("transformTargets")
        val target = (0 until targets.length()).map { targets.getJSONObject(it) }.first { it.optString("kind") == "pixels" && it.optLong("layer") == layer }
        return target.getJSONArray("bounds").let { b -> List(4) { b.getDouble(it) } }
    }

    @Test fun fillOnLargeImageDownscalesReference() {
        create(6000, 4000)
        select(100, 3000, 5800, 900)
        val pictures = ScriptedImagesPictureGenerator()
        val host = host(chip = true, pictures = pictures)
        host.begin()
        assertTrue(host.picture("Grass", "selection").success)
        host.end()
        val plan = ImagesAsk.fillPlan(6000, 4000, listOf(100, 3000, 5900, 3900))
        val reference = checkNotNull(pictures.requests.single().reference)
        val size = checkNotNull(ImagesAskRaster.pngSize(reference))
        assertTrue(maxOf(size.first, size.second) <= 1536)
        assertEquals(ImagesAskRaster.dimensions(plan.size), size)
        assertTrue(reference.size <= ImagesAskRaster.REFERENCE_BYTES)
        val layer = checkNotNull(layer("Senko fill"))
        assertTrue(layer.getBoolean("hasMask"))
        // Never stretched: the layer's box keeps the plan rect's aspect (the picture's padding was cut off first).
        val bounds = transformBounds(layer.getLong("id"))
        assertEquals(plan.rect[2].toDouble(), bounds[2] - bounds[0], 2.0)
        assertEquals(plan.rect[3].toDouble(), bounds[3] - bounds[1], 2.0)
        assertTrue(main { host.canUndo })
    }

    @Test fun pictureFailureLeavesNoLayer() {
        create()
        select(16, 16, 20, 20)
        val ids = layers().map { it.getLong("id") }
        val history = history()
        var host = host(chip = true)
        host.testAfterPlace = { throw IllegalStateException("mask refused") }
        host.begin()
        var result = host.picture("A cat", "selection")
        host.end()
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("mask refused"))
        assertNull(layer("Senko fill"))
        assertEquals(ids, layers().map { it.getLong("id") })
        assertEquals("no step is left behind", history, history())
        assertFalse("the unmasked layer can't be redone", document().getBoolean("canRedo"))
        assertEquals("nothing of Senko's: no Undo", EditorPanelUndo.None, main { host.state.undo.value })
        // The service fails: nothing is placed.
        val revision = revision()
        host = host(pictures = ScriptedImagesPictureGenerator(failure = "quota exceeded"))
        host.begin()
        result = host.picture("A cat", "new")
        host.end()
        assertTrue(result.text, result.text.contains("quota exceeded"))
        assertEquals(revision, revision())
    }

    // The selection chip

    @Test fun chipOffDeselectsAndRestoresSelection() {
        create()
        select(8, 8, 16, 16)
        val box = selectionBox()
        val channels = alphaChannels()
        val steps = history().size
        val host = host(chip = false)
        assertFalse(runBlocking(Dispatchers.Main) { host.contextNote() }.contains("Selection:"))
        host.begin()
        assertTrue(host.edit(FILL_LAYER).success)
        host.end()
        val filled = layers().first { it.getLong("id") == document().getLong("activeLayer") }
        assertEquals("Senko's fill ran with nothing selected", listOf(0.0, 0.0, 64.0, 64.0),
            filled.getJSONArray("bounds").let { b -> List(4) { b.getDouble(it) } })
        assertEquals("the user's selection is back", box, selectionBox())
        assertEquals("no temporary channel is left in the file", channels, alphaChannels())
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(host.undoNow())
        assertEquals(box, selectionBox())
        assertEquals(steps, history().size)
    }

    @Test fun chipOffPictureFirstRestoresSelection() {
        create()
        select(8, 8, 16, 16)
        val box = selectionBox()
        val channels = alphaChannels()
        val steps = history().size
        val host = host(chip = false)
        host.begin()
        val result = host.picture("A mountain", "new")
        assertTrue(host.addLayer().success)
        host.end()
        assertNotNull(result.text, layer("Senko picture"))
        assertEquals(box, selectionBox())
        assertEquals(channels, alphaChannels())
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
    }

    // Stale, pending work, other writers

    @Test fun staleRevisionStopsAfterTwoRetries() {
        create()
        val steps = history().size
        val host = host()
        host.begin()
        assertTrue(host.addLayer().success)
        outside()
        val first = host.addLayer()
        host.outline()
        outside()
        val second = host.addLayer()
        host.end()
        assertTrue(first.text, first.text.contains("stale_revision") && first.text.contains("retry once"))
        assertTrue(second.text, second.text.contains("keeps changing"))
        assertTrue("the image changed since: Undo is off", host.undoOff)
        assertFalse(main { host.canUndo })
        assertTrue("the chat's own writes still raise its banner", model.state.value.updatedBySenko)
        assertEquals("the other writer's steps weren't folded into Senko's", steps + 3, history().size)
        assertNoMark()
    }

    @Test fun askCommitsPendingWorkFirst() {
        create()
        model.run("layer.new.layer"); flush()
        select(4, 4, 16, 16)
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); flush()
        model.run("select.deselect"); flush()
        val layer = document().getLong("activeLayer")
        main { model.inspector(ImagesTools.Inspector.MOVE) }
        flush()
        val target = checkNotNull(model.state.value.transformTarget())
        model.finishMove(target, ImagesRect(target.rect.x, target.rect.y, target.rect.w * 2, target.rect.h * 2), 0.0, model.state.value.identity); flush()
        assertNotNull(model.state.value.pending)
        main { model.beginLayerRename(layer, "Layer"); model.layerRename.edit("Sky") }
        val steps = history().size
        val host = host()
        host.begin()
        assertTrue(host.addLayer().success)
        host.end()
        assertNull(model.state.value.pending)
        assertNull(model.layerRename.current)
        assertEquals("Sky", layers().first { it.getLong("id") == layer }.getString("name"))
        assertEquals("the rename, the transform, then Senko's one step", steps + 3, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(host.undoNow())
        assertEquals("Undo takes back Senko's step only", steps + 2, history().size)
        // An unapplied crop frame is dropped, never applied.
        main { model.inspector(ImagesTools.Inspector.CROP); model.setCropRect(ImagesRect(8.0, 8.0, 20.0, 20.0)) }
        assertTrue(model.state.value.cropDirty())
        host.begin()
        // The Undo moved the image past what Senko last read: it reads again first, as its prompt says.
        val stale = host.addLayer()
        assertTrue(stale.text, !stale.success && stale.text.contains("stale_revision"))
        host.outline()
        assertTrue(host.addLayer().success)
        host.end()
        assertFalse(model.state.value.cropDirty())
        assertEquals(64, document().getInt("width"))
        assertEquals(64, document().getInt("height"))
    }

    /** Another writer's step between two of Senko's (Senko re-read it with outline): nothing is folded. */
    @Test fun interleavedWriteBetweenSenkoStepsIsNotFolded() {
        create()
        val steps = history().size
        val host = host()
        host.begin()
        val first = host.addLayer()
        outside()
        host.outline()
        val second = host.addLayer()
        host.end()
        assertTrue(first.text, first.text.contains("\"ok\":true"))
        assertTrue("Senko's step after its re-read landed: ${second.text}", second.text.contains("\"ok\":true"))
        assertEquals("Senko's two steps and the other writer's stay apart", steps + 3, history().size)
        assertFalse(main { host.canUndo })
        assertTrue(host.undoOff)
        assertNoMark()
    }

    /** Chip off, the picture fails at its place after the deselect: History goes back to the mark, no empty step stays. */
    @Test fun chipOffPictureFailureLeavesNoStep() {
        create()
        select(8, 8, 16, 16)
        val box = selectionBox()
        val channels = alphaChannels()
        val history = history()
        val host = host(chip = false)
        host.testBeforePlace = { throw IllegalStateException("place refused") }
        host.begin()
        val result = host.picture("A mountain", "new")
        host.end()
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("place refused"))
        assertEquals("no empty Senko Edit step", history, history())
        assertFalse("the dropped selection can't be redone", document().getBoolean("canRedo"))
        assertEquals(box, selectionBox())
        assertEquals(channels, alphaChannels())
        assertEquals(EditorPanelUndo.None, main { host.state.undo.value })
        assertNoMark()
    }

    /** Putting the selection back fails: the temporary channel still goes, the steps stay apart, the mark is freed. */
    @Test fun failedRestoreStillDropsTheChannel() {
        create()
        select(8, 8, 16, 16)
        val channels = alphaChannels()
        val host = host(chip = false)
        host.testFailRestore = true
        host.begin()
        assertTrue(host.addLayer().success)
        host.end()
        assertEquals("no temporary channel is left", channels, alphaChannels())
        assertFalse(main { host.canUndo })
        assertTrue(host.undoOff)
        assertNoMark()
    }

    /** Another writer after Senko's step: nothing folded, the selection is still put back, and the mark is freed. */
    @Test fun foreignWriteRestoresSelectionAndUnmarks() {
        create()
        select(8, 8, 16, 16)
        val box = selectionBox()
        val channels = alphaChannels()
        val host = host(chip = false)
        host.begin()
        assertTrue(host.addLayer().success)
        outside()
        host.end()
        assertEquals(box, selectionBox())
        assertEquals(channels, alphaChannels())
        assertFalse(main { host.canUndo })
        assertTrue(host.undoOff)
        assertNoMark()
    }

    /** The fill's reference and layer come from the canvas being edited: Smart Object contents the user opened. */
    @Test fun fillInsideSmartObjectContents() {
        create(200, 150)
        val project = checkNotNull(model.state.value.project).id
        model.submit { model.placeForAgent(project, revision(), "Inner.png", ScriptedImagesPictureGenerator.png(40, 30)) }.get()
        flush()
        val smart = document().getLong("activeLayer")
        model.run("layer.smartObjects.editContents", JSONObject().put("layer", smart)); flush()
        assertFalse(document().isNull("contentsParent"))
        assertEquals(40, document().getInt("width"))
        select(10, 10, 12, 8)
        val steps = history().size
        val pictures = ScriptedImagesPictureGenerator()
        val host = host(chip = true, pictures = pictures)
        host.begin()
        val result = host.picture("A star", "selection")
        host.end()
        val plan = ImagesAsk.fillPlan(40, 30, listOf(10, 10, 22, 18))
        assertEquals(plan.size, pictures.requests.single().size)
        assertNotNull(result.text, layer("Senko fill"))
        assertFalse("the contents the user opened stay open", document().isNull("contentsParent"))
        assertEquals(40, document().getInt("width"))
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertTrue(main { host.canUndo })
    }

    /** A step refused stale with the mark set and nothing of Senko's landed, never retried: no mark is left. */
    @Test fun aStaleRefusalBeforeAnyChangeLeavesNoMark() {
        create()
        val steps = history().size
        val host = host()
        var once = true
        host.testAfterMark = { if (once) { once = false; kotlinx.coroutines.withContext(Dispatchers.IO) { outside() } } }
        host.begin()
        val result = host.addLayer()
        host.end()
        assertTrue(result.text, result.text.contains("stale_revision"))
        assertEquals(EditorPanelUndo.None, main { host.state.undo.value })
        assertEquals("only the other writer's step", steps + 1, history().size)
        assertNoMark()
    }

    // Closing, the background and deleting (R7)

    /**
     * R7, Done with a reply that outlives Stop (a tool that ignores it; here the chat never ends the message): past the
     * bound the host is abandoned, what landed is squashed into one step, the image is let go and saved, and the close goes
     * ahead. The late end finds nothing to do, and the host never holds an image again.
     */
    @Test fun closePastTheBoundAbandonsSquashesAndCloses() {
        create()
        val project = checkNotNull(model.state.value.project)
        val count = layers().size
        val host = host()
        host.begin()
        assertTrue(host.addLayer().success)
        assertTrue(model.askHolding)
        main { model.close() }
        assertTrue("no host may take the image while it closes", model.askClosing)
        waitFor(timeoutMs = 30_000, what = "the close") { model.state.value.project == null && !model.state.value.busy && !model.askClosing }
        assertTrue(host.detached)
        assertFalse(model.askHolding)
        assertNull("the panel's host and chat went with the image", model.askPanel.host)
        assertNull(model.askPanel.session)
        // The chat's late end: nothing to squash or release.
        runBlocking(Dispatchers.Main) { host.endMessage(EditorMessageOutcome.STOPPED); host.settled() }
        model.open(project); flush()
        assertEquals("Senko's layer reached the file", count + 1, layers().size)
        assertEquals(0, alphaChannels())
        assertFalse("a detached host never holds again", host.addLayer().success)
        assertFalse(model.askHolding)
    }

    /**
     * R7, the app going to the background with a reply that outlives Stop: past the bound the host is abandoned and
     * dropped, what landed squashed into one step and saved, the parked selection back; the panel opens again on a new
     * host, whose message is its own step.
     */
    @Test fun backgroundPastTheBoundSavesAndAskStillWorks() {
        create()
        select(8, 8, 16, 16)
        val box = selectionBox()
        val channels = alphaChannels()
        val steps = history().size
        val host = host(chip = false)
        host.begin()
        assertTrue(host.addLayer().success)
        assertTrue(host.addLayer().success)
        assertNotEquals("nothing is saved while Ask runs", model.state.value.identity, model.state.value.saved?.identity)
        main { model.enteredBackground() }
        assertFalse("the panel closed with its chat", model.askOpen)
        waitFor(timeoutMs = 30_000, what = "the abandon") { !model.askHolding && !model.state.value.busy && model.askPanel.host == null }
        flush()
        assertTrue(host.detached)
        assertEquals(steps + 1, history().size)
        assertEquals("Senko Edit", history().last())
        assertEquals("the image saved before the app suspends", model.state.value.identity, model.state.value.saved?.identity)
        assertEquals("the parked selection is back", box, selectionBox())
        assertEquals(channels, alphaChannels())
        val next = host()
        assertNotSame("the abandoned host is replaced", host, next)
        assertFalse(next.detached)
        next.begin()
        assertTrue(next.addLayer().success)
        next.end()
        assertEquals(steps + 2, history().size)
        assertEquals("Senko Edit", history().last())
    }

    /** The model's state flow, for the tests that fake a busy editor (another writer mid-step). */
    @Suppress("UNCHECKED_CAST")
    private val mutableState get() = ImagesModel::class.java.getDeclaredField("mutable").apply { isAccessible = true }.get(model)
        as kotlinx.coroutines.flow.MutableStateFlow<com.usesenko.app.images.ImagesState>

    /**
     * Fix round 1 I1: a chat-list tap for another image while the open one is busy (the chat's senko-images mid-step on it).
     * The close is dropped, the image stays, and openID neither loops on the main thread nor keeps the request; once the
     * editor is free the tap opens the other image.
     */
    @Test fun aChatListTapWhileBusyNeitherLoopsNorKeepsTheRequest() {
        create()
        val other = checkNotNull(model.state.value.project).id
        model.library(); flush()
        create()
        val open = checkNotNull(model.state.value.project).id
        mutableState.value = mutableState.value.copy(busy = true)
        try {
            val started = System.currentTimeMillis()
            main { model.openID(other, ask = true) }
            assertTrue("openID returned at once", System.currentTimeMillis() - started < 2_000)
            waitFor(what = "the dropped close to finish") { !model.askClosing }
            assertEquals("the busy image stays open", open, model.state.value.project?.id)
            assertNull("the request is cleared, so a later manual open never pops the panel", model.askWhenOpened)
        } finally {
            mutableState.value = mutableState.value.copy(busy = false)
        }
        main { model.openID(other, ask = true) }
        waitFor(what = "the other image") { model.state.value.project?.id == other && !model.state.value.busy }
        assertEquals("the panel waits for the screen", other, model.askWhenOpened)
    }

    /** Fix round 1: a close while one runs joins it; both callers hear when the image has closed. */
    @Test fun aSecondCloseJoinsTheRunningOne() {
        create()
        var first = 0
        var second = 0
        main { model.close { first++ }; model.close { second++ } }
        waitFor(what = "the close") { first == 1 && second == 1 }
        assertNull(model.state.value.project)
        assertFalse(model.askClosing)
    }

    /** Deleting the open image drops Ask's panel, so the next image never opens one pinned to the deleted image. */
    @Test fun deletingTheImageDropsAsk() {
        create()
        val host = host()
        host.begin()
        assertTrue(host.addLayer().success)
        host.end()
        assertTrue(model.askOpen)
        main { model.delete() }
        waitFor(what = "the delete") { model.state.value.project == null && !model.state.value.busy }
        assertNull(model.askPanel.host)
        assertFalse(model.askOpen)
        create()
        assertNull("no panel for the next image until it is opened", model.askPanel.host)
        val next = host()
        assertEquals(model.state.value.project?.id, next.projectID)
    }

    private companion object {
        const val NEW_LAYER = """[{"id":"layer.new.layer","params":{}}]"""
        const val FILL_LAYER = """[{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]"""
    }
}
