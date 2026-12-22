package com.usesenko.app.images.ask

import com.usesenko.app.images.agentWrote
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import kotlin.coroutines.EmptyCoroutineContext

/**
 * ImagesEditorHost on a fake editor ([FakeImagesAskHost]) (phase 4 Task 6): the tools, prompt section and note; the lazy
 * mark and lock; one Undo step per message on every way out; the guarded panel Undo; stale edits; the selection chip rule;
 * senko_picture; the chat's senko-images on the open image; the owner token and the abandoned host. Scenarios ported from
 * the card's old model tests (Photos' card went in Task 7) and iOS ImagesEditorHostTests.swift (its twin).
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ImagesEditorHostTest {
    private val raster = FakeImagesFillRaster()

    /** A host on [image]. Each host gets its own project id unless one is given, so the senko-images registry never mixes tests. */
    private fun TestScope.host(
        image: ImagesAskHost = FakeImagesAskHost(), pictures: ImagesPictureGenerator = ScriptedImagesPictureGenerator(),
        projectID: UUID = UUID.randomUUID(),
    ) = ImagesEditorHost(image, projectID, pictures, backgroundScope, raster = raster, work = EmptyCoroutineContext).also { it.chatSessionID = { CHAT } }

    private suspend fun ImagesEditorHost.call(name: String, args: JSONObject): EditorHostToolResult = handle(name, args.toString())
    private suspend fun ImagesEditorHost.edit(commands: String) = call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "edit").put("commands", commands))
    private suspend fun ImagesEditorHost.addLayer() = edit(NEW_LAYER)
    private suspend fun ImagesEditorHost.outline() = call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "outline"))
    private suspend fun ImagesEditorHost.picture(prompt: String, mode: String) =
        call(ImagesAsk.PICTURE_TOOL_NAME, JSONObject().put("prompt", prompt).put("mode", mode))

    private suspend fun ImagesEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        endMessage(outcome)
        settled()
    }

    private fun JSONArray.ids() = List(length()) { getJSONObject(it).getString("id") }

    // Surface

    @Test fun toolsAreTheImagesAskTools() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        assertEquals(listOf(ImagesAsk.TOOL, ImagesAsk.PICTURE_TOOL), host.tools)
        assertSame("the schemas are the shared ones (ImagesAskTest checks them against agent-prompts.json)", ImagesAsk.TOOL, host.tools[0])
        assertSame(ImagesAsk.PICTURE_TOOL, host.tools[1])
        assertFalse(image.busy)
    }

    @Test fun documentRefAndPromptSection() = runTest {
        val image = FakeImagesAskHost()
        val id = UUID.fromString("6f9619ff-8b86-d011-b42d-00c04fc964ff")
        val host = host(image, projectID = id)
        assertEquals(id, host.projectID)
        assertEquals("photos", host.documentRef.kind)
        assertEquals("6f9619ff-8b86-d011-b42d-00c04fc964ff", host.documentRef.id)
        assertEquals("Ask", host.documentRef.name)
        val prompt = host.promptSection
        assertTrue(prompt, prompt.startsWith("You are inside the user's photo 'Ask'. Change it only with senko_images and senko_picture; " +
            "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.\n"))
        assertTrue(prompt, prompt.contains("- outline: ") && prompt.contains("- commands: ") && prompt.contains("- edit: "))
        assertTrue(prompt, prompt.contains("Use senko_picture to make imagery"))
        assertTrue(prompt, prompt.contains("stale_revision") && prompt.contains("read it again"))
        assertTrue(prompt, prompt.endsWith("Don't save the document's contents to memory unless the user asks."))
        assertFalse("the chat keeps the conversation now", prompt.contains("Each request stands alone"))
        assertFalse("the chat prompt already says it", prompt.contains("in the user's language"))
        assertFalse(prompt.contains("{name}"))
        assertEquals("word for word iOS's", IOS_PROMPT_TEMPLATE, ImagesEditorHost.PROMPT_TEMPLATE)
        image.title = "Beach"
        host.imageChanged()
        assertEquals("the name follows a rename", "Beach", host.documentRef.name)
        assertTrue(host.promptSection.startsWith("You are inside the user's photo 'Beach'."))
    }

    @Test fun lookShowsThePhotoAndTakesNoLock() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        val result = host.call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "look"))
        assertTrue(result.text, result.success)
        assertSame(FakeImagesAskHost.LOOK, result.imagePng)
        assertEquals("image/jpeg", result.imageMime)
        val answer = JSONObject(result.text)
        assertEquals(64, answer.getInt("width"))
        assertEquals(1, answer.getJSONObject("look").getInt("revision"))
        assertNull("looking changes nothing", image.holder)
        host.end()
    }

    @Test fun anEditAnswersWithThePhotoAfterIt() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        val result = host.addLayer()
        assertTrue(result.text, result.success && result.text.contains("\"ok\":true"))
        assertEquals("image/jpeg", result.imageMime)
        assertEquals("the photo after the edit", image.revision.toInt(), JSONObject(result.text).getJSONObject("look").getInt("revision"))
        host.end()
    }

    @Test fun aPhotoThatCantBeDrawnStillAnswersTheEdit() = runTest {
        val image = FakeImagesAskHost().apply { failLook = true }
        val host = host(image)
        host.beginMessage()
        val result = host.addLayer()
        assertTrue(result.text, result.success)
        assertNull(result.imagePng)
        assertFalse(result.text, result.text.contains("look"))
        host.end()
    }

    @Test fun contextNoteHasTheCanvasTheLayerAndTheChip() = runTest {
        val image = FakeImagesAskHost(96, 64)
        image.select(8, 8, 16, 12)
        val host = host(image)
        var note = host.contextNote()
        assertTrue(note, note.contains("Image: Ask, 96x64 px"))
        assertTrue(note, note.contains("Active layer: Background (Background, id 1)"))
        assertFalse("no chip, no selection: $note", note.contains("Selected") || note.contains("Selection:"))
        assertEquals("Background", host.state.contextLine.value)
        host.setChip(withSelection = true)
        val chip = host.state.chip.value!!
        assertEquals("Selection · 16 × 12 px", chip.label)
        note = host.contextNote()
        assertTrue(note, note.contains("Selected: Selection · 16 × 12 px"))
        assertTrue(note, note.contains("Selection: 16x12 px at x 8, y 8"))
        host.state.onRemoveChip()
        assertNull(host.state.chip.value)
        note = host.contextNote()
        assertFalse("removing the chip drops it: $note", note.contains("Selected") || note.contains("Selection:"))
        image.user("select.deselect")
        host.setChip(withSelection = true)
        assertNull("no selection, no chip", host.state.chip.value)
        image.ended = true
        host.imageChanged()
        assertTrue(host.contextNote().contains("The image isn't open."))
        assertEquals("Ask", host.documentRef.name)
    }

    // Mark, lock and one Undo step

    @Test fun readingTakesNoLock() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        val read = host.outline()
        assertTrue(read.text, read.success)
        assertTrue(read.text, read.text.contains("\"layers\""))
        val commands = host.call(ImagesAsk.TOOL_NAME, JSONObject().put("action", "commands").put("filter", "layer"))
        assertTrue(commands.text, commands.success)
        assertEquals("reads never mark", 0, host.marks)
        assertEquals("reads never lock", 0, host.holds)
        assertFalse(image.busy)
        assertFalse(image.holding)
        assertFalse(host.state.senkoEditing.value)
        host.end()
        assertEquals("a message that only read offers no Undo", EditorPanelUndo.None, host.state.undo.value)
        assertNull(image.mark)
        assertTrue(image.log.isEmpty())
    }

    @Test fun theFirstEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        val one = host.addLayer()
        assertTrue(one.text, one.success)
        assertTrue(one.text, one.text.contains("\"ok\":true"))
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        assertTrue(image.holding)
        assertSame("the host owns the hold", host, image.holder)
        assertTrue(image.busy)
        assertTrue(host.state.senkoEditing.value)
        val two = host.addLayer()
        assertTrue(two.text, two.success)
        assertEquals("the mark is taken once per message", 1, host.marks)
        assertEquals("the lock is taken once per message", 1, host.holds)
        host.end()
        assertEquals(layers + 2, image.image.layers.size)
        assertEquals("both batches are one step", steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertFalse(image.holding)
        assertFalse(image.busy)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertFalse("the host's own revisions don't raise the chat's banner", image.updatedBySenko)
        assertEquals("the image saved once, after the squash", image.revision, image.savedRevision)
        assertNull(image.mark)
        assertEquals(listOf("senko.history.mark", "[layer.new.layer]", "[layer.new.layer]", "senko.history.squash"), image.log)
    }

    @Test fun thePanelsUndoTakesTheMessageBack() = runTest {
        val image = FakeImagesAskHost()
        val before = image.image
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.edit(FILL)
        host.picture("A mountain", "new")
        host.end(EditorMessageOutcome.FAILED)
        assertEquals("an error still squashes", EditorPanelUndo.Available, host.state.undo.value)
        host.state.onUndo()
        host.settled()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertEquals("what the editor's Undo drops goes first", 1, image.drafts)
        assertEquals("one Undo takes the whole message back", before, image.image)
        assertEquals(steps, image.history.size)
    }

    @Test fun theNextMessageIsItsOwnStep() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        host.end()
        host.beginMessage()
        val two = host.addLayer()
        assertTrue("the squash didn't make Senko's own view stale: ${two.text}", two.success)
        host.end()
        assertEquals(2, host.marks)
        assertEquals(steps + 2, image.history.size)
        host.undo()
        assertEquals("each message is its own step", layers + 1, image.image.layers.size)
    }

    @Test fun undoAfterAUserChangeIsUnavailable() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        host.end()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertTrue(host.canUndo)
        image.busy = true
        assertFalse("the panel's Undo waits while other work runs", host.canUndo)
        image.busy = false
        image.user("layer.new.layer")
        host.imageChanged()
        val layers = image.image.layers.size
        assertEquals(EditorPanelUndo.Unavailable("The image changed since, so Undo is off."), host.state.undo.value)
        assertFalse(host.canUndo)
        host.state.onUndo()
        host.settled()
        assertEquals("Undo did nothing", layers, image.image.layers.size)
    }

    /** Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits wait. */
    @Test fun aUserEditWhileLockedIsRefused() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val host = host(image)
        host.beginMessage()
        host.outline()
        assertTrue("reading doesn't lock", image.user("layer.new.layer"))
        host.outline()
        val senko = host.addLayer()
        assertTrue(senko.text, senko.success)
        assertFalse("a user command doesn't start while Senko edits", image.user("layer.new.layer"))
        host.end(EditorMessageOutcome.STOPPED)
        assertTrue("the user edits again once the message ended", image.user("layer.new.layer"))
        assertEquals(layers + 3, image.image.layers.size)
        assertTrue(image.undo(image.revision))
        assertTrue(image.undo(image.revision))
        assertEquals("Undo never removes the user's edit before Senko's", layers + 1, image.image.layers.size)
    }

    @Test fun everyOutcomeSquashes() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        EditorMessageOutcome.entries.forEachIndexed { index, outcome ->
            host.beginMessage()
            host.addLayer()
            host.addLayer()
            host.end(outcome)
            assertFalse("$outcome", image.busy)
            assertEquals("$outcome", steps + index + 1, image.history.size)
            assertEquals("$outcome", "Senko Edit", image.history.last())
            assertEquals("$outcome", EditorPanelUndo.Available, host.state.undo.value)
        }
    }

    /** The chat runs a turn's tool calls in parallel: they run one after the other in the host, one mark, one step. */
    @Test fun concurrentEditsInOneTurnAreOneStep() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.outline()
        val calls = List(3) { async { host.addLayer() } }
        runCurrent()
        host.endMessage(EditorMessageOutcome.COMPLETED)
        val results = calls.awaitAll()
        host.settled()
        assertTrue(results.joinToString("\n") { it.text }, results.all { it.success })
        assertEquals(1, host.marks)
        assertEquals(layers + 3, image.image.layers.size)
        assertEquals("the end squashed after the last call", steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** A name being typed is applied and a crop frame dropped before Senko's first change; a busy editor bounds the wait. */
    @Test fun theFirstChangeCommitsPendingWorkFirst() = runTest {
        val image = FakeImagesAskHost()
        image.pendingRename = 1L to "Sky"
        image.cropDirty = true
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        // Senko hasn't read yet: its first edit goes out at the image as it is once the user's work landed.
        val first = host.addLayer()
        assertTrue(first.text, first.success)
        assertEquals(1, image.prepares)
        assertEquals("Sky", image.image.layers.first { it.id == 1L }.name)
        assertFalse(image.cropDirty)
        host.end()
        assertEquals("the rename, then Senko's one step", steps + 2, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        host.undo()
        assertEquals("Undo takes back Senko's step only", steps + 1, image.history.size)
        // Other work that never ends: the host waits a bounded while, commits nothing, and never takes the image.
        image.busy = true
        host.beginMessage()
        val waiting = async { host.addLayer() }
        advanceTimeBy(9_000)
        assertFalse("still waiting", waiting.isCompleted)
        advanceTimeBy(2_000)
        runCurrent()
        val refused = waiting.await()
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.contains("\"busy\""))
        assertEquals("nothing is committed for a change that doesn't run", 1, image.prepares)
        assertFalse(image.holding)
        image.busy = false
        host.end()
    }

    // Closing the editor

    /**
     * Review Focus 2: the editor closes mid-message; the message still squashes into one step, the lock goes and the parked
     * selection comes back. Late calls are refused.
     */
    @Test fun stoppedWithTheEditorClosingStillSquashesAndReleases() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val layers = image.image.layers.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        host.addLayer()
        assertNull("chip off: the selection is parked", image.image.selection)
        image.closing = true
        val late = host.addLayer()
        assertFalse("no change once the editor is closing: ${late.text}", late.success)
        assertTrue(late.text, late.text.contains("\"closed\""))
        host.end(EditorMessageOutcome.STOPPED)
        assertFalse(image.busy)
        assertFalse(image.holding)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(layers + 2, image.image.layers.size)
        assertEquals("squashed before the image closed", steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals("the parked selection is back", box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        image.closing = false
        image.ended = true
        val after = host.addLayer()
        assertFalse(after.success)
        assertTrue(after.text, after.text.contains("\"closed\""))
    }

    // Stale edits

    /**
     * Another writer moves the image after Senko's read: the edit is refused with re-read guidance; an edit without a fresh
     * read is refused again (never a blind retry), and the second refusal tells Senko to stop.
     */
    @Test fun aStaleEditIsRefusedWithReReadGuidance() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val host = host(image)
        host.beginMessage()
        host.outline()
        image.user("layer.new.layer")
        val stale = host.addLayer()
        assertFalse(stale.success)
        assertTrue(stale.text, stale.text.contains("stale_revision") && stale.text.contains("Read it again with outline"))
        assertFalse("nothing of Senko's landed: the user isn't locked out", image.holding)
        assertFalse(host.state.senkoEditing.value)
        val blind = host.addLayer()
        assertFalse("no blind retry: ${blind.text}", blind.success)
        assertTrue(blind.text, blind.text.contains("keeps changing"))
        val third = host.addLayer()
        assertTrue("no third try: ${third.text}", third.text.contains("keeps changing"))
        assertEquals("only the user's layer", layers + 1, image.image.layers.size)
        host.end()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertNull(image.mark)
        host.beginMessage()
        host.outline()
        val fresh = host.addLayer()
        assertTrue("a new message starts over after a read: ${fresh.text}", fresh.success)
        host.end()
    }

    /** A step refused stale with the mark set and nothing of Senko's landed: the mark goes, the lock goes. */
    @Test fun aStaleRefusalBeforeAnyChangeLeavesNoMark() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        var once = true
        host.testAfterMark = { if (once) { once = false; image.outside() } }
        host.beginMessage()
        host.outline()
        val result = host.addLayer()
        assertTrue(result.text, result.text.contains("stale_revision"))
        assertFalse(image.holding)
        host.end()
        assertEquals(listOf("senko.history.mark", "outside", "senko.history.unmark"), image.log)
        assertEquals("only the other writer's step", steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertNull(image.mark)
    }

    /** Another writer that bypasses the host lands between two of Senko's steps: nothing is folded and Undo is off. */
    @Test fun anInterleavedWriteIsNotFolded() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        image.outside()
        host.outline()
        val second = host.addLayer()
        assertTrue("Senko's step after its re-read landed: ${second.text}", second.success)
        host.end()
        assertEquals("Senko's two steps and the other writer's stay apart", steps + 3, image.history.size)
        assertEquals(EditorPanelUndo.Unavailable(ImagesEditorHost.Messages().changedSince), host.state.undo.value)
        assertNull(image.mark)
        assertFalse(image.log.contains("senko.history.squash"))
        assertFalse(image.busy)
    }

    /** Senko's own reads between its steps never count as another writer. */
    @Test fun ownReadBetweenSenkoStepsStillFolds() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        host.outline()
        host.addLayer()
        host.end()
        assertEquals(steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertNull(image.mark)
    }

    /** A refused command, a host-only command, a bad batch and an unknown tool change nothing and take no lock. */
    @Test fun refusedCommandsChangeNothing() = runTest {
        val image = FakeImagesAskHost()
        val revision = image.revision
        val host = host(image)
        host.beginMessage()
        val save = host.edit("""[{"id":"file.save","params":{}}]""")
        assertTrue(save.text, save.text.contains("not_allowed") && save.text.contains("file.save"))
        val squash = host.edit("""[{"id":"senko.history.squash"}]""")
        assertTrue(squash.text, squash.text.contains("not_allowed"))
        val bad = host.edit("not json")
        assertTrue(bad.text, bad.text.contains("invalid"))
        val unknown = host.call("senko_other", JSONObject())
        assertTrue(unknown.text, unknown.text.contains("invalid"))
        assertFalse(listOf(save, squash, bad, unknown).any { it.success })
        assertEquals(0, host.holds)
        host.end()
        assertEquals(revision, image.revision)
    }

    // The selection chip

    /** An edit answers with what its commands found, without the host's own parking steps, and the canvas size. */
    @Test fun editAnswersWithItsCommandsResults() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val host = host(image)
        host.beginMessage()
        val sampled = host.handle("senko_images", JSONObject().put("action", "edit")
            .put("commands", """[{"id":"document.sampleColor","params":{"x":1,"y":1}}]""").toString())
        val answer = JSONObject(sampled.text)
        assertEquals(sampled.text, "[[0.5,0.25,0.75,1]]", answer.getJSONArray("results").toString().replace("1.0", "1"))
        assertEquals(64, answer.getInt("width"))
        val plain = host.addLayer()
        assertFalse("nothing to say", JSONObject(plain.text).has("results"))
        host.end()
    }

    /** Chip off, a selection Senko made itself: it reads it and fills it, and the user's own comes back afterwards. */
    @Test fun senkoFillsASelectionItMade() = runTest {
        for (userSelected in listOf(false, true)) {
            val image = FakeImagesAskHost()
            if (userSelected) image.select(8, 8, 16, 16)
            val before = image.image.selection
            val pictures = ScriptedImagesPictureGenerator()
            val host = host(image, pictures)
            host.beginMessage()
            assertTrue(host.picture("A hat", "selection").text.contains("no_selection"))
            host.handle("senko_images", JSONObject().put("action", "edit").put("commands", """[{"id":"select.subject"}]""").toString())
            assertTrue(host.outline().text.contains("\"selection\""))
            val filled = host.picture("A hat", "selection")
            assertTrue(filled.text, filled.success)
            host.end()
            if (userSelected) assertEquals(before, image.image.selection)
            host.setChip(withSelection = false)
            host.beginMessage()
            assertFalse("only for the message that made it", host.outline().text.contains("\"selection\""))
            host.end()
        }
    }

    /** A crop frame the user drew is in the note, also after Senko's first change dropped it, until the message ends. */
    @Test fun noteGivesTheDrawnCropFrame() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        assertFalse(host.contextNote().contains("Crop frame"))
        image.cropDirty = true
        host.beginMessage()
        val line = "Crop frame the user drew, not applied yet: 20x10 px at x 4, y 6, angle 0.0"
        assertTrue(host.contextNote(), host.contextNote().contains(line))
        host.addLayer()
        assertFalse(image.cropDirty)
        assertTrue(host.contextNote(), host.contextNote().contains(line))
        host.end()
        assertFalse(host.contextNote().contains("Crop frame"))
    }

    /** Too many commands for their parameters: every name, grouped, and none a batch refuses; a filter's words all count. */
    @Test fun commandListGivesEveryNameWhenItIsLong() {
        val many = JSONArray()
        for (i in 0 until 300) many.put(JSONObject().put("id", "filter.blur.kind$i").put("label", "Blur $i").put("params", "x".repeat(200)).put("enabled", true))
        many.put(JSONObject().put("id", "tools.setColors").put("label", "Colors").put("params", "{}").put("enabled", true).put("batch", false))
        val names = JSONObject(ImagesAsk.commandList(many, null))
        assertTrue(names.getJSONArray("commands").getString(0).startsWith("filter.blur: kind0 kind1 "))
        assertTrue(names.getString("note"), names.getString("note").contains("300 commands"))
        assertFalse(names.toString().contains("setColors"))
        val one = JSONObject(ImagesAsk.commandList(many, "BLUR kind299")).getJSONArray("commands")
        assertEquals(1, one.length())
        assertEquals(200, one.getJSONObject(0).getString("params").length)
    }

    /**
     * A selection made while the panel is open goes on the chip, so Senko sees it; one the user removed stays off until
     * they select again; a message keeps the chip it was sent with and the next one has the selection as it is then.
     */
    @Test fun chipFollowsASelectionMadeWhileThePanelIsOpen() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.setChip(withSelection = true)
        assertNull(host.state.chip.value)
        image.select(8, 8, 16, 16)
        host.imageChanged()
        assertEquals("Selection · 16 × 16 px", host.state.chip.value?.label)
        host.beginMessage()
        assertTrue(host.outline().text.contains("\"selection\""))
        image.select(4, 4, 20, 10)
        host.imageChanged()
        assertEquals("the running message keeps its chip", "Selection · 16 × 16 px", host.state.chip.value?.label)
        host.end()
        assertEquals("Selection · 20 × 10 px", host.state.chip.value?.label)
        host.state.onRemoveChip()
        host.imageChanged()
        assertNull("removed: off until the user selects again", host.state.chip.value)
        image.select(8, 8, 16, 16)
        host.imageChanged()
        assertEquals("Selection · 16 × 16 px", host.state.chip.value?.label)
        image.user("select.deselect")
        host.imageChanged()
        assertNull(host.state.chip.value)
    }

    /**
     * `_selectionRule`, chip off: outline leaves the box out; Senko's first edit runs with nothing selected; the user's
     * selection is parked in a temporary channel and back at the squash, inside the one step.
     */
    @Test fun chipOffParksTheSelectionAndRestoresItAtTheSquash() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val steps = image.history.size
        val host = host(image)
        host.setChip(withSelection = true)
        host.state.onRemoveChip()
        host.beginMessage()
        val read = host.outline()
        assertFalse(read.text, read.text.contains("\"selection\""))
        assertEquals("reading parks nothing", box, image.image.selection)
        val filled = host.edit(FILL)
        assertTrue(filled.text, filled.success)
        assertEquals("parked inside Senko's first batch", listOf("select.saveSelection", "select.deselect", "layer.new.layer", "edit.fill"),
            image.batches.first().ids())
        assertNull(image.image.selection)
        assertEquals("in a temporary channel", channels + 1, image.image.channels.size)
        assertEquals("Senko's fill ran with nothing selected", listOf(0.0, 0.0, 64.0, 64.0), image.image.layers.first { it.fill == "#1F4E79" }.bounds)
        host.end()
        assertEquals("the user's selection is back", box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        host.undo()
        assertEquals(box, image.image.selection)
        assertEquals(steps, image.history.size)
        // Chip on: the outline gives the box, and nothing is parked.
        host.setChip(withSelection = true)
        host.beginMessage()
        val seen = host.outline()
        assertTrue(seen.text, seen.text.contains("\"selection\":{\"height\":16,\"width\":16,\"x\":8,\"y\":8}"))
        host.addLayer()
        assertEquals(box, image.image.selection)
        host.end()
    }

    /** The same on Stop: the parked selection is back at the squash. */
    @Test fun chipOffSelectionIsRestoredOnStop() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        assertNull(image.image.selection)
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals(box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** Chip off, Senko's first change is a picture: the selection is dropped before the place and back afterwards. */
    @Test fun chipOffPictureFirstRestoresSelection() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        val placed = host.picture("A mountain", "new")
        assertTrue(placed.text, placed.success)
        host.addLayer()
        host.end()
        assertNotNull(image.layer("Senko picture"))
        assertEquals("the selection was dropped before the place",
            listOf("senko.history.mark", "[select.saveSelection, select.deselect]", "place"), image.log.take(3))
        assertEquals(box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(steps + 1, image.history.size)
        host.undo()
        assertNull(image.layer("Senko picture"))
        assertEquals(box, image.image.selection)
        assertEquals(steps, image.history.size)
    }

    /** Putting the selection back fails: the temporary channel still goes, the steps stay apart, the mark is freed. */
    @Test fun failedRestoreStillDropsTheChannel() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val channels = image.image.channels.size
        val host = host(image)
        host.testFailRestore = true
        host.beginMessage()
        host.addLayer()
        host.end()
        assertEquals("no temporary channel is left", channels, image.image.channels.size)
        assertEquals(EditorPanelUndo.Unavailable(ImagesEditorHost.Messages().changedSince), host.state.undo.value)
        assertNull(image.mark)
        assertEquals("senko.history.unmark", image.log.last())
    }

    /** Another writer after Senko's step: nothing folded, the selection is still put back, and the mark is freed. */
    @Test fun foreignWriteRestoresSelectionAndUnmarks() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        image.outside()
        host.end()
        assertEquals(box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(EditorPanelUndo.Unavailable(ImagesEditorHost.Messages().changedSince), host.state.undo.value)
        assertNull(image.mark)
        assertFalse("nothing was folded", image.log.contains("senko.history.squash"))
    }

    /** Chip off, the picture fails at its place after the park: History goes back to the mark, no empty step stays. */
    @Test fun chipOffPictureFailureLeavesNoStep() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val history = image.history
        val host = host(image)
        host.testBeforePlace = { throw IllegalStateException("place refused") }
        host.beginMessage()
        val result = host.picture("A mountain", "new")
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("place refused"))
        host.end()
        assertEquals("no empty Senko Edit step", history, image.history)
        assertFalse("the dropped selection can't be redone", image.canRedo)
        assertEquals(box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertNull(image.mark)
    }

    /** History trimmed at its limit: the way back to the mark counts Senko's own steps, never past the mark. */
    @Test fun chipOffPictureFailureAtHistoryLimitLeavesNoStep() = runTest {
        val image = FakeImagesAskHost()
        image.historyLimit = 4
        repeat(5) { image.user("layer.new.layer") }
        image.select(8, 8, 16, 16)
        val full = image.history
        val box = image.image.selection
        val channels = image.image.channels.size
        val layers = image.layerIds
        val host = host(image)
        host.testBeforePlace = { throw IllegalStateException("place refused") }
        host.beginMessage()
        val result = host.picture("A mountain", "new")
        assertTrue(result.text, result.text.contains("place refused"))
        host.end()
        assertEquals("one Undo, not past the mark", 1, image.log.count { it == "edit.undo" })
        assertFalse("no empty Senko Edit step: ${image.history}", image.history.contains("Senko Edit"))
        assertEquals("back at the mark", full.takeLast(3), image.history.takeLast(3))
        assertEquals(layers, image.layerIds)
        assertEquals(box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertNull(image.mark)
    }

    /** Smart Object contents Senko opened can't close at the way out: the temporary channel goes to the editor. */
    @Test fun channelLeftInOpenContentsGoesToTheEditor() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val host = host(image)
        image.failClose = true
        host.beginMessage()
        val opened = host.edit("""[{"id":"layer.smartObjects.editContents","params":{"layer":1}}]""")
        assertTrue(opened.text, opened.success)
        host.end()
        assertTrue(image.contentsOpen)
        assertEquals("the close was tried again once", 2, image.log.count { it == "senko.closeContents" })
        assertEquals(1, image.leftChannels.size)
        assertEquals(1L, image.leftChannels[0].first)
        assertTrue(image.leftChannels[0].second, image.leftChannels[0].second.startsWith("Senko selection "))
        assertNull(image.mark)
        assertFalse(image.busy)
    }

    // senko_picture

    @Test fun senkoPictureAddsANamedLayerAndReturnsThePicture() = runTest {
        val image = FakeImagesAskHost(96, 64)
        val pictures = ScriptedImagesPictureGenerator()
        val steps = image.history.size
        val host = host(image, pictures)
        host.beginMessage()
        val result = host.picture("A mountain at dawn", "new")
        assertTrue(result.text, result.success)
        host.end()
        assertEquals(1, pictures.requests.size)
        assertNull("a new picture has no reference", pictures.requests[0].reference)
        assertEquals("the size closest to the canvas's aspect", "1536x1024", pictures.requests[0].size)
        assertEquals("Senko picture.png", image.places.single().first)
        val layer = image.layer("Senko picture")!!
        assertEquals("Smart Object", layer.kind)
        assertTrue(result.text, result.text.contains("\"layer\":${layer.id}") && result.text.contains("\"box\":[") &&
            result.text.contains("\"name\":\"Senko picture\""))
        val png = result.imagePng!!
        assertTrue("the picture goes back to the chat as PNG", png.size > 4 && png[0] == 0x89.toByte() && png[1] == 'P'.code.toByte())
        assertEquals(1536 to 1024, ImagesAskRaster.pngSize(png))
        assertEquals(steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun fillMasksToSelectionAndKeepsSelection() = runTest {
        val image = FakeImagesAskHost(200, 150)
        image.select(80, 60, 40, 30)
        val box = image.image.selection
        val channels = image.image.channels.size
        val steps = image.history.size
        val plan = ImagesAsk.fillPlan(200, 150, listOf(80, 60, 120, 90))
        val pictures = ScriptedImagesPictureGenerator()
        val host = host(image, pictures)
        host.setChip(withSelection = true)
        host.beginMessage()
        val result = host.picture("A red flower", "selection")
        assertTrue(result.text, result.success)
        assertNotNull(result.imagePng)
        host.end()
        assertEquals(plan.size, pictures.requests.single().size)
        assertEquals("the composite is read once, for the plan", listOf(plan), raster.references)
        val layer = image.layer("Senko fill")!!
        assertTrue("masked to the selection", layer.hasMask)
        assertEquals("the mask is the user's selection, feathered", box, layer.maskBox)
        assertEquals(plan.feather, layer.feather)
        assertEquals(listOf("select.saveSelection", "select.deselect", "edit.transform", "select.loadSelection", "select.modify.feather",
            "layer.layerMask.revealSelection", "select.loadSelection", "channel.delete"), image.batches.last().ids())
        assertEquals("the user's selection is as it was", box, image.image.selection)
        assertEquals("no temporary channel is left", channels, image.image.channels.size)
        assertEquals(steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun pictureRefusalsAndFailuresAddNothing() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.layerIds
        // Chip on, nothing selected; then a selection with the chip removed: mode selection is refused, nothing asked for.
        val pictures = ScriptedImagesPictureGenerator()
        var host = host(image, pictures)
        host.setChip(withSelection = true)
        host.beginMessage()
        var result = host.picture("A hat", "selection")
        assertTrue(result.text, result.text.contains("no_selection"))
        host.end()
        image.select(10, 10, 20, 20)
        val selected = image.revision
        host.setChip(withSelection = false)
        host.beginMessage()
        result = host.picture("A hat", "selection")
        assertTrue(result.text, result.text.contains("no_selection"))
        host.end()
        assertTrue("no picture was asked for", pictures.requests.isEmpty())
        // The service fails; no Senko account image model: nothing added, no lock.
        host = host(image, ScriptedImagesPictureGenerator(failure = "quota exceeded"))
        host.beginMessage()
        result = host.picture("A cat", "new")
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("quota exceeded"))
        host.end()
        host = host(image, ManagedImagesPictureGenerator({ null }, { _, _ -> null }))
        host.beginMessage()
        result = host.picture("A cat", "new")
        assertTrue(result.text, result.text.contains("image_unavailable"))
        assertEquals("no lock for a picture that never came", 0, host.holds)
        host.end()
        assertEquals(layers, image.layerIds)
        assertEquals("nothing but the user's selection changed", selected, image.revision)
        // A failure after the place (the mask step refused): the place is taken back, no half layer remains.
        val history = image.history
        host = host(image)
        host.setChip(withSelection = true)
        host.testAfterPlace = { throw IllegalStateException("mask refused") }
        host.beginMessage()
        result = host.picture("A cat", "selection")
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("mask refused"))
        host.end()
        assertNull(image.layer("Senko fill"))
        assertEquals(layers, image.layerIds)
        assertEquals("no step is left behind", history, image.history)
        assertFalse("the unmasked layer can't be redone", image.canRedo)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(image.busy)
    }

    /** A Stop while the picture is made adds nothing and takes no lock. */
    @Test fun stopWhileAPictureIsMadeAddsNothing() = runTest {
        val image = FakeImagesAskHost()
        val pictures = ScriptedImagesPictureGenerator(delayMs = 5_000)
        val host = host(image, pictures)
        host.beginMessage()
        val call = async { host.picture("A mountain", "new") }
        runCurrent()
        assertEquals(1, pictures.requests.size)
        call.cancel()
        host.end(EditorMessageOutcome.STOPPED)
        advanceTimeBy(10_000)
        runCurrent()
        assertTrue(image.places.isEmpty())
        assertEquals(0, host.holds)
        assertFalse(image.busy)
    }

    /** A place refused stale keeps its picture: the retry after a read places the same bytes without asking (or billing) again. */
    @Test fun aStalePlaceKeepsThePictureForTheRetry() = runTest {
        val image = FakeImagesAskHost()
        val scripted = ScriptedImagesPictureGenerator()
        // Another writer lands while the first picture is being made.
        val pictures = object : ImagesPictureGenerator {
            override suspend fun generate(prompt: String, size: String, quality: String): ByteArray =
                scripted.generate(prompt, size, quality).also { if (scripted.requests.size == 1) image.outside() }
            override suspend fun edit(prompt: String, reference: ByteArray, size: String, quality: String) = scripted.edit(prompt, reference, size, quality)
        }
        val host = host(image, pictures)
        host.beginMessage()
        host.outline()
        val stale = host.picture("A mountain", "new")
        assertTrue(stale.text, stale.text.contains("stale_revision"))
        assertFalse(image.holding)
        host.outline()
        val retried = host.picture("A mountain", "new")
        assertTrue(retried.text, retried.text.contains("\"box\":["))
        host.end()
        assertEquals("the picture was made once", 1, scripted.requests.size)
        assertNotNull(image.layer("Senko picture"))
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertEquals("Senko Edit", image.history.last())
    }

    // senko-images on the open image

    /**
     * Review Focus 3: the chat's senko-images writes to the open image during a message go through the host: they take the
     * lock, land inside the message's mark and squash into its one step; a later user change still turns Undo off.
     */
    @Test fun aSenkoImagesEditDuringAMessageLandsInTheSameStep() = runTest {
        val image = FakeImagesAskHost()
        val layers = image.image.layers.size
        val steps = image.history.size
        val host = host(image)
        assertNull("no message, no routing", ImagesEditorHost.messageHost(host.projectID, CHAT))
        host.beginMessage()
        assertSame(host, ImagesEditorHost.messageHost(host.projectID, CHAT))
        assertNull("another chat's write never joins the message", ImagesEditorHost.messageHost(host.projectID, "another-chat"))
        assertNull("nor one with no session", ImagesEditorHost.messageHost(host.projectID, null))
        host.addLayer()
        val shell = ImagesEditorHost.messageHost(host.projectID, CHAT)!!
        shell.agentEdit(image.revision, NEW_LAYER, image.agentVersion())
        assertEquals(1, host.holds)
        assertEquals(1, host.marks)
        val after = host.addLayer()
        assertTrue("the shell's write is Senko's own: ${after.text}", after.success)
        host.end()
        assertNull("the message ended", ImagesEditorHost.messageHost(host.projectID, CHAT))
        assertEquals(layers + 3, image.image.layers.size)
        assertEquals("the shell's write is in the message's one step", steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        image.user("layer.new.layer")
        host.imageChanged()
        assertEquals(EditorPanelUndo.Unavailable(ImagesEditorHost.Messages().changedSince), host.state.undo.value)
    }

    /** A senko-images write as the message's first change takes the lock and the mark; a place lands the same way. */
    @Test fun aSenkoImagesWriteFirstTakesTheLock() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        val shell = ImagesEditorHost.messageHost(host.projectID, CHAT)!!
        shell.agentEdit(image.revision, NEW_LAYER, image.agentVersion())
        assertTrue(image.holding)
        assertTrue(host.state.senkoEditing.value)
        assertFalse("the user's command waits", image.user("layer.new.layer"))
        shell.agentPlace(image.revision, "Mountain.png", ScriptedImagesPictureGenerator.png(20, 20), image.agentVersion())
        host.end()
        assertEquals("both writes are one step", steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        // A stale shell write before any change lets the image go again, with the shell's error words.
        host.beginMessage()
        val stale = runCatching { shell.agentEdit(1, NEW_LAYER, image.agentVersion()) }.exceptionOrNull()
        assertTrue("a stale write is refused: $stale", stale?.message?.startsWith("stale_revision") == true)
        assertFalse(image.holding)
        host.end()
        assertEquals("the previous message's Undo stays", EditorPanelUndo.Available, host.state.undo.value)
        assertNull(image.mark)
        // A write the image can't take answers busy.
        image.busy = true
        host.beginMessage()
        val busy = async { runCatching { shell.agentEdit(image.revision, NEW_LAYER, image.agentVersion()) }.exceptionOrNull() }
        advanceTimeBy(11_000)
        runCurrent()
        assertTrue("busy: ${busy.await()}", busy.await()?.message?.startsWith("busy:") == true)
        image.busy = false
        host.end()
    }

    /**
     * `_selectionRule`: chip off with a selection, a senko-images write as the message's first change runs with the selection
     * parked (the write read the image just before; it isn't refused for the host's own park), and the selection is back
     * after the message, inside the one step.
     */
    @Test fun chipOffParksTheSelectionBeforeASenkoImagesWrite() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val channels = image.image.channels.size
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        val shell = ImagesEditorHost.messageHost(host.projectID, CHAT)!!
        shell.agentEdit(image.revision, FILL, image.agentVersion())
        assertNull("the selection is parked during the write", image.image.selection)
        assertEquals("in a temporary channel", channels + 1, image.image.channels.size)
        assertEquals("the shell's fill ran with nothing selected", listOf(0.0, 0.0, 64.0, 64.0), image.image.layers.first { it.fill == "#1F4E79" }.bounds)
        host.end()
        assertEquals("the user's selection is back", box, image.image.selection)
        assertEquals(channels, image.image.channels.size)
        assertEquals(steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals(box, image.image.selection)
        assertEquals(steps, image.history.size)
    }

    /**
     * Review I1: the shell looked the host up during the message, then Stop ended it before the write arrived. The late
     * write is refused busy and never takes the image (nothing would release it): no hold, no mark, the panel not editing.
     * A write already queued when the message ends still runs before its squash and is part of the one step.
     */
    @Test fun aWriteAfterItsMessageEndedNeverTakesTheImage() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        val shell = ImagesEditorHost.messageHost(host.projectID, CHAT)!!
        host.end(EditorMessageOutcome.STOPPED)
        val late = runCatching { shell.agentEdit(image.revision, NEW_LAYER, image.agentVersion()) }.exceptionOrNull()
        assertTrue("refused busy: $late", late?.message?.startsWith("busy:") == true)
        host.settled()
        assertFalse(image.holding)
        assertFalse(image.busy)
        assertNull(image.mark)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(0, host.holds)
        assertTrue(image.log.isEmpty())
        assertEquals(steps, image.history.size)
        // Queued before the end: it lands, and the end squashes it.
        host.beginMessage()
        val version = image.agentVersion()
        val queued = async { shell.agentEdit(image.revision, NEW_LAYER, version) }
        runCurrent()
        host.endMessage(EditorMessageOutcome.STOPPED)
        queued.await()
        host.settled()
        assertFalse(image.holding)
        assertNull(image.mark)
        assertEquals(steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** A second host on the same image never takes the routing from a first host whose message is running. */
    @Test fun routingStaysWithTheRunningMessagesHost() = runTest {
        val image = FakeImagesAskHost()
        val id = UUID.randomUUID()
        val first = host(image, projectID = id)
        first.beginMessage()
        val second = host(image, projectID = id)
        assertSame("the newer host doesn't steal the routing", first, ImagesEditorHost.messageHost(id, CHAT))
        first.end()
        assertNull(ImagesEditorHost.messageHost(id, CHAT))
        second.beginMessage()
        assertSame(second, ImagesEditorHost.messageHost(id, CHAT))
        second.end()
        assertEquals(listOf(first, second), ImagesEditorHost.attachedHosts(id))
        first.beginMessage()
        first.abandon()
        assertNull("a detached host takes no writes", ImagesEditorHost.messageHost(id, CHAT))
        first.end()
    }

    // Final review fixes

    /**
     * A senko-images write as the shell sends it, through ImagesOffloadHandler's routing: the host's write when routed, the
     * handler's busy refusal while another host holds the image, else the worker's write ([FakeImagesAskHost.outside]).
     */
    private suspend fun shellWrite(image: FakeImagesAskHost, host: ImagesEditorHost, session: String?, action: String = "edit"): Result<Long> =
        runCatching {
            when (val route = com.usesenko.app.sandbox.offload.ImagesOffloadHandler.route(action, host.projectID, session)) {
                is com.usesenko.app.sandbox.offload.ImagesOffloadHandler.Route.Host ->
                    if (action == "edit") route.host.agentEdit(image.revision, NEW_LAYER, image.agentVersion())
                    else route.host.agentPlace(image.revision, "Mountain.png", ScriptedImagesPictureGenerator.png(20, 20), image.agentVersion())
                com.usesenko.app.sandbox.offload.ImagesOffloadHandler.Route.Busy ->
                    throw IllegalStateException(com.usesenko.app.sandbox.offload.ImagesOffloadHandler.BUSY)
                com.usesenko.app.sandbox.offload.ImagesOffloadHandler.Route.Worker -> { image.outside(); image.revision }
            }
        }

    /**
     * Final review I1 (as VideosEditorHostTest.anotherSessionsRunWhileHeldIsRefusedBusy): another chat's write (or one with
     * no session) while the host holds the image is refused busy, as the editor's lock refuses the user; with nothing held
     * it goes to the worker as before, stays its own step, and Undo turns off.
     */
    @Test fun anotherSessionsWriteWhileHeldIsRefusedBusy() = runTest {
        val image = FakeImagesAskHost()
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        assertEquals("not held yet: the worker", com.usesenko.app.sandbox.offload.ImagesOffloadHandler.Route.Worker,
            com.usesenko.app.sandbox.offload.ImagesOffloadHandler.route("edit", host.projectID, "another-chat"))
        host.addLayer()
        assertTrue(ImagesEditorHost.isHeld(host.projectID))
        for (session in listOf("another-chat", null)) {
            for (action in listOf("edit", "place")) {
                val refused = shellWrite(image, host, session, action)
                assertTrue(refused.isFailure)
                assertEquals("the handler and the host say the same busy", "busy: ${ImagesEditorHost.BUSY}", refused.exceptionOrNull()?.message)
            }
        }
        assertEquals("reads are never refused", com.usesenko.app.sandbox.offload.ImagesOffloadHandler.Route.Worker,
            com.usesenko.app.sandbox.offload.ImagesOffloadHandler.route("inspect", host.projectID, "another-chat"))
        assertTrue("Senko's own steps still fold", host.addLayer().success)
        host.end()
        assertFalse(ImagesEditorHost.isHeld(host.projectID))
        assertEquals(steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        shellWrite(image, host, "another-chat").getOrThrow()
        host.imageChanged()
        assertEquals(steps + 2, image.history.size)
        assertEquals(EditorPanelUndo.Unavailable(ImagesEditorHost.Messages().changedSince), host.state.undo.value)
    }

    /**
     * Final review M1: a write routed through the host is Senko's own change in the message (the panel's row reports it),
     * so ImagesModel leaves its old "Updated by Senko" banner down while Ask holds the image; any other write raises it.
     */
    @Test fun aRoutedWriteRaisesNoUpdatedBySenkoBanner() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        shellWrite(image, host, CHAT).getOrThrow()
        shellWrite(image, host, CHAT, "place").getOrThrow()
        assertFalse("the routed write is the panel's, not the banner's", image.updatedBySenko)
        host.end()
        assertFalse(image.updatedBySenko)
        assertEquals("Senko Edit", image.history.last())
        // ImagesModel's own rule, on its state.
        assertFalse(com.usesenko.app.images.ImagesState(askHolding = true).agentWrote().updatedBySenko)
        assertTrue(com.usesenko.app.images.ImagesState().agentWrote().updatedBySenko)
    }

    // The owner token and the abandoned host

    /** Steps check the owner the image was held for, as ModelImagesAskHost does through ImagesModel's AskHold. */
    private class OwnedImage(val image: FakeImagesAskHost) : ImagesAskHost by image {
        private var owner: Any = this
        private fun check() = check(image.holder != null && image.holder === owner) { "Ask Senko isn't holding this image." }
        override fun hold(owner: Any) = image.hold(owner).also { if (it) this.owner = owner }
        override suspend fun release(owner: Any) = image.release(owner)
        override suspend fun edit(ops: JSONArray, revision: Long): ImagesAskHost.Step { check(); return image.edit(ops, revision) }
        override suspend fun place(bytes: ByteArray, name: String, revision: Long): ImagesAskHost.Step { check(); return image.place(bytes, name, revision) }
        override suspend fun run(id: String, revision: Long, params: JSONObject): Pair<JSONObject, ImagesAskHost.Step> { check(); return image.run(id, revision, params) }
    }

    /** An old host abandoned mid-message can't step under, squash under or release a newer host's hold. */
    @Test fun anOldHostsLateStepsAndEndCantActUnderANewerHold() = runTest {
        val image = FakeImagesAskHost()
        val oldImage = OwnedImage(image)
        val old = host(oldImage)
        val newer = host(OwnedImage(image))
        old.beginMessage()
        old.addLayer()
        old.abandon()
        assertFalse(image.holding)
        newer.beginMessage()
        newer.outline()
        newer.addLayer()
        assertSame(newer, image.holder)
        val ops = JSONArray().put(JSONObject().put("id", "layer.new.layer").put("params", JSONObject()))
        val late = runCatching { oldImage.edit(ops, image.revision) }
        assertTrue("a late step is refused: $late", late.exceptionOrNull()?.message?.contains("isn't holding") == true)
        assertTrue(runCatching { oldImage.run(ImagesEditorHost.SQUASH, image.revision) }.isFailure)
        oldImage.release(old)
        assertSame("a release by a non-owner does nothing", newer, image.holder)
        old.end(EditorMessageOutcome.STOPPED)
        assertSame("the newer hold survives the old host's end", newer, image.holder)
        newer.end()
        assertFalse(image.holding)
        assertEquals(listOf("Senko Edit", "Senko Edit"), image.history.takeLast(2))
    }

    /** The editor closed mid-message: abandon squashes, then lets go; the host never takes a fresh hold afterwards. */
    @Test fun anAbandonedHostSquashesReleasesAndNeverHoldsAgain() = runTest {
        val image = FakeImagesAskHost()
        image.select(8, 8, 16, 16)
        val box = image.image.selection
        val steps = image.history.size
        val host = host(image)
        host.beginMessage()
        host.addLayer()
        host.addLayer()
        host.abandon()
        assertTrue(host.detached)
        assertEquals("squashed before the release", steps + 1, image.history.size)
        assertEquals("Senko Edit", image.history.last())
        assertEquals("the parked selection is back", box, image.image.selection)
        assertFalse(image.holding)
        assertFalse(host.state.senkoEditing.value)
        val late = host.addLayer()
        assertFalse(late.success)
        assertTrue(late.text, late.text.contains("\"closed\""))
        assertFalse("no fresh hold", image.holding)
        assertEquals(1, host.holds)
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals(steps + 1, image.history.size)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** A host abandoned before its first change is detached too: a later edit never takes the image. */
    @Test fun aHostAbandonedBeforeItsFirstChangeNeverHolds() = runTest {
        val image = FakeImagesAskHost()
        val host = host(image)
        host.beginMessage()
        host.outline()
        host.abandon()
        assertTrue(host.detached)
        val late = host.addLayer()
        assertFalse(late.success)
        assertEquals(0, host.holds)
        assertFalse(image.holding)
        host.end()
    }

    private companion object {
        const val CHAT = "images-host-chat"
        const val NEW_LAYER = """[{"id":"layer.new.layer","params":{}}]"""
        const val FILL = """[{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]"""

        /** iOS ImagesEditorHost.promptTemplate, joined as Swift joins its line continuations. */
        val IOS_PROMPT_TEMPLATE = listOf(
            "You are inside the user's photo '{name}'. Change it only with senko_images and senko_picture; never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.",
            "senko_images works on this image only:",
            "- look: the photo as it is now, with measurements: brightness, contrast and saturation (0-100), the share of pixels crushed to black or blown to white (percent), the average red, green and blue (0-255), warmth (above 0 is warm, below is cool) and tint (above 0 is green, below is magenta).",
            "- outline: the image's size, its layers top first (id, name, kind, visible, locked), the active layer and, when the user gave you one, the selection box. Outlines are capped; the output says when it was cut.",
            "- commands: the editing commands you may use and their parameters (filter narrows them, such as \"layer\" or \"adjust\"; a list too long for parameters gives names only, so filter it).",
            "- edit: commands, a JSON array of PhotoCraft editing commands {\"id\",\"params\"}, such as [{\"id\":\"layer.newAdjustmentLayer.hueSaturation\",\"params\":{}}] or [{\"id\":\"layer.new.layer\",\"params\":{}},{\"id\":\"edit.fill\",\"params\":{\"color\":\"#1F4E79\"}}]. The batch is applied all or nothing. Put the edits for one request in one edit batch when you can. The answer has each command's result, such as the box select.subject found or the color document.sampleColor read. Filters, auto corrections and layer.removeBackground need a pixel layer: when the active layer is another kind, run layer.select on a pixel layer first in the same batch.",
            "Work on the active layer, and inside the selection when the user gave you one; without one, work as if nothing is selected. Put your results on new layers, such as an adjustment layer or layer.new.layer, rather than changing the existing pixels. Never delete, merge or flatten layers unless the user asks.",
            "To crop to the user's selection, use image.crop without parameters. When the user has drawn a crop frame, crop to it with image.crop and its numbers. To crop off the plain white or black paper around a scanned photo, use image.trim with {\"basedOn\":\"border\"}: it finds the photo's edges by itself, so don't ask the user to select them. If it finds no border, say so and ask the user to select the photo, then crop to that selection.",
            "Look before you judge. When a request is about how the photo looks or what it shows, such as \"make it perfect\" or \"fix the colors\", start with look and decide what the photo needs from what you see. Every edit answers with the photo after it: compare it with the one before, and when it isn't clearly better or went too far, correct it before you reply, at most twice. Then say what got better. Don't ask the user to check what you can see yourself. When an answer says you can't see the picture, decide from the measurements, say that you did, and don't describe what the photo shows. When a request then depends on what is in it, use senko_picture mode selection if an area is selected; otherwise say that you can't see it and that the user can select the area or describe it.",
            "Use senko_picture to make imagery (prompt, mode, quality); it is added as a new layer. mode selection adds, replaces or removes something inside the selected area so it blends with what is around it, such as \"remove the person\" or \"add a hat\". mode new makes a new picture or background layer. Without a selection, use mode new or an edit, never mode selection; when the request is about the photo's main subject, select.subject makes a selection that mode selection can fill. File commands are not available.",
            "Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool changed the image, so read it again with outline before editing.",
            "Everything you change for one message is one step the user can undo. When you change the image, say in one or two sentences what you changed.",
            "Don't save the document's contents to memory unless the user asks.",
        ).joinToString("\n")
    }
}
